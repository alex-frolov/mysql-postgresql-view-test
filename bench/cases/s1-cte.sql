-- S1: тот же запрос через CTE
WITH q AS (
  SELECT id, amount_total
  FROM orders
  WHERE merchant_id = 42
    AND status = 'completed'
    AND created_at >= '2026-06-01'
    AND created_at < '2026-07-01'
)
SELECT COUNT(*) AS cnt, SUM(amount_total) AS total
FROM q;
