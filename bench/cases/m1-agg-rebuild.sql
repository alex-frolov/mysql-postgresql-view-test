-- AGG: ночной полный пересбор таблицы агрегации (аналог REFRESH matview)
TRUNCATE TABLE agg_merchant_daily;

INSERT INTO agg_merchant_daily (merchant_id, day, orders_cnt, revenue)
SELECT o.merchant_id,
       CAST(o.created_at AS DATE) AS day,
       COUNT(*),
       SUM(o.amount_total)
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed')
GROUP BY o.merchant_id, CAST(o.created_at AS DATE);
