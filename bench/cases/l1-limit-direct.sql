-- L1: прямая выборка «последние 10 заказов» — базовая линия
SELECT id, customer_id, merchant_id, status, amount_total, currency, created_at
FROM orders
ORDER BY created_at DESC
LIMIT 10;
