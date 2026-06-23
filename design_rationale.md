# Query → Table Mapping

This design models the Cassandra schema around the seven required application queries. Each table is a query table, not a relational entity table. Reads do not require joins, secondary indexes, or server-side filtering.

| Query | Table | Access predicate | Partition key choice | Clustering key choice | Ordering choice |
| --- | --- | --- | --- | --- | --- |
| Q1: Show a customer's order history, most recent order first. | `orders_by_customer` | `customer_id = ? AND order_month = ?` | `(customer_id, order_month)` groups one customer's orders into bounded monthly partitions. Monthly bucketing is intentional: a complete multi-year customer history may require reading multiple monthly partitions, but this trade-off is accepted to guarantee predictable partition growth and avoid oversized lifetime-history partitions. | `order_ts, order_id` sorts orders in time order and uses `order_id` as a tie-breaker for orders with the same timestamp. | `WITH CLUSTERING ORDER BY (order_ts DESC, order_id ASC)` returns the newest orders first within each monthly bucket. The application reads months newest to oldest for longer histories. |
| Q2: Show all line items for a given order. | `order_items_by_order` | `order_id = ?` | `(order_id)` keeps all items for one order together. The assignment states about 3 line items per order on average, so this partition is naturally small. | `product_id` uniquely identifies each line item because the relational source uses `(order_id, product_id)`. | No requested sort order. |
| Q3: Look up a customer profile by `customer_id`. | `customers_by_id` | `customer_id = ?` | `(customer_id)` gives a direct single-partition point lookup for the primary profile path. | None. The partition contains one row. | No requested sort order. |
| Q4: Look up a customer profile by email. | `customers_by_email` | `email = ?` | `(email)` supports login without scanning or using a secondary index. Email is normalized to lowercase before writes and reads. | None. The partition contains one row. | No requested sort order. |
| Q5: List all orders placed at a given store on a given day, newest first. | `orders_by_store_day` | `store_id = ? AND order_date = ?` | `(store_id, order_date)` matches the exact query and bounds each partition to one store-day. At 1,200 orders per store per day, this is well below the assignment's 100,000-row guideline. | `order_ts, order_id` supports newest-first order listing with a deterministic tie-breaker. | `WITH CLUSTERING ORDER BY (order_ts DESC, order_id ASC)` returns newest orders first. |
| Q6: Show the top-selling products for a store in a given month. | `top_products_by_store_month` | `store_id = ? AND sales_month = ?` | `(store_id, sales_month)` groups one monthly leaderboard per store. With about 300 active SKUs, the partition remains small. | `rank, product_id` stores a precomputed leaderboard order and uses `product_id` as a tie-breaker. | `WITH CLUSTERING ORDER BY (rank ASC, product_id ASC)` returns best-selling products first because rank 1 is the top seller. |
| Q7: Show all reviews for a product, newest first. | `reviews_by_product` | `product_id = ? AND review_month = ?` | `(product_id, review_month)` groups reviews by product and month. Popular drinks can attract hundreds of thousands of reviews, so the month bucket prevents a single product partition from growing without bound. | `review_ts, review_id` supports time-ordered review feeds and uses `review_id` as a tie-breaker. | `WITH CLUSTERING ORDER BY (review_ts DESC, review_id ASC)` returns newest reviews first within each monthly bucket. The application reads buckets newest to oldest. |

# Denormalization Decisions

Cassandra does not join normalized tables at read time, so data needed by each access pattern is written directly into that query table.

| Duplicated column | Duplicated where | Why duplication is required |
| --- | --- | --- |
| `customer_id` | `customers_by_id`, `customers_by_email`, `orders_by_customer`, `orders_by_store_day`, `reviews_by_product` | Customer identity is needed from login/profile lookups, order history rows, store order rows, and review rows without joining to `customers`. |
| `full_name` / `customer_name` | `customers_by_id`, `customers_by_email`, `orders_by_store_day`, `reviews_by_product` | Profile screens, store order lists, and review displays need a customer display name without a customer lookup join. |
| `email` | `customers_by_id`, `customers_by_email` | Q3 returns the full profile by ID, while Q4 must find the same profile by alternate key email. |
| `phone` | `customers_by_id`, `customers_by_email` | Both profile lookup paths return the same customer profile payload. |
| `signup_date` | `customers_by_id`, `customers_by_email` | Both profile lookup paths need the full profile. |
| `loyalty_tier` | `customers_by_id`, `customers_by_email` | Both profile lookup paths need loyalty information. |
| `loyalty_points` | `customers_by_id`, `customers_by_email` | Both profile lookup paths need loyalty information. |
| `order_id` | `orders_by_customer`, `order_items_by_order`, `orders_by_store_day` | The order identifier links application actions to the relevant order read models without requiring a join. |
| `order_ts` | `orders_by_customer`, `orders_by_store_day` | Both customer history and store-day order lists must be sorted by order time. |
| `store_id` | `orders_by_customer`, `orders_by_store_day`, `top_products_by_store_month` | Customer history needs to display the store, store-day lists are partitioned by store, and top-product leaderboards are store-specific. |
| `store_name` | `orders_by_customer` | Customer order history can show where the order was placed without joining to `stores`. |
| `store_city` | `orders_by_customer` | Customer order history can show store location context without joining to `stores`. |
| `employee_id` | `orders_by_customer`, `orders_by_store_day` | Order summary screens can identify the employee involved without joining to `employees`. |
| `employee_name` | `orders_by_customer`, `orders_by_store_day` | Order summary screens can display employee names without joining to `employees`. |
| `status` | `orders_by_customer`, `orders_by_store_day` | Both order history and store order operations need current order status in their read path. |
| `total_amount` | `orders_by_customer`, `orders_by_store_day` | Both order history and store-day order lists display order totals. |
| `payment_method` | `orders_by_customer`, `orders_by_store_day` | Both order summary views display payment information. |
| `item_count` | `orders_by_customer`, `orders_by_store_day` | Summary views can show item count without reading `order_items_by_order`. |
| `product_id` | `order_items_by_order`, `top_products_by_store_month`, `reviews_by_product` | Product identity is required in order line items, sales leaderboards, and review feeds without joining to `products`. |
| `product_name` | `order_items_by_order`, `top_products_by_store_month` | Order details and leaderboards display product names without joining to `products`. |
| `product_category` | `order_items_by_order`, `top_products_by_store_month` | Order details and leaderboards display or filter client-side by category without joining to `products`. |
| `product_size` | `order_items_by_order`, `top_products_by_store_month` | Order details and leaderboards show the exact menu item size without joining to `products`. |
| `unit_price` | `order_items_by_order` | Order details preserve the price charged at purchase time. This is a historical snapshot, not a live product price. |
| `quantity` | `order_items_by_order` | The order detail view needs line quantity directly in the order-item table. |
| `line_total` | `order_items_by_order` | The order detail view can render totals without recalculating from another table. |
| `review_id` | `reviews_by_product` | Review rows need a stable identifier and a tie-breaker for identical timestamps. |
| `review_ts` | `reviews_by_product` | Q7 requires reviews newest first. |
| `rating` | `reviews_by_product` | Product review display needs the rating without joining to `reviews`. |
| `comment` | `reviews_by_product` | Product review display needs the review text without joining to `reviews`. |
| `units_sold` | `top_products_by_store_month` | Q6 needs a ready-to-read aggregate; Cassandra should not compute monthly totals at read time. |
| `gross_sales` | `top_products_by_store_month` | Leaderboards can display revenue alongside units sold without another aggregate query. |

# Alternate Key, Aggregates, and Many-to-Many Decisions

## Alternate key

Email login is handled by `customers_by_email`. Cassandra cannot efficiently enforce or query a relational-style unique alternate key from `customers_by_id`, so the application writes a second lookup table keyed by normalized email.

## Aggregates

Q6 is served by `top_products_by_store_month`, a materialized read model. Orders are first written to the operational order tables, then a background aggregation job or stream processor consumes order events and periodically recomputes monthly sales totals and rankings. Cassandra should not calculate top sellers by scanning raw order items at read time, and the point-of-sale write path should not synchronously recalculate leaderboard ranks.

## Many-to-many relationships

The relational `product_supplier` relationship is not modeled because none of Q1-Q7 asks for suppliers by product or products by supplier. If the application later needs that access pattern, it should receive its own query table rather than being joined through existing tables.

# Partition Size Analysis

| Table name | Partition key | Estimated rows per partition | Estimated growth over time | Risk assessment | Bucketing required |
| --- | --- | ---: | --- | --- | --- |
| `orders_by_customer` | `(customer_id, order_month)` | Average about 7 rows per active customer-month if 1,500 stores × 1,200 orders/day are spread across 8M loyalty customers; heavy users may have tens or hundreds per month. | Grows only within one calendar month, then a new partition is used. | Low. Monthly bucket prevents a customer's lifetime order history from becoming unbounded. A multi-year history may need several partition reads, but the predictable partition bound is preferred over oversized customer-history partitions. | Yes, by `order_month`. |
| `order_items_by_order` | `(order_id)` | About 3 rows on average. | Fixed after order creation, except rare correction/refund metadata if added later. | Very low. Even unusually large orders remain far below 100,000 rows. | No. |
| `customers_by_id` | `(customer_id)` | 1 row. | Constant per customer. | Very low. | No. |
| `customers_by_email` | `(email)` | 1 row. | Constant per email. | Very low. | No. |
| `orders_by_store_day` | `(store_id, order_date)` | About 1,200 rows per store-day. | Grows for one business day, then a new partition is used. | Low. Even a store with several times average traffic remains well below 100,000 rows/day. | No additional bucket required beyond `order_date`. |
| `top_products_by_store_month` | `(store_id, sales_month)` | Up to about 300 active SKU rows per store-month. | Grows only with active menu size, not order volume. | Very low for partition size because the aggregate table stores one row per product, not one row per sale. Write hotness is a separate concern: many order events contribute to the same monthly aggregate, which is why leaderboard maintenance is asynchronous instead of part of the point-of-sale write path. | No. |
| `reviews_by_product` | `(product_id, review_month)` | Depends on product popularity. A product with 300,000 reviews over 5 years averages about 5,000 reviews/month. Launches or viral products could spike higher. | Grows only within one month, then a new partition is used. | Medium. The assignment warns that popular drinks can receive hundreds of thousands of reviews, so an unbucketed `product_id` partition would be unsafe. Monthly buckets keep normal and high-popularity products bounded. If a product exceeds about 100,000 reviews/month, switch to weekly buckets or add a small hash bucket such as `(product_id, review_month, review_bucket)` where `review_bucket = hash(review_id) % N`. | Yes, by `review_month`; optional hash sub-bucket for extreme review spikes. |

# Write Fan-Out

## New order creation

The application writes the order summary and line items to every table that serves an order read path:

- `orders_by_customer`: one row for the customer order-history view.
- `orders_by_store_day`: one row for the store/day operations view.
- `order_items_by_order`: one row per order line item.
- `top_products_by_store_month`: not updated directly on the point-of-sale write path. Order events are consumed by a background aggregation job or stream processor that periodically recomputes monthly totals and rankings.

## New review creation

- `reviews_by_product`: one row in the product/month review bucket.

## Customer email update

- `customers_by_id`: update the profile row with the new email.
- `customers_by_email`: insert the new lowercase email lookup row and delete the old email lookup row.

Customer display names in `orders_by_store_day` and `reviews_by_product` are treated as historical display snapshots unless the product team requires global name backfills.

## Product update

- `top_products_by_store_month`: update product display columns for active and future leaderboard rows where the product appears.

`order_items_by_order` keeps product name, category, size, and unit price as purchase-time snapshots. Normal catalog changes do not rewrite historical orders. A data correction to the historical product name would require an offline backfill of affected `order_items_by_order` partitions.

# Update Strategy

The application owns synchronization because each query table is a separate denormalized read model.

- Use deterministic IDs (`order_id`, `review_id`) and idempotent writes so retries do not create duplicate logical records.
- For order creation, write `orders_by_customer`, `orders_by_store_day`, and `order_items_by_order` in the same application workflow. Publish an order event for downstream aggregation; `top_products_by_store_month` is updated later by a background job or stream processor.
- Avoid relying on multi-partition Cassandra batches for high-volume register traffic. Use application retries, an outbox/event log, and reconciliation jobs to repair missed denormalized writes.
- For email changes, normalize email to lowercase and use a lightweight transaction on `customers_by_email` if the system must enforce email uniqueness during login registration or email change.
- For product updates, write changes to the source product management workflow and propagate display-field changes to denormalized leaderboard rows. Historical order line items remain immutable purchase snapshots.
- For review creation, compute `review_month` from `review_ts` and write directly to the matching `reviews_by_product` bucket.

# Assumptions

- `order_month`, `sales_month`, and `review_month` are strings in `YYYY-MM` format.
- `order_date` is derived from `order_ts` in the store's local business timezone.
- Email addresses are normalized to lowercase before writing `customers_by_email`.
- Customer order history can be paged month by month, starting with the current month and moving backward.
- Product review feeds can be paged month by month, starting with the current month and moving backward.
- `top_products_by_store_month` is a precomputed read model, not a raw sales table. Ranking is maintained by application logic or a stream processor.
- Historical order line items preserve purchase-time product names, sizes, categories, and unit prices.
- Store and employee names in order summary tables are display snapshots. If names are corrected, the application can update recent rows or run a backfill, but normal name changes do not require rewriting old orders.
- The assignment's rule of thumb is to keep partitions well under about 100 MB and 100,000 rows.

# Validation Checklist

| Verification | Result |
| --- | --- |
| Q1 is satisfied. | Pass. `orders_by_customer` returns a customer's orders newest first within monthly buckets. |
| Q2 is satisfied. | Pass. `order_items_by_order` returns all line items for one order by `order_id`. |
| Q3 is satisfied. | Pass. `customers_by_id` returns one customer profile by `customer_id`. |
| Q4 is satisfied. | Pass. `customers_by_email` returns one customer profile by normalized email. |
| Q5 is satisfied. | Pass. `orders_by_store_day` returns store/day orders newest first. |
| Q6 is satisfied. | Pass. `top_products_by_store_month` returns precomputed top-selling products by ascending rank. |
| Q7 is satisfied. | Pass. `reviews_by_product` returns product reviews newest first within monthly buckets. |
| No query requires a join. | Pass. Every read path is served from a single query table. |
| All partitions remain bounded. | Pass. Single-row and small natural partitions remain bounded; order history and product reviews use time buckets. |
| Large review partitions are analyzed. | Pass. Product reviews are bucketed by month, with a documented weekly/hash sub-bucket option for extreme spikes. |
| Large order-history partitions are analyzed. | Pass. Customer order history is bucketed by month and read month-by-month. |
| Clustering orders match requested sort order. | Pass. Q1, Q5, and Q7 use descending timestamps; Q6 uses ascending rank for top-first ordering. |
