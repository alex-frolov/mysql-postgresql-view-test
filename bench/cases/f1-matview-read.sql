-- F1: то же из материализованной view (только PostgreSQL)
SELECT * FROM mv_merchant_daily
WHERE day >= '2026-06-01'
  AND day < '2026-07-01';
