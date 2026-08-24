-- A1: выручка по дням одного мерчанта за месяц — предикаты ДО агрегации (индексно-дружелюбно)
SELECT CAST(created_at AS DATE) AS day,
       COUNT(*)                 AS cnt,
       SUM(amount_total)        AS revenue
FROM orders
WHERE merchant_id = 42
  AND status IN ('paid', 'shipped', 'completed')
  AND created_at >= '2026-06-01'
  AND created_at < '2026-07-01'
GROUP BY CAST(created_at AS DATE)
ORDER BY day;
