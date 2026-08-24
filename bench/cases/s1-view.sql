-- S1: тот же запрос через простую view v_orders (MERGE-кандидат)
SELECT COUNT(*) AS cnt, SUM(amount_total) AS total
FROM v_orders
WHERE merchant_id = 42
  AND status = 'completed'
  AND created_at >= '2026-06-01'
  AND created_at < '2026-07-01';
