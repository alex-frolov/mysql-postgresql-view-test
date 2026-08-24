#!/bin/bash
# Usage: SCALES="250000 1000000 4000000" bash scale-experiment.sh
# Масштабный ряд: как деградирует чтение через агрегирующую VIEW при росте
# объёма данных. На каждой точке — полный пересев БД (orders-only, controlled
# experiment: order_items/payments исключены), затем замер кейсов.
# Результат: experiment/<date>-scale/{scale.tsv, scale.md, resources.csv, counters.log}
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
. bench/_lib.sh

SCALES="${SCALES:-10000 1000000 10000000}"
CASES="${CASES:-a1-direct a1-view a2-cascade agg-read m1-matview-refresh m1-agg-rebuild}"
PG_ONLY="m1-matview-refresh"
RUNS="${RUNS:-5}"
SLUG="${SLUG:-scale}"
APPEND="${APPEND:-0}"
EXP_DIR="$(pwd)/experiment/$(date +%F)-${SLUG}"
mkdir -p "${EXP_DIR}"

echo ">> монитор ресурсов: ${EXP_DIR}/resources.csv" >&2
if [ "${APPEND}" != "1" ]; then
  bash bench/res-mon.sh "${EXP_DIR}/resources.csv" 2 &
  MON_PID=$!
  trap 'kill "${MON_PID}" 2>/dev/null || true' EXIT
fi

TSV="${EXP_DIR}/scale.tsv"
if [ ! -f "${TSV}" ] || [ "${APPEND}" != "1" ]; then
  echo -e "scale\tdb\tcase\tmin\tmedian\tavg\tmax" > "${TSV}"
fi

for N in ${SCALES}; do
  for DB in mysql pg; do
    echo ">> пересев ${DB}: orders=${N}" >&2
    RESEED="reseed-mysql.sh"; [ "$DB" = "pg" ] && RESEED="reseed-postgres.sh"
    ORDERS="$N" EXTRA_TABLES=0 bash "${RESEED}" > "${EXP_DIR}/reseed-${DB}-${N}.log" 2>&1
    if [ "$DB" = "mysql" ]; then
      cnt=$(docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench -e "SELECT COUNT(*) FROM orders")
    else
      cnt=$(docker compose exec -T postgres psql -U bench -d bench -qAt -c "SELECT COUNT(*) FROM orders;")
    fi
    echo "   orders=${cnt}" >&2

    for c in ${CASES}; do
      if [ "$DB" = "mysql" ] && printf '%s' "${PG_ONLY}" | grep -qw "${c}"; then
        continue
      fi
      line=$(bash bench/run-bench.sh "$DB" "$c" "${RUNS}" 2 \
             2> "${EXP_DIR}/err-${DB}-${N}-${c}.log" || echo "FAILED")
      if [ "${line}" != "FAILED" ]; then
        csv=$(printf '%s\n' "${line}" | sed -E 's/.*times=//')
        stats=$(summarize "${csv}")
        echo -e "${N}\t${DB}\t${c}\t${stats}" >> "${TSV}"
        printf '   %-12s %s\n' "$c" "$stats" >&2
      else
        echo -e "${N}\t${DB}\t${c}\tFAILED" >> "${TSV}"
      fi
    done
  done
done

if [ -n "${MON_PID:-}" ]; then
  kill "${MON_PID}" 2>/dev/null || true
  wait "${MON_PID}" 2>/dev/null || true
fi
trap - EXIT

# Плоская таблица всех замеров + сводка отношений view/direct и agg/*
{
  LC_ALL=C awk -F'\t' 'FNR == 1 { next } { print "| " $1 " | " $2 " | `" $3 "` | " $4 " |" }' "${TSV}"
  echo ""
  echo "## Отношения стратегий"
  echo ""
  echo "| orders | db | view/direct | agg-read/view | agg-read/direct |"
  echo "|---|---|---|---|---|"
  LC_ALL=C awk -F'\t' '
    FNR == 1 { next }
    {
      split($4, p, " ")
      med[$1 "|" $2 "|" $3] = p[2]
      if (!(($1 "|" $2) in seen)) { seen[$1 "|" $2] = 1; ks[++kn] = $1; dbs[kn] = $2 }
    }
    END {
      for (i = 1; i <= kn; i++) {
        k0 = ks[i] "|" dbs[i]
        vd = "-"; av = "-"; ad = "-"
        if (med[k0 "|a1-direct"] + 0 > 0 && med[k0 "|a1-view"] + 0 > 0)
          vd = sprintf("%.1fx", med[k0 "|a1-view"] / med[k0 "|a1-direct"])
        if (med[k0 "|agg-read"] + 0 > 0 && med[k0 "|a1-view"] + 0 > 0)
          av = sprintf("%.1fx", med[k0 "|a1-view"] / med[k0 "|agg-read"])
        if (med[k0 "|agg-read"] + 0 > 0 && med[k0 "|a1-direct"] + 0 > 0)
          ad = sprintf("%.0fx", med[k0 "|a1-direct"] / med[k0 "|agg-read"])
        printf "| %s | %s | %s | %s | %s |\n", ks[i], dbs[i], vd, av, ad
      }
    }' "${TSV}"
} > "${EXP_DIR}/scale.md"

cat "${EXP_DIR}/scale.md"
echo ""
echo "Готово: ${EXP_DIR}" >&2
