-- VIEW-набор бенчмарка (MySQL). Зеркало: postgres/init/04-views.sql

-- V1: простая inline-view (одна таблица, без агрегации)
CREATE OR REPLACE VIEW v_orders AS
SELECT id, customer_id, merchant_id, status, amount_total, currency, created_at
FROM orders;

-- V2: агрегирующая view (TEMPTABLE-материализация)
CREATE OR REPLACE VIEW v_merchant_daily AS
SELECT o.merchant_id,
       CAST(o.created_at AS DATE) AS day,
       COUNT(*)                   AS orders_cnt,
       SUM(o.amount_total)        AS revenue
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed')
GROUP BY o.merchant_id, CAST(o.created_at AS DATE);

-- V3: каскад уровня 2 — агрегат поверх агрегата
CREATE OR REPLACE VIEW v_merchant_totals AS
SELECT merchant_id,
       SUM(revenue)    AS total_revenue,
       SUM(orders_cnt) AS total_orders
FROM v_merchant_daily
GROUP BY merchant_id;

-- V4: каскад уровня 3 — + join со справочником
CREATE OR REPLACE VIEW v_top_merchants AS
SELECT m.name, t.total_revenue, t.total_orders
FROM v_merchant_totals t
JOIN merchants m ON m.id = t.merchant_id;

-- V5: ловушка «иллюзия порядка» — ORDER BY внутри view
CREATE OR REPLACE VIEW v_recent_orders AS
SELECT id, customer_id, merchant_id, status, amount_total, currency, created_at
FROM orders
ORDER BY created_at DESC;
