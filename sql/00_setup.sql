-- =============================================================
-- 00_setup.sql
-- Creates the Snowflake objects for the Olist pipeline.
-- Re-runnable: every statement uses IF NOT EXISTS.
-- =============================================================

CREATE WAREHOUSE IF NOT EXISTS OLIST_WH
  WAREHOUSE_SIZE = 'XSMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;

CREATE DATABASE IF NOT EXISTS OLIST_DB;

CREATE SCHEMA IF NOT EXISTS OLIST_DB.BRONZE;
CREATE SCHEMA IF NOT EXISTS OLIST_DB.SILVER;
CREATE SCHEMA IF NOT EXISTS OLIST_DB.GOLD;

USE WAREHOUSE OLIST_WH;
USE DATABASE OLIST_DB;
