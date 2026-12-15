# GOLD data model

Star schema in `OLIST_DB.GOLD`, built by [`sql/02_gold.sql`](../sql/02_gold.sql) from the SILVER layer.
It feeds the Power BI dashboard (pages: Sales, Delivery, Customer satisfaction).

## Star schema

```mermaid
erDiagram
    DIM_DATE     ||--o{ FACT_ORDER_ITEMS : "DATE_KEY = PURCHASE_DATE_KEY"
    DIM_CUSTOMER ||--o{ FACT_ORDER_ITEMS : CUSTOMER_ID
    DIM_PRODUCT  ||--o{ FACT_ORDER_ITEMS : PRODUCT_ID
    DIM_SELLER   ||--o{ FACT_ORDER_ITEMS : SELLER_ID

    FACT_ORDER_ITEMS {
        string ORDER_ID PK
        int    ORDER_ITEM_ID PK
        string CUSTOMER_ID FK
        string PRODUCT_ID FK
        string SELLER_ID FK
        int    PURCHASE_DATE_KEY FK
        string ORDER_STATUS
        int    IS_VALID_SALE
        string PAYMENT_TYPE
        int    PAYMENT_INSTALLMENTS
        number PRICE
        number FREIGHT_VALUE
        number ITEM_TOTAL_VALUE
        int    DELIVERY_DAYS
        int    DELIVERY_DELAY_DAYS
        int    IS_LATE
        int    REVIEW_SCORE
    }
    DIM_CUSTOMER {
        string CUSTOMER_ID PK
        string CUSTOMER_UNIQUE_ID
        string ZIP_CODE_PREFIX
        string CITY
        string STATE
        string STATE_NAME
        string REGION
        string COUNTRY
        number LAT
        number LNG
    }
    DIM_SELLER {
        string SELLER_ID PK
        string ZIP_CODE_PREFIX
        string CITY
        string STATE
        string STATE_NAME
        string REGION
        string COUNTRY
        number LAT
        number LNG
    }
    DIM_PRODUCT {
        string PRODUCT_ID PK
        string CATEGORY_NAME
        string CATEGORY_NAME_ENGLISH
        string CATEGORY_DISPLAY
        int    PRODUCT_WEIGHT_G
        int    PRODUCT_PHOTOS_QTY
    }
    DIM_DATE {
        int    DATE_KEY PK
        date   FULL_DATE
        int    YEAR
        int    QUARTER
        int    MONTH
        string MONTH_NAME
        string YEAR_MONTH
        int    YEAR_MONTH_KEY
        string DAY_NAME
        int    IS_WEEKEND
    }
```

`DIM_PRODUCT` also holds the product dimensions in centimetres and the name/description lengths; `DIM_DATE` also holds week and weekday numbers.

## Tables, grain and keys

| Table | Grain (one row per…) | Primary key | Rows |
|---|---|---|---:|
| FACT_ORDER_ITEMS | order item | `ORDER_ID` + `ORDER_ITEM_ID` | 112,650 |
| DIM_CUSTOMER | Olist customer ID (Olist issues one per order) | `CUSTOMER_ID` | 99,441 |
| DIM_PRODUCT | product | `PRODUCT_ID` | 32,951 |
| DIM_SELLER | seller | `SELLER_ID` | 3,095 |
| DIM_DATE | day, 2016-01-01 to 2018-12-31 | `DATE_KEY` (`YYYYMMDD`) | 1,096 |

- Natural keys from Olist are used, with no surrogate keys. This keeps the script deterministic and re-runnable.
- `PURCHASE_DATE_KEY` is the **only** relationship between FACT and DIM_DATE.
- `CUSTOMER_UNIQUE_ID` identifies the person behind several `CUSTOMER_ID`s (repeat customers).
- Every foreign key in FACT matches a dimension row (0 orphans), so no "unknown" member is needed.
- Geolocation (`LAT`, `LNG`) comes from a `LEFT JOIN` on the zip code prefix: 279 customers and 7 sellers have no match and are kept with NULL coordinates.

## How amounts stay correct

Payments and reviews can have several rows per order. Joining them directly to the items would duplicate revenue. To prevent this, both are reduced to **one row per order before the join**:

- **Payments:** `PAYMENT_TYPE` is the type with the largest amount in the order; `PAYMENT_INSTALLMENTS` is the maximum.
- **Reviews:** the most recent review per order, by `REVIEW_ANSWER_TIMESTAMP`.
- **Orders:** already one row per `ORDER_ID`.

Each item therefore joins to at most one row of each. This is verified after every build: the row count, `SUM(PRICE)` and `SUM(FREIGHT_VALUE)` in FACT equal those in `SILVER.ORDER_ITEMS`.

Payment *amounts* are deliberately not in the model. Revenue is measured from items (`ITEM_TOTAL_VALUE`), which matches total payments within 0.02%; the gap comes from installment interest and vouchers.

## Measures and additivity

Order-level values are repeated on every item of an order. In DAX, aggregate them once per order, for example `AVERAGEX(VALUES(FACT[ORDER_ID]), CALCULATE(MAX(FACT[REVIEW_SCORE])))`.

| Column | Definition | Additivity |
|---|---|---|
| `PRICE` | Item price | Additive |
| `FREIGHT_VALUE` | Item freight | Additive |
| `ITEM_TOTAL_VALUE` | `PRICE + FREIGHT_VALUE` (revenue) | Additive |
| `IS_VALID_SALE` | 0 for `canceled` / `unavailable` orders, 1 otherwise | Flag (use as a filter on sales measures) |
| `DELIVERY_DAYS` | Days from purchase to customer delivery | Non-additive, order level |
| `DELIVERY_DELAY_DAYS` | Delivery date minus estimated date; above 0 means late | Non-additive, order level |
| `IS_LATE` | 1 if delivered after the estimated date, 0 if not, NULL if not delivered | Non-additive (average it into a rate), order level |
| `REVIEW_SCORE` | Score (1 to 5) of the latest review; NULL if none | Non-additive, order level |
| `ORDER_STATUS`, `PAYMENT_TYPE`, `PAYMENT_INSTALLMENTS` | Order attributes | Not measures |

## Decisions

### Orders without items are excluded

775 orders in SILVER have no item, so they cannot appear at item grain:

| Status | Orders |
|---|---:|
| unavailable | 603 |
| canceled | 164 |
| created | 5 |
| invoiced | 2 |
| shipped | 1 |

- **Revenue:** not affected, since these orders have no item value. Their payments (162,592 BRL) are left out, which is consistent with orders that were never fulfilled.
- **Orders that are kept:** canceled or unavailable orders that *do* have items (467 orders, 549 items) stay in FACT with `IS_VALID_SALE = 0`.

### No cancellation-rate KPI

A cancellation rate computed on FACT would be understated: it would miss 767 of the 1,234 canceled or unavailable orders. The dashboard therefore does **not** show a cancellation rate. If one is needed later, it must come from an order-grain table built on `SILVER.ORDERS`.

## Dashboard mapping

All sales measures filter on `IS_VALID_SALE = 1`.

| Page | Visual | Measure and fields |
|---|---|---|
| Sales | KPI cards | Revenue `SUM(ITEM_TOTAL_VALUE)`, Orders `DISTINCTCOUNT(ORDER_ID)`, AOV (Revenue / Orders), Items `COUNTROWS` |
| Sales | Line | Revenue by `DIM_DATE.YEAR_MONTH` |
| Sales | Bar | Top 10 `DIM_PRODUCT.CATEGORY_DISPLAY` by revenue |
| Sales | Map | Revenue by `DIM_CUSTOMER.STATE_NAME` |
| Sales | Table | Top sellers: revenue, orders, city, state |
| Delivery | KPI cards | Avg `DELIVERY_DAYS`, late rate (avg `IS_LATE`), avg delay of late orders |
| Delivery | Line | Late rate by month |
| Delivery | Bubble map | Avg delivery days by customer location (`LAT`/`LNG`) |
| Delivery | Bar | Late rate by `DIM_SELLER.STATE` |
| Satisfaction | KPI cards | Avg `REVIEW_SCORE`, % of 5-star reviews, % of 1-2 star reviews |
| Satisfaction | Bar | Review score distribution (1 to 5) |
| Satisfaction | Bar | Avg score by `IS_LATE` (late vs on time) |
| Satisfaction | Bar / Map | Avg score by category and by customer state |

## Reference figures (valid sales, order level)

| Metric | Value |
|---|---:|
| Revenue | 15,735,527 BRL |
| Orders | 98,199 |
| AOV | 160.24 BRL |
| Average delivery time | 12.5 days |
| Late delivery rate | 6.8% |
| Average review score | 4.12 overall; 2.27 when late vs 4.29 when on time |
