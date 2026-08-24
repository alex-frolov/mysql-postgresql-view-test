-- F1: то же из таблицы агрегации (эквивалент matview для MySQL)
SELECT * FROM agg_merchant_daily
WHERE day >= '2026-06-01'
  AND day < '2026-07-01';
