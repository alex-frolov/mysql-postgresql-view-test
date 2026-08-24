#!/bin/bash
# Usage: res-mon.sh <csv-file> [interval_sec=2]
# Сэмплер ресурсов для экспериментов: CPU/память контейнеров (docker stats)
# + кеш- и temp-счётчики обеих СУБД в sidecar-лог <csv>-counters.log.
# Запускается в фоне; останавливать kill <pid>.
set -euo pipefail

CSV="${1:?usage: res-mon.sh <csv-file> [interval_sec]}"
IV="${2:-2}"
BASE="${CSV%.csv}"

echo "ts,mysql_cpu_pct,mysql_mem_mb,pg_cpu_pct,pg_mem_mb" > "${CSV}"
: > "${BASE}-counters.log"

to_mb() { # "123MiB"|"1.234GiB" -> MiB число
  awk -v v="$1" 'BEGIN { if (v ~ /GiB/) { sub(/GiB/, "", v); printf "%.0f", v * 1024 } else { sub(/MiB/, "", v); printf "%.0f", v } }'
}

while true; do
  ts=$(date +%s)

  stats=$(docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' 2>/dev/null || true)
  mycpu=""; mymem=""; pgcpu=""; pgmem=""
  while read -r name cpu mem; do
    case "$name" in
      dbview-mysql)    mycpu=$(printf '%s' "$cpu" | tr -d '%');   mymem=$(to_mb "$(printf '%s' "$mem" | cut -d/ -f1 | xargs)") ;;
      dbview-postgres) pgcpu=$(printf '%s' "$cpu" | tr -d '%');   pgmem=$(to_mb "$(printf '%s' "$mem" | cut -d/ -f1 | xargs)") ;;
    esac
  done <<EOF
${stats}
EOF

  echo "${ts},${mycpu:-NA},${mymem:-NA},${pgcpu:-NA},${pgmem:-NA}" >> "${CSV}"

  # --- счётчики кеша/temp (sidecar) ---
  my_counters=$(docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench \
    -e "SHOW GLOBAL STATUS WHERE Variable_name IN ('Created_tmp_tables','Created_tmp_disk_tables','Innodb_buffer_pool_read_requests','Innodb_buffer_pool_reads','Select_scan');" \
    2>/dev/null | awk '{printf "%s=%s ", $1, $2}' || true)

  pg_counters=$(docker compose exec -T postgres psql -U bench -d bench -qAt \
    -c "SELECT 'blks_hit=' || blks_hit || ' blks_read=' || blks_read ||
               ' temp_files=' || temp_files || ' temp_bytes=' || COALESCE(temp_bytes, 0)
        FROM pg_stat_database WHERE datname = current_database();" \
    2>/dev/null || true)

  echo "$(date '+%F %T') mysql ${my_counters}" >> "${BASE}-counters.log"
  echo "$(date '+%F %T') pg ${pg_counters}"     >> "${BASE}-counters.log"

  sleep "$IV"
done
