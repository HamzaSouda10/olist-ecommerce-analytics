"""Test the Snowflake connection using credentials from .env.

Usage (from the project root):
    python src/test_connection.py
"""

import sys

from snowflake.connector.errors import DatabaseError, ProgrammingError

from sf_connection import get_connection


def main() -> int:
    conn = None
    try:
        print("Connecting to Snowflake...")
        conn = get_connection()

        with conn.cursor() as cur:
            cur.execute(
                "SELECT CURRENT_WAREHOUSE(), CURRENT_DATABASE(), CURRENT_SCHEMA(), "
                "CURRENT_ROLE(), CURRENT_VERSION()"
            )
            warehouse, database, schema, role, version = cur.fetchone()

        print("[OK] Connection successful")
        print(f"  Warehouse : {warehouse}")
        print(f"  Database  : {database}")
        print(f"  Schema    : {schema}")
        print(f"  Role      : {role}")
        print(f"  Version   : {version}")

        if None in (warehouse, database, schema):
            print("[WARNING] Warehouse, database or schema is NULL: the object may not exist "
                  "or the role lacks privileges. Run sql/00_setup.sql first.")
            return 1
        return 0

    except ProgrammingError as e:
        # SQL error (bad query, missing object, insufficient privileges)
        print(f"[ERROR] SQL error ({e.errno}): {e.msg}")
    except DatabaseError as e:
        # Authentication / network / account identifier errors
        print(f"[ERROR] Connection failed ({e.errno}): {e.msg}")
        print("  Check SNOWFLAKE_ACCOUNT (format: orgname-accountname), user and password in .env.")
    except Exception as e:  # noqa: BLE001
        print(f"[ERROR] Unexpected error: {type(e).__name__}: {e}")
    finally:
        if conn is not None:
            conn.close()
    return 1


if __name__ == "__main__":
    sys.exit(main())
