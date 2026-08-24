-- AGG: чтение из отдельной таблицы агрегации — тот же логический результат,
-- что a1-direct/a1-view, но из готового снапшота
SELECT *
FROM agg_merchant_daily
WHERE merchant_id = 42
  AND day >= '2026-06-01'
  AND day < '2026-07-01'
ORDER BY day;
