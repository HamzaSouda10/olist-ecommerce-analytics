"""Shared Snowflake connection helper.

Reads credentials from the project's .env file. Values are never printed or logged.
"""

import logging
import os
import sys
from pathlib import Path

import snowflake.connector
from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parent.parent
ENV_FILE = PROJECT_ROOT / ".env"

REQUIRED_VARS = [
    "SNOWFLAKE_ACCOUNT",
    "SNOWFLAKE_USER",
    "SNOWFLAKE_PASSWORD",
    "SNOWFLAKE_ROLE",
    "SNOWFLAKE_WAREHOUSE",
    "SNOWFLAKE_DATABASE",
    "SNOWFLAKE_SCHEMA",
]


def load_config() -> dict:
    """Load .env and return the connection parameters. Exits if something is missing."""
    if not ENV_FILE.exists():
        sys.exit(f"[ERROR] .env not found at {ENV_FILE}. Copy .env.example to .env and fill it in.")

    load_dotenv(ENV_FILE)
    missing = [name for name in REQUIRED_VARS if not os.getenv(name)]
    if missing:
        sys.exit(f"[ERROR] Missing variables in .env: {', '.join(missing)}")

    return {
        "account": os.environ["SNOWFLAKE_ACCOUNT"],
        "user": os.environ["SNOWFLAKE_USER"],
        "password": os.environ["SNOWFLAKE_PASSWORD"],
        "role": os.environ["SNOWFLAKE_ROLE"],
        "warehouse": os.environ["SNOWFLAKE_WAREHOUSE"],
        "database": os.environ["SNOWFLAKE_DATABASE"],
        "schema": os.environ["SNOWFLAKE_SCHEMA"],
    }


def setup_logging() -> None:
    """Project log format. The Snowflake connector's own logs are limited to errors:
    its INFO/WARNING output is noisy and includes the account URL from .env."""
    logging.basicConfig(level=logging.INFO, format="%(asctime)s | %(levelname)-5s | %(message)s",
                        datefmt="%H:%M:%S")
    logging.getLogger("snowflake").setLevel(logging.ERROR)


def get_connection(**overrides) -> snowflake.connector.SnowflakeConnection:
    """Open a Snowflake connection. Keyword overrides (e.g. schema="SILVER") replace .env values."""
    params = {**load_config(), **overrides}
    return snowflake.connector.connect(
        **params,
        login_timeout=30,
        enable_server_session_keep_alive_auto_detection=False,
    )
