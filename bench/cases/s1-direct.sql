-- S1: простой фильтр по одной таблице — базовая линия
SELECT COUNT(*) AS cnt, SUM(amount_total) AS total
FROM orders
WHERE merchant_id = 42
  AND status = 'completed'
  AND created_at >= '2026-06-01'
  AND created_at < '2026-07-01';
