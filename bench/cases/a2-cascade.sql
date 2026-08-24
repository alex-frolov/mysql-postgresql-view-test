-- A2: тот же результат через каскад v_top_merchants = V4(V3(V2(orders))).
-- Каждый уровень пересчитывается с нуля при каждом обращении.
SELECT t.name, t.total_revenue, t.total_orders
FROM v_top_merchants t
WHERE t.total_revenue > 0
ORDER BY t.total_revenue DESC
LIMIT 10;
