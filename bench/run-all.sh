#!/bin/bash
# Usage: run-all.sh [slug]
# Полный прогон матрицы кейсов на обеих БД.
# Результаты: experiment/<дата>-<slug>/{timings.md, meta.md, raw/}
set -euo pipefail

SLUG="${1:-baseline}"
RUNS="${RUNS:-7}"
WARMUP="${WARMUP:-2}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXP_DIR="${REPO_DIR}/experiment/$(date +%F)-${SLUG}"
RAW="${EXP_DIR}/raw"
mkdir -p "${RAW}"
cd "${REPO_DIR}"

MYSQL_CASES="s1-direct s1-view s1-subquery s1-cte a1-direct a1-view a1-subquery a1-cte a2-direct a2-cascade l1-limit-direct l1-limit-view l1-limit-view-filtered"
PG_CASES="${MYSQL_CASES} m1-matview-read m1-matview-refresh"

summarize() { # csv -> "min median avg max" (LC_ALL=C: точка как разделитель)
  printf '%s\n' "$1" | tr ',' '\n' | LC_ALL=C sort -n | LC_ALL=C awk '
    function fmt(v) { return (v < 100 ? sprintf("%.2f", v) : sprintf("%.0f", v)) }
    { a[++n] = $1; s += $1 }
    END {
      if (n == 0) { print "NA NA NA NA"; exit }
      med = (n % 2) ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2
      printf "%s %s %s %s", fmt(a[1]), fmt(med), fmt(s / n), fmt(a[n])
    }'
}

snap() { # db label -> raw/stats.tsv
  echo "$(date '+%T') $1 $2 $(bash bench/tmp-stats.sh "$1")" >> "${RAW}/stats.tsv"
}

collect() { # db caselist
  for c in $2; do
    snap "$1" "before:${c}"
    line=$(bash bench/run-bench.sh "$1" "$c" "${RUNS}" "${WARMUP}" \
           2> "${RAW}/err-$1-$c.log" || echo "FAILED")
    snap "$1" "after:${c}"
    echo "${line}" >> "${RAW}/results.log"
    if [ "${line}" != "FAILED" ]; then
      csv=$(printf '%s\n' "${line}" | sed -E 's/.*times=//')
      mode=$(printf '%s\n' "${line}" | awk '{print $4}')
      stats=$(summarize "${csv}")
      echo "| $1 | ${c} | ${mode} | ${RUNS} | ${stats} |" >> "${EXP_DIR}/timings.md"
    else
      echo "| $1 | ${c} | FAILED | | | | | |" >> "${EXP_DIR}/timings.md"
    fi
    bash bench/explain.sh "$1" "$c" > "${RAW}/explain-$1-$c.txt" 2>&1 || true
  done
}

# --- meta.md ---
MYSQL_VER=$(docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench -e "SELECT VERSION()" 2>/dev/null || echo "n/a")
PG_VER=$(docker compose exec -T postgres psql -U bench -d bench -qAt -c "SELECT version()" 2>/dev/null || echo "n/a")

{
  echo "# Прогон: $(date '+%F %T')"
  echo
  echo "## Версии"
  echo "- MySQL: ${MYSQL_VER} (порт 3307, база bench)"
  echo "- PostgreSQL: ${PG_VER} (порт 5433, база bench)"
  echo
  echo "## Настройки"
  docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench \
    -e "SELECT CONCAT('innodb_buffer_pool_size_mb=', @@innodb_buffer_pool_size DIV 1024 DIV 1024), CONCAT('temptable_max_ram_mb=', @@temptable_max_ram DIV 1024 DIV 1024)" 2>/dev/null || true
  docker compose exec -T postgres psql -U bench -d bench -qAt \
    -c "SELECT name || '=' || setting FROM pg_settings WHERE name IN ('shared_buffers','work_mem','max_connections') ORDER BY name;" 2>/dev/null || true
  echo
  echo "## Данные"
  docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench \
    -e "SELECT CONCAT('mysql orders=', COUNT(*)) FROM orders" 2>/dev/null || true
  docker compose exec -T postgres psql -U bench -d bench -qAt \
    -c "SELECT 'pg orders=' || COUNT(*) FROM orders;" 2>/dev/null || true
  echo
  echo "## Метод"
  echo "- warmup=${WARMUP}, замеров=${RUNS} на кейс."
  echo "- Серверное время: MySQL — корневой actual time из EXPLAIN ANALYZE;"
  echo "  PostgreSQL — Execution Time из EXPLAIN (ANALYZE, FORMAT JSON). REFRESH — wall-clock."
  echo "- Отчёт min/median/avg/max, единица — мс."
  echo "- Docker Desktop на macOS: абсолютные значения зависят от хоста;"
  echo "  сравнивать относительные разницы и форму планов."
  echo "- Кэш прогрет warmup-ами; данные детерминированные (сид без RAND)."
} > "${EXP_DIR}/meta.md"

# --- timings.md ---
{
  echo "# Тайминги (мс): VIEW vs subquery vs CTE vs direct"
  echo
  echo "| db | case | mode | runs | min | median | avg | max |"
  echo "|---|---|---|---|---|---|---|---|"
} > "${EXP_DIR}/timings.md"

echo "== MySQL ==" >&2
collect mysql "${MYSQL_CASES}"
echo "== PostgreSQL ==" >&2
collect pg "${PG_CASES}"

echo "Готово: ${EXP_DIR}" >&2
cat "${EXP_DIR}/timings.md"
