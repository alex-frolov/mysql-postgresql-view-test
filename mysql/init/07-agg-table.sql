-- Отдельная таблица агрегации (альтернатива VIEW/matview).
-- Строится полным проходом по orders; далее поддерживается либо
-- инкрементальным upsert'ом в писателе, либо ночным rebuild (m1-agg-rebuild).

CREATE TABLE agg_merchant_daily (
  merchant_id INT UNSIGNED NOT NULL,
  day         DATE NOT NULL,
  orders_cnt  INT UNSIGNED NOT NULL DEFAULT 0,
  revenue     DECIMAL(14,2) NOT NULL DEFAULT 0,
  PRIMARY KEY (merchant_id, day)
) ENGINE = InnoDB;

INSERT INTO agg_merchant_daily (merchant_id, day, orders_cnt, revenue)
SELECT o.merchant_id,
       CAST(o.created_at AS DATE) AS day,
       COUNT(*),
       SUM(o.amount_total)
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed')
GROUP BY o.merchant_id, CAST(o.created_at AS DATE);
