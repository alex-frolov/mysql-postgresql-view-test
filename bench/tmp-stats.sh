#!/bin/bash
# Usage: tmp-stats.sh <mysql|pg>
# Однострочный снимок счётчиков «расползания» темповых объектов.
# Для дельты снимайте до и после прогона кейса (run-all делает это сам).
set -euo pipefail

DB="${1:?usage: tmp-stats.sh <mysql|pg>}"
cd "$(dirname "$0")/.." || exit 1

case "${DB}" in
  mysql)
    docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench \
      -e "SHOW GLOBAL STATUS WHERE Variable_name IN ('Created_tmp_tables','Created_tmp_disk_tables');" \
      | awk '{printf "%s=%s ", $1, $2}' | sed 's/ $//'
    ;;
  pg)
    docker compose exec -T postgres psql -U bench -d bench -qAt \
      -c "SELECT 'temp_files=' || temp_files || ' temp_bytes=' || COALESCE(temp_bytes, 0)
          FROM pg_stat_database WHERE datname = current_database();"
    ;;
  *) echo "ERROR: db must be mysql|pg" >&2; exit 1 ;;
esac
echo ""
