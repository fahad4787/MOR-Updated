#!/usr/bin/env bash
# Writes the outgoing email account from .env into the system settings (Settings -> Emails, admin),
# replacing the old server's mailbox settings that come with every database import.
#   MOR_SMTP_SERVER, MOR_SMTP_PORT (587 or 465), MOR_SMTP_LOGIN, MOR_SMTP_FROM, MOR_SMTP_PASSWORD
# Run after every import (scripts/import-dump.sh), on this Mac and on the live server.
# Whether email is really sent depends on MOR_MAIL_MODE (file / test / smtp), see web/bin/sendEmail.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
# Live server (compose.prod.yaml, containers ringguru-*) or this Mac (mor-next-*).
if [ -z "${MYSQL_CONTAINER:-}" ] && docker ps --format '{{.Names}}' | grep -qx ringguru-mysql-1; then
  MYSQL_CONTAINER=ringguru-mysql-1; DCF=compose.prod.yaml
fi
C=${MYSQL_CONTAINER:-mor-next-mysql-1}; DCF=${DCF:-compose.yaml}
: "${MOR_SMTP_SERVER:?set in .env}" "${MOR_SMTP_PORT:?set in .env}" "${MOR_SMTP_LOGIN:?set in .env}" "${MOR_SMTP_FROM:?set in .env}"
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/\\\\/\\\\\\\\/g; s/'/''/g")"; }
set_conf() { # name value: update the admin's setting, or add it when missing
  printf "UPDATE conflines SET value = %s WHERE name = '%s' AND owner_id = 0;\n" "$(q "$2")" "$1"
  printf "INSERT INTO conflines (name, value, owner_id) SELECT '%s', %s, 0 FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM conflines WHERE name = '%s' AND owner_id = 0);\n" "$1" "$(q "$2")" "$1"
}
{
  set_conf Email_Smtp_Server "$MOR_SMTP_SERVER"
  set_conf Email_port "$MOR_SMTP_PORT"
  set_conf Email_Login "$MOR_SMTP_LOGIN"
  set_conf Email_from "$MOR_SMTP_FROM"
  set_conf Email_Sending_Enabled 1
  [ -n "${MOR_SMTP_PASSWORD:-}" ] && set_conf Email_Password "$MOR_SMTP_PASSWORD"
  echo "SELECT name, IF(name = 'Email_Password', IF(value = '', '(empty)', '[hidden]'), value) value FROM conflines
        WHERE owner_id = 0 AND name IN ('Email_Smtp_Server','Email_port','Email_Login','Email_from','Email_Sending_Enabled','Email_Password') ORDER BY name;"
} | docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$C" mysql -uroot mor -t
[ -n "${MOR_SMTP_PASSWORD:-}" ] || echo "MOR_SMTP_PASSWORD is empty in .env: the password was not changed (the old mailbox's password is still there until you set it)"
docker compose -f "$DCF" exec -T memcached sh -c 'echo flush_all | nc -q1 localhost 11211' >/dev/null 2>&1 || true # settings are cached
