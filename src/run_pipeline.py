"""Olist ELT pipeline orchestrator: CSV -> BRONZE -> SILVER -> GOLD.

Steps:
    1. setup   sql/00_setup.sql   warehouse, database, schemas
    2. bronze  load_bronze()      9 CSV files loaded as-is
    3. silver  sql/01_silver.sql  cleaning and type casting
    4. gold    sql/02_gold.sql    star schema
Then a final data-quality check on GOLD (always run).

Usage (from the project root):
    python src/run_pipeline.py                 # full run
    python src/run_pipeline.py --skip-load     # do not reload BRONZE
    python src/run_pipeline.py --from-step 3   # resume at SILVER
"""

import argparse
import logging
import sys
import time

from load_bronze import load_bronze
from sf_connection import PROJECT_ROOT, get_connection, setup_logging

log = logging.getLogger("pipeline")

SQL_DIR = PROJECT_ROOT / "sql"
DATABASE = "OLIST_DB"

GOLD_TABLES = ["FACT_ORDER_ITEMS", "DIM_CUSTOMER", "DIM_PRODUCT", "DIM_SELLER", "DIM_DATE"]
# FACT column -> (dimension table, dimension key)
FOREIGN_KEYS = {
    "CUSTOMER_ID": ("DIM_CUSTOMER", "CUSTOMER_ID"),
    "PRODUCT_ID": ("DIM_PRODUCT", "PRODUCT_ID"),
    "SELLER_ID": ("DIM_SELLER", "SELLER_ID"),
    "PURCHASE_DATE_KEY": ("DIM_DATE", "DATE_KEY"),
}


class CheckFailed(Exception):
    """Raised when the final data-quality check fails."""


def run_sql_file(conn, filename: str) -> None:
    """Execute every statement of a SQL file in the current session."""
    path = SQL_DIR / filename
    if not path.exists():
        raise FileNotFoundError(f"SQL file not found: {path}")
    cursors = conn.execute_string(path.read_text(encoding="utf-8"), remove_comments=True)
    log.info(f"{filename}: {len(cursors)} statements executed")


def scalar(conn, sql: str):
    with conn.cursor() as cur:
        cur.execute(sql)
        return cur.fetchone()[0]


def check_gold(conn) -> None:
    """Row counts, no revenue duplication, no orphan foreign keys. Raises CheckFailed."""
    errors = []

    for table in GOLD_TABLES:
        n = scalar(conn, f"SELECT COUNT(*) FROM {DATABASE}.GOLD.{table}")
        log.info(f"  {table:<20}{n:>12,} rows")
        if n == 0:
            errors.append(f"{table} is empty")

    gold_price = scalar(conn, f"SELECT SUM(PRICE) FROM {DATABASE}.GOLD.FACT_ORDER_ITEMS")
    silver_price = scalar(conn, f"SELECT SUM(PRICE) FROM {DATABASE}.SILVER.ORDER_ITEMS")
    ok = gold_price == silver_price
    log.info(f"  SUM(PRICE) GOLD={gold_price:,} SILVER={silver_price:,} -> {'OK' if ok else 'MISMATCH'}")
    if not ok:
        errors.append("SUM(PRICE) differs between GOLD and SILVER")

    for fk, (dim, pk) in FOREIGN_KEYS.items():
        orphans = scalar(conn, f"""
            SELECT COUNT(*) FROM {DATABASE}.GOLD.FACT_ORDER_ITEMS f
            WHERE f.{fk} IS NULL
               OR NOT EXISTS (SELECT 1 FROM {DATABASE}.GOLD.{dim} d WHERE d.{pk} = f.{fk})""")
        log.info(f"  FACT.{fk} -> {dim}: {orphans} orphans")
        if orphans:
            errors.append(f"{orphans} orphan {fk} in FACT_ORDER_ITEMS")

    if errors:
        raise CheckFailed("; ".join(errors))


STEPS = [
    (1, "setup", lambda conn: run_sql_file(conn, "00_setup.sql")),
    (2, "bronze", load_bronze),
    (3, "silver", lambda conn: run_sql_file(conn, "01_silver.sql")),
    (4, "gold", lambda conn: run_sql_file(conn, "02_gold.sql")),
]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run the Olist ELT pipeline on Snowflake.")
    parser.add_argument("--skip-load", action="store_true",
                        help="skip step 2 (keep the current BRONZE tables)")
    parser.add_argument("--from-step", type=int, choices=[s[0] for s in STEPS], default=1,
                        help="start at this step (1=setup, 2=bronze, 3=silver, 4=gold)")
    return parser.parse_args()


def main() -> int:
    setup_logging()
    args = parse_args()

    to_run = [s for s in STEPS if s[0] >= args.from_step and not (args.skip_load and s[1] == "bronze")]
    skipped = [s[1] for s in STEPS if s not in to_run]
    log.info(f"Olist pipeline start | steps: {', '.join(s[1] for s in to_run)}"
             + (f" | skipped: {', '.join(skipped)}" if skipped else ""))

    durations = []
    total_start = time.perf_counter()
    conn = None
    current = "connection"
    step_start = total_start
    try:
        conn = get_connection(database=DATABASE)

        for number, name, func in to_run:
            current = f"Step {number} ({name})"
            log.info(f"=== {current} ===")
            step_start = time.perf_counter()
            func(conn)
            durations.append((current, time.perf_counter() - step_start))
            log.info(f"{current} done in {durations[-1][1]:.1f}s")

        current = "Final check"
        log.info(f"=== {current} ===")
        step_start = time.perf_counter()
        check_gold(conn)
        durations.append((current, time.perf_counter() - step_start))

    except Exception as e:  # noqa: BLE001 - stop at the first error, whatever it is
        elapsed = time.perf_counter() - step_start
        log.error(f"{current} FAILED after {elapsed:.1f}s: {type(e).__name__}: {e}")
        log.error(f"Pipeline stopped. Total time {time.perf_counter() - total_start:.1f}s")
        return 1
    finally:
        if conn is not None:
            conn.close()

    log.info("=== Summary ===")
    for label, seconds in durations:
        log.info(f"  {label:<22}{seconds:>8.1f}s")
    log.info(f"Pipeline succeeded in {time.perf_counter() - total_start:.1f}s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
