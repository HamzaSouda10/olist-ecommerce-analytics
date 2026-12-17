# Olist E-commerce Analytics Pipeline

End-to-end ELT pipeline that turns ~1.5 million raw rows of Brazilian e-commerce data into a clean star schema in **Snowflake**, orchestrated in **Python**, transformed in **SQL**, and visualized in **Power BI**.

## Dashboard

![Olist e-commerce dashboard](docs/dashboard.png)

*One-page Power BI report with year, state and product category filters. The screenshot shows 2017.*

## Objective

Answer three business questions for a marketplace, from raw CSV files to a decision-ready dashboard:

- **Sales:** how much revenue, how many orders, and which categories and regions drive them?
- **Delivery:** how long do deliveries take, and how often are they late?
- **Customer satisfaction:** what drives review scores?

**Key finding:** late deliveries are the main driver of dissatisfaction. Orders delivered late average a review score of **2.27 / 5**, against **4.29 / 5** for orders delivered on time.

| Metric (Sept 2016 to Oct 2018, valid sales) | Value |
|---|---:|
| Revenue | R$ 15.7 M |
| Orders | 98,199 |
| Average basket | R$ 160.24 |
| Average delivery time | 12.5 days |
| Late delivery rate | 6.8% |
| Average review score | 4.12 / 5 |

## Data

[Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) (Kaggle): about 100,000 orders placed between 2016 and 2018 on the Olist marketplace. The dataset is made of 9 CSV files:

| File | Rows | Content |
|---|---:|---|
| `olist_orders_dataset.csv` | 99,441 | Orders: status and purchase, approval and delivery timestamps |
| `olist_order_items_dataset.csv` | 112,650 | Items per order: product, seller, price, freight |
| `olist_order_payments_dataset.csv` | 103,886 | Payments: type, installments, value |
| `olist_order_reviews_dataset.csv` | 99,224 | Customer reviews: score and comments |
| `olist_customers_dataset.csv` | 99,441 | Customers: zip code, city, state |
| `olist_sellers_dataset.csv` | 3,095 | Sellers: zip code, city, state |
| `olist_products_dataset.csv` | 32,951 | Products: category, dimensions, weight |
| `olist_geolocation_dataset.csv` | 1,000,163 | Zip code prefixes with latitude and longitude |
| `product_category_name_translation.csv` | 71 | Category names, Portuguese to English |

## Tech stack

| Layer | Technology |
|---|---|
| Data warehouse | Snowflake (warehouse, database, schemas, SQL transformations) |
| Ingestion and orchestration | Python 3.12: `snowflake-connector-python` (`write_pandas`), `pandas`, `python-dotenv` |
| Transformations | SQL, executed in Snowflake |
| Visualization | Power BI Desktop: data model, DAX measures, report |

**Languages:** Python, SQL, DAX.

## Architecture

ELT with a medallion architecture. Python only loads the data and orchestrates; every transformation is SQL running inside Snowflake.

```mermaid
flowchart LR
    CSV["9 CSV files<br/>(Kaggle)"] -->|"Python<br/>write_pandas"| B["BRONZE<br/>raw, as-is"]
    B -->|"SQL<br/>01_silver.sql"| S["SILVER<br/>cleaned and typed"]
    S -->|"SQL<br/>02_gold.sql"| G["GOLD<br/>star schema"]
    G --> PBI["Power BI<br/>dashboard"]
```

| Layer | Schema | Content |
|---|---|---|
| Bronze | `OLIST_DB.BRONZE` | The 9 CSV files loaded as-is: every column is text, one table per file |
| Silver | `OLIST_DB.SILVER` | Typed and cleaned data: timestamps and numbers cast, duplicate geolocation points removed, empty text set to NULL, categories translated to English, seller cities normalized |
| Gold | `OLIST_DB.GOLD` | Star schema for reporting |

Each cleaning rule is backed by a profiling of the raw data, documented in [docs/data_profiling.md](docs/data_profiling.md).

## Data model

Star schema with one fact table at **order-item grain** and four dimensions. Full details are in [docs/data_model.md](docs/data_model.md).

```mermaid
erDiagram
    DIM_DATE     ||--o{ FACT_ORDER_ITEMS : PURCHASE_DATE_KEY
    DIM_CUSTOMER ||--o{ FACT_ORDER_ITEMS : CUSTOMER_ID
    DIM_PRODUCT  ||--o{ FACT_ORDER_ITEMS : PRODUCT_ID
    DIM_SELLER   ||--o{ FACT_ORDER_ITEMS : SELLER_ID
```

| Table | Grain | Rows |
|---|---|---:|
| `FACT_ORDER_ITEMS` | One row per order item: price, freight, delivery days, delay, late flag, review score, order status | 112,650 |
| `DIM_CUSTOMER` | One row per customer: city, state, region, latitude and longitude | 99,441 |
| `DIM_PRODUCT` | One row per product: category in Portuguese and English | 32,951 |
| `DIM_SELLER` | One row per seller: city, state, region, latitude and longitude | 3,095 |
| `DIM_DATE` | One row per day, 2016 to 2018, generated in SQL | 1,096 |

**Design choices**

- **No duplicated revenue:** an order can have several payments and several reviews. Both are reduced to one row per order (main payment type, latest review) *before* being joined to the items. After every build, the pipeline checks that `SUM(PRICE)` in Gold equals `SUM(PRICE)` in Silver.
- **Order-level measures:** delivery time, lateness and review score are order-level values repeated on each item. The DAX measures average them once per order, never once per item.
- **Valid sales:** canceled and unavailable orders are flagged with `IS_VALID_SALE = 0` and excluded from every KPI.

## Dashboard KPIs

All measures live in a dedicated `_Mesures` table in Power BI and only count valid sales.

| KPI | Definition |
|---|---|
| Revenue | Sum of item price + freight |
| Orders | Distinct count of orders |
| Average basket | Revenue / Orders |
| Average delivery time | Average days from purchase to customer delivery, one value per order |
| Late delivery rate | Orders delivered after the estimated date / delivered orders |
| Average review score | Average of the latest review per order (1 to 5) |
| Score when late / on time | Average review score, split by delivery lateness |

The report shows these KPIs as cards. It also includes monthly revenue, revenue by region, the top product categories, average delivery time by state, and review score for late vs on-time orders.

## Getting started

### Prerequisites

- Python 3.12+
- A Snowflake account with a role that can create a warehouse, a database and schemas (a free trial account with `ACCOUNTADMIN` works)
- Power BI Desktop, to build the report

### 1. Install

```bash
git clone https://github.com/HamzaSouda10/olist-ecommerce-analytics.git
cd olist-ecommerce-analytics
python -m venv .venv
.venv\Scripts\activate          # Windows
# source .venv/bin/activate     # macOS / Linux
pip install -r requirements.txt
```

### 2. Configure Snowflake credentials

Copy `.env.example` to `.env` and fill in your own values. `.env` is git-ignored and must never be committed.

```
SNOWFLAKE_ACCOUNT=your_account_identifier
SNOWFLAKE_USER=your_user
SNOWFLAKE_PASSWORD=your_password
SNOWFLAKE_ROLE=ACCOUNTADMIN
SNOWFLAKE_WAREHOUSE=OLIST_WH
SNOWFLAKE_DATABASE=OLIST_DB
SNOWFLAKE_SCHEMA=BRONZE
```

Then test the connection:

```bash
python src/test_connection.py
```

### 3. Add the data

Download the dataset from [Kaggle](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) and extract the 9 CSV files into `data/`.

### 4. Run the pipeline

```bash
python src/run_pipeline.py
```

The pipeline runs four steps in order, logs the duration of each, and stops with exit code 1 at the first error:

1. `sql/00_setup.sql`: creates the warehouse (`OLIST_WH`, X-Small, auto-suspend after 60 s), the database and the 3 schemas
2. Loads the 9 CSV files into Bronze and checks the row counts against the files
3. `sql/01_silver.sql`: Bronze to Silver
4. `sql/02_gold.sql`: Silver to Gold

It ends with a data-quality check: row counts of every Gold table, revenue matching between Gold and Silver, and no orphan foreign keys.

A full run takes about 4.5 minutes on an X-Small warehouse, most of it spent loading the 1 M-row geolocation file. All scripts are re-runnable (`CREATE OR REPLACE` / `IF NOT EXISTS`).

| Option | Effect |
|---|---|
| `--skip-load` | Keep the current Bronze tables and rebuild Silver and Gold (about 20 s) |
| `--from-step N` | Resume at step N (1 = setup, 2 = bronze, 3 = silver, 4 = gold) |

### 5. Connect Power BI

In Power BI Desktop, use the Snowflake connector in Import mode and load the five tables of `OLIST_DB.GOLD`. The relationships, DAX measures and formatting are described in [docs/data_model.md](docs/data_model.md). The Power BI report file itself is not included in this repository.

## Project structure

```
├── data/                    # 9 Olist CSV files (git-ignored)
├── docs/
│   ├── dashboard.png        # Power BI dashboard screenshot
│   ├── data_model.md        # star schema, grain, measures, design decisions
│   └── data_profiling.md    # data quality findings and cleaning rules
├── sql/
│   ├── 00_setup.sql         # warehouse, database, schemas
│   ├── 01_silver.sql        # Bronze -> Silver cleaning
│   └── 02_gold.sql          # Silver -> Gold star schema
├── src/
│   ├── sf_connection.py     # shared Snowflake connection and logging
│   ├── test_connection.py   # connection check
│   ├── load_bronze.py       # CSV -> Bronze loader
│   └── run_pipeline.py      # pipeline orchestrator
├── .env.example             # credential template
└── requirements.txt
```

## Data source and license

Data from the [Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce), published on Kaggle under the CC BY-NC-SA 4.0 license.
