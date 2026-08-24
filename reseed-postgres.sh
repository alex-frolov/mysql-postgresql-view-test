#!/bin/bash
# Пересоздание данных в PostgreSQL БЕЗ удаления тома (down -v не используется).
# ORDERS=1000000 EXTRA_TABLES=1 bash reseed-postgres.sh
set -euo pipefail
cd "$(dirname "$0")"

ORDERS="${ORDERS:-1000000}"
EXTRA="${EXTRA_TABLES:-1}"

PSQL="docker compose exec -T postgres psql -U bench -d bench -v ON_ERROR_STOP=1 -qAt"

echo "== drop objects =="
$PSQL <<'SQL'
DROP MATERIALIZED VIEW IF EXISTS mv_merchant_daily;
DROP VIEW IF EXISTS v_recent_orders, v_top_merchants, v_merchant_totals, v_merchant_daily, v_orders;
DROP TABLE IF EXISTS agg_merchant_daily, write_counter, digits, payments, order_items, orders, customers, merchants CASCADE;
SQL

echo "== schema =="
cat postgres/init/01-schema.sql | $PSQL

echo "== seed (orders=${ORDERS}, extra=${EXTRA}) =="
bash seed/gen-seed.sh pg "$ORDERS" "$EXTRA" | $PSQL

echo "== indexes =="
cat postgres/init/03-indexes.sql | $PSQL

echo "== views =="
cat postgres/init/04-views.sql | $PSQL

echo "== matviews =="
cat postgres/init/05-matviews.sql | $PSQL

echo "== extensions =="
cat postgres/init/06-extensions.sql | $PSQL

echo "== agg table =="
cat postgres/init/07-agg-table.sql | $PSQL

echo "== analyze =="
cat postgres/init/99-analyze.sql | $PSQL

echo "Готово"
