-- Incremental OpenF1 ingestion into DBT_DEMO_DATA.RAW_OPENF1 (replaces the DuckDB scripts/ingest_openf1.py).
-- Same endpoints, 2.25s request pacing (OpenF1 free tier ~30 req/min), 429/5xx retries, and an idempotent
-- per-partition DELETE + INSERT keyed by session_key (meeting_key for meetings). New JSON keys become new columns.
--
-- Usage:
--   CALL DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1([2025, 2026]);                 -- new completed races only
--   CALL DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1([2026], 0, [11420]);           -- backfill one session_key
--   CALL DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1([2025, 2026], 0, NULL, TRUE);  -- rebuild raw tables from scratch

CREATE OR REPLACE PROCEDURE DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1(
    YEARS ARRAY,
    RACE_LIMIT INTEGER DEFAULT 0,
    SESSION_KEYS ARRAY DEFAULT NULL,
    FULL_REFRESH BOOLEAN DEFAULT FALSE
)
COPY GRANTS  -- keep F1_DBT_DEPLOYER's USAGE (the scheduled task runs as that role) across redeploys
RETURNS VARIANT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.12'
PACKAGES = ('snowflake-snowpark-python', 'requests')
EXTERNAL_ACCESS_INTEGRATIONS = (OPENF1_API_ACCESS)
HANDLER = 'main'
COMMENT = 'Incrementally ingest OpenF1 race data into DBT_DEMO_DATA.RAW_OPENF1 (port of scripts/ingest_openf1.py)'
EXECUTE AS OWNER
AS
$$
import json
import time
from datetime import datetime, timezone

import requests

BASE_URL = "https://api.openf1.org/v1"
SCHEMA = "DBT_DEMO_DATA.RAW_OPENF1"
MIN_REQUEST_INTERVAL_SECONDS = 2.25
PARTITION_KEYS = {
    "meetings": "meeting_key",
    "sessions": "session_key",
    "drivers": "session_key",
    "stints": "session_key",
    "pit": "session_key",
    "laps": "session_key",
    "session_result": "session_key",
    # Grid is published per meeting (rows carry the qualifying session_key), so partition on meeting_key.
    "starting_grid": "meeting_key",
}
PER_SESSION_ENDPOINTS = ["drivers", "stints", "pit", "laps", "session_result"]
PER_MEETING_ENDPOINTS = ["starting_grid"]
_last_request = [0.0]


def _pace():
    elapsed = time.monotonic() - _last_request[0]
    if _last_request[0] > 0 and elapsed < MIN_REQUEST_INTERVAL_SECONDS:
        time.sleep(MIN_REQUEST_INTERVAL_SECONDS - elapsed)
    _last_request[0] = time.monotonic()


def fetch_json(http, endpoint, params):
    url = f"{BASE_URL}/{endpoint}"
    for attempt in range(1, 8):
        _pace()
        try:
            resp = http.get(url, params=params, timeout=45)
        except requests.RequestException:
            time.sleep(min(5.0 * attempt, 30.0))
            continue
        if resp.status_code == 200:
            data = resp.json()
            return data if isinstance(data, list) else []
        if resp.status_code == 404:
            return []
        if resp.status_code == 429:
            ra = resp.headers.get("Retry-After")
            time.sleep(float(ra) if ra and ra.isdigit() else min(10.0 * attempt, 60.0))
            continue
        if resp.status_code >= 500:
            time.sleep(min(5.0 * attempt, 30.0))
            continue
        resp.raise_for_status()
    raise RuntimeError(f"Failed to fetch {url} {params} after retries")


def is_completed(session, now_utc):
    if session.get("is_cancelled"):
        return False
    ds = session.get("date_end") or session.get("date_start")
    if not ds:
        return False
    try:
        dt = datetime.fromisoformat(ds.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt < now_utc
    except ValueError:
        return True


def infer_type(values):
    """Snowflake column type covering every non-null value seen for one JSON key."""
    kinds = set()
    for v in values:
        if v is None:
            continue
        if isinstance(v, bool):
            kinds.add("bool")
        elif isinstance(v, int):
            kinds.add("int")
        elif isinstance(v, float):
            kinds.add("float")
        else:
            kinds.add("str")
    if not kinds or "str" in kinds or ("bool" in kinds and len(kinds) > 1):
        return "VARCHAR"
    if kinds == {"bool"}:
        return "BOOLEAN"
    if "float" in kinds:
        return "FLOAT"
    return "NUMBER(38,0)"


def normalize(records):
    """Serialize nested lists/dicts (e.g. segments_sector_1) as JSON text, like DuckDB's varchar cast."""
    return [
        {k: (json.dumps(v) if isinstance(v, (list, dict)) else v) for k, v in r.items()}
        for r in records
    ]


def table_exists(session, name):
    return bool(session.sql(
        f"SELECT 1 FROM DBT_DEMO_DATA.INFORMATION_SCHEMA.TABLES "
        f"WHERE TABLE_SCHEMA = 'RAW_OPENF1' AND TABLE_NAME = '{name.upper()}'"
    ).collect())


def existing_columns(session, name):
    rows = session.sql(
        f"SELECT COLUMN_NAME, DATA_TYPE FROM DBT_DEMO_DATA.INFORMATION_SCHEMA.COLUMNS "
        f"WHERE TABLE_SCHEMA = 'RAW_OPENF1' AND TABLE_NAME = '{name.upper()}'"
    ).collect()
    return {r["COLUMN_NAME"]: r["DATA_TYPE"] for r in rows}


def get_loaded_session_keys(session):
    if not table_exists(session, "sessions"):
        return set()
    rows = session.sql(f"SELECT DISTINCT session_key FROM {SCHEMA}.sessions").collect()
    return {int(r[0]) for r in rows if r[0] is not None}


def missing_meeting_keys(session, name):
    """Meetings of loaded race sessions that have no rows yet in a per-meeting raw table."""
    if not table_exists(session, "sessions"):
        return set()
    sql = f"SELECT DISTINCT meeting_key FROM {SCHEMA}.sessions"
    if table_exists(session, name):
        sql += f" WHERE meeting_key NOT IN (SELECT DISTINCT meeting_key FROM {SCHEMA}.{name})"
    return {int(r[0]) for r in session.sql(sql).collect() if r[0] is not None}


def load_table(session, name, records, full_refresh):
    records = normalize(records)
    keys = sorted({k for r in records for k in r.keys()})
    types = {k: infer_type([r.get(k) for r in records]) for k in keys}
    target = f"{SCHEMA}.{name}"
    pkey = PARTITION_KEYS[name]

    # Owner's-rights procedures can't create temporary tables; use a transient one and drop it.
    tmp = f"{SCHEMA}._INCOMING_{name.upper()}"
    session.create_dataframe([[json.dumps(r)] for r in records], schema=["REC"]) \
        .write.save_as_table(tmp, mode="overwrite", table_type="transient")

    try:
        exists = table_exists(session, name)
        if full_refresh or not exists:
            cols_ddl = ", ".join(f"{k} {types[k]}" for k in keys)
            session.sql(f"CREATE OR REPLACE TABLE {target} ({cols_ddl}, _ingested_at TIMESTAMP_LTZ)").collect()
            mode = "full-refreshed" if exists else "created"
        else:
            current = existing_columns(session, name)
            for k in keys:
                if k.upper() not in current:
                    session.sql(f"ALTER TABLE {target} ADD COLUMN {k} {types[k]}").collect()
            mode = "upserted"
            session.sql(
                f"DELETE FROM {target} WHERE {pkey} IN "
                f"(SELECT DISTINCT PARSE_JSON(REC):{pkey}::NUMBER FROM {tmp})"
            ).collect()

        # Cast each JSON key into the target column's actual type (existing columns keep theirs).
        target_types = existing_columns(session, name)
        select_exprs = []
        for k in keys:
            tt = target_types[k.upper()]
            if tt == "TEXT":
                expr = f"PARSE_JSON(REC):{k}::VARCHAR"
            elif tt == "BOOLEAN":
                expr = f"PARSE_JSON(REC):{k}::BOOLEAN"
            elif tt == "FLOAT":
                expr = f"TRY_TO_DOUBLE(PARSE_JSON(REC):{k}::VARCHAR)"
            else:
                expr = f"TRY_TO_NUMBER(PARSE_JSON(REC):{k}::VARCHAR)"
            select_exprs.append(expr)
        session.sql(
            f"INSERT INTO {target} ({', '.join(keys)}, _ingested_at) "
            f"SELECT {', '.join(select_exprs)}, CURRENT_TIMESTAMP() FROM {tmp}"
        ).collect()
    finally:
        session.sql(f"DROP TABLE IF EXISTS {tmp}").collect()
    total = session.sql(f"SELECT COUNT(*) FROM {target}").collect()[0][0]
    return f"{mode} {name}: {len(records)} batch rows ({total} total)"


def main(session, years, race_limit, session_keys, full_refresh):
    years = [int(y) for y in (years or [2025])]
    explicit = {int(k) for k in session_keys} if session_keys else None
    race_limit = int(race_limit or 0)
    now_utc = datetime.now(timezone.utc)
    loaded = set() if full_refresh else get_loaded_session_keys(session)
    log = []
    collected = {
        "meetings": [], "sessions": [],
        **{ep: [] for ep in PER_SESSION_ENDPOINTS},
        **{ep: [] for ep in PER_MEETING_ENDPOINTS},
    }
    loaded_keys = []
    to_load = 0

    with requests.Session() as http:
        http.headers["User-Agent"] = "f1-dbt-snowflake/0.1"
        for year in years:
            meetings = fetch_json(http, "meetings", {"year": year})
            sessions = fetch_json(http, "sessions", {"year": year, "session_name": "Race"})
            sessions = sorted(
                [s for s in sessions if is_completed(s, now_utc)],
                key=lambda s: s.get("date_start") or "",
            )
            if race_limit > 0 and explicit is None:
                sessions = sessions[:race_limit]
            if explicit is not None:
                targets = [s for s in sessions if int(s["session_key"]) in explicit]
            else:
                targets = [s for s in sessions if int(s["session_key"]) not in loaded]
            log.append(f"{year}: {len(sessions)} completed race(s), {len(targets)} to load")
            if not targets:
                continue
            to_load += len(targets)
            mkeys = {s["meeting_key"] for s in targets if "meeting_key" in s}
            collected["meetings"].extend(m for m in meetings if m.get("meeting_key") in mkeys)
            collected["sessions"].extend(targets)
            for s in targets:
                loaded_keys.append(int(s["session_key"]))
                for ep in PER_SESSION_ENDPOINTS:
                    collected[ep].extend(fetch_json(http, ep, {"session_key": s["session_key"]}))
            for mk in sorted(mkeys):
                for ep in PER_MEETING_ENDPOINTS:
                    collected[ep].extend(fetch_json(http, ep, {"meeting_key": mk}))

        # Backfill per-meeting endpoints for already-loaded races that lack them (e.g. starting_grid
        # was added after those races were ingested). Meetings OpenF1 has no grid for are retried each run.
        if not full_refresh and explicit is None:
            fetched = {int(r["meeting_key"]) for r in collected["starting_grid"] if r.get("meeting_key")}
            for mk in missing_meeting_keys(session, "starting_grid") - fetched:
                grid = fetch_json(http, "starting_grid", {"meeting_key": mk})
                collected["starting_grid"].extend(grid)
            backfilled = len({r["meeting_key"] for r in collected["starting_grid"]} - fetched)
            if backfilled:
                log.append(f"backfilling starting_grid for {backfilled} earlier meeting(s)")

    if to_load == 0 and not collected["starting_grid"]:
        log.append("Already up to date: 0 new sessions to load.")
        return {"sessions_loaded": 0, "session_keys": [], "log": log}

    for name, records in collected.items():
        if records:
            log.append(load_table(session, name, records, full_refresh))
        else:
            log.append(f"skipped {name} (0 new records)")
    return {"sessions_loaded": to_load, "session_keys": loaded_keys, "log": log}
$$;
