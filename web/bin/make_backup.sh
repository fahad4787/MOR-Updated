#!/bin/bash
# Replacement for the old server's /usr/local/mor/make_backup.sh (Settings -> Backups and the
# nightly auto backup in hourly_actions). Same arguments and output:
#   make_backup.sh BACKUP_DATE BACKUP_FOLDER [1 = leave out the calls_old table]
# Prints 0 and writes BACKUP_FOLDER/db_dump_BACKUP_DATE.sql.bz2 on success, prints 1 on error.
# Database connection comes from the same environment variables as the web app (DB_HOST, ...);
# the password is passed in MYSQL_PWD so it does not show in the process list.

BACKUP_DATE=$1
BACKUP_FOLDER=$2
LOG_FILE="$(dirname "$0")/../log/db_backup.log"

log() { echo "$(date -u '+%F %T') $*" >> "$LOG_FILE"; }

if [ -z "$BACKUP_DATE" ] || [ -z "$BACKUP_FOLDER" ] || [[ ! "$BACKUP_DATE" =~ ^[0-9]+$ ]]; then
  log "Arguments not passed"
  echo 1
  exit 1
fi

DB_HOST=${DB_HOST:-127.0.0.1}
DB_NAME=${DB_NAME:-mor}
DB_USER=${DB_USER:-mor}
IGNORE=(--ignore-table="$DB_NAME".backups)
if [ "$3" = "1" ]; then
  log "Table calls_old will be excluded"
  IGNORE+=(--ignore-table="$DB_NAME".calls_old)
fi

mkdir -p "$BACKUP_FOLDER" || { log "Cannot create $BACKUP_FOLDER"; echo 1; exit 1; }
FILE="$BACKUP_FOLDER/db_dump_$BACKUP_DATE.sql.bz2"
COMPRESS=bzip2
command -v pbzip2 > /dev/null && COMPRESS=pbzip2

set -o pipefail
# The web image has the MariaDB client; MySQL 8's own certificate is self-signed, so keep TLS but
# do not check the certificate (set MYSQLDUMP_SSL_OPTS to change, e.g. --ssl-ca=... in production).
SSL_OPTS=${MYSQLDUMP_SSL_OPTS---skip-ssl-verify-server-cert}
if MYSQL_PWD="$DB_PASSWORD" mysqldump $SSL_OPTS -h "$DB_HOST" -u "$DB_USER" --force --single-transaction \
     --routines --no-tablespaces "${IGNORE[@]}" "$DB_NAME" 2>> "$LOG_FILE" | $COMPRESS -9 > "$FILE" 2>> "$LOG_FILE"; then
  log "Backup successfully created: $FILE"
  echo 0
  exit 0
fi
rm -f "$FILE"
log "Backup FAILED"
echo 1
exit 1
