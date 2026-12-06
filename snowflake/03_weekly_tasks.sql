-- Refresh after every completed race: check OpenF1 daily, rebuild prod only when a new race landed.
-- Runs entirely in Snowflake. Owner role needs EXECUTE TASK on the account and USAGE on the ingest procedure
-- (GRANT EXECUTE TASK ON ACCOUNT TO ROLE F1_DBT_DEPLOYER;
--  GRANT USAGE ON PROCEDURE DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1(ARRAY, NUMBER, ARRAY, BOOLEAN) TO ROLE F1_DBT_DEPLOYER;).
-- On a day with no new race the ingest finds nothing (a few API calls) and the build task exits without
-- running dbt, so the race analysis dashboard and AI debrief update the morning after each Grand Prix.

CREATE OR ALTER TASK DBT_DEMO_DATA.F1.INGEST_OPENF1_WEEKLY
  WAREHOUSE = SNOWFLAKE_LEARNING_WH
  SCHEDULE = 'USING CRON 43 12 * * * UTC'
  COMMENT = 'Daily 12:43 UTC: load newly completed OpenF1 races; returns the number of sessions loaded'
AS
  EXECUTE IMMEDIATE $$
  DECLARE
    result VARIANT;
    loaded STRING;
  BEGIN
    CALL DBT_DEMO_DATA.RAW_OPENF1.INGEST_OPENF1([2025, 2026]) INTO :result;
    loaded := COALESCE(result:sessions_loaded::STRING, '0');
    CALL SYSTEM$SET_RETURN_VALUE(:loaded);
  END;
  $$;

CREATE OR ALTER TASK DBT_DEMO_DATA.F1.BUILD_F1_DBT
  WAREHOUSE = SNOWFLAKE_LEARNING_WH
  COMMENT = 'Rebuild prod f1-dbt models (incl. race win analysis + AI debrief) when ingestion loaded a new race'
  AFTER DBT_DEMO_DATA.F1.INGEST_OPENF1_WEEKLY
AS
  EXECUTE IMMEDIATE $$
  BEGIN
    IF (COALESCE(TRY_TO_NUMBER(SYSTEM$GET_PREDECESSOR_RETURN_VALUE()), 0) = 0) THEN
      RETURN 'No new race ingested; skipped dbt build.';
    END IF;
    EXECUTE DBT PROJECT DBT_DEMO_DATA.F1.F1_DBT ARGS = 'build --target prod';
    RETURN 'Built prod after new race ingestion.';
  END;
  $$;

-- Resume the child first, then the root.
ALTER TASK DBT_DEMO_DATA.F1.BUILD_F1_DBT RESUME;
ALTER TASK DBT_DEMO_DATA.F1.INGEST_OPENF1_WEEKLY RESUME;

-- Manual run of the whole graph:
--   EXECUTE TASK DBT_DEMO_DATA.F1.INGEST_OPENF1_WEEKLY;

-- ---------------------------------------------------------------------------------------------
-- Per-PR CI safety net. ci-cleanup.yml drops a PR's objects when it closes; this daily sweep
-- catches anything a failed cleanup run left behind. Run as F1_DBT_DEPLOYER (it owns the objects).
-- ---------------------------------------------------------------------------------------------
USE ROLE F1_DBT_DEPLOYER;

CREATE OR REPLACE PROCEDURE DBT_DEMO_DATA.F1_CI.DROP_STALE_PR_OBJECTS(MAX_AGE_DAYS INTEGER DEFAULT 7)
RETURNS VARIANT
LANGUAGE SQL
COMMENT = 'Safety net for ci-cleanup.yml: drops F1_PR_<N> schemas and F1_CI.F1_DBT_PR_<N> objects older than MAX_AGE_DAYS'
EXECUTE AS OWNER
AS
$$
DECLARE
  dropped ARRAY DEFAULT ARRAY_CONSTRUCT();
  cutoff TIMESTAMP_LTZ DEFAULT DATEADD('day', -1 * MAX_AGE_DAYS, CURRENT_TIMESTAMP());
  schemas RESULTSET;
  projects RESULTSET;
BEGIN
  schemas := (
    SELECT schema_name
    FROM DBT_DEMO_DATA.INFORMATION_SCHEMA.SCHEMATA
    WHERE schema_name LIKE 'F1\\_PR\\_%' ESCAPE '\\'
      AND last_altered < :cutoff
  );
  FOR s IN schemas DO
    EXECUTE IMMEDIATE 'DROP SCHEMA IF EXISTS DBT_DEMO_DATA.' || s.schema_name;
    dropped := ARRAY_APPEND(dropped, 'schema ' || s.schema_name);
  END FOR;

  SHOW DBT PROJECTS LIKE 'F1_DBT_PR_%' IN SCHEMA DBT_DEMO_DATA.F1_CI;
  projects := (
    SELECT "name" AS name
    FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
    WHERE "updated_on" < :cutoff
  );
  FOR p IN projects DO
    EXECUTE IMMEDIATE 'DROP DBT PROJECT IF EXISTS DBT_DEMO_DATA.F1_CI.' || p.name;
    dropped := ARRAY_APPEND(dropped, 'dbt project ' || p.name);
  END FOR;

  RETURN dropped;
END;
$$;

CREATE OR ALTER TASK DBT_DEMO_DATA.F1_CI.SWEEP_STALE_PR_OBJECTS
  WAREHOUSE = SNOWFLAKE_LEARNING_WH
  SCHEDULE = 'USING CRON 0 6 * * * UTC'
  COMMENT = 'Daily: drop PR CI schemas/objects untouched for 7+ days (safety net for ci-cleanup.yml)'
AS
  CALL DBT_DEMO_DATA.F1_CI.DROP_STALE_PR_OBJECTS(7);

ALTER TASK DBT_DEMO_DATA.F1_CI.SWEEP_STALE_PR_OBJECTS RESUME;
