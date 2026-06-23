CREATE KEYSPACE IF NOT EXISTS starharbour
WITH replication = {
  'class': 'NetworkTopologyStrategy',
  'datacenter1': 3
};

USE starharbour;

-- Q1: Show a customer's order history, most recent order first.
-- Query by customer_id and order_month, then page monthly buckets newest to oldest.
CREATE TABLE IF NOT EXISTS orders_by_customer (
  customer_id uuid,
  order_month text,
  order_ts timestamp,
  order_id uuid,
  store_id uuid,
  store_name text,
  store_city text,
  employee_id uuid,
  employee_name text,
  status text,
  total_amount decimal,
  payment_method text,
  item_count int,
  PRIMARY KEY ((customer_id, order_month), order_ts, order_id)
) WITH CLUSTERING ORDER BY (order_ts DESC, order_id ASC);

-- Q2: Show all line items for a given order.
CREATE TABLE IF NOT EXISTS order_items_by_order (
  order_id uuid,
  product_id uuid,
  product_name text,
  product_category text,
  product_size text,
  quantity int,
  unit_price decimal,
  line_total decimal,
  PRIMARY KEY ((order_id), product_id)
);

-- Q3: Look up a customer profile by customer_id.
CREATE TABLE IF NOT EXISTS customers_by_id (
  customer_id uuid,
  full_name text,
  email text,
  phone text,
  signup_date date,
  loyalty_tier text,
  loyalty_points int,
  PRIMARY KEY ((customer_id))
);

-- Q4: Look up a customer profile by email for login.
-- Email is normalized to lowercase by the application before writing or reading.
CREATE TABLE IF NOT EXISTS customers_by_email (
  email text,
  customer_id uuid,
  full_name text,
  phone text,
  signup_date date,
  loyalty_tier text,
  loyalty_points int,
  PRIMARY KEY ((email))
);

-- Q5: List all orders placed at a given store on a given day, newest first.
CREATE TABLE IF NOT EXISTS orders_by_store_day (
  store_id uuid,
  order_date date,
  order_ts timestamp,
  order_id uuid,
  customer_id uuid,
  customer_name text,
  employee_id uuid,
  employee_name text,
  status text,
  total_amount decimal,
  payment_method text,
  item_count int,
  PRIMARY KEY ((store_id, order_date), order_ts, order_id)
) WITH CLUSTERING ORDER BY (order_ts DESC, order_id ASC);

-- Q6: Show the top-selling products for a store in a given month.
-- This table stores a precomputed ranking maintained by the application or stream processor.
CREATE TABLE IF NOT EXISTS top_products_by_store_month (
  store_id uuid,
  sales_month text,
  rank int,
  product_id uuid,
  product_name text,
  product_category text,
  product_size text,
  units_sold int,
  gross_sales decimal,
  PRIMARY KEY ((store_id, sales_month), rank, product_id)
) WITH CLUSTERING ORDER BY (rank ASC, product_id ASC);

-- Q7: Show all reviews for a product, newest first.
-- Popular products are bucketed by review_month so review partitions remain bounded.
CREATE TABLE IF NOT EXISTS reviews_by_product (
  product_id uuid,
  review_month text,
  review_ts timestamp,
  review_id uuid,
  customer_id uuid,
  customer_name text,
  rating int,
  comment text,
  PRIMARY KEY ((product_id, review_month), review_ts, review_id)
) WITH CLUSTERING ORDER BY (review_ts DESC, review_id ASC);
