-- A1: тело view, развёрнутое в подзапрос (семантика та же, что у a1-view)
SELECT *
FROM (
  SELECT o.merchant_id,
         CAST(o.created_at AS DATE) AS day,
         COUNT(*)                   AS orders_cnt,
         SUM(o.amount_total)        AS revenue
  FROM orders o
  WHERE o.status IN ('paid', 'shipped', 'completed')
  GROUP BY o.merchant_id, CAST(o.created_at AS DATE)
) s
WHERE s.merchant_id = 42
  AND s.day >= '2026-06-01'
  AND s.day < '2026-07-01'
ORDER BY s.day;
