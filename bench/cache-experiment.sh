#!/bin/bash
# Usage: [RUNS_FLAT=30] [COLD=0] bash bench/cache-experiment.sh
# Вопрос: что и как кешируется при использовании разных видов VIEW.
#
#  1) Плоская серия: один и тот же запрос через агрегирующую view много раз
#     подряд после стандартного прогрева. Кеша результатов не существует
#     (MySQL Query Cache удалён в 8.0, в PostgreSQL его никогда не было),
#     поэтому медиана должна остаться плоской. Если бы результат кешировался,
#     время рушилось бы почти до нуля после второго прогона.
#  2) Буферы: a1-view против m1-matview-read (PG: shared hit/read) и дельта
#     счётчиков InnoDB (MySQL). Обе стратегии читают из тёплого пула страниц —
#     разница времени чисто вычислительная, а не дисковая.
#  3) COLD=1: рестарт контейнера, первый холодный запрос против тёплого —
#     показывает вклад страничного кеша отдельно от стоимости плана.
#
# Результат: experiment/<date>-cache/{cache.md, flat-<db>.csv, raw/}
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
. bench/_lib.sh

CASE_ID="${CASE_ID:-a1-view}"
N="${RUNS_FLAT:-30}"
WARMUP="${WARMUP:-3}"
COLD="${COLD:-0}"
SLUG="${SLUG:-cache}"
EXP_DIR="$(pwd)/experiment/$(date +%F)-${SLUG}"
RAW="${EXP_DIR}/raw"
mkdir -p "${RAW}"

one_run() { # <db> <case-id> -> серверное время или NA
  local out t
  out=$(bash bench/run-bench.sh "$1" "$2" 1 0 2> "${RAW}/err-$1-$2.log" || echo "")
  t=$(printf '%s\n' "${out}" | sed -nE 's/.*times=//p')
  printf '%s' "${t:-NA}"
}

echo "== 1. Плоская серия: ${CASE_ID} x${N} после ${WARMUP} прогревов ==" >&2

MD="${EXP_DIR}/cache.md"
{
  echo "# Cache-эксперимент: что кешируется при разных видах VIEW"
  echo ""
  echo "- Дата: $(date +%F)"
  echo "- Стенды: MySQL 8.4, PostgreSQL 17 (см. repo/README.md)"
  echo "- Кеша результатов запросов не существует: MySQL Query Cache удалён в 8.0,"
  echo "  в PostgreSQL его никогда не было. Кешируются только страницы данных"
  echo "  (buffer pool / shared_buffers + ОС); warmup-прогоны их греют."
  echo "- Замечание об инструментировании: замер через EXPLAIN ANALYZE дорожит"
  echo "  мелкие запросы — значима форма серии, не абсолюты."
  echo ""
} > "${MD}"

FLAT_ROWS="| db | case | runs | min | median | avg | max | max/median |
|---|---|---|---|---|---|---|---|"

for DB in mysql pg; do
  # прогрев страничного кеша штатной методикой (warmup внутри run-bench.sh)
  bash bench/run-bench.sh "${DB}" "${CASE_ID}" 1 "${WARMUP}" > /dev/null 2>&1 || true

  csv=""
  : > "${RAW}/flat-${DB}.log"
  i=1
  while [ "${i}" -le "${N}" ]; do
    t=$(one_run "${DB}" "${CASE_ID}")
    echo "run=${i} time=${t}" >> "${RAW}/flat-${DB}.log"
    if [ -z "${csv}" ]; then csv="${t}"; else csv="${csv},${t}"; fi
    i=$((i + 1))
  done

  { echo "run,time"
    printf '%s\n' "${csv}" | tr ',' '\n' | awk '{print NR "," $1}'
  } > "${EXP_DIR}/flat-${DB}.csv"

  stats=$(summarize "${csv}")
  ratio=$(printf '%s' "${stats}" | LC_ALL=C awk '{ if ($2+0 > 0) printf "%.1f", $4 / $2; else print "NA" }')
  FLAT_ROWS="${FLAT_ROWS}
| ${DB} | ${CASE_ID} | ${N} | ${stats} | ${ratio}x |"
  printf '   %-6s %s  max/median=%s\n' "${DB}" "${stats}" "${ratio}" >&2
done

{
  echo "## 1. Плоская серия повторов (доказательство отсутствия кеша результатов)"
  echo ""
  echo "Один и тот же запрос через \`${CASE_ID}\`, ${N} прогонов подряд после ${WARMUP} прогревов."
  echo "Если бы результаты кешировались, время после первого прогона упало бы до ~0."
  echo "Плоская серия = каждый прогон считает заново, страницы приходят из тёплого пула."
  echo ""
  echo "${FLAT_ROWS}"
  echo ""
} >> "${MD}"

echo "== 2. Буферы: view против matview/agg — чтение из тёплого пула в обоих случаях ==" >&2

# --- PostgreSQL: EXPLAIN (ANALYZE, BUFFERS), второй прогон записываем ---
{
  echo "## 2. Буферы: разница во времени вычислительная, а не дисковая"
  echo ""
  echo "### PostgreSQL: EXPLAIN (ANALYZE, BUFFERS), выдержки"
  echo ""
  echo '```'
  for c in a1-view m1-matview-read; do
    bash bench/run-bench.sh pg "${c}" 1 2 > /dev/null 2>&1 || true   # прогрев пула
    { printf 'EXPLAIN (ANALYZE, BUFFERS)\n'; cat "bench/cases/${c}.sql"; } \
      | docker compose exec -T postgres psql -U bench -d bench \
      > "${RAW}/buffers-pg-${c}.txt" 2>&1 || true
    echo "--- ${c}:"
    grep -E 'Execution Time|^ *Buffers|Planning Time' "${RAW}/buffers-pg-${c}.txt" || true
  done
  echo '```'
  echo ""
  echo "Обе стратегии читают данные почти целиком из \`shared hit\`: разница времени"
  echo "(~24.5 мс против ~0.24 мс на миллионе строк, см. baseline) — стоимость"
  echo "пересчёта GROUP BY, а не обращений к диску. Материализованная view быстрее"
  echo "не потому, что „кешируется“, а потому, что вычислять уже нечего."
  echo ""
} >> "${MD}"

# --- MySQL: дельты счётчиков InnoDB вокруг одного выполнения a1-view ---
snap_mysql() { # -> "name=value ..." по строкам
  docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench -e \
    "SHOW GLOBAL STATUS WHERE Variable_name IN ('Innodb_buffer_pool_read_requests','Innodb_buffer_pool_reads','Innodb_data_reads','Created_tmp_tables','Created_tmp_disk_tables');" \
    | LC_ALL=C awk '{ printf "%s=%s\n", $1, $2 }'
}
bash bench/run-bench.sh mysql "${CASE_ID}" 1 2 > /dev/null 2>&1 || true   # прогрев пула
snap_mysql > "${RAW}/mysql-before.txt"
one_run mysql "${CASE_ID}" > /dev/null
snap_mysql > "${RAW}/mysql-after.txt"
{
  echo "### MySQL: дельты статусных счётчиков вокруг одного выполнения \`${CASE_ID}\`"
  echo ""
  echo '```'
  paste "${RAW}/mysql-before.txt" "${RAW}/mysql-after.txt" \
    | LC_ALL=C awk -F'\t' '
    {
      split($1, a, "="); split($2, b, "=");
      name = a[1]; d = b[2] - a[2];
      desc["Innodb_buffer_pool_read_requests"] = "логических чтений страниц из пула";
      desc["Innodb_buffer_pool_reads"]         = "чтений с диска мимо пула";
      desc["Innodb_data_reads"]                = "физических чтений данных";
      desc["Created_tmp_tables"]               = "временных таблиц создано (TEMPTABLE)";
      desc["Created_tmp_disk_tables"]          = "временных таблиц на диске";
      printf "%-32s %+10d  %s\n", name, d, desc[name]
    }'
  echo '```'
  echo ""
  echo "Логические чтения идут из тёплого пула, физические близки к нулю;"
  echo "\`Created_tmp_tables\` растёт на каждый прогон (инструментирование даёт несколько штук):"
  echo "временные таблицы создаются заново и не переживают выполнение. Кешировать"
  echo "нечего: пересчёт обязателен."
  echo ""
} >> "${MD}"

# --- 3. Опционально: холодный контейнер против тёплого ---
if [ "${COLD}" = "1" ]; then
  echo "== 3. Cold vs warm: рестарт контейнеров и первый запрос ==" >&2
  wait_ready() { # <db> — ждём готовности СУБД после рестарта (до 2 минут)
    local i=0
    until bash bench/run-bench.sh "$1" s1-direct 1 0 > /dev/null 2>&1; do
      i=$((i + 1)); [ "${i}" -gt 60 ] && return 1; sleep 2
    done
  }
  {
    echo "## 3. Cold vs warm (рестарт контейнера, тома сохранены)"
    echo ""
    echo "| db | case | cold, мс | warm median (7 прогонов), мс |"
    echo "|---|---|---|---|"
  } >> "${MD}"
  for DB in mysql pg; do
    SVC="${DB}"
    echo ">> рестарт ${SVC}" >&2
    docker compose restart "${SVC}" > /dev/null 2>&1
    wait_ready "${DB}" || { echo "ERROR: ${SVC} не поднялся" >&2; exit 1; }
    cold_d=$(one_run "${DB}" a1-direct)
    cold_v=$(one_run "${DB}" "${CASE_ID}")
    warm=$(bash bench/run-bench.sh "${DB}" "${CASE_ID}" 7 2 2>/dev/null | sed -nE 's/.*times=//p')
    wmed=$(printf '%s' "${warm}" | tr ',' '\n' | LC_ALL=C sort -n | LC_ALL=C awk '{a[NR]=$1} END{if(NR%2)print a[(NR+1)/2]; else print (a[NR/2]+a[NR/2+1])/2}')
    echo "| ${DB} | a1-direct | ${cold_d} | — |" >> "${MD}"
    echo "| ${DB} | ${CASE_ID} | ${cold_v} | ${wmed} |" >> "${MD}"
    printf '   %-6s direct=%s view(cold)=%s view(warm)=%s\n' "${DB}" "${cold_d}" "${cold_v}" "${wmed}" >&2
  done
  echo "" >> "${MD}"
else
  {
    echo "## 3. Cold vs warm"
    echo ""
    echo "Пропущено (запуск с \`COLD=1\` покажет вклад страничного кеша отдельной строкой)."
    echo ""
  } >> "${MD}"
fi

cat "${MD}"
echo ""
echo "Готово: ${EXP_DIR}" >&2
