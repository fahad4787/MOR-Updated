#!/bin/bash
# Replacement for the old server's /usr/local/mor/make_restore.sh (Settings -> Backups -> Restore).
# Same arguments and output:
#   make_restore.sh BACKUP_DATE BACKUP_FOLDER [-c]     (-c is passed by the web app and ignored, as before)
# Restores BACKUP_FOLDER/db_dump_BACKUP_DATE.sql.bz2 (or the old .sql.tar.gz) into the database.
# Prints 0 on success, 1 on error (the web app reads the last number); details go to log/db_backup.log.
#
# Same steps as before:
#   1. save the current database to BACKUP_FOLDER/restore/db_dump.sql.bz2 (the backups list is
#      left out, so it stays after a restore)
#   2. load the chosen backup
# Better than before:
#   - the backup file is checked before anything is changed (a broken file changes nothing)
#   - the file is decompressed on the fly, not written to disk next to the backup (disk space)
#   - if loading fails half-way, the copy saved in step 1 is loaded back automatically
#   - only one restore at a time
#   - the previous safety copy is only replaced when the new one is complete

BACKUP_DATE=$1
BACKUP_FOLDER=$2
LOG_FILE="$(dirname "$0")/../log/db_backup.log"

log() { echo "$(date -u '+%F %T') restore: $*" >> "$LOG_FILE"; }
fail() { log "$*"; echo 1; exit 1; }

if [ -z "$BACKUP_DATE" ] || [ -z "$BACKUP_FOLDER" ] || [[ ! "$BACKUP_DATE" =~ ^[0-9]+$ ]]; then
  fail "Arguments not passed"
fi

DB_HOST=${DB_HOST:-127.0.0.1}
DB_NAME=${DB_NAME:-mor}
DB_USER=${DB_USER:-mor}
export MYSQL_PWD="$DB_PASSWORD" # not on the command line, so it does not show in the process list
# MariaDB client in the web image; MySQL 8's own certificate is self-signed (see make_backup.sh).
SSL_OPTS=${MYSQLDUMP_SSL_OPTS---skip-ssl-verify-server-cert}
MYSQL=(mysql $SSL_OPTS -h "$DB_HOST" -u "$DB_USER" "$DB_NAME")

# Triggers, routines and views in a dump name their owner (DEFINER=`mor`@`localhost`, or root on the
# old server). MySQL 8 only lets an admin create objects for another owner, so the owner is left out
# and they are created for the web app's own database user. Only those few lines change.
strip_definer() {
  sed -e '/^\/\*!50003 CREATE\*\/ \/\*!50017 DEFINER=/s/\/\*!50017 DEFINER=[^*]*\*\/ //' \
      -e '/^CREATE DEFINER=/s/^CREATE DEFINER=[^ ]* /CREATE /' \
      -e '/^\/\*!50013 DEFINER=/s/DEFINER=[^ ]* //'
}

# One restore at a time.
exec 9> "$BACKUP_FOLDER/.restore.lock" 2>/dev/null || fail "Cannot write in $BACKUP_FOLDER"
flock -n 9 || fail "Another restore is running"

FILE="$BACKUP_FOLDER/db_dump_$BACKUP_DATE.sql.bz2"
UNPACK=(bzip2 -dc "$FILE")
TEST=(bzip2 -t "$FILE")
if [ ! -f "$FILE" ] && [ -f "$BACKUP_FOLDER/db_dump_$BACKUP_DATE.sql.tar.gz" ]; then
  FILE="$BACKUP_FOLDER/db_dump_$BACKUP_DATE.sql.tar.gz" # old backups
  UNPACK=(tar -xzOf "$FILE")
  TEST=(tar -tzf "$FILE")
fi
[ -f "$FILE" ] || fail "Backup file does not exist: $FILE"

start=$(date +%s)
log "Started: $FILE"
"${TEST[@]}" > /dev/null 2>> "$LOG_FILE" || fail "Backup file is damaged, nothing was changed: $FILE"

# 1. Save the current database.
mkdir -p "$BACKUP_FOLDER/restore" || fail "Cannot create $BACKUP_FOLDER/restore"
SAFE="$BACKUP_FOLDER/restore/db_dump.sql.bz2"
set -o pipefail
if ! mysqldump $SSL_OPTS -h "$DB_HOST" -u "$DB_USER" --force --single-transaction --routines --no-tablespaces \
     --ignore-table="$DB_NAME".backups "$DB_NAME" 2>> "$LOG_FILE" | bzip2 -1 > "$SAFE.part" 2>> "$LOG_FILE"; then
  rm -f "$SAFE.part"
  fail "Failed to save the current database before restoring, nothing was changed"
fi
mv -f "$SAFE.part" "$SAFE"
log "Current database saved to $SAFE ($(( $(date +%s) - start )) s)"

# 2. Load the backup.
if "${UNPACK[@]}" 2>> "$LOG_FILE" | strip_definer | "${MYSQL[@]}" 2>> "$LOG_FILE"; then
  log "Successfully imported backup $FILE ($(( $(date +%s) - start )) s)"
  echo 0
  exit 0
fi

log "Failed to import backup $FILE, loading back the database saved before the restore"
if bzip2 -dc "$SAFE" 2>> "$LOG_FILE" | strip_definer | "${MYSQL[@]}" 2>> "$LOG_FILE"; then
  log "Database put back as it was before the restore"
else
  log "ERROR: putting the database back failed too; restore it by hand from $SAFE"
fi
echo 1
exit 1
