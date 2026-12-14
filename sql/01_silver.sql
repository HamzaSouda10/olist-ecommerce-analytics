-- =============================================================
-- 01_silver.sql
-- BRONZE -> SILVER: type casting, deduplication, NULL handling,
-- category translation. See docs/data_profiling.md for the rules.
-- Re-runnable: every table uses CREATE OR REPLACE.
-- =============================================================

USE WAREHOUSE OLIST_WH;
USE DATABASE OLIST_DB;
USE SCHEMA SILVER;

-- -------------------------------------------------------------
-- CUSTOMERS: cast only
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.CUSTOMERS AS
SELECT
    TRIM(CUSTOMER_ID)                               AS CUSTOMER_ID,
    TRIM(CUSTOMER_UNIQUE_ID)                        AS CUSTOMER_UNIQUE_ID,
    LPAD(TRIM(CUSTOMER_ZIP_CODE_PREFIX), 5, '0')::VARCHAR(5) AS CUSTOMER_ZIP_CODE_PREFIX,
    LOWER(TRIM(CUSTOMER_CITY))                      AS CUSTOMER_CITY,
    UPPER(TRIM(CUSTOMER_STATE))::VARCHAR(2)         AS CUSTOMER_STATE
FROM BRONZE.CUSTOMERS;

-- -------------------------------------------------------------
-- GEOLOCATION: one row per zip code prefix
-- (exact duplicates removed, out-of-Brazil points dropped,
--  coordinates averaged, most frequent state kept)
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.GEOLOCATION AS
WITH points AS (
    SELECT DISTINCT
        LPAD(TRIM(GEOLOCATION_ZIP_CODE_PREFIX), 5, '0') AS ZIP_CODE_PREFIX,
        TRY_TO_DOUBLE(GEOLOCATION_LAT)                  AS LAT,
        TRY_TO_DOUBLE(GEOLOCATION_LNG)                  AS LNG,
        UPPER(TRIM(GEOLOCATION_STATE))                  AS STATE
    FROM BRONZE.GEOLOCATION
)
SELECT
    ZIP_CODE_PREFIX::VARCHAR(5)          AS GEOLOCATION_ZIP_CODE_PREFIX,
    ROUND(AVG(LAT), 6)::NUMBER(9, 6)     AS GEOLOCATION_LAT,
    ROUND(AVG(LNG), 6)::NUMBER(9, 6)     AS GEOLOCATION_LNG,
    MODE(STATE)::VARCHAR(2)              AS GEOLOCATION_STATE
FROM points
WHERE LAT BETWEEN -34 AND 6      -- Brazil bounding box
  AND LNG BETWEEN -74 AND -34
GROUP BY ZIP_CODE_PREFIX;

-- -------------------------------------------------------------
-- ORDERS: timestamps cast, anomalies kept
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.ORDERS AS
SELECT
    TRIM(ORDER_ID)                                                       AS ORDER_ID,
    TRIM(CUSTOMER_ID)                                                    AS CUSTOMER_ID,
    LOWER(TRIM(ORDER_STATUS))                                            AS ORDER_STATUS,
    TRY_TO_TIMESTAMP_NTZ(ORDER_PURCHASE_TIMESTAMP, 'YYYY-MM-DD HH24:MI:SS')      AS ORDER_PURCHASE_TIMESTAMP,
    TRY_TO_TIMESTAMP_NTZ(ORDER_APPROVED_AT, 'YYYY-MM-DD HH24:MI:SS')             AS ORDER_APPROVED_AT,
    TRY_TO_TIMESTAMP_NTZ(ORDER_DELIVERED_CARRIER_DATE, 'YYYY-MM-DD HH24:MI:SS')  AS ORDER_DELIVERED_CARRIER_DATE,
    TRY_TO_TIMESTAMP_NTZ(ORDER_DELIVERED_CUSTOMER_DATE, 'YYYY-MM-DD HH24:MI:SS') AS ORDER_DELIVERED_CUSTOMER_DATE,
    TRY_TO_TIMESTAMP_NTZ(ORDER_ESTIMATED_DELIVERY_DATE, 'YYYY-MM-DD HH24:MI:SS')::DATE AS ORDER_ESTIMATED_DELIVERY_DATE
FROM BRONZE.ORDERS;

-- -------------------------------------------------------------
-- ORDER_ITEMS
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.ORDER_ITEMS AS
SELECT
    TRIM(ORDER_ID)                                                 AS ORDER_ID,
    TRY_TO_NUMBER(ORDER_ITEM_ID)                                   AS ORDER_ITEM_ID,
    TRIM(PRODUCT_ID)                                               AS PRODUCT_ID,
    TRIM(SELLER_ID)                                                AS SELLER_ID,
    TRY_TO_TIMESTAMP_NTZ(SHIPPING_LIMIT_DATE, 'YYYY-MM-DD HH24:MI:SS') AS SHIPPING_LIMIT_DATE,
    TRY_TO_NUMBER(PRICE, 10, 2)                                    AS PRICE,
    TRY_TO_NUMBER(FREIGHT_VALUE, 10, 2)                            AS FREIGHT_VALUE
FROM BRONZE.ORDER_ITEMS;

-- -------------------------------------------------------------
-- ORDER_PAYMENTS: edge values (not_defined, 0) kept
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.ORDER_PAYMENTS AS
SELECT
    TRIM(ORDER_ID)                         AS ORDER_ID,
    TRY_TO_NUMBER(PAYMENT_SEQUENTIAL)      AS PAYMENT_SEQUENTIAL,
    LOWER(TRIM(PAYMENT_TYPE))              AS PAYMENT_TYPE,
    TRY_TO_NUMBER(PAYMENT_INSTALLMENTS)    AS PAYMENT_INSTALLMENTS,
    TRY_TO_NUMBER(PAYMENT_VALUE, 10, 2)    AS PAYMENT_VALUE
FROM BRONZE.ORDER_PAYMENTS;

-- -------------------------------------------------------------
-- ORDER_REVIEWS: all rows kept (latest review per order chosen in GOLD)
-- whitespace / line breaks collapsed, empty text -> NULL
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.ORDER_REVIEWS AS
SELECT
    TRIM(REVIEW_ID)                                                          AS REVIEW_ID,
    TRIM(ORDER_ID)                                                           AS ORDER_ID,
    TRY_TO_NUMBER(REVIEW_SCORE)                                              AS REVIEW_SCORE,
    NULLIF(TRIM(REGEXP_REPLACE(REVIEW_COMMENT_TITLE,   '[[:space:]]+', ' ')), '') AS REVIEW_COMMENT_TITLE,
    NULLIF(TRIM(REGEXP_REPLACE(REVIEW_COMMENT_MESSAGE, '[[:space:]]+', ' ')), '') AS REVIEW_COMMENT_MESSAGE,
    TRY_TO_TIMESTAMP_NTZ(REVIEW_CREATION_DATE, 'YYYY-MM-DD HH24:MI:SS')::DATE AS REVIEW_CREATION_DATE,
    TRY_TO_TIMESTAMP_NTZ(REVIEW_ANSWER_TIMESTAMP, 'YYYY-MM-DD HH24:MI:SS')   AS REVIEW_ANSWER_TIMESTAMP
FROM BRONZE.ORDER_REVIEWS;

-- -------------------------------------------------------------
-- PRODUCT_CATEGORY_NAME_TRANSLATION: source + 3 manual rows
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.PRODUCT_CATEGORY_NAME_TRANSLATION AS
WITH src AS (
    SELECT
        TRIM(PRODUCT_CATEGORY_NAME)         AS PRODUCT_CATEGORY_NAME,
        TRIM(PRODUCT_CATEGORY_NAME_ENGLISH) AS PRODUCT_CATEGORY_NAME_ENGLISH
    FROM BRONZE.PRODUCT_CATEGORY_NAME_TRANSLATION
),
manual AS (
    SELECT COLUMN1 AS PRODUCT_CATEGORY_NAME, COLUMN2 AS PRODUCT_CATEGORY_NAME_ENGLISH
    FROM VALUES
        ('pc_gamer', 'pc_gamer'),
        ('portateis_cozinha_e_preparadores_de_alimentos', 'portable_kitchen_and_food_preparers'),
        ('unknown', 'unknown')
)
SELECT * FROM src
UNION ALL
SELECT m.* FROM manual m
WHERE NOT EXISTS (SELECT 1 FROM src s WHERE s.PRODUCT_CATEGORY_NAME = m.PRODUCT_CATEGORY_NAME);

-- -------------------------------------------------------------
-- PRODUCTS: column typos fixed, NULL category -> 'unknown',
-- English category added
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.PRODUCTS AS
WITH p AS (
    SELECT
        TRIM(PRODUCT_ID)                                        AS PRODUCT_ID,
        COALESCE(NULLIF(TRIM(PRODUCT_CATEGORY_NAME), ''), 'unknown') AS PRODUCT_CATEGORY_NAME,
        TRY_TO_NUMBER(PRODUCT_NAME_LENGHT)                      AS PRODUCT_NAME_LENGTH,
        TRY_TO_NUMBER(PRODUCT_DESCRIPTION_LENGHT)               AS PRODUCT_DESCRIPTION_LENGTH,
        TRY_TO_NUMBER(PRODUCT_PHOTOS_QTY)                       AS PRODUCT_PHOTOS_QTY,
        TRY_TO_NUMBER(PRODUCT_WEIGHT_G)                         AS PRODUCT_WEIGHT_G,
        TRY_TO_NUMBER(PRODUCT_LENGTH_CM)                        AS PRODUCT_LENGTH_CM,
        TRY_TO_NUMBER(PRODUCT_HEIGHT_CM)                        AS PRODUCT_HEIGHT_CM,
        TRY_TO_NUMBER(PRODUCT_WIDTH_CM)                         AS PRODUCT_WIDTH_CM
    FROM BRONZE.PRODUCTS
)
SELECT
    p.PRODUCT_ID,
    p.PRODUCT_CATEGORY_NAME,
    t.PRODUCT_CATEGORY_NAME_ENGLISH,
    p.PRODUCT_NAME_LENGTH,
    p.PRODUCT_DESCRIPTION_LENGTH,
    p.PRODUCT_PHOTOS_QTY,
    p.PRODUCT_WEIGHT_G,
    p.PRODUCT_LENGTH_CM,
    p.PRODUCT_HEIGHT_CM,
    p.PRODUCT_WIDTH_CM
FROM p
LEFT JOIN SILVER.PRODUCT_CATEGORY_NAME_TRANSLATION t
    ON t.PRODUCT_CATEGORY_NAME = p.PRODUCT_CATEGORY_NAME;

-- -------------------------------------------------------------
-- SELLERS: city normalised (lowercase, no accents,
-- state / country suffixes removed, values that are not a city
-- such as a zip code or an email -> NULL)
-- -------------------------------------------------------------
CREATE OR REPLACE TABLE SILVER.SELLERS AS
WITH s AS (
    SELECT
        TRIM(SELLER_ID)                                       AS SELLER_ID,
        LPAD(TRIM(SELLER_ZIP_CODE_PREFIX), 5, '0')::VARCHAR(5) AS SELLER_ZIP_CODE_PREFIX,
        TRIM(REGEXP_REPLACE(
            -- precomposed accents are mapped to plain letters; standalone
            -- combining marks (U+0300-U+0327, e.g. 'a' + U+0303) have no
            -- target character, so TRANSLATE removes them
            TRANSLATE(LOWER(TRIM(SELLER_CITY)),
                      'áàâãäéèêëíìîïóòôõöúùûüç´'
                          || CHR(768) || CHR(769) || CHR(770) || CHR(771) || CHR(776) || CHR(807),
                      'aaaaaeeeeiiiiooooouuuuc'''),
            '([[:space:]]+-[[:space:]].*|[[:space:]]*[/,\\\\].*)$', ''
        ))                                                    AS CITY,
        UPPER(TRIM(SELLER_STATE))::VARCHAR(2)                 AS SELLER_STATE
    FROM BRONZE.SELLERS
)
SELECT
    SELLER_ID,
    SELLER_ZIP_CODE_PREFIX,
    CASE
        WHEN CITY = '' OR REGEXP_LIKE(CITY, '[0-9]+') OR CONTAINS(CITY, '@') THEN NULL
        WHEN CITY = 'sp'  THEN 'sao paulo'               -- abbreviations
        WHEN CITY = 'sbc' THEN 'sao bernardo do campo'
        ELSE CITY
    END                                                   AS SELLER_CITY,
    SELLER_STATE
FROM s;
