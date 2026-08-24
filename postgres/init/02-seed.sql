INSERT INTO merchants (name, country)
SELECT 'Merchant ' || (g + 1), (ARRAY['RU','DE','US','KZ'])[1 + g % 4]
FROM generate_series(0, 99) g;

INSERT INTO customers (email_hash, country, created_at)
SELECT md5(g::text),
       (ARRAY['RU','DE','US','KZ','BY'])[1 + g % 5],
       timestamp '2025-08-01' + ((g::bigint * 7919) % 55296000) * interval '1 second'
FROM generate_series(0, 9999) g;

-- orders: 1000000 строк
INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
SELECT
  1 + (g * 13) % 10000,
  1 + (g * 7) % 100,
  CASE WHEN p < 15 THEN 'new'
       WHEN p < 40 THEN 'paid'
       WHEN p < 60 THEN 'shipped'
       WHEN p < 90 THEN 'completed'
       WHEN p < 97 THEN 'cancelled'
       ELSE 'refunded' END,
  round(10 + ((g * 31) % 50000) / 100.0, 2),
  (ARRAY['RUB','USD','EUR'])[1 + g % 3],
  timestamp '2025-09-01' + ((g::bigint * 7919) % 55296000) * interval '1 second'
FROM (
  SELECT g, (g * 37) % 100 AS p FROM generate_series(0, 1000000 - 1) g
) t;

INSERT INTO order_items (order_id, sku, qty, price)
SELECT o.id,
       'SKU-' || lpad(((o.id * 29 + e.i * 7) % 1000000)::text, 6, '0'),
       1 + (o.id + e.i) % 5,
       round(5 + ((o.id * e.i * 13) % 30000) / 100.0, 2)
FROM orders o
CROSS JOIN (VALUES (1),(2),(3)) AS e(i)
WHERE e.i <= 1 + o.id % 3;

INSERT INTO payments (order_id, status, amount, provider, created_at)
SELECT o.id,
       CASE o.status
         WHEN 'paid'      THEN 'succeeded'
         WHEN 'shipped'   THEN 'succeeded'
         WHEN 'completed' THEN CASE WHEN (o.id * 11) % 100 < 97 THEN 'succeeded' ELSE 'refunded' END
         ELSE 'refunded'
       END,
       o.amount_total,
       (ARRAY['acquirer-a','acquirer-b','wallet-x','sbp'])[1 + o.id % 4],
       o.created_at + ((o.id * 13) % 600) * interval '1 second'
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed', 'refunded');
