#!/usr/bin/env bash
# Logs in to the local web app as admin (password from .env) and times the main pages.
# Usage: scripts/smoke-pages.sh [path ...]
set -uo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
BASE=${BASE:-http://localhost:3000}
J=$(mktemp); trap 'rm -f $J' EXIT
tok=$(curl -s -c $J -b $J $BASE/callc/login | grep -o 'name="authenticity_token" value="[^"]*"' | head -1 | sed 's/.*value="//;s/"$//')
curl -s -c $J -b $J -o /dev/null -w "login: %{http_code} -> %{redirect_url}\n" --data-urlencode "authenticity_token=$tok" \
  --data-urlencode "login[username]=admin" --data-urlencode "login[psw]=$MOR_TEST_ADMIN_PASSWORD" $BASE/callc/try_to_login
pages=("$@"); [ ${#pages[@]} -eq 0 ] && pages=(callc/main users/list devices/devices_all tariffs/list stats/last_calls)
for p in "${pages[@]}"; do curl -g -s -c $J -b $J -o /dev/null -w "$p: %{http_code} %{time_total}s %{redirect_url}\n" "$BASE/$p"; done
