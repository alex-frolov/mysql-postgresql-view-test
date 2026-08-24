#!/bin/bash
# Usage: gen-seed.sh <mysql|pg> [orders=1000000] [extra_tables=1]
# Печатает seed-SQL на stdout. Формулы детерминированные, зависят только от n:
# строки 0..N-1 идентичны при любом N — масштабный ряд согласован.
# extra_tables=1 добавляет order_items и payments (медленно; для scale-ряда выключать).
set -euo pipefail

DIALECT="${1:?usage: gen-seed.sh <mysql|pg> [orders] [extra_tables]}"
N="${2:-1000000}"
EXTRA="${3:-1}"

[ "$N" -ge 1000 ] || { echo "ERROR: orders >= 1000" >&2; exit 1; }

emit_mysql() {
  local n="$1" extra="$2"
  # минимальное число цифр, покрывающее n
  local d=1 cap=10
  while [ "$cap" -lt "$n" ]; do d=$((d + 1)); cap=$((cap * 10)); done
  local from="" expr="0" mul=1 i=1
  while [ "$i" -le "$d" ]; do
    from="${from}digits d${i}"
    expr="${expr} + d${i}.i * ${mul}"
    [ "$i" -lt "$d" ] && from="${from}, "
    mul=$((mul * 10)); i=$((i + 1))
  done

  cat <<SQL
USE bench;

DROP TABLE IF EXISTS digits;
CREATE TABLE digits (i INT PRIMARY KEY) ENGINE = InnoDB;
INSERT INTO digits (i) VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);

INSERT INTO merchants (name, country)
SELECT CONCAT('Merchant ', m.n + 1), ELT(1 + (m.n % 4), 'RU', 'DE', 'US', 'KZ')
FROM (
  SELECT (${expr}) AS n FROM ${from}
) m WHERE m.n < 100
ORDER BY m.n;

INSERT INTO customers (email_hash, country, created_at)
SELECT MD5(c.n),
       ELT(1 + (c.n % 5), 'RU', 'DE', 'US', 'KZ', 'BY'),
       TIMESTAMPADD(SECOND, (c.n * 7919) % 55296000, '2025-08-01')
FROM (
  SELECT (${expr}) AS n FROM ${from}
) c WHERE c.n < 10000
ORDER BY c.n;

-- orders: ${n} строк
INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
SELECT
  1 + (t.n * 13) % 10000,
  1 + (t.n * 7) % 100,
  CASE WHEN p < 15 THEN 'new'
       WHEN p < 40 THEN 'paid'
       WHEN p < 60 THEN 'shipped'
       WHEN p < 90 THEN 'completed'
       WHEN p < 97 THEN 'cancelled'
       ELSE 'refunded' END,
  ROUND(10 + ((t.n * 31) % 50000) / 100, 2),
  ELT(1 + (t.n % 3), 'RUB', 'USD', 'EUR'),
  TIMESTAMPADD(SECOND, (t.n * 7919) % 55296000, '2025-09-01')
FROM (
  SELECT x.n, (x.n * 37) % 100 AS p FROM (
    SELECT (${expr}) AS n FROM ${from}
  ) x WHERE x.n < ${n}
) t
ORDER BY t.n;
SQL

  if [ "$extra" = "1" ]; then
    cat <<'SQL'

-- order_items: 1–3 позиции на заказ
INSERT INTO order_items (order_id, sku, qty, price)
SELECT o.id,
       CONCAT('SKU-', LPAD((o.id * 29 + e.i * 7) % 1000000, 6, '0')),
       1 + (o.id + e.i) % 5,
       ROUND(5 + ((o.id * e.i * 13) % 30000) / 100, 2)
FROM orders o
JOIN (SELECT 1 AS i UNION ALL SELECT 2 UNION ALL SELECT 3) e ON e.i <= 1 + o.id % 3;

-- payments: по одному на «финальные» статусы заказа
INSERT INTO payments (order_id, status, amount, provider, created_at)
SELECT o.id,
       CASE o.status
         WHEN 'paid'      THEN 'succeeded'
         WHEN 'shipped'   THEN 'succeeded'
         WHEN 'completed' THEN CASE WHEN (o.id * 11) % 100 < 97 THEN 'succeeded' ELSE 'refunded' END
         ELSE 'refunded'
       END,
       o.amount_total,
       ELT(1 + o.id % 4, 'acquirer-a', 'acquirer-b', 'wallet-x', 'sbp'),
       TIMESTAMPADD(SECOND, (o.id * 13) % 600, o.created_at)
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed', 'refunded');
SQL
  fi
  echo ""
  echo "DROP TABLE digits;"
}

emit_pg() {
  local n="$1" extra="$2"
  cat <<SQL
INSERT INTO merchants (name, country)
SELECT 'Merchant ' || (g + 1), (ARRAY['RU','DE','US','KZ'])[1 + g % 4]
FROM generate_series(0, 99) g;

INSERT INTO customers (email_hash, country, created_at)
SELECT md5(g::text),
       (ARRAY['RU','DE','US','KZ','BY'])[1 + g % 5],
       timestamp '2025-08-01' + ((g::bigint * 7919) % 55296000) * interval '1 second'
FROM generate_series(0, 9999) g;

-- orders: ${n} строк
INSERT INTO orders (customer_id, merchant_id, status, amount_total, currency, created_at)
SELECT
  1 + (g * 13) % 10000,
  1 + (g * 7) % 100,
  CASE WHEN p < 15 THEN 'new'
       WHEN p < 40 THEN 'paid'
       WHEN p < 60 THEN 'shipped'
       WHEN p < 90 THEN 'completed'
       WHEN p < 97 THEN 'cancelled'
       ELSE 'refunded' END,
  round(10 + ((g * 31) % 50000) / 100.0, 2),
  (ARRAY['RUB','USD','EUR'])[1 + g % 3],
  timestamp '2025-09-01' + ((g::bigint * 7919) % 55296000) * interval '1 second'
FROM (
  SELECT g, (g * 37) % 100 AS p FROM generate_series(0, ${n} - 1) g
) t;
SQL

  if [ "$extra" = "1" ]; then
    cat <<'SQL'

INSERT INTO order_items (order_id, sku, qty, price)
SELECT o.id,
       'SKU-' || lpad(((o.id * 29 + e.i * 7) % 1000000)::text, 6, '0'),
       1 + (o.id + e.i) % 5,
       round(5 + ((o.id * e.i * 13) % 30000) / 100.0, 2)
FROM orders o
CROSS JOIN (VALUES (1),(2),(3)) AS e(i)
WHERE e.i <= 1 + o.id % 3;

INSERT INTO payments (order_id, status, amount, provider, created_at)
SELECT o.id,
       CASE o.status
         WHEN 'paid'      THEN 'succeeded'
         WHEN 'shipped'   THEN 'succeeded'
         WHEN 'completed' THEN CASE WHEN (o.id * 11) % 100 < 97 THEN 'succeeded' ELSE 'refunded' END
         ELSE 'refunded'
       END,
       o.amount_total,
       (ARRAY['acquirer-a','acquirer-b','wallet-x','sbp'])[1 + o.id % 4],
       o.created_at + ((o.id * 13) % 600) * interval '1 second'
FROM orders o
WHERE o.status IN ('paid', 'shipped', 'completed', 'refunded');
SQL
  fi
}

case "$DIALECT" in
  mysql) emit_mysql "$N" "$EXTRA" ;;
  pg)    emit_pg "$N" "$EXTRA" ;;
  *) echo "ERROR: dialect must be mysql|pg" >&2; exit 1 ;;
esac
