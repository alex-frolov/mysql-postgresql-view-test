-- Материализованные VIEW — только PostgreSQL (в MySQL нативных нет)
CREATE MATERIALIZED VIEW mv_merchant_daily AS
SELECT * FROM v_merchant_daily;

-- Уникальный индекс даёт возможность REFRESH MATERIALIZED VIEW CONCURRENTLY
CREATE UNIQUE INDEX ux_mv_merchant_daily ON mv_merchant_daily (merchant_id, day);
