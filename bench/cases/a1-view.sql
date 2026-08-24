-- A1: тот же запрос через агрегирующую view v_merchant_daily.
-- Предикат по merchant_id (колонка группировки) может протолкнуться,
-- предикат по day (выражение CAST) — остаётся снаружи после полной агрегации.
SELECT *
FROM v_merchant_daily
WHERE merchant_id = 42
  AND day >= '2026-06-01'
  AND day < '2026-07-01'
ORDER BY day;
