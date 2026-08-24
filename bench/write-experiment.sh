#!/bin/bash
# Usage: DUR=20 BATCH=200 bash write-experiment.sh
# Вопрос «что с ресурсами, когда данные часто меняются»:
#   S0 — writer вставляет пачки заказов БЕЗ читателей;
#   S1 — тот же writer при 2 фоновых читателях, гоняющих агрегирующую VIEW.
# Считаем: строк/с у writer'а, итераций/с и латентность читателей,
# CPU/память контейнеров (res-mon), temp-счётчики до/после.
# PG дополнительно: стоимость REFRESH matview после churn.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
. bench/_lib.sh

DUR="${DUR:-20}"
BATCH="${BATCH:-800}"
EXP_DIR="$(pwd)/experiment/$(date +%F)-writes"
mkdir -p "${EXP_DIR}"

bash bench/res-mon.sh "${EXP_DIR}/resources.csv" 2 &
MON_PID=$!
trap 'kill "${MON_PID}" 2>/dev/null || true' EXIT

snap() { echo "$(date '+%T') $*" >> "${EXP_DIR}/tmp-counters.log"; }

reset_counter_mysql() {
  docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot bench -e "
    CREATE TABLE IF NOT EXISTS write_counter (k INT PRIMARY KEY, n BIGINT NOT NULL);
    REPLACE INTO write_counter VALUES (1, 1000000);"
}
reserve_mysql() { # печатает base следующего диапазона
  docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench -e "
    UPDATE write_counter SET n = n + ${BATCH} WHERE k = 1;
    SELECT n - $((BATCH - 1)) FROM write_counter WHERE k = 1;"
}

writer_mysql() { # $1=файл результата (строк), $2=agg (1 = поддерживать agg-таблицу инкрементально)
  local out="$1" agg="${2:-0}"
  local end=$((SECONDS + DUR)) rows=0
  while [ "$SECONDS" -lt "$end" ]; do
    local base sql inner
    base=$(reserve_mysql | tr -d '[:space:]')
    inner="SELECT ${base} + d1.i * 100 + d2.i * 10 + d3.i AS n FROM digits d1, digits d2, digits d3 WHERE d1.i * 100 + d2.i * 10 + d3.i < ${BATCH}"
    sql="INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
SELECT 1 + (u.n * 13) % 10000,
       1 + (u.n * 7) % 100,
       'paid',
       ROUND(10 + ((u.n * 31) % 50000) / 100, 2),
       ELT(1 + (u.n % 3), 'RUB', 'USD', 'EUR'),
       NOW()
FROM (${inner}) u;"
    if [ "$agg" = "1" ]; then
      # статус пачки всегда 'paid' => вся пачка попадает в агрегат
      sql="${sql}
INSERT INTO agg_merchant_daily (merchant_id, day, orders_cnt, revenue)
SELECT s.merchant_id, s.day, s.cnt, s.rev
FROM (
  SELECT 1 + (u.n * 7) % 100                            AS merchant_id,
         DATE(NOW())                                    AS day,
         COUNT(*)                                       AS cnt,
         SUM(ROUND(10 + ((u.n * 31) % 50000) / 100, 2)) AS rev
  FROM (${inner}) u
  GROUP BY 1
) s
ON DUPLICATE KEY UPDATE
  orders_cnt = agg_merchant_daily.orders_cnt + s.cnt,
  revenue    = agg_merchant_daily.revenue + s.rev;"
    fi
    printf '%s\n' "${sql}" | docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot bench > /dev/null
    rows=$((rows + BATCH))
    printf '%s\n' "$rows" > "$out"
  done
}

writer_pg() { # $1=файл результата (строк), $2=agg
  local out="$1" agg="${2:-0}"
  local end=$((SECONDS + DUR)) rows=0
  while [ "$SECONDS" -lt "$end" ]; do
    local base
    base=$(docker compose exec -T postgres psql -U bench -d bench -qAt \
      -c "UPDATE write_counter SET n = n + ${BATCH} WHERE k = 1 RETURNING n - $((BATCH - 1));")
    if [ "$agg" = "1" ]; then
      docker compose exec -T postgres psql -U bench -d bench -qAt \
        -c "WITH ins AS (
              INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
              SELECT 1 + (g * 13) % 10000,
                     1 + (g * 7) % 100,
                     'paid',
                     round(10 + ((g * 31) % 50000) / 100.0, 2),
                     (ARRAY['RUB','USD','EUR'])[1 + g % 3],
                     now()
              FROM generate_series(${base}, ${base} + ${BATCH} - 1) g
              RETURNING merchant_id, created_at::date AS day, amount_total
            )
            INSERT INTO agg_merchant_daily (merchant_id, day, orders_cnt, revenue)
            SELECT merchant_id, day, COUNT(*), SUM(amount_total) FROM ins GROUP BY 1, 2
            ON CONFLICT (merchant_id, day) DO UPDATE
            SET orders_cnt = agg_merchant_daily.orders_cnt + EXCLUDED.orders_cnt,
                revenue    = agg_merchant_daily.revenue + EXCLUDED.revenue;" > /dev/null
    else
      docker compose exec -T postgres psql -U bench -d bench -qAt \
        -c "INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
            SELECT 1 + (g * 13) % 10000,
                   1 + (g * 7) % 100,
                   'paid',
                   round(10 + ((g * 31) % 50000) / 100.0, 2),
                   (ARRAY['RUB','USD','EUR'])[1 + g % 3],
                   now()
            FROM generate_series(${base}, ${base} + ${BATCH} - 1) g;" > /dev/null
    fi
    rows=$((rows + BATCH))
    printf '%s\n' "$rows" > "$out"
  done
}

# читатель: гоняет кейс a1-view напрямую через run_sql
reader_view() { # $1=db, $2=lat файл, $3=cnt файл
  local db="$1" lat="$2" cntf="$3" n=0 t0 t1 sqlcase
  sqlcase="bench/cases/a1-view.sql"
  : > "$lat"; echo 0 > "$cntf"
  until [ -f .stop-readers ]; do
    t0=$(date +%s%N)
    "run_sql_${db}" < "${sqlcase}" > /dev/null 2>&1 || true
    t1=$(date +%s%N)
    echo $((t1 - t0)) >> "$lat"
    n=$((n + 1)); echo "$n" > "$cntf"
  done
}

report_reader() { # $1=имя, $2=lat, $3=cnt, $4=dur -> строки md
  local name="$1" lat="$2" cntf="$3" dur="$4"
  [ -f "$lat" ] && [ -s "$lat" ] || { echo "| ${name} | 0 | NA | NA |"; return; }
  local med rps
  med=$(LC_ALL=C sort -n "$lat" | awk '{a[NR]=$1} END{ if(NR==0){print "NA"} else { m=(NR%2)?a[(NR+1)/2]:(a[NR/2]+a[NR/2+1])/2; printf "%.0f", m/1000000 } }')
  rps=$(awk -v c="$(cat "$cntf")" -v d="$dur" 'BEGIN{printf "%.1f", c/d}')
  echo "| ${name} | $(cat "$cntf") | ${rps} | ${med} |"
}

{
  echo "# Write-эксперимент: вставки без читателей vs при VIEW-ридерах (${DUR}s на сценарий, пачки по ${BATCH})"
  echo
  echo "| db | сценарий | вставлено строк | строк/с | деградация |"
  echo "|---|---|---|---|---|"
} > "${EXP_DIR}/writes.md"

touch .stop-readers

for DB in mysql pg; do
  echo "== ${DB}: подготовка ==" >&2
  if [ "$DB" = "mysql" ]; then
    reset_counter_mysql
    # digits нужна writer'у
    docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot bench \
      -e "DROP TABLE IF EXISTS digits; CREATE TABLE digits (i INT PRIMARY KEY); INSERT INTO digits VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);" >/dev/null
  else
    docker compose exec -T postgres psql -U bench -d bench -qAt \
      -c "CREATE TABLE IF NOT EXISTS write_counter (k INT PRIMARY KEY, n BIGINT NOT NULL);
          TRUNCATE write_counter;
          INSERT INTO write_counter VALUES (1, 1000000);" >/dev/null
  fi

  # ---- S0: только вставки ----
  snap "$DB S0-start"
  rm -f ".stop-readers"
  writer_${DB} "${EXP_DIR}/w0-${DB}.count" &
  WPID=$!
  wait $WPID
  touch .stop-readers; sleep 1
  w0_rows=$(cat "${EXP_DIR}/w0-${DB}.count")
  snap "$DB S0-end"

  # ---- S1: вставки + 2 читателя a1-view ----
  snap "$DB S1-start"
  rm -f ".stop-readers"          # читатели крутятся, пока файл не появится
  reader_view "$DB" "${EXP_DIR}/lat1-${DB}-a.log" "${EXP_DIR}/cnt1-${DB}-a.log" &
  R1=$!
  reader_view "$DB" "${EXP_DIR}/lat1-${DB}-b.log" "${EXP_DIR}/cnt1-${DB}-b.log" &
  R2=$!
  sleep 1
  SECONDS=0
  writer_${DB} "${EXP_DIR}/w1-${DB}.count" &
  WPID=$!
  wait $WPID
  dur_actual=$SECONDS
  touch .stop-readers
  wait $R1 2>/dev/null || true
  wait $R2 2>/dev/null || true
  w1_rows=$(cat "${EXP_DIR}/w1-${DB}.count")
  snap "$DB S1-end"

  w0_rps=$(awk -v r="$w0_rows" -v d="$DUR" 'BEGIN{printf "%.0f", r/d}')
  w1_rps=$(awk -v r="$w1_rows" -v d="$dur_actual" 'BEGIN{printf "%.0f", r/d}')
  drop=$(awk -v a="$w0_rps" -v b="$w1_rps" 'BEGIN{
    if (a <= 0) { print "NA"; exit }
    p = (1 - b / a) * 100
    printf "%s%.0f%%", (p >= 0 ? "-" : "+"), (p < 0 ? -p : p)
  }')
  {
    echo "| ${DB} | S0: только вставки | ${w0_rows} | ${w0_rps} | — |"
    echo "| ${DB} | S1: вставки + 2×a1-view | ${w1_rows} | ${w1_rps} | ${drop} |"
  } >> "${EXP_DIR}/writes.md"

  # ---- читатели в S1 ----
  {
    echo
    echo "## ${DB}: читатели a1-view в сценарии S1"
    echo
    echo "| читатель | запросов | запросов/с | медиана, мс |"
    echo "|---|---|---|---|"
    report_reader "a" "${EXP_DIR}/lat1-${DB}-a.log" "${EXP_DIR}/cnt1-${DB}-a.log" "$dur_actual"
    report_reader "b" "${EXP_DIR}/lat1-${DB}-b.log" "${EXP_DIR}/cnt1-${DB}-b.log" "$dur_actual"
  } >> "${EXP_DIR}/writes.md"

  # ---- S2: вставки с инкрементальной поддержкой agg-таблицы ----
  snap "$DB S2-start"
  # выравниваем снапшот агрегата с текущим состоянием orders
  run_sql "${DB}" < bench/cases/m1-agg-rebuild.sql > /dev/null
  rm -f ".stop-readers"
  SECONDS=0
  writer_${DB} "${EXP_DIR}/w2-${DB}.count" 1 &
  WPID=$!
  wait $WPID
  dur_s2=$SECONDS
  w2_rows=$(cat "${EXP_DIR}/w2-${DB}.count")
  snap "$DB S2-end"

  w2_rps=$(awk -v r="$w2_rows" -v d="$dur_s2" 'BEGIN{ if (d>0) printf "%.0f", r/d; else print "NA" }')
  d20=$(awk -v a="$w0_rps" -v b="$w2_rps" 'BEGIN{
    if (a <= 0) { print "NA"; exit }
    p = (1 - b / a) * 100
    printf "%s%.0f%%", (p >= 0 ? "-" : "+"), (p < 0 ? -p : p)
  }')
  echo "| ${DB} | W2: вставки + agg-таблица (upsert) | ${w2_rows} | ${w2_rps} | ${d20} |" >> "${EXP_DIR}/writes.md"

  # консистентность: agg-снапшот должен совпасть с фактом по orders
  if [ "$DB" = "mysql" ]; then
    chk=$(docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench -e "
      SELECT IF((SELECT SUM(orders_cnt) FROM agg_merchant_daily) =
                (SELECT COUNT(*) FROM orders WHERE status IN ('paid','shipped','completed')),
                'consistent', 'MISMATCH');" 2>/dev/null)
  else
    chk=$(docker compose exec -T postgres psql -U bench -d bench -qAt \
      -c "SELECT CASE WHEN (SELECT SUM(orders_cnt) FROM agg_merchant_daily) =
                      (SELECT COUNT(*) FROM orders WHERE status IN ('paid','shipped','completed'))
                 THEN 'consistent' ELSE 'MISMATCH' END;")
  fi
  {
    echo
    echo "Проверка консистентности agg-таблицы после W2 (${DB}): **${chk}**"
    echo
  } >> "${EXP_DIR}/writes.md"

  # ---- PG: цена REFRESH после churn ----
  if [ "$DB" = "pg" ]; then
    t0=$(date +%s%N)
    docker compose exec -T postgres psql -U bench -d bench -qAt \
      -c "REFRESH MATERIALIZED VIEW mv_merchant_daily;" > /dev/null
    t1=$(date +%s%N)
    ms=$(( (t1 - t0) / 1000000 ))
    {
      echo
      echo "REFRESH MATERIALIZED VIEW после вставок: **${ms} мс** (всегда полный пересчёт — O(таблицы), не O(дельты))."
    } >> "${EXP_DIR}/writes.md"
  fi

  rm -f ".stop-readers"
done

kill "${MON_PID}" 2>/dev/null || true
wait "${MON_PID}" 2>/dev/null || true
trap - EXIT
rm -f .stop-readers

cat "${EXP_DIR}/writes.md"
echo ""
echo "Готово: ${EXP_DIR}" >&2
