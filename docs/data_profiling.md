# Data profiling: BRONZE layer

Profiling of the 9 Olist tables loaded as-is (all columns `VARCHAR`) into `OLIST_DB.BRONZE`.
This drives the cleaning rules in [`sql/01_silver.sql`](../sql/01_silver.sql).

## Summary

| Check | Result |
|---|---|
| Date/timestamp parsing | All values match `YYYY-MM-DD HH24:MI:SS`, 0 parse failures |
| Numeric parsing | All price, payment, score, dimension and coordinate values parse, 0 failures |
| Key duplicates | Only in `GEOLOCATION` (no key) and `ORDER_REVIEWS.review_id` (see below) |
| Referential integrity | Every order has a customer, every item has a product |
| Date range | Purchases from 2016-09-04 to 2018-10-17 |

## Findings and SILVER treatment, by table

### CUSTOMERS (99,441 rows)
- Clean: no NULLs, no duplicate `customer_id`.
- `customer_unique_id` has 96,096 distinct values, so some customers placed several orders.
- **SILVER:** cast types only; keep zip code prefix as a 5-character string (leading zeros).

### GEOLOCATION (1,000,163 rows)
- 261,831 exact duplicate rows.
- No unique key: one zip code prefix maps to many coordinates (19,015 distinct prefixes).
- 42 points fall outside Brazil.
- City names are inconsistent (accents, broken encoding such as `sa£o paulo`).
- 278 customer zip code prefixes have no match in this table.
- **SILVER:** one row per zip code prefix: drop the out-of-Brazil points, average the distinct coordinates, keep the most frequent state. City is dropped (already available in CUSTOMERS and SELLERS).

### ORDERS (99,441 rows)
- NULLs are consistent with order status: `order_approved_at` 160, `order_delivered_carrier_date` 1,783, `order_delivered_customer_date` 2,965.
- 8 orders are `delivered` without a customer delivery date.
- 1,359 orders were handed to the carrier before their approval timestamp.
- 775 orders have no items (mostly `canceled` / `unavailable`); 1 order has no payment.
- `order_estimated_delivery_date` always has a `00:00:00` time.
- **SILVER:** cast to `TIMESTAMP_NTZ`; cast the estimated delivery date to `DATE`. Anomalies are kept, not deleted; GOLD measures delivery delays only where a delivery date exists.

### ORDER_ITEMS (112,650 rows)
- Clean. 383 items have a freight value of 0.
- `shipping_limit_date` reaches 2020 for a few rows (outliers, kept).
- **SILVER:** price and freight as `NUMBER(10,2)`, `shipping_limit_date` as `TIMESTAMP_NTZ`.

### ORDER_PAYMENTS (103,886 rows)
- 3 payments with type `not_defined`, 2 with 0 installments, 9 with value 0.
- **SILVER:** cast to numbers; edge values kept as-is.

### ORDER_REVIEWS (99,224 rows)
- 789 `review_id` values appear on several orders; the pair (`review_id`, `order_id`) is unique, so these are not true duplicates.
- 547 orders have more than one review.
- Comment title is NULL in 88% of rows and the message in 59%. About 10,000 texts have leading/trailing spaces or embedded `\r\n`; 29 contain only whitespace (2 titles, 27 messages).
- **SILVER:** keep **all** rows. Collapse whitespace and line breaks to single spaces, set empty text to NULL, cast `review_creation_date` to `DATE`. The most recent review per order is selected in GOLD.

### PRODUCTS (32,951 rows)
- 610 products have no category, name length, description length or photo count. 2 have no dimensions; 4 have a weight of 0.
- Source column names are misspelled (`product_name_lenght`, `product_description_lenght`).
- 2 categories have no English translation: `pc_gamer` (3 products) and `portateis_cozinha_e_preparadores_de_alimentos` (10 products).
- **SILVER:** fix the column names, cast to numbers, replace a NULL category with `unknown`, add `product_category_name_english` from the translation table.

### PRODUCT_CATEGORY_NAME_TRANSLATION (71 rows)
- Clean, but 2 categories are missing (see PRODUCTS).
- **SILVER:** source rows plus 3 manual rows (`pc_gamer`, `portateis_cozinha_e_preparadores_de_alimentos`, `unknown`), giving 74 rows.

### SELLERS (3,095 rows)
- `seller_city` is dirty: state suffixes (`sao paulo - sp`, `auriflama/sp`), extra text after a comma, accents (including a decomposed `a` + combining tilde), a zip code (`04482255`) and an email address in place of a city.
- **SILVER:** lowercase, remove accents, strip the suffixes, set values that are not a city (digits, email) to NULL. Map the abbreviations `sp` to `sao paulo` and `sbc` to `sao bernardo do campo`. Distinct values go from 611 to 587.

## Expected row-count differences, BRONZE to SILVER

| Table | Difference |
|---|---|
| GEOLOCATION | 1,000,163 rows down to 19,010 (one row per zip code prefix; 5 prefixes had only out-of-Brazil points) |
| PRODUCT_CATEGORY_NAME_TRANSLATION | 71 rows up to 74 (3 manual rows) |
| All other tables | Unchanged |
