-- M1 (только PostgreSQL): чтение из matview — предикаты по колонкам снапшота
SELECT *
FROM mv_merchant_daily
WHERE merchant_id = 42
  AND day >= '2026-06-01'
  AND day < '2026-07-01'
ORDER BY day;
