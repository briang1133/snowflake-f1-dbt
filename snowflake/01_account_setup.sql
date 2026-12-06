-- One-time account setup for snowflake-f1-dbt. Run as ACCOUNTADMIN (or a role with CREATE INTEGRATION).
-- Idempotent: safe to re-run.

CREATE SCHEMA IF NOT EXISTS DBT_DEMO_DATA.RAW_OPENF1 COMMENT = 'Raw OpenF1 API data for f1-dbt';
CREATE SCHEMA IF NOT EXISTS DBT_DEMO_DATA.F1 COMMENT = 'f1-dbt prod models';
CREATE SCHEMA IF NOT EXISTS DBT_DEMO_DATA.F1_DEV COMMENT = 'f1-dbt dev models';
CREATE SCHEMA IF NOT EXISTS DBT_DEMO_DATA.F1_CI COMMENT = 'f1-dbt CI tester object and models';

-- Egress for the ingestion procedure: the public OpenF1 API only.
CREATE NETWORK RULE IF NOT EXISTS DBT_DEMO_DATA.RAW_OPENF1.OPENF1_API_RULE
  MODE = EGRESS
  TYPE = HOST_PORT
  VALUE_LIST = ('api.openf1.org')
  COMMENT = 'Egress to the public OpenF1 API for f1-dbt ingestion';

CREATE EXTERNAL ACCESS INTEGRATION IF NOT EXISTS OPENF1_API_ACCESS
  ALLOWED_NETWORK_RULES = (DBT_DEMO_DATA.RAW_OPENF1.OPENF1_API_RULE)
  ENABLED = TRUE
  COMMENT = 'f1-dbt: OpenF1 API ingestion';

-- Egress for `dbt deps` (packages.yml: Snowflake-Labs/dbt_semantic_view). Attached to every dbt project
-- object via `snow dbt deploy --external-access-integration DBT_PACKAGES_ACCESS`.
CREATE NETWORK RULE IF NOT EXISTS DBT_DEMO_DATA.RAW_OPENF1.DBT_PACKAGES_RULE
  MODE = EGRESS
  TYPE = HOST_PORT
  VALUE_LIST = ('hub.getdbt.com', 'codeload.github.com')
  COMMENT = 'Egress for dbt deps (dbt Hub + GitHub tarballs) for snowflake-f1-dbt';

CREATE EXTERNAL ACCESS INTEGRATION IF NOT EXISTS DBT_PACKAGES_ACCESS
  ALLOWED_NETWORK_RULES = (DBT_DEMO_DATA.RAW_OPENF1.DBT_PACKAGES_RULE)
  ENABLED = TRUE
  COMMENT = 'snowflake-f1-dbt: dbt deps package downloads';
-- GRANT USAGE ON INTEGRATION DBT_PACKAGES_ACCESS TO ROLE F1_DBT_DEPLOYER;  (role created in 04_ci_cd_access.sql)

-- Git access for Snowsight workspaces (pull + push via a GitHub fine-grained PAT).
-- Create the secret yourself so the token never lands in Git:
--   CREATE SECRET DBT_DEMO_DATA.RAW_OPENF1.GITHUB_PAT TYPE = PASSWORD USERNAME = 'briang1133' PASSWORD = '<token>';
CREATE API INTEGRATION IF NOT EXISTS GITHUB_BRIANG1133
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/briang1133/')
  ENABLED = TRUE
  COMMENT = 'Git workspaces for briang1133 GitHub repos';
-- ALTER API INTEGRATION GITHUB_BRIANG1133 SET ALLOWED_AUTHENTICATION_SECRETS = (DBT_DEMO_DATA.RAW_OPENF1.GITHUB_PAT);
