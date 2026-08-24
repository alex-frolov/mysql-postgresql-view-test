#!/bin/bash
# Usage: SCALES="10000 1000000 10000000" bash bench/mem-experiment.sh
# Сколько ОЗУ стоит запрос при разных стратегиях чтения: без VIEW, простая VIEW,
# агрегирующая VIEW, материализованная VIEW (PG) / таблица агрегации (обе СУБД).
# На каждой точке масштаба — полный пересев (orders-only), затем замер памяти.
#
# Метрика памяти (per-query, не буферный пул):
#   MySQL — прирост HIGH_NUMBER_OF_BYTES_USED по СВОЕМУ треду
#           (performance_schema.memory_summary_by_thread_by_event_name)
#           + дельта session-счётчиков Created_tmp_tables/Created_tmp_disk_tables
#           + глобальный memory/temptable/physical_ram (сколько держит сервер).
#   PG    — Memory/Memory Usage/Peak Memory Usage из EXPLAIN (ANALYZE, MEMORY),
#           Disk Usage при спилле, память планировщика и прирост
#           pg_backend_memory_contexts за сессию.
# Каждый замер — В СВЕЖЕЙ СЕССИИ (иначе аллокаторы переиспользуют блоки).
#
# Результат: experiment/<date>-memory/{mem.tsv, mem.md, resources.csv, raw/}
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
. bench/_lib.sh

SCALES="${SCALES:-10000 1000000 10000000}"
CASES="${CASES:-s1-direct s1-view f1-simple-direct f1-simple-view a1-direct a1-view f1-agg-direct f1-agg-view a2-direct a2-cascade agg-read f1-agg-read m1-matview-read f1-matview-read m1-agg-rebuild m1-matview-refresh}"
PG_ONLY="m1-matview-read f1-matview-read m1-matview-refresh"
# DML: EXPLAIN не применим, память меряем только по контекстам/треду
DML_CASES="m1-agg-rebuild m1-matview-refresh"
RUNS="${RUNS:-3}"
WARMUP="${WARMUP:-1}"
SLUG="${SLUG:-memory}"
RESEED="${RESEED:-1}"
EXP_DIR="$(pwd)/experiment/$(date +%F)-${SLUG}"
mkdir -p "${EXP_DIR}/raw"

TSV="${EXP_DIR}/mem.tsv"
echo -e "scale\tdb\tcase\tmetric\tvalue" > "${TSV}"

echo ">> монитор ресурсов: ${EXP_DIR}/resources.csv" >&2
bash bench/res-mon.sh "${EXP_DIR}/resources.csv" 5 &
MON_PID=$!
trap 'kill "${MON_PID}" 2>/dev/null || true' EXIT

emit() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" >> "${TSV}"; }

# --- MySQL: одна сессия = прогрев не делаем, только замер -------------------
mem_mysql() { # <case-file> -> "peak_bytes tmp_tables tmp_disk temptable_pool_bytes"
  local f="$1"
  {
    cat <<'PRE'
SET @t := PS_CURRENT_THREAD_ID();
SELECT CONCAT('##MEM## high_before ', IFNULL(SUM(HIGH_NUMBER_OF_BYTES_USED), 0))
  FROM performance_schema.memory_summary_by_thread_by_event_name WHERE THREAD_ID = @t;
SELECT CONCAT('##MEM## tmp_before ', VARIABLE_VALUE) FROM performance_schema.session_status
  WHERE VARIABLE_NAME = 'Created_tmp_tables';
SELECT CONCAT('##MEM## tmpdisk_before ', VARIABLE_VALUE) FROM performance_schema.session_status
  WHERE VARIABLE_NAME = 'Created_tmp_disk_tables';
PRE
    cat "$f"
    cat <<'POST'
SELECT CONCAT('##MEM## high_after ', IFNULL(SUM(HIGH_NUMBER_OF_BYTES_USED), 0))
  FROM performance_schema.memory_summary_by_thread_by_event_name WHERE THREAD_ID = @t;
SELECT CONCAT('##MEM## tmp_after ', VARIABLE_VALUE) FROM performance_schema.session_status
  WHERE VARIABLE_NAME = 'Created_tmp_tables';
SELECT CONCAT('##MEM## tmpdisk_after ', VARIABLE_VALUE) FROM performance_schema.session_status
  WHERE VARIABLE_NAME = 'Created_tmp_disk_tables';
SELECT CONCAT('##MEM## pool ', IFNULL(SUM(CURRENT_NUMBER_OF_BYTES_USED), 0))
  FROM performance_schema.memory_summary_global_by_event_name
  WHERE EVENT_NAME = 'memory/temptable/physical_ram';
POST
  } | sql_mysql 2>/dev/null | LC_ALL=C awk '
    /##MEM##/ { for (i = 1; i <= NF; i++) if ($i == "##MEM##") { v[$(i+1)] = $(i+2) } }
    END {
      printf "%d %d %d %d",
        v["high_after"] - v["high_before"],
        v["tmp_after"] - v["tmp_before"],
        v["tmpdisk_after"] - v["tmpdisk_before"],
        v["pool"]
    }'
}

# --- PostgreSQL -------------------------------------------------------------
mem_pg() { # <case-file> [is_dml] -> "exec_kb disk_kb plan_kb ctx_delta_bytes"
  local f="$1" dml="${2:-0}"
  {
    echo "SELECT '##MEM## ctx_before ' || sum(total_bytes) FROM pg_backend_memory_contexts;"
    cat "$f"
    echo "SELECT '##MEM## ctx_after ' || sum(total_bytes) FROM pg_backend_memory_contexts;"
    if [ "$dml" != "1" ]; then
      printf 'EXPLAIN (ANALYZE, BUFFERS, MEMORY, COSTS OFF)\n'
      cat "$f"
    fi
  } | sql_pg 2>/dev/null | LC_ALL=C awk '
    /##MEM## ctx_before/ { cb = $3 }
    /##MEM## ctx_after/  { ca = $3 }
    # планировщик: "Memory: used=53kB  allocated=64kB"
    /Memory: used=/ { if (match($0, /allocated=[0-9]+kB/)) { s = substr($0, RSTART + 10); sub(/kB.*/, "", s); plan += s }; next }
    # исполнитель: "Memory: 39kB", "Memory Usage: 8209kB", "Peak Memory Usage: 96kB"
    /Memory Usage: [0-9]+kB/ { if (match($0, /Memory Usage: [0-9]+kB/)) { s = substr($0, RSTART + 14); sub(/kB/, "", s); exec += s } }
    /Memory: [0-9]+kB/       { if (match($0, /Memory: [0-9]+kB/))       { s = substr($0, RSTART + 8);  sub(/kB/, "", s); exec += s } }
    /Disk Usage: [0-9]+kB/   { if (match($0, /Disk Usage: [0-9]+kB/))   { s = substr($0, RSTART + 12); sub(/kB/, "", s); disk += s } }
    # спилл сортировки: "Sort Method: external merge  Disk: 2944kB"
    /Disk: [0-9]+kB/         { if (match($0, /Disk: [0-9]+kB/))         { s = substr($0, RSTART + 6);  sub(/kB/, "", s); disk += s } }
    END { printf "%d %d %d %d", exec + 0, disk + 0, plan + 0, ca - cb }'
}

for N in ${SCALES}; do
  for DB in mysql pg; do
    if [ "${RESEED}" = "1" ]; then
      echo ">> пересев ${DB}: orders=${N}" >&2
      R="reseed-mysql.sh"; [ "$DB" = "pg" ] && R="reseed-postgres.sh"
      ORDERS="$N" EXTRA_TABLES=0 bash "$R" > "${EXP_DIR}/raw/reseed-${DB}-${N}.log" 2>&1
    fi
    if [ "$DB" = "mysql" ]; then
      cnt=$(echo "SELECT COUNT(*) FROM orders;" | sql_mysql)
    else
      cnt=$(echo "SELECT count(*) FROM orders;" | sql_pg)
    fi
    echo "   orders=${cnt}" >&2
    emit "$N" "$DB" "-" "orders_actual" "$cnt"

    for c in ${CASES}; do
      if [ "$DB" = "mysql" ] && printf '%s' "${PG_ONLY}" | grep -qw "$c"; then continue; fi
      f="bench/cases/${c}.sql"
      [ -f "$f" ] || { echo "   SKIP ${c}: нет файла" >&2; continue; }

      IS_DML=0
      if printf '%s' "${DML_CASES}" | grep -qw "$c"; then IS_DML=1; fi

      # прогрев страничного кеша — отдельными сессиями, в замер не идёт
      SQLFN=sql_pg; [ "$DB" = "mysql" ] && SQLFN=sql_mysql
      i=0; while [ "$i" -lt "${WARMUP}" ]; do "$SQLFN" < "$f" > /dev/null 2>&1 || true; i=$((i + 1)); done

      peaks=""; a2s=""; a3s=""; a4s=""
      i=0
      while [ "$i" -lt "${RUNS}" ]; do
        if [ "$DB" = "mysql" ]; then out=$(mem_mysql "$f"); else out=$(mem_pg "$f" "${IS_DML}"); fi
        set -- $out
        peaks="${peaks:+${peaks},}${1:-0}"; a2s="${a2s:+${a2s},}${2:-0}"
        a3s="${a3s:+${a3s},}${3:-0}";     a4s="${a4s:+${a4s},}${4:-0}"
        i=$((i + 1))
      done

      med() { printf '%s\n' "$1" | tr ',' '\n' | LC_ALL=C sort -n | LC_ALL=C awk '{a[++n]=$1} END{print (n%2)?a[(n+1)/2]:int((a[n/2]+a[n/2+1])/2)}'; }
      if [ "$DB" = "mysql" ]; then
        emit "$N" "$DB" "$c" "peak_kb"        "$(( $(med "$peaks") / 1024 ))"
        emit "$N" "$DB" "$c" "tmp_tables"     "$(med "$a2s")"
        emit "$N" "$DB" "$c" "tmp_disk"       "$(med "$a3s")"
        emit "$N" "$DB" "$c" "temptable_pool_kb" "$(( $(med "$a4s") / 1024 ))"
        printf '   %-16s peak=%s KB tmp=%s disk=%s\n' "$c" "$(( $(med "$peaks") / 1024 ))" "$(med "$a2s")" "$(med "$a3s")" >&2
      else
        emit "$N" "$DB" "$c" "peak_kb"     "$(med "$peaks")"
        emit "$N" "$DB" "$c" "disk_kb"     "$(med "$a2s")"
        emit "$N" "$DB" "$c" "planner_kb"  "$(med "$a3s")"
        emit "$N" "$DB" "$c" "ctx_delta_kb" "$(( $(med "$a4s") / 1024 ))"
        printf '   %-16s exec=%s KB disk=%s KB plan=%s KB\n' "$c" "$(med "$peaks")" "$(med "$a2s")" "$(med "$a3s")" >&2
      fi

      # один сырой план на точку — для разбора (кроме DML)
      if [ "${IS_DML}" = "1" ]; then
        :
      elif [ "$DB" = "pg" ]; then
        { printf 'EXPLAIN (ANALYZE, BUFFERS, MEMORY, COSTS OFF)\n'; cat "$f"; } | sql_pg \
          > "${EXP_DIR}/raw/plan-pg-${N}-${c}.txt" 2>&1 || true
      else
        { printf 'EXPLAIN ANALYZE\n'; cat "$f"; } | sql_mysql \
          > "${EXP_DIR}/raw/plan-mysql-${N}-${c}.txt" 2>&1 || true
      fi
    done
  done
done

kill "${MON_PID}" 2>/dev/null || true
wait "${MON_PID}" 2>/dev/null || true
trap - EXIT

echo "Готово: ${EXP_DIR}" >&2
