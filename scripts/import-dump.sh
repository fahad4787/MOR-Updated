#!/bin/bash
# Import the old MOR database dump into the local MySQL 8 container.
# Usage: scripts/import-dump.sh [path-to-dump]   (default: reference/mordb.sql)
# Writes progress to db/import.log. Replaces the current contents of the `mor` database.
set -euo pipefail
cd "$(dirname "$0")/.."

DUMP="${1:-reference/mordb.sql}"
C=mor-next-mysql-1
LOG=db/import.log
sql() { docker exec -i "$C" sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot "$@"' -- "$@"; }

echo "$(date '+%F %T') start: $DUMP ($(du -h "$DUMP" | cut -f1))" | tee "$LOG"

# Turning the redo log off makes a bulk load much faster. Local development only.
# If MySQL or Docker stops during the import, MySQL will refuse to start again
# ("killed when InnoDB redo logging was disabled"). Fix: `docker compose down -v && docker compose up -d`,
# then run this script again.
sql -e "ALTER INSTANCE DISABLE INNODB REDO_LOG;"
trap 'sql -e "ALTER INSTANCE ENABLE INNODB REDO_LOG;" || true' EXIT

sql -e "DROP DATABASE IF EXISTS mor; CREATE DATABASE mor CHARACTER SET utf8mb3 COLLATE utf8mb3_general_ci;
        GRANT ALL PRIVILEGES ON mor.* TO 'mor'@'%'; GRANT ALL PRIVILEGES ON mor.* TO 'mor'@'localhost';"

start=$(date +%s)
sql --default-character-set=utf8mb3 --max-allowed-packet=512M mor < "$DUMP" 2>>"$LOG"
end=$(date +%s)

sql -e "ALTER INSTANCE ENABLE INNODB REDO_LOG;"
trap - EXIT

# Changes on top of the old schema (new indexes, ...), in file-name order
for m in db/migrations/*.sql; do
  echo "$(date '+%F %T') applying $m" | tee -a "$LOG"
  sql mor < "$m"
done

tables=$(sql -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='mor';")
echo "$(date '+%F %T') done in $(( (end - start) / 60 )) min $(( (end - start) % 60 )) s; tables: $tables" | tee -a "$LOG"
echo "IMPORT_FINISHED" >> "$LOG"
