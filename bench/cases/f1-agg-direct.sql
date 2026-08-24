-- F1: дневная выручка ВСЕХ продавцов за месяц напрямую из orders.
-- ~3000 групп на выходе при любом объёме — растёт вход, не результат.
SELECT merchant_id,
       CAST(created_at AS DATE) AS day,
       COUNT(*)                 AS cnt,
       SUM(amount_total)        AS revenue
FROM orders
WHERE status IN ('paid', 'shipped', 'completed')
  AND created_at >= '2026-06-01'
  AND created_at < '2026-07-01'
GROUP BY merchant_id, CAST(created_at AS DATE);
