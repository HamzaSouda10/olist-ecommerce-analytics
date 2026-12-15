# Project: Olist E-commerce Analytics Pipeline (Snowflake + Python + Power BI)

Portfolio project for Upwork. Goal: build fast, keep it clean and professional.

## Architecture (ELT, medallion)
CSV (Olist, 9 files in `data/`) -> Python -> Snowflake BRONZE -> SQL -> SILVER -> SQL -> GOLD -> Power BI

- BRONZE: CSV loaded as-is, no cleaning, one table per CSV
- SILVER: cleaned data (dates, duplicates, nulls, types, category translation)
- GOLD: star schema (fact_orders, dim_customer, dim_product, dim_seller, dim_date)

## Snowflake objects (already created manually in Snowsight)
- Warehouse: OLIST_WH (XSMALL, AUTO_SUSPEND 60, AUTO_RESUME TRUE)
- Database: OLIST_DB
- Schemas: BRONZE, SILVER, GOLD
- Role: ACCOUNTADMIN (trial account)

## Decisions
- Transformations are SQL only, executed in Snowflake. Python only loads data and orchestrates.
- Dataset downloaded manually from Kaggle (olistbr/brazilian-ecommerce) into `data/`. No Kaggle API, no kagglehub for now.
- No Airflow. Orchestration = one script `src/run_pipeline.py`. Airflow may be an optional step 9 later.
- Scripts must be re-runnable (use IF NOT EXISTS / CREATE OR REPLACE).

## Rules
- Credentials live in `.env` only (never committed). `.env.example` has dummy values.
- NEVER read, print or log the content of `.env`.
- Python libs: snowflake-connector-python, pandas, python-dotenv.
- Folder layout:
  - data/ (CSV, gitignored)
  - src/sf_connection.py (shared helper: load_config() + get_connection(); every script connects through it)
  - src/test_connection.py
  - src/load_bronze.py
  - src/run_pipeline.py (runs 00_setup.sql, loads BRONZE, then 01 and 02 SQL files in order, with logs and error handling)
  - sql/00_setup.sql, 01_silver.sql, 02_gold.sql
  - docs/ (architecture diagram, dashboard screenshots)
  - README.md (English, results-oriented, with Kaggle link)
- Work step by step. Explain the plan before writing code. After each step, stop and wait for validation.
- Keep answers concise and direct. The user works primarily in French.

## Steps
1. Setup + connection test (done): .gitignore, .env.example, requirements.txt, sql/00_setup.sql, src/test_connection.py
2. Load the 9 CSV into BRONZE (Python, write_pandas), then check row counts (done)
3. BRONZE -> SILVER (SQL cleaning) (done, rules in docs/data_profiling.md)
4. SILVER -> GOLD (SQL star schema) (done, model in docs/data_model.md)
5. Orchestration: run_pipeline.py (current)
6. Power BI dashboard on GOLD (DAX: revenue, orders, AOV, late delivery rate)
7. GitHub + README + architecture diagram + Upwork portfolio entry
