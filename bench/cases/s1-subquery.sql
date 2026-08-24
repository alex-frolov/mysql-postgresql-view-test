-- S1: тот же запрос через derived table (подзапрос в FROM)
SELECT COUNT(*) AS cnt, SUM(q.amount_total) AS total
FROM (
  SELECT id, amount_total
  FROM orders
  WHERE merchant_id = 42
    AND status = 'completed'
    AND created_at >= '2026-06-01'
    AND created_at < '2026-07-01'
) q;
