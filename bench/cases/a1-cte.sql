-- A1: то же через CTE с агрегацией
WITH stats AS (
  SELECT o.merchant_id,
         CAST(o.created_at AS DATE) AS day,
         COUNT(*)                   AS orders_cnt,
         SUM(o.amount_total)        AS revenue
  FROM orders o
  WHERE o.status IN ('paid', 'shipped', 'completed')
  GROUP BY o.merchant_id, CAST(o.created_at AS DATE)
)
SELECT *
FROM stats
WHERE merchant_id = 42
  AND day >= '2026-06-01'
  AND day < '2026-07-01'
ORDER BY day;
