-- F1: широкое окно (месяц, все продавцы) напрямую из таблицы, без группировки.
-- Пара к f1-simple-view: цена простой обёртки на большом входе.
SELECT COUNT(*) AS cnt, SUM(amount_total) AS total
FROM orders
WHERE status IN ('paid', 'shipped', 'completed')
  AND created_at >= '2026-06-01'
  AND created_at < '2026-07-01';
