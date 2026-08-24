USE bench;

DROP TABLE IF EXISTS digits;
CREATE TABLE digits (i INT PRIMARY KEY) ENGINE = InnoDB;
INSERT INTO digits (i) VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);

INSERT INTO merchants (name, country)
SELECT CONCAT('Merchant ', m.n + 1), ELT(1 + (m.n % 4), 'RU', 'DE', 'US', 'KZ')
FROM (
  SELECT (0 + d1.i * 1 + d2.i * 10 + d3.i * 100 + d4.i * 1000 + d5.i * 10000 + d6.i * 100000) AS n FROM digits d1, digits d2, digits d3, digits d4, digits d5, digits d6
) m WHERE m.n < 100
ORDER BY m.n;

INSERT INTO customers (email_hash, country, created_at)
SELECT MD5(c.n),
       ELT(1 + (c.n % 5), 'RU', 'DE', 'US', 'KZ', 'BY'),
       TIMESTAMPADD(SECOND, (c.n * 7919) % 55296000, '2025-08-01')
FROM (
  SELECT (0 + d1.i * 1 + d2.i * 10 + d3.i * 100 + d4.i * 1000 + d5.i * 10000 + d6.i * 100000) AS n FROM digits d1, digits d2, digits d3, digits d4, digits d5, digits d6
) c WHERE c.n < 10000
ORDER BY c.n;

-- orders: 1000000 строк
INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
SELECT
  1 + (t.n * 13) % 10000,
  1 + (t.n * 7) % 100,
  CASE WHEN p < 15 THEN 'new'
       WHEN p < 40 THEN 'paid'
       WHEN p < 60 THEN 'shipped'
       WHEN p < 90 THEN 'completed'
       WHEN p < 97 THEN 'cancelled'
       ELSE 'refunded' END,
  ROUND(10 + ((t.n * 31) % 50000) / 100, 2),
  ELT(1 + (t.n % 3), 'RUB', 'USD', 'EUR'),
  TIMESTAMPADD(SECOND, (t.n * 7919) % 55296000, '2025-09-01')
FROM (
  SELECT x.n, (x.n * 37) % 100 AS p FROM (
    SELECT (0 + d1.i * 1 + d2.i * 10 + d3.i * 100 + d4.i * 1000 + d5.i * 10000 + d6.i * 100000) AS n FROM digits d1, digits d2, digits d3, digits d4, digits d5, digits d6
  ) x WHERE x.n < 1000000
) t
ORDER BY t.n;

-- order_items: 1–3 позиции на заказ
INSERT INTO order_items (order_id, sku, qty, price)
SELECT o.id,
       CONCAT('SKU-', LPAD((o.id * 29 + e.i * 7) % 1000000, 6, '0')),
       1 + (o.id + e.i) % 5,
       ROUND(5 + ((o.id * e.i * 13) % 30000) / 100, 2)
FROM orders o
JOIN (SELECT 1 AS i UNION ALL SELECT 2 UNION ALL SELECT 3) e ON e.i <= 1 + o.id % 3;

-- payments: по одному на «финальные» статусы заказа
INSERT INTO payments (order_id, status, amount, provider, created_at)
SELECT o.id,
       CASE o.status
         WHEN 'paid'      THEN 'succeeded'
         WHEN 'shipped'   THEN 'succeeded'
         WHEN 'completed' THEN CASE WHEN (o.id * 11) % 100 < 97 THEN 'succeeded' ELSE 'refunded' END
         ELSE 'refunded'
       END,
       o.amount_total,
       ELT(1 + o.id % 4, 'acquirer-a', 'acquirer-b', 'wallet-x', 'sbp'),
       TIMESTAMPADD(SECOND, (o.id * 13) % 600, o.created_at)
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed', 'refunded');

DROP TABLE digits;
