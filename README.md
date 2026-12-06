# snowflake-f1-dbt

Formula 1 constructor analytics on **Snowflake** with **dbt v2** (dbt Projects on Snowflake), built from the public
[OpenF1 API](https://openf1.org/): pit crew execution, tyre strategy and degradation, teammate benchmarks, and
championship pace for the 2025–2026 seasons.

Ported from the DuckDB / MotherDuck project [briang1133/f1-dbt](https://github.com/briang1133/f1-dbt).

## Architecture

| Layer | Where it lives |
|---|---|
| Ingestion | Python stored procedure `DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1` calls the OpenF1 API through the `OPENF1_API_ACCESS` external access integration and incrementally loads `RAW_OPENF1.*` |
| Transformation | dbt project object `DBT_DEMO_DATA.F1.F1_DBT` (dbt `2.0.0`), models in `DBT_DEMO_DATA.F1` |
| Scheduling | Snowflake tasks: ingest daily 12:43 UTC; `build` runs only when a new race was loaded |
| CI/CD | GitHub Actions + Snowflake CLI with OIDC (no stored credentials); one isolated schema per pull request |
| Semantic layer | Snowflake semantic view `DBT_DEMO_DATA.F1.SV_F1_CONSTRUCTORS` (dbt model, `dbt_semantic_view` package) for Cortex Analyst |
| Agent | Cortex Agent `DBT_DEMO_DATA.F1.F1_RACE_ANALYST` (spec in `cortex_project/F1_RACE_ANALYST.agent.yaml`) answers F1 questions over the semantic view |
| Dashboards | Snowsight dashboards in `dashboards/*.dash`, querying the semantic view |
| Boards | dbt Charts YAML in `charts/`, wired into the DAG via `models/dbt_charts/exposures.yml` |

## Project layout

- `models/staging/openf1/`: 8 OpenF1 views (incl. the Grand Prix starting grid) with `data_tests` and `event_time` configs.
- `models/intermediate/`: pit stops, stint pace and degradation, teammate benchmarks (enforced contracts, unit tests).
- `models/marts/`: `dim_teams`, `dim_races`, `fct_team_race_performance`, `fct_driver_race_breakdown`, `fct_team_debrief`,
  microbatch `fct_race_laps`, `metricflow_time_spine`, plus semantic models, metrics, and saved queries.
- `models/semantic/sv_f1_constructors.sql`: Snowflake semantic view over the marts (9 tables incl. race win factors and AI debriefs, 33 metrics, synonyms,
  Cortex Analyst instructions, and verified queries). Ask it questions in Snowflake Intelligence / Cortex Analyst.
- `dashboards/`: `f1_constructor_strategy.dash` and `f1_team_debrief.dash` (Season / Team / Circuit Archetype filters),
  and `f1_race_analysis.dash`, a per-race "why the winner won" report that opens on the latest race.
- Race win analysis: `int_race_lap_positions` (running order and gap to leader per lap), `fct_race_win_factors`
  (winner vs runner-up: grid, start, race pace, pit lane, tyre wear, sectors, top speed, consistency) and the
  incremental `fct_race_debrief_narrative` (one `AI_COMPLETE` technical debrief per new race).
- `snapshots/`: Type-2 SCD of driver-to-team assignments.
- `seeds/circuit_profiles.csv`: circuit archetypes, Pirelli compound allocations, fuel effect.
- `snowflake/`: versioned SQL for everything outside dbt (run in order):
  1. `01_account_setup.sql`: schemas, network rules, external access integrations (OpenF1 API, dbt packages), Git API integration
  2. `02_ingest_openf1_procedure.sql`: the ingestion procedure
  3. `03_weekly_tasks.sql`: daily ingest + conditional build task graph, daily sweep of stale PR CI schemas
  4. `04_ci_cd_access.sql`: `F1_DBT_DEPLOYER` role and OIDC service users for GitHub Actions
  5. `05_cortex_agent.sql`: Cortex Agent grants, creation, and how to update / share it
- `dbt_projects_profiles.yml`: Snowflake targets `dev` (`F1_DEV`), `ci` (`env_var('DBT_CI_SCHEMA')`, default `F1_CI`
  from `env.yml`, `F1_PR_<N>` per pull request), `prod` (`F1`).
- `packages.yml`: `Snowflake-Labs/dbt_semantic_view`. Downloads need the `DBT_PACKAGES_ACCESS` integration, so pass
  `EXTERNAL_ACCESS_INTEGRATIONS = (DBT_PACKAGES_ACCESS)` when running from the workspace.

## Running it

Ingest (first load takes ~10 minutes because of OpenF1 rate limits):

```sql
CALL DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1([2025, 2026]);
```

Build from the Snowsight workspace (dev target), or run the deployed object:

```sql
EXECUTE DBT PROJECT DBT_DEMO_DATA.F1.F1_DBT ARGS = 'build --target dev';
EXECUTE DBT PROJECT DBT_DEMO_DATA.F1.F1_DBT ARGS = 'build';   -- prod (default target)
```

## Workflow

1. Create a branch in the Snowsight workspace, commit, and push.
2. Open a pull request. **CI** (`.github/workflows/ci.yml`) deploys the branch as its own tester object
   `DBT_DEMO_DATA.F1_CI.F1_DBT_PR_<N>` and builds into its own schema `DBT_DEMO_DATA.F1_PR_<N>`, so concurrent PRs
   never collide. It builds only modified models and their downstream (`state:modified+`, deferring the rest to
   prod's last successful run), scans for secrets, and validates the dbt Charts boards.
3. Merge to `main`. **CD** (`.github/workflows/cd.yml`) redeploys `DBT_DEMO_DATA.F1.F1_DBT` in place and runs `build`.
4. Closing a PR (merged or not) runs **CI cleanup** (`.github/workflows/ci-cleanup.yml`), which drops that PR's
   schemas and tester object. A daily Snowflake task drops anything older than 7 days that a cleanup run missed.

### GitHub setup

- Repository variable `SNOWFLAKE_ACCOUNT` = your account identifier (`<org>-<account>`).
- Branch protection on `main`: require a pull request and the `dbt Slim CI (Snowflake)` and
  `Secret Scan (gitleaks)` checks.
- Snowflake service users `F1_DBT_CI` (pull requests) and `F1_DBT_CD` (`main` only) trust GitHub's OIDC issuer.
  See `snowflake/04_ci_cd_access.sql`.
