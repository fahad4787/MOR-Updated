#!/bin/bash
# Exact row count for every table in the local `mor` database, largest first.
# Output: db/analysis/table_rows.tsv (table<TAB>rows)
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p db/analysis
sql() { docker exec -i mor-next-mysql-1 sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -N mor "$@"' -- "$@"; }

query=$(sql -e "SET SESSION group_concat_max_len = 1000000;
  SELECT GROUP_CONCAT(CONCAT('SELECT ''', table_name, ''' AS t, COUNT(*) AS n FROM \`', table_name, '\`') SEPARATOR ' UNION ALL ')
  FROM information_schema.tables WHERE table_schema='mor' AND table_type='BASE TABLE';")
sql -e "SELECT t, n FROM ($query) x ORDER BY n DESC;" > db/analysis/table_rows.tsv
wc -l < db/analysis/table_rows.tsv
