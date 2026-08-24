-- F1: то же через агрегирующую view — предикат только по day (выражение CAST)
SELECT * FROM v_merchant_daily
WHERE day >= '2026-06-01'
  AND day < '2026-07-01';
