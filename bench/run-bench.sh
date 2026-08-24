#!/bin/bash
# Usage: run-bench.sh <mysql|pg> <case-id> [runs=7] [warmup=2]
# Метод: warmup-прогоны, затем RUNS замеров. Серверное время берётся из
# EXPLAIN ANALYZE (MySQL, корневой actual time) или Execution Time JSON
# (PostgreSQL) — без накладных клиента. Для REFRESH — wall-clock.
# Вывод: RESULT <db> <case> <mode> runs=<n> times=t1,t2,...
set -euo pipefail

DB="${1:?usage: run-bench.sh <mysql|pg> <case-id> [runs] [warmup]}"
CASE_ID="${2:?case-id required}"
RUNS="${3:-7}"
WARMUP="${4:-2}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CASE_FILE="${REPO_DIR}/bench/cases/${CASE_ID}.sql"

[ -f "${CASE_FILE}" ] || { echo "ERROR: no such case file: ${CASE_FILE}" >&2; exit 1; }
cd "${REPO_DIR}"

sql_mysql() { docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench; }
sql_pg()    { docker compose exec -T postgres psql -U bench -d bench -qAt -v ON_ERROR_STOP=1; }

case "${DB}" in
  mysql) SQL=sql_mysql ;;
  pg)    SQL=sql_pg ;;
  *) echo "ERROR: db must be mysql|pg" >&2; exit 1 ;;
esac

for _ in $(seq 1 "${WARMUP}"); do
  "$SQL" < "${CASE_FILE}" > /dev/null
done

MODE="server"
# первый значимый токен файла: пропускаем пустые строки и комментарии --
STMT_WORD=$(grep -vE '^[[:space:]]*(--|$)' "${CASE_FILE}" | head -1 | awk '{print toupper($1)}')
case "${STMT_WORD}" in
  REFRESH|INSERT|UPDATE|DELETE|TRUNCATE|CREATE|DROP|ALTER) MODE="wall" ;;
esac

times_csv=""
append() {
  if [ -z "${times_csv}" ]; then times_csv="$1"; else times_csv="${times_csv},${1}"; fi
}

i=0
while [ "$i" -lt "${RUNS}" ]; do
  if [ "${MODE}" = "server" ]; then
    if [ "${DB}" = "mysql" ]; then
      out=$( { printf 'EXPLAIN ANALYZE\n'; cat "${CASE_FILE}"; } | "$SQL" )
      # первое вхождение actual time=X..Y — корневой узел плана (= полное время)
      t=$(printf '%s\n' "${out}" \
          | grep -oE 'actual time=[0-9.]+\.\.[0-9.]+' \
          | head -1 \
          | sed -E 's/^.*\.\.//' || true)
    else
      out=$( { printf 'EXPLAIN (ANALYZE, FORMAT JSON)\n'; cat "${CASE_FILE}"; } | "$SQL" )
      t=$(printf '%s\n' "${out}" | grep '"Execution Time"' | head -1 | tr -dc '0-9.')
    fi
    if [ -z "${t}" ]; then t="NA"; fi
  else
    t0=$(date +%s%N)
    "$SQL" < "${CASE_FILE}" > /dev/null
    t1=$(date +%s%N)
    t=$(( (t1 - t0) / 1000000 ))
  fi
  append "${t}"
  i=$((i + 1))
done

# если серверный замер не дал ни одного числа — это ошибка, а не результат
if [ "${MODE}" = "server" ] && ! printf '%s' "${times_csv}" | grep -qE '[0-9]'; then
  echo "ERROR: не удалось распарсить серверное время" >&2
  exit 1
fi

echo "RESULT ${DB} ${CASE_ID} ${MODE} runs=${RUNS} times=${times_csv}"
