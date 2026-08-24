-- A2: итоги по всем мерчантам одним проходом — базовая линия для каскада
SELECT m.name,
       SUM(o.amount_total) AS total_revenue,
       COUNT(*)            AS total_orders
FROM orders o
JOIN merchants m ON m.id = o.merchant_id
WHERE o.status IN ('paid', 'shipped', 'completed')
GROUP BY o.merchant_id, m.name
HAVING SUM(o.amount_total) > 0
ORDER BY total_revenue DESC
LIMIT 10;
