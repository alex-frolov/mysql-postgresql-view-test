#!/bin/bash
# Общие функции для экспериментных скриптов.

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

sql_mysql() { docker compose exec -T -e MYSQL_PWD=root mysql mysql -uroot -N -s bench; }
sql_pg()    { docker compose exec -T postgres psql -U bench -d bench -qAt -v ON_ERROR_STOP=1; }

run_sql() { # <mysql|pg> [файл на stdin]
  case "$1" in
    mysql) sql_mysql ;;
    pg)    sql_pg ;;
  esac
}
