-- Cortex Agent: DBT_DEMO_DATA.F1.F1_RACE_ANALYST
-- Answers 2025-2026 Formula 1 questions via Cortex Analyst on the dbt-built semantic view
-- DBT_DEMO_DATA.F1.SV_F1_CONSTRUCTORS (models/semantic/sv_f1_constructors.sql).
--
-- The agent spec lives in cortex_project/F1_RACE_ANALYST.agent.yaml (tracked by cortex-project.yaml).
-- To change the agent, edit that file, then from the workspace:
--   cortex agent-studio agent-save --file-path F1_RACE_ANALYST.agent.yaml --fqn DBT_DEMO_DATA.F1.F1_RACE_ANALYST
--   cortex agent-studio agent-publish --fqn DBT_DEMO_DATA.F1.F1_RACE_ANALYST
-- Test it:
--   cortex agents run DBT_DEMO_DATA.F1.F1_RACE_ANALYST "What are the 2026 constructor standings?"

-- One-time: let the deployer role own agents in the F1 schema (run as ACCOUNTADMIN).
GRANT CREATE AGENT ON SCHEMA DBT_DEMO_DATA.F1 TO ROLE F1_DBT_DEPLOYER;

-- First-time creation (run as F1_DBT_DEPLOYER so the role owns the agent). Paste the spec file between the $$.
-- USE ROLE F1_DBT_DEPLOYER;
-- CREATE AGENT IF NOT EXISTS DBT_DEMO_DATA.F1.F1_RACE_ANALYST
--   COMMENT = 'F1 Race Analyst: answers 2025-2026 Formula 1 constructor, driver, pit stop, tyre, and pace questions via Cortex Analyst on DBT_DEMO_DATA.F1.SV_F1_CONSTRUCTORS'
--   PROFILE = '{"display_name": "F1 Race Analyst", "color": "red"}'
--   FROM SPECIFICATION
-- $$
-- <contents of cortex_project/F1_RACE_ANALYST.agent.yaml>
-- $$;

-- Sharing with another role: the role needs USAGE on the agent, the Cortex user database role, and SELECT on
-- the semantic view. dbt recreates the semantic view on every build (dropping its grants), so add the
-- SELECT grant as a post-hook on models/semantic/sv_f1_constructors.sql rather than granting it here.
--   GRANT USAGE ON AGENT DBT_DEMO_DATA.F1.F1_RACE_ANALYST TO ROLE <role>;
--   GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE <role>;
--   GRANT USAGE ON SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT TO ROLE <role>;  -- to see it in Snowflake Intelligence

-- Snowflake Intelligence: account-level object that lists the agents users see in the Snowflake Intelligence app.
-- Run as ACCOUNTADMIN.
CREATE SNOWFLAKE INTELLIGENCE IF NOT EXISTS SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT;
ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT ADD AGENT DBT_DEMO_DATA.F1.F1_RACE_ANALYST;
