#!/bin/bash
# Makes db/fresh/fresh-install.sql.gz: the empty database for a new live server (owner, 2026-12-07:
# the live system starts empty). Structure (all tables and indexes) comes from the development
# database `mor`; data is only the built-in lists, basic settings and one admin (db/fresh/build.sql).
# Run on this Mac after any change to the structure (a new db/migrations file).
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
C=mor-next-mysql-1
my() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$C" mysql -uroot "$@"; }
dump() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$C" mysqldump -uroot "$@"; }
OUT=db/fresh/fresh-install.sql.gz

echo "1. Structure"
my -e "DROP DATABASE IF EXISTS mor_fresh_build; CREATE DATABASE mor_fresh_build CHARACTER SET utf8mb3 COLLATE utf8mb3_general_ci"
dump --no-data --routines --triggers --events --skip-comments --set-gtid-purged=OFF mor \
  | sed -E 's/ AUTO_INCREMENT=[0-9]+//' | my mor_fresh_build

echo "2. Built-in lists, settings, admin"
my < db/fresh/build.sql

echo "3. Checks"
# Nothing of the old company may be left (names, web address, mail box).
leaks=$(dump --no-create-info --skip-comments --set-gtid-purged=OFF mor_fresh_build \
  | grep -aoiE 'kolmisoft|teleform|genie|switch\.teleform[a-z.]*|titan\.email' | sort | uniq -c || true)
[ -z "$leaks" ] || { echo "STOP: old company details found:"; echo "$leaks"; exit 1; }
# Customer tables must be empty.
for t in users devices providers dids rates tariffs payments invoices calls voicemail_boxes addresses; do
  n=$(my -N mor_fresh_build -e "SELECT COUNT(*) FROM \`$t\`")
  echo "   $t: $n rows"
done
tables=$(my -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='mor_fresh_build'")
idx_new=$(my -N -e "SELECT COUNT(DISTINCT table_name,index_name) FROM information_schema.statistics WHERE table_schema='mor_fresh_build'")
idx_dev=$(my -N -e "SELECT COUNT(DISTINCT table_name,index_name) FROM information_schema.statistics WHERE table_schema='mor'")
echo "   tables: $tables, indexes: $idx_new (development database: $idx_dev)"
[ "$idx_new" = "$idx_dev" ] || { echo "STOP: index count differs"; exit 1; }

echo "4. Saving $OUT"
dump --routines --triggers --events --skip-comments --set-gtid-purged=OFF --single-transaction mor_fresh_build | gzip -9 > "$OUT"
my -e "DROP DATABASE mor_fresh_build"
ls -lh "$OUT"
