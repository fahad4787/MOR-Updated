#!/bin/bash
# Put a nightly backup back on the live server (compose.prod.yaml): database, voicemail, logo,
# invoice templates, HTTPS certificates. .env is not changed (a copy is inside the backup).
#   scripts/restore-server.sh            list the backups
#   scripts/restore-server.sh NAME       restore backup NAME (e.g. 2026-12-07_0330)
# Calls are stopped while it runs. First a backup of the current state is made ("before-restore"),
# so the restore itself can be undone with that one.
set -euo pipefail
cd "$(dirname "$0")/.."
dc() { docker compose -f compose.prod.yaml ${COMPOSE_ARGS:-} "$@"; }
if [ $# -eq 0 ]; then dc exec -T backup backup.sh list; exit; fi
NAME=$1
echo "This replaces the database and files with backup $NAME. Calls stop for a few minutes."
if [ "${YES:-}" != 1 ]; then read -r -p "Type RESTORE to go on: " a; [ "$a" = RESTORE ] || { echo "Nothing changed."; exit 1; }; fi
dc exec -T backup backup.sh now before-restore
SERVICES="caddy web engine firewall hoststats asterisk"
dc stop $SERVICES
if dc exec -T backup backup.sh restore "$NAME"; then ok=1; else ok=0; fi
dc exec -T memcached sh -c 'printf "flush_all\nquit\n" | nc 127.0.0.1 11211' >/dev/null 2>&1 || dc restart memcached
dc start $SERVICES
[ $ok = 1 ] && echo "Restored $NAME. Services started again." \
  || { echo "RESTORE FAILED (see above). To go back: scripts/restore-server.sh <the *_before-restore backup>"; exit 1; }
