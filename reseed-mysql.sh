#!/bin/bash
# Пересоздание данных в MySQL БЕЗ удаления тома (down -v не используется).
# ORDERS=1000000 EXTRA_TABLES=1 bash reseed-mysql.sh
set -euo pipefail
cd "$(dirname "$0")"

ORDERS="${ORDERS:-1000000}"
EXTRA="${EXTRA_TABLES:-1}"

MYSQL="docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot bench"

echo "== drop views =="
$MYSQL -e "DROP VIEW IF EXISTS v_recent_orders, v_top_merchants, v_merchant_totals, v_merchant_daily, v_orders;"

echo "== drop tables =="
$MYSQL -e "SET FOREIGN_KEY_CHECKS=0; DROP TABLE IF EXISTS agg_merchant_daily, write_counter, digits, payments, order_items, orders, customers, merchants; SET FOREIGN_KEY_CHECKS=1;"

echo "== schema =="
cat mysql/init/01-schema.sql | $MYSQL

echo "== seed (orders=${ORDERS}, extra=${EXTRA}) =="
bash seed/gen-seed.sh mysql "$ORDERS" "$EXTRA" | $MYSQL

echo "== indexes =="
cat mysql/init/03-indexes.sql | $MYSQL

echo "== views =="
cat mysql/init/04-views.sql | $MYSQL

echo "== agg table =="
cat mysql/init/07-agg-table.sql | $MYSQL

echo "== analyze =="
cat mysql/init/99-analyze.sql | $MYSQL

echo "Готово"
