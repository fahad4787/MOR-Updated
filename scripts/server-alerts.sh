#!/bin/bash
# Alerts for the live server: an email when something is wrong, and one when it is fine again.
# Run on the server in the project folder (as root):
#
#   sudo scripts/server-alerts.sh on      check every 5 minutes from now on (cron); also after a reboot
#   sudo scripts/server-alerts.sh off     stop checking
#   sudo scripts/server-alerts.sh test    send a test alert now, to see that the email arrives
#   sudo scripts/server-alerts.sh check   check once (what cron runs), prints what it found
#   sudo scripts/server-alerts.sh status  show the problems seen at the last check
#
# What it checks:
#   disk     the server disk or the backup folder is fuller than ALERT_DISK_PERCENT (default 85 %)
#   parts    a part of the system (database, web, Asterisk, call engine, ...) has stopped or is unhealthy
#   web      the login page does not answer
#   backup   the last nightly backup failed, or there was no backup in the last 26 hours
# A problem must be seen at 2 checks in a row (about 10 min) before an email goes out, so a short
# restart does not wake anybody. While a problem lasts, the email is repeated every ALERT_REPEAT_HOURS
# (default 12). Settings in .env: ALERT_EMAIL (one or more addresses, comma separated), and optional
# ALERT_DISK_PERCENT, ALERT_REPEAT_HOURS. Emails go out like all others (MOR_MAIL_MODE, MOR_SMTP_*):
# with MOR_MAIL_MODE=file they are saved in ALERT_STATE_DIR/mail instead of sent.
# Log: /var/log/ringguru-alerts.log (when run by cron).
set -uo pipefail
cd "$(dirname "$0")/.."
DIR=$PWD
set -a; . ./.env; set +a
DC=(docker compose -f compose.prod.yaml)
STATE_DIR=${ALERT_STATE_DIR:-/var/lib/ringguru-alerts}
DISK_MAX=${ALERT_DISK_PERCENT:-85}
REPEAT=$(( ${ALERT_REPEAT_HOURS:-12} * 3600 ))
BACKUPS=${BACKUP_DIR:-/var/backups/ringguru}
HOST=$(hostname 2>/dev/null || echo server)
NAME=${PRODUCT_NAME:-Ring.Guru}
CRON=/etc/cron.d/ringguru-alerts

say() { echo "$(date '+%F %T') alerts: $*"; }

# Sends one email (subject, body) with the Asterisk image's mail program, so the same mail rules
# and account are used as for voicemail emails. Works even when the Asterisk part itself is down.
send() {
  local to=${ALERT_EMAIL:-} img
  if [ -z "$to" ]; then say "no ALERT_EMAIL in .env: not emailed: $1"; return 1; fi
  img=$("${DC[@]}" config --images 2>/dev/null | grep -m1 asterisk)
  mkdir -p "$STATE_DIR/mail"
  { printf 'From: %s alerts <%s>\nTo: %s\nSubject: [%s] %s\nDate: %s\nContent-Type: text/plain; charset=UTF-8\n\n' \
      "$NAME" "${MOR_SMTP_FROM:-${MOR_SMTP_LOGIN:-alerts@localhost}}" "$to" "$NAME" "$1" "$(date -R 2>/dev/null || date)"
    printf '%s\n\n-- \n%s server %s, %s\nSent by scripts/server-alerts.sh (docs/INSTALL.md, section 6).\n' \
      "$2" "$NAME" "$HOST" "$(date '+%F %T %Z')"
  } | docker run --rm -i --network host --entrypoint /usr/local/bin/mor-sendmail \
        -e MOR_MAIL_MODE -e MOR_MAIL_TEST_TO -e MOR_SMTP_SERVER -e MOR_SMTP_PORT -e MOR_SMTP_LOGIN \
        -e MOR_SMTP_FROM -e MOR_SMTP_PASSWORD -e MOR_MAIL_KIND=alert -e MOR_MAIL_DIR=/mail \
        -v "$STATE_DIR/mail:/mail" "$img" 2>&1 | sed 's/^/  /'
  local rc=${PIPESTATUS[1]}
  [ "$rc" = 0 ] && say "emailed $to: $1" || say "email FAILED ($rc): $1"
  return "$rc"
}

# Prints one line per problem: "key<TAB>text". Keys stay the same while a problem lasts.
problems() {
  local pct mount line svc state health want st at msg code
  # The server disk and the backup folder's disk (often the same one: then reported once).
  for mount in / "$BACKUPS"; do
    [ -d "$mount" ] && df -Pk "$mount" | awk 'NR==2{gsub("%","",$5); print $6, $5, $4}'
  done | sort -u | while read -r mount pct free; do
    [ "${pct:-0}" -ge "$DISK_MAX" ] && printf 'disk:%s\tDisk almost full: %s is %s%% full (alert from %s%%), %s MB free.\n' \
      "$mount" "$mount" "$pct" "$DISK_MAX" "$(( free / 1024 ))"
  done

  want=$("${DC[@]}" config --services 2>/dev/null)
  st=$("${DC[@]}" ps -a --format '{{.Service}} {{.State}} {{.Health}}' 2>/dev/null)
  for svc in $want; do
    line=$(echo "$st" | awk -v s="$svc" '$1==s')
    state=$(echo "$line" | awk '{print $2}'); health=$(echo "$line" | awk '{print $3}')
    if [ -z "$line" ]; then printf 'part:%s\tPart "%s" is not there (not started).\n' "$svc" "$svc"
    elif [ "$state" != running ]; then printf 'part:%s\tPart "%s" has stopped (%s).\n' "$svc" "$svc" "$state"
    elif [ "$health" = unhealthy ]; then printf 'part:%s\tPart "%s" is running but unhealthy.\n' "$svc" "$svc"
    fi
  done

  if [ -n "${MOR_WEB_HOST:-}" ]; then
    code=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 15 \
      --resolve "$MOR_WEB_HOST:${HTTPS_PORT:-443}:127.0.0.1" "https://$MOR_WEB_HOST:${HTTPS_PORT:-443}/callc/login" || true)
    [ "$code" = 200 ] || printf 'web\tThe login page https://%s does not answer (HTTP %s).\n' "$MOR_WEB_HOST" "${code:-none}"
  fi

  if read -r st at msg < "$BACKUPS/last-status" 2>/dev/null; then
    if [ "$st" = failed ]; then printf 'backup\tThe last backup FAILED: %s\n' "$msg"
    elif [ $(( $(date +%s) - at )) -gt 93600 ]; then
      if [ "$st" = ok ]; then printf 'backup\tNo backup in the last 26 hours (last one: %s).\n' "$msg"
      else printf 'backup\tNo backup made yet, 26 hours after the start.\n'; fi
    fi
  elif "${DC[@]}" config --services 2>/dev/null | grep -cx backup >/dev/null; then
    printf 'backup\tNo backup status found in %s.\n' "$BACKUPS"
  fi
}

check() {
  mkdir -p "$STATE_DIR"
  local now old new k text n sent first newmsg="" gone="" all="" due=0
  now=$(date +%s); old=$STATE_DIR/state; new=$STATE_DIR/state.new
  touch "$old"; : > "$new"
  # state lines: key <TAB> times seen <TAB> last emailed (0 = not yet) <TAB> text
  while IFS=$'\t' read -r k text; do
    [ -n "$k" ] || continue
    n=$(awk -F'\t' -v k="$k" '$1==k{print $2}' "$old"); sent=$(awk -F'\t' -v k="$k" '$1==k{print $3}' "$old")
    n=$(( ${n:-0} + 1 )); sent=${sent:-0}
    if [ "$n" -ge 2 ]; then
      all="$all- $text"$'\n'
      if [ "$sent" = 0 ]; then newmsg="$newmsg- $text"$'\n'; due=1
      elif [ $(( now - sent )) -ge "$REPEAT" ]; then due=1; fi
    fi
    printf '%s\t%s\t%s\t%s\n' "$k" "$n" "$sent" "$text" >> "$new"
    say "problem ($n): $text"
  done < <(problems)

  # Problems that were emailed and are gone now.
  while IFS=$'\t' read -r k n sent text; do
    [ "${sent:-0}" != 0 ] && ! awk -F'\t' -v k="$k" '$1==k{f=1} END{exit !f}' "$new" && gone="$gone- $text"$'\n'
  done < "$old"

  if [ "$due" = 1 ]; then
    first=${newmsg:-$all}
    body="Something needs a look on the $NAME server:"$'\n\n'"$all"
    [ -n "$gone" ] && body="$body"$'\n'"Fixed since the last email:"$'\n'"$gone"
    body="$body"$'\n'"What to do: docs/INSTALL.md, section 6 (Alerts)."
    if send "PROBLEM: $(echo "$first" | head -1 | sed 's/^- //' | cut -c1-90)" "$body"; then
      awk -F'\t' -v OFS='\t' -v t="$now" '$2>=2{$3=t} {print}' "$new" > "$new.2" && mv "$new.2" "$new"
    fi
  elif [ -n "$gone" ]; then
    if [ -z "$all" ]; then send "OK again: all checks pass" "Fixed:"$'\n'"$gone"$'\n'"All checks pass now."
    else send "Partly fixed" "Fixed:"$'\n'"$gone"$'\n'"Still wrong:"$'\n'"$all"; fi
  fi
  mv "$new" "$old"
  [ -s "$old" ] || say "all checks pass"
}

case "${1:-check}" in
  check) check ;;
  status)
    if [ -s "$STATE_DIR/state" ]; then cut -f4 "$STATE_DIR/state"; else echo "No problems at the last check."; fi
    [ -f "$CRON" ] && echo "Checking every 5 minutes: on" || echo "Checking every 5 minutes: OFF (sudo $0 on)" ;;
  test)
    send "Test alert" "This is a test. When something is wrong on the server (disk full, a part stopped, the web page not answering, a backup failed), an email like this one is sent."$'\n'"No action needed." \
      && echo "Test alert sent to ${ALERT_EMAIL:-?} (mail mode: ${MOR_MAIL_MODE:-file}; with \"file\" it is saved in $STATE_DIR/mail)." ;;
  on)
    [ "$(id -u)" = 0 ] || { echo "run as root: sudo $0 on"; exit 1; }
    [ -n "${ALERT_EMAIL:-}" ] || echo "Note: ALERT_EMAIL is not set in .env yet: problems are only written to the log until it is."
    printf '# Ring.Guru alerts (scripts/server-alerts.sh), every 5 minutes\nSHELL=/bin/bash\n*/5 * * * * root %s/scripts/server-alerts.sh check >> /var/log/ringguru-alerts.log 2>&1\n' "$DIR" > "$CRON"
    chmod 644 "$CRON"
    echo "Alerts on: checked every 5 minutes. Log: /var/log/ringguru-alerts.log. Try: sudo $0 test" ;;
  off)
    rm -f "$CRON"; echo "Alerts off." ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
