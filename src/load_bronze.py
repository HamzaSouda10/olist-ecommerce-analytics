"""Load the 9 Olist CSV files as-is into OLIST_DB.BRONZE (one table per file).

- Every column is loaded as a string (no cleaning, no type casting).
- Tables are recreated on each run (overwrite=True), so the script is re-runnable.
- Row counts are checked: rows read by pandas vs COUNT(*) in Snowflake.

Usage (from the project root):
    python src/load_bronze.py
"""

import sys
import time

import pandas as pd
from snowflake.connector.errors import DatabaseError
from snowflake.connector.pandas_tools import write_pandas

from sf_connection import PROJECT_ROOT, get_connection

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


def print_summary(results: list[dict]) -> None:
    print()
    print(f"{'TABLE':<36}{'CSV ROWS':>12}{'SF ROWS':>12}{'STATUS':>8}{'TIME':>9}")
    print("-" * 77)
    for r in results:
        csv_rows = f"{r['csv_rows']:,}" if r["csv_rows"] is not None else "-"
        sf_rows = f"{r['sf_rows']:,}" if r["sf_rows"] is not None else "-"
        status = "OK" if r["ok"] else "KO"
        print(f"{r['table']:<36}{csv_rows:>12}{sf_rows:>12}{status:>8}{r['seconds']:>8.1f}s")


def main() -> int:
    missing = [name for name in FILES if not (DATA_DIR / name).exists()]
    if missing:
        print(f"[ERROR] Missing CSV files in {DATA_DIR}:")
        for name in missing:
            print(f"  - {name}")
        return 1

    conn = None
    results = []
    try:
        print(f"Connecting to Snowflake (target: {DATABASE}.{SCHEMA})...")
        conn = get_connection(database=DATABASE, schema=SCHEMA)

        for i, (csv_name, table) in enumerate(FILES.items(), start=1):
            print(f"[{i}/{len(FILES)}] {csv_name} -> {SCHEMA}.{table}")
            try:
                results.append(load_table(conn, csv_name, table))
            except Exception as e:  # noqa: BLE001 - keep loading the other tables
                print(f"  [ERROR] {type(e).__name__}: {e}")
                results.append({"table": table, "csv_rows": None, "sf_rows": None,
                                "ok": False, "seconds": 0.0})

    except DatabaseError as e:
        print(f"[ERROR] Connection failed ({e.errno}): {e.msg}")
        return 1
    finally:
        if conn is not None:
            conn.close()

    print_summary(results)
    failed = [r["table"] for r in results if not r["ok"]]
    if failed:
        print(f"\n[ERROR] {len(failed)} table(s) failed or mismatched: {', '.join(failed)}")
        return 1
    print(f"\n[OK] {len(results)} tables loaded into {DATABASE}.{SCHEMA}, row counts match.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
