#!/bin/bash
# Usage: explain.sh <mysql|pg> <case-id>
# Печатает план с реальными временами (для разбора в статье).
set -euo pipefail

DB="${1:?usage: explain.sh <mysql|pg> <case-id>}"
CASE_ID="${2:?case-id required}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CASE_FILE="${REPO_DIR}/bench/cases/${CASE_ID}.sql"

[ -f "${CASE_FILE}" ] || { echo "ERROR: no such case file: ${CASE_FILE}" >&2; exit 1; }
cd "${REPO_DIR}"

STMT_WORD=$(grep -vE '^[[:space:]]*(--|$)' "${CASE_FILE}" | head -1 | awk '{print toupper($1)}')
case "${STMT_WORD}" in
  REFRESH|INSERT|UPDATE|DELETE|TRUNCATE|CREATE|DROP|ALTER)
    echo "-- EXPLAIN не применим к ${STMT_WORD}; см. run-bench.sh (wall mode)"
    exit 0 ;;
esac

case "${DB}" in
  mysql)
    { printf 'EXPLAIN ANALYZE\n'; cat "${CASE_FILE}"; } \
      | docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot bench
    ;;
  pg)
    { printf 'EXPLAIN (ANALYZE, BUFFERS)\n'; cat "${CASE_FILE}"; } \
      | docker compose exec -T postgres psql -U bench -d bench
    ;;
  *) echo "ERROR: db must be mysql|pg" >&2; exit 1 ;;
esac
