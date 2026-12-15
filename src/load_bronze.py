"""Load the 9 Olist CSV files as-is into OLIST_DB.BRONZE (one table per file).

- Every column is loaded as a string (no cleaning, no type casting).
- Tables are recreated on each run (overwrite=True), so the script is re-runnable.
- Row counts are checked: rows read by pandas vs COUNT(*) in Snowflake.

Usage (from the project root):
    python src/load_bronze.py
Also used by src/run_pipeline.py through load_bronze(conn).
"""

import logging
import sys
import time

import pandas as pd
from snowflake.connector.pandas_tools import write_pandas

from sf_connection import PROJECT_ROOT, get_connection, setup_logging

log = logging.getLogger(__name__)

DATA_DIR = PROJECT_ROOT / "data"
DATABASE = "OLIST_DB"
SCHEMA = "BRONZE"

# CSV file name -> BRONZE table name
FILES = {
    "olist_customers_dataset.csv": "CUSTOMERS",
    "olist_geolocation_dataset.csv": "GEOLOCATION",
    "olist_orders_dataset.csv": "ORDERS",
    "olist_order_items_dataset.csv": "ORDER_ITEMS",
    "olist_order_payments_dataset.csv": "ORDER_PAYMENTS",
    "olist_order_reviews_dataset.csv": "ORDER_REVIEWS",
    "olist_products_dataset.csv": "PRODUCTS",
    "olist_sellers_dataset.csv": "SELLERS",
    "product_category_name_translation.csv": "PRODUCT_CATEGORY_NAME_TRANSLATION",
}


def read_csv(path) -> pd.DataFrame:
    """Read a CSV as-is: all strings, only empty fields become NULL, BOM stripped."""
    df = pd.read_csv(
        path,
        dtype=str,
        keep_default_na=False,
        na_values=[""],
        encoding="utf-8-sig",
    )
    df.columns = [c.strip().upper() for c in df.columns]
    return df


def load_table(conn, csv_name: str, table: str) -> dict:
    """Load one CSV into one BRONZE table and return a summary row."""
    start = time.perf_counter()
    df = read_csv(DATA_DIR / csv_name)
    csv_rows = len(df)

    success, _, written_rows, _ = write_pandas(
        conn,
        df,
        table_name=table,
        database=DATABASE,
        schema=SCHEMA,
        auto_create_table=True,
        overwrite=True,
        quote_identifiers=False,
    )
    if not success:
        raise RuntimeError(f"write_pandas reported a failure for {table}")

    with conn.cursor() as cur:
        cur.execute(f"SELECT COUNT(*) FROM {DATABASE}.{SCHEMA}.{table}")
        sf_rows = cur.fetchone()[0]

    return {
        "table": table,
        "csv_rows": csv_rows,
        "sf_rows": sf_rows,
        "ok": csv_rows == sf_rows == written_rows,
        "seconds": time.perf_counter() - start,
    }


def log_summary(results: list[dict]) -> None:
    log.info(f"{'TABLE':<36}{'CSV ROWS':>12}{'SF ROWS':>12}{'STATUS':>8}{'TIME':>9}")
    for r in results:
        status = "OK" if r["ok"] else "KO"
        log.info(f"{r['table']:<36}{r['csv_rows']:>12,}{r['sf_rows']:>12,}{status:>8}{r['seconds']:>8.1f}s")


def load_bronze(conn) -> list[dict]:
    """Load all CSV files into BRONZE. Raises on a missing file, a load error or a row mismatch."""
    missing = [name for name in FILES if not (DATA_DIR / name).exists()]
    if missing:
        raise FileNotFoundError(f"Missing CSV files in {DATA_DIR}: {', '.join(missing)}")

    results = []
    for i, (csv_name, table) in enumerate(FILES.items(), start=1):
        log.info(f"[{i}/{len(FILES)}] {csv_name} -> {SCHEMA}.{table}")
        results.append(load_table(conn, csv_name, table))

    log_summary(results)
    mismatched = [r["table"] for r in results if not r["ok"]]
    if mismatched:
        raise RuntimeError(f"Row count mismatch in BRONZE: {', '.join(mismatched)}")
    log.info(f"{len(results)} tables loaded into {DATABASE}.{SCHEMA}, row counts match")
    return results


def main() -> int:
    setup_logging()
    conn = None
    try:
        log.info(f"Connecting to Snowflake (target: {DATABASE}.{SCHEMA})...")
        conn = get_connection(database=DATABASE, schema=SCHEMA)
        load_bronze(conn)
        return 0
    except Exception as e:  # noqa: BLE001
        log.error(f"BRONZE load failed: {type(e).__name__}: {e}")
        return 1
    finally:
        if conn is not None:
            conn.close()


if __name__ == "__main__":
    sys.exit(main())
