-- =============================================================
-- 02_gold.sql
-- SILVER -> GOLD: star schema for the Power BI dashboard.
--   FACT_ORDER_ITEMS  grain: one row per order item (ORDER_ID, ORDER_ITEM_ID)
--   DIM_CUSTOMER, DIM_PRODUCT, DIM_SELLER, DIM_DATE
-- Payments and reviews are reduced to one row per order BEFORE
-- joining, so item amounts are never duplicated.
-- See docs/data_model.md. Re-runnable: CREATE OR REPLACE everywhere.
-- =============================================================

USE WAREHOUSE OLIST_WH;
USE DATABASE OLIST_DB;
USE SCHEMA GOLD;

-- -------------------------------------------------------------
-- Session-only lookup: Brazilian states -> name and region
-- (used by DIM_CUSTOMER and DIM_SELLER, not part of the model)
-- -------------------------------------------------------------
CREATE OR REPLACE TEMPORARY TABLE BR_STATES AS
SELECT COLUMN1 AS STATE, COLUMN2 AS STATE_NAME, COLUMN3 AS REGION
FROM VALUES
    ('AC', 'Acre',                'Norte'),
    ('AL', 'Alagoas',             'Nordeste'),
    ('AM', 'Amazonas',            'Norte'),
    ('AP', 'Amapá',               'Norte'),
    ('BA', 'Bahia',               'Nordeste'),
    ('CE', 'Ceará',               'Nordeste'),
    ('DF', 'Distrito Federal',    'Centro-Oeste'),
    ('ES', 'Espírito Santo',      'Sudeste'),
    ('GO', 'Goiás',               'Centro-Oeste'),
    ('MA', 'Maranhão',            'Nordeste'),
    ('MG', 'Minas Gerais',        'Sudeste'),
    ('MS', 'Mato Grosso do Sul',  'Centro-Oeste'),
    ('MT', 'Mato Grosso',         'Centro-Oeste'),
    ('PA', 'Pará',                'Norte'),
    ('PB', 'Paraíba',             'Nordeste'),
    ('PE', 'Pernambuco',          'Nordeste'),
    ('PI', 'Piauí',               'Nordeste'),
    ('PR', 'Paraná',              'Sul'),
    ('RJ', 'Rio de Janeiro',      'Sudeste'),
    ('RN', 'Rio Grande do Norte', 'Nordeste'),
    ('RO', 'Rondônia',            'Norte'),
    ('RR', 'Roraima',             'Norte'),
    ('RS', 'Rio Grande do Sul',   'Sul'),
    ('SC', 'Santa Catarina',      'Sul'),
    ('SE', 'Sergipe',             'Nordeste'),
    ('SP', 'São Paulo',           'Sudeste'),
    ('TO', 'Tocantins',           'Norte');

-- -------------------------------------------------------------
-- DIM_DATE: one row per day, 2016-01-01 to 2018-12-31 (1,096 days)
-- ROW_NUMBER() guarantees a gap-free sequence (SEQ4 alone does not)
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE GOLD.DIM_DATE AS
WITH days AS (
    SELECT DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY SEQ4()) - 1, '2016-01-01'::DATE) AS FULL_DATE
    FROM TABLE(GENERATOR(ROWCOUNT => 1096))
)
SELECT
    TO_NUMBER(TO_CHAR(FULL_DATE, 'YYYYMMDD'))  AS DATE_KEY,
    FULL_DATE,
    YEAR(FULL_DATE)                            AS YEAR,
    QUARTER(FULL_DATE)                         AS QUARTER,
    MONTH(FULL_DATE)                           AS MONTH,
    TO_CHAR(FULL_DATE, 'MMMM')                 AS MONTH_NAME,
    TO_CHAR(FULL_DATE, 'YYYY-MM')              AS YEAR_MONTH,
    YEAR(FULL_DATE) * 100 + MONTH(FULL_DATE)   AS YEAR_MONTH_KEY,
    WEEKISO(FULL_DATE)                         AS WEEK_OF_YEAR,
    DAYOFWEEKISO(FULL_DATE)                    AS DAY_OF_WEEK,   -- 1 = Monday
    DECODE(DAYOFWEEKISO(FULL_DATE),
           1, 'Monday', 2, 'Tuesday', 3, 'Wednesday', 4, 'Thursday',
           5, 'Friday', 6, 'Saturday', 7, 'Sunday') AS DAY_NAME,
    IFF(DAYOFWEEKISO(FULL_DATE) >= 6, 1, 0)    AS IS_WEEKEND
FROM days;

-- -------------------------------------------------------------
-- DIM_CUSTOMER: one row per CUSTOMER_ID (Olist issues one per order;
-- CUSTOMER_UNIQUE_ID identifies the person). Unmatched zips kept.
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE GOLD.DIM_CUSTOMER AS
SELECT
    c.CUSTOMER_ID,
    c.CUSTOMER_UNIQUE_ID,
    c.CUSTOMER_ZIP_CODE_PREFIX  AS ZIP_CODE_PREFIX,
    c.CUSTOMER_CITY             AS CITY,
    c.CUSTOMER_STATE            AS STATE,
    s.STATE_NAME,
    s.REGION,
    'Brazil'                    AS COUNTRY,
    g.GEOLOCATION_LAT           AS LAT,
    g.GEOLOCATION_LNG           AS LNG
FROM SILVER.CUSTOMERS c
LEFT JOIN SILVER.GEOLOCATION g ON g.GEOLOCATION_ZIP_CODE_PREFIX = c.CUSTOMER_ZIP_CODE_PREFIX
LEFT JOIN BR_STATES s          ON s.STATE = c.CUSTOMER_STATE;

-- -------------------------------------------------------------
-- DIM_SELLER: one row per SELLER_ID. Unmatched zips kept.
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE GOLD.DIM_SELLER AS
SELECT
    sl.SELLER_ID,
    sl.SELLER_ZIP_CODE_PREFIX   AS ZIP_CODE_PREFIX,
    sl.SELLER_CITY              AS CITY,
    sl.SELLER_STATE             AS STATE,
    s.STATE_NAME,
    s.REGION,
    'Brazil'                    AS COUNTRY,
    g.GEOLOCATION_LAT           AS LAT,
    g.GEOLOCATION_LNG           AS LNG
FROM SILVER.SELLERS sl
LEFT JOIN SILVER.GEOLOCATION g ON g.GEOLOCATION_ZIP_CODE_PREFIX = sl.SELLER_ZIP_CODE_PREFIX
LEFT JOIN BR_STATES s          ON s.STATE = sl.SELLER_STATE;

-- -------------------------------------------------------------
-- DIM_PRODUCT: one row per PRODUCT_ID
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE GOLD.DIM_PRODUCT AS
SELECT
    PRODUCT_ID,
    PRODUCT_CATEGORY_NAME                                  AS CATEGORY_NAME,
    PRODUCT_CATEGORY_NAME_ENGLISH                          AS CATEGORY_NAME_ENGLISH,
    INITCAP(REPLACE(PRODUCT_CATEGORY_NAME_ENGLISH, '_', ' ')) AS CATEGORY_DISPLAY,
    PRODUCT_NAME_LENGTH,
    PRODUCT_DESCRIPTION_LENGTH,
    PRODUCT_PHOTOS_QTY,
    PRODUCT_WEIGHT_G,
    PRODUCT_LENGTH_CM,
    PRODUCT_HEIGHT_CM,
    PRODUCT_WIDTH_CM
FROM SILVER.PRODUCTS;

-- -------------------------------------------------------------
-- FACT_ORDER_ITEMS: one row per order item
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE GOLD.FACT_ORDER_ITEMS AS
WITH
-- Payments -> one row per order: main type (largest amount) and max installments
payment_by_type AS (
    SELECT ORDER_ID, PAYMENT_TYPE, SUM(PAYMENT_VALUE) AS TYPE_VALUE
    FROM SILVER.ORDER_PAYMENTS
    GROUP BY ORDER_ID, PAYMENT_TYPE
),
payment_main_type AS (
    SELECT ORDER_ID, PAYMENT_TYPE
    FROM payment_by_type
    QUALIFY ROW_NUMBER() OVER (PARTITION BY ORDER_ID ORDER BY TYPE_VALUE DESC, PAYMENT_TYPE) = 1
),
payment_installments AS (
    SELECT ORDER_ID, MAX(PAYMENT_INSTALLMENTS) AS PAYMENT_INSTALLMENTS
    FROM SILVER.ORDER_PAYMENTS
    GROUP BY ORDER_ID
),
-- Reviews -> one row per order: most recent answer
latest_review AS (
    SELECT ORDER_ID, REVIEW_SCORE
    FROM SILVER.ORDER_REVIEWS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY ORDER_ID
                               ORDER BY REVIEW_ANSWER_TIMESTAMP DESC, REVIEW_ID) = 1
)
SELECT
    -- keys
    i.ORDER_ID,
    i.ORDER_ITEM_ID,
    o.CUSTOMER_ID,
    i.PRODUCT_ID,
    i.SELLER_ID,
    TO_NUMBER(TO_CHAR(o.ORDER_PURCHASE_TIMESTAMP, 'YYYYMMDD'))           AS PURCHASE_DATE_KEY,

    -- order attributes (repeated on each item of the order)
    o.ORDER_STATUS,
    IFF(o.ORDER_STATUS IN ('canceled', 'unavailable'), 0, 1)             AS IS_VALID_SALE,
    pt.PAYMENT_TYPE,
    pi.PAYMENT_INSTALLMENTS,

    -- item amounts (additive)
    i.PRICE,
    i.FREIGHT_VALUE,
    i.PRICE + i.FREIGHT_VALUE                                            AS ITEM_TOTAL_VALUE,

    -- delivery (order level, non-additive; NULL when not delivered)
    DATEDIFF(DAY, o.ORDER_PURCHASE_TIMESTAMP::DATE,
                  o.ORDER_DELIVERED_CUSTOMER_DATE::DATE)                 AS DELIVERY_DAYS,
    DATEDIFF(DAY, o.ORDER_ESTIMATED_DELIVERY_DATE,
                  o.ORDER_DELIVERED_CUSTOMER_DATE::DATE)                 AS DELIVERY_DELAY_DAYS,
    CASE
        WHEN o.ORDER_DELIVERED_CUSTOMER_DATE IS NULL THEN NULL
        WHEN o.ORDER_DELIVERED_CUSTOMER_DATE::DATE > o.ORDER_ESTIMATED_DELIVERY_DATE THEN 1
        ELSE 0
    END                                                                  AS IS_LATE,

    -- satisfaction (order level, non-additive; NULL when no review)
    r.REVIEW_SCORE
FROM SILVER.ORDER_ITEMS i
JOIN SILVER.ORDERS o                ON o.ORDER_ID  = i.ORDER_ID
LEFT JOIN payment_main_type pt      ON pt.ORDER_ID = i.ORDER_ID
LEFT JOIN payment_installments pi   ON pi.ORDER_ID = i.ORDER_ID
LEFT JOIN latest_review r           ON r.ORDER_ID  = i.ORDER_ID;
