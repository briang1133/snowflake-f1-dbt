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
| Scheduling | Snowflake tasks: ingest every Monday 12:43 UTC, then `build` |
| CI/CD | GitHub Actions + Snowflake CLI with OIDC (no stored credentials) |
| Boards | dbt Charts YAML in `charts/`, wired into the DAG via `models/dbt_charts/exposures.yml` |

## Project layout

- `models/staging/openf1/`: 7 OpenF1 views with `data_tests` and `event_time` configs.
- `models/intermediate/`: pit stops, stint pace and degradation, teammate benchmarks (enforced contracts, unit tests).
- `models/marts/`: `dim_teams`, `fct_team_race_performance`, `fct_driver_race_breakdown`, `fct_team_debrief`,
  microbatch `fct_race_laps`, `metricflow_time_spine`, plus semantic models, metrics, and saved queries.
- `snapshots/`: Type-2 SCD of driver-to-team assignments.
- `seeds/circuit_profiles.csv`: circuit archetypes, Pirelli compound allocations, fuel effect.
- `snowflake/`: versioned SQL for everything outside dbt (run in order):
  1. `01_account_setup.sql`: schemas, network rule, external access integration, Git API integration
  2. `02_ingest_openf1_procedure.sql`: the ingestion procedure
  3. `03_weekly_tasks.sql`: weekly ingest + build task graph
  4. `04_ci_cd_access.sql`: `F1_DBT_DEPLOYER` role and OIDC service users for GitHub Actions
- `dbt_projects_profiles.yml`: Snowflake targets `dev` (`F1_DEV`), `ci` (`F1_CI`), `prod` (`F1`).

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
2. Open a pull request. **CI** (`.github/workflows/ci.yml`) deploys the branch as `DBT_DEMO_DATA.F1_CI.F1_DBT_CI`,
   builds only modified models and their downstream (`state:modified+`, deferring the rest to prod's last
   successful run), scans for secrets, and validates the dbt Charts boards.
3. Merge to `main`. **CD** (`.github/workflows/cd.yml`) redeploys `DBT_DEMO_DATA.F1.F1_DBT` in place and runs `build`.

### GitHub setup

- Repository variable `SNOWFLAKE_ACCOUNT` = your account identifier (`<org>-<account>`).
- Branch protection on `main`: require a pull request and the `dbt Slim CI (Snowflake)` and
  `Secret Scan (gitleaks)` checks.
- Snowflake service users `F1_DBT_CI` (pull requests) and `F1_DBT_CD` (`main` only) trust GitHub's OIDC issuer.
  See `snowflake/04_ci_cd_access.sql`.
