#!/bin/bash
# Nightly backup of the live server (compose.prod.yaml, service "backup").
#
#   backup.sh loop            wait for BACKUP_TIME every day, then back up (the container's normal job)
#   backup.sh now [label]     back up at once (label is added to the folder name)
#   backup.sh list            list the backups on this server
#   backup.sh restore NAME    put backup NAME back: database and files (use scripts/restore-server.sh,
#                             which stops the other services first)
#   backup.sh check           exit 0 if the last backup worked and is less than 26 hours old
#
# One folder per backup in /backups (BACKUP_DIR on the server), e.g. 2026-12-07_0330:
#   db.sql.gz       the whole database (all tables, triggers), taken without stopping calls
#   files.tar.gz    voicemail, uploaded logo, invoice templates, HTTPS certificates, .env
#   SHA256SUMS      checksums, to see that the files were not damaged later
# Backups older than BACKUP_KEEP_DAYS are deleted. With BACKUP_REMOTE set (an rclone place, e.g.
# "offsite:ringguru"), every backup is also copied there and kept BACKUP_REMOTE_KEEP_DAYS.
set -uo pipefail

DIR=/backups
DB=${DB_NAME:-mor}
TIME=${BACKUP_TIME:-03:30}
KEEP=${BACKUP_KEEP_DAYS:-14}
REMOTE=${BACKUP_REMOTE:-}
REMOTE_KEEP=${BACKUP_REMOTE_KEEP_DAYS:-30}
STATUS=$DIR/last-status
[ -z "${RCLONE_CONFIG:-}" ] || [ -f "$RCLONE_CONFIG" ] || touch "$RCLONE_CONFIG" 2>/dev/null  # no "not found" notes
export MYSQL_PWD=${MYSQL_ROOT_PASSWORD:?MYSQL_ROOT_PASSWORD missing}
# Folders put into files.tar.gz (mounted by compose.prod.yaml); missing ones are skipped.
FILES=(data/voicemail data/logos data/invoice-templates data/caddy-data data/env)

log() { echo "$(date '+%F %T') backup: $*"; }
fail() { log "FAILED: $*"; echo "failed $(date +%s) $*" > "$STATUS"; return 1; }

backup() {
  local name tmp size need free
  name=$(date +%F_%H%M)${1:+_$1}
  tmp=$DIR/.incomplete_$name
  mkdir -p "$DIR"
  # Enough room? Need about twice the last backup (or 1 GB for the first one).
  size=$(du -sk "$(ls -d "$DIR"/20* 2>/dev/null | tail -1)" 2>/dev/null | cut -f1)
  need=$(( ${size:-524288} * 2 )); free=$(df -Pk "$DIR" | awk 'NR==2{print $4}')
  [ "$free" -gt "$need" ] || { fail "only $((free/1024)) MB free in the backup folder, need $((need/1024)) MB"; return 1; }

  rm -rf "$tmp"; mkdir -p "$tmp"
  log "start $name"
  # --single-transaction: a consistent copy of all (InnoDB) tables while calls go on, no locks.
  if ! mysqldump -h "${DB_HOST:-mysql}" -uroot --single-transaction --quick --routines --triggers \
       --events --hex-blob --no-tablespaces --set-gtid-purged=OFF --databases "$DB" \
       2> "$tmp/db.err" | gzip -6 > "$tmp/db.sql.gz"; then
    fail "database dump: $(head -c 300 "$tmp/db.err")"; rm -rf "$tmp"; return 1
  fi
  rm -f "$tmp/db.err"
  # A finished dump ends with "-- Dump completed"; a cut-off one does not.
  gunzip -c "$tmp/db.sql.gz" | tail -c 200 | grep -q "Dump completed" \
    || { fail "database dump is incomplete"; rm -rf "$tmp"; return 1; }

  local present=()
  for f in "${FILES[@]}"; do [ -e "/$f" ] && present+=("$f"); done
  tar -C / -czf "$tmp/files.tar.gz" -T /dev/null "${present[@]}" 2> "$tmp/tar.err" \
    || { fail "files: $(head -c 300 "$tmp/tar.err")"; rm -rf "$tmp"; return 1; }
  rm -f "$tmp/tar.err"
  gzip -t "$tmp/db.sql.gz" && gzip -t "$tmp/files.tar.gz" \
    || { fail "backup files are damaged"; rm -rf "$tmp"; return 1; }
  (cd "$tmp" && sha256sum db.sql.gz files.tar.gz > SHA256SUMS)
  mv "$tmp" "$DIR/$name"
  log "done $name: database $(du -h "$DIR/$name/db.sql.gz" | cut -f1), files $(du -h "$DIR/$name/files.tar.gz" | cut -f1)"

  # Old backups: delete after KEEP days, but always keep the newest 3.
  ls -d "$DIR"/20* 2>/dev/null | head -n -3 | while read -r d; do
    [ -n "$(find "$d" -maxdepth 0 -mtime +"$((KEEP - 1))")" ] && { log "delete old $(basename "$d")"; rm -rf "$d"; }
  done
  find "$DIR" -maxdepth 1 -name '.incomplete_*' -mmin +1440 -exec rm -rf {} +

  if [ -n "$REMOTE" ]; then
    log "copy to $REMOTE"
    rclone copy "$DIR/$name" "$REMOTE/$name" 2> "$DIR/.rclone.err" \
      || { fail "copy to $REMOTE: $(tail -c 300 "$DIR/.rclone.err")"; return 1; }
    # Only "copy" and age-based delete, never "sync": a lost local disk must not empty the outside copy.
    rclone delete "$REMOTE" --min-age "${REMOTE_KEEP}d" 2>/dev/null
    rclone rmdirs "$REMOTE" --leave-root 2>/dev/null
    rm -f "$DIR/.rclone.err"; log "copied to $REMOTE"
  fi
  echo "ok $(date +%s) $name" > "$STATUS"
}

restore() {
  local name=${1:?which backup? see: backup.sh list} d
  d=$DIR/$name
  if [ ! -d "$d" ] && [ -n "$REMOTE" ]; then
    log "not on this server, fetching from $REMOTE"; rclone copy "$REMOTE/$name" "$d" || return 1
  fi
  [ -f "$d/db.sql.gz" ] || { log "no backup $name"; return 1; }
  (cd "$d" && sha256sum -c --quiet SHA256SUMS) || { log "backup $name is damaged; nothing changed"; return 1; }
  log "restoring database from $name"
  # The dump drops and re-creates each table; drop the database first so no newer table stays.
  mysql -h "${DB_HOST:-mysql}" -uroot -e "DROP DATABASE IF EXISTS \`$DB\`" || return 1
  gunzip -c "$d/db.sql.gz" | mysql -h "${DB_HOST:-mysql}" -uroot || { log "database load FAILED"; return 1; }
  log "restoring files from $name"
  for f in "${FILES[@]}"; do
    [ "$f" = data/env ] && continue          # .env is never overwritten; it is in the backup if needed
    tar -tzf "$d/files.tar.gz" "$f" >/dev/null 2>&1 || continue
    find "/$f" -mindepth 1 -delete 2>/dev/null
    tar -C / -xzpf "$d/files.tar.gz" "$f" || { log "files $f FAILED"; return 1; }
  done
  log "restore of $name done"
}

seconds_until() {   # seconds until the next HH:MM (server time zone TZ)
  local now target
  now=$(date +%s); target=$(date -d "today $1" +%s)
  [ "$target" -gt "$now" ] || target=$(date -d "tomorrow $1" +%s)
  echo $((target - now))
}

case "${1:-loop}" in
  loop)
    [ -f "$STATUS" ] || echo "waiting $(date +%s) no backup yet" > "$STATUS"
    log "daily at $TIME ($(date +%Z)), keep $KEEP days${REMOTE:+, copy to $REMOTE}"
    while true; do
      s=$(seconds_until "$TIME"); log "next backup in $((s / 3600)) h $((s % 3600 / 60)) min"
      sleep "$s"; backup || true; sleep 61
    done ;;
  now) backup "${2:-}" ;;
  list)
    for d in "$DIR"/20*; do [ -d "$d" ] && echo "$(basename "$d")  $(du -sh "$d" | cut -f1)"; done
    [ -f "$STATUS" ] && echo "last: $(cut -d' ' -f1,3- "$STATUS")"
    if [ -n "$REMOTE" ]; then echo "on $REMOTE:"; rclone lsf --dirs-only "$REMOTE"; fi ;;
  restore) restore "${2:-}" ;;
  check)
    read -r st at _ < "$STATUS" 2>/dev/null || exit 1
    [ "$st" = ok ] || [ "$st" = waiting ] || exit 1
    [ $(( $(date +%s) - at )) -lt 93600 ] ;;
  *) sed -n '3,9p' "$0"; exit 2 ;;
esac
