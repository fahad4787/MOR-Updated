#!/bin/bash
# Installs Ring.Guru on a fresh Ubuntu 24.04 server, or updates it (run as root in the project folder,
# after scripts/copy-to-server.sh). Safe to run again: it keeps .env and never touches a database
# that already has data, so running it after copying new files is also how an update is done.
#
#   sudo scripts/server-install.sh
#
# What it does, in order:
#   1. system    Docker from Docker's own package source; Docker setting userland-proxy=false (real
#                visitor addresses); folder for backups
#   2. env       .env: asks for the web address and the server's public IP, makes all passwords
#                (random; an existing .env is kept, only missing values are added)
#   3. stack     builds the images (first time 15-30 min: Asterisk is compiled) and starts MySQL
#   4. db        empty database with the first admin, only if the database is still empty
#   5. start     starts everything and waits until all parts are healthy
#   6. firewall  offers to switch on the server firewall (scripts/server-firewall.sh)
#   7. alerts    checks every 5 minutes and emails ALERT_EMAIL when something is wrong (scripts/server-alerts.sh)
# Answers can be given ahead (no questions asked): MOR_WEB_HOST, SIP_PUBLIC_ADDRESS, ALERT_EMAIL,
# ADMIN_PASSWORD (else made up and shown once), FIREWALL=on|skip. STEPS="env stack db start" runs only some steps.
set -euo pipefail
cd "$(dirname "$0")/.."
STEPS=${STEPS:-system env stack db start firewall alerts}
DC=(docker compose -f compose.prod.yaml)
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die()  { echo "STOP: $*" >&2; exit 1; }
step() { case " $STEPS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
tty_in() { [ -t 0 ] && [ "${YES:-}" != 1 ]; }
rand() { openssl rand -hex "${1:-24}"; }
envget() { [ -f .env ] && sed -n "s/^$1=//p" .env | tail -1 || true; }

if step system || step firewall || step alerts; then [ "$(id -u)" = 0 ] || die "run as root: sudo $0"; fi
[ -f compose.prod.yaml ] && [ -f db/fresh/fresh-install.sql.gz ] \
  || die "project files incomplete; copy them with scripts/copy-to-server.sh from the Mac"

# 1. system ---------------------------------------------------------------------------------------
if step system; then
  say "1. System"
  . /etc/os-release
  [ "${ID:-}" = ubuntu ] && [ "${VERSION_ID:-}" = 24.04 ] || echo "Note: made for Ubuntu 24.04, this is ${PRETTY_NAME:-unknown}"
  free_gb=$(df -Pk . | awk 'NR==2{print int($4/1048576)}')
  [ "$free_gb" -ge 15 ] || die "only $free_gb GB free here; need at least 15 GB (images, database, backups)"
  if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    echo "Installing Docker (from download.docker.com, Docker's own packages)"
    apt-get update -qq
    apt-get install -y -qq ca-certificates curl openssl >/dev/null
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME:-noble} stable" \
      > /etc/apt/sources.list.d/docker.list
    apt-get update -qq
    apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin >/dev/null
  fi
  command -v openssl >/dev/null || apt-get install -y -qq openssl >/dev/null
  echo "Docker: $(docker --version | cut -d, -f1), $(docker compose version --short)"
  # Without this the web app and firewall see Docker's address instead of the visitor's.
  dj=/etc/docker/daemon.json
  if ! grep -q '"userland-proxy"' "$dj" 2>/dev/null; then
    if [ ! -s "$dj" ]; then mkdir -p /etc/docker; echo '{ "userland-proxy": false }' > "$dj"
    elif command -v python3 >/dev/null; then
      python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["userland-proxy"]=False; json.dump(d,open(p,"w"),indent=2)' "$dj"
    else die "$dj exists: add \"userland-proxy\": false to it yourself, then run this again"; fi
    echo "Docker setting userland-proxy=false"
    if command -v systemctl >/dev/null && systemctl is-active -q docker 2>/dev/null; then systemctl restart docker
    elif pgrep -x dockerd >/dev/null; then echo "Restart Docker to use it (no systemd here)"; fi
  fi
  if command -v systemctl >/dev/null; then systemctl enable -q --now docker 2>/dev/null || true; fi
fi

# 2. env --------------------------------------------------------------------------------------------
if step env; then
  say "2. Settings (.env)"
  [ -f .env ] && echo "Keeping the existing .env; only missing values are added." || { : > .env; echo "New .env"; }
  chmod 600 .env
  add() { echo "$1=$2" >> .env; echo "  $1 added"; }
  ask() {  # name question default -> value (from the environment, the person, or the default)
    local v=${!1:-}
    if [ -z "$v" ] && tty_in; then read -r -p "$2 [$3]: " v; fi
    echo "${v:-$3}"
  }
  if [ -z "$(envget MOR_WEB_HOST)" ]; then
    h=$(ask MOR_WEB_HOST "Web address for the app (DNS must point at this server), e.g. billing.example.com" "")
    [ -n "$h" ] || die "MOR_WEB_HOST is needed (the web address)"
    add MOR_WEB_HOST "$h"
  fi
  if [ -z "$(envget SIP_PUBLIC_ADDRESS)" ]; then
    guess=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src") print $(i+1)}' || true)
    [ -n "$guess" ] || guess=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
    case $guess in 10.*|192.168.*|172.1[6-9].*|172.2?.*|172.3[01].*)
      echo "Note: this server's own address $guess is private (behind NAT). Give the PUBLIC IP phones connect to."
      tty_in || die "set SIP_PUBLIC_ADDRESS=<public IP> (this server's own address $guess is private)" ;;
    esac
    ip=$(ask SIP_PUBLIC_ADDRESS "Public IP address of this server (phones and providers connect to it)" "$guess")
    [ -n "$ip" ] || die "SIP_PUBLIC_ADDRESS is needed (public IP of this server)"
    add SIP_PUBLIC_ADDRESS "$ip"
  fi
  if ! grep -q '^ALERT_EMAIL=' .env; then
    a=$(ask ALERT_EMAIL "Email address for alerts (disk full, a part stopped, backup failed); empty = later" "")
    add ALERT_EMAIL "$a"
  fi
  for k in MYSQL_ROOT_PASSWORD MYSQL_PASSWORD AMI_SECRET; do [ -n "$(envget $k)" ] || add $k "$(rand 24)"; done
  [ -n "$(envget SECRET_KEY_BASE)" ] || add SECRET_KEY_BASE "$(rand 64)"
  # Email: saved, not sent, until the email account is set up (docs/INSTALL.md, section 5).
  [ -n "$(envget MOR_MAIL_MODE)" ] || add MOR_MAIL_MODE file
  grep -q '^# Optional' .env || cat >> .env <<'EOF'
# Optional settings (docs/INSTALL.md): remove the # and fill in.
# SSH_ALLOW_FROM=203.0.113.5, 198.51.100.0/24
# BACKUP_REMOTE=offsite:ringguru
# MOR_SMTP_SERVER=smtp.gmail.com
# MOR_SMTP_PORT=587
# MOR_SMTP_LOGIN=
# MOR_SMTP_FROM=
# MOR_SMTP_PASSWORD=
# VOICEMAIL_FROM_EMAIL=
EOF
  echo ".env is ready (only root can read it; it is also in the nightly backup)."
fi

set -a; . ./.env; set +a
mkdir -p "${BACKUP_DIR:-/var/backups/ringguru}" 2>/dev/null || true

# 3. stack ------------------------------------------------------------------------------------------
if step stack; then
  say "3. Building and starting the database (first time 15-30 min)"
  "${DC[@]}" build
  "${DC[@]}" up -d mysql
  echo -n "Waiting for MySQL"
  for _ in $(seq 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$("${DC[@]}" ps -q mysql)" 2>/dev/null)" = healthy ] && break
    echo -n .; sleep 5
  done; echo
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$("${DC[@]}" ps -q mysql)")" = healthy ] || die "MySQL did not start: ${DC[*]} logs mysql"
fi

# 4. db ---------------------------------------------------------------------------------------------
shown_pw=""
if step db; then
  say "4. Database"
  my=$(docker inspect -f '{{.Name}}' "$("${DC[@]}" ps -q mysql)" | tr -d /)
  n=$(docker exec -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$my" mysql -uroot -N -e \
      "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME:-mor}'")
  if [ "$n" != 0 ]; then
    echo "Database already has $n tables: kept as it is (nothing loaded)."
  else
    if [ -z "${ADMIN_PASSWORD:-}" ]; then ADMIN_PASSWORD=$(openssl rand -base64 18 | tr -d '/+='); shown_pw=$ADMIN_PASSWORD; fi
    ADMIN_PASSWORD=$ADMIN_PASSWORD MYSQL_CONTAINER=$my db/fresh/install.sh "${DB_NAME:-mor}"
  fi
fi

# 5. start ------------------------------------------------------------------------------------------
if step start; then
  say "5. Starting everything"
  "${DC[@]}" up -d --remove-orphans
  echo -n "Waiting until all parts are healthy"
  ok=0
  for _ in $(seq 60); do
    st=$("${DC[@]}" ps -a --format '{{.Service}} {{.State}} {{.Health}}')
    # The backup's health check first runs after 10 min: running is enough for it here.
    bad=$(echo "$st" | awk '$2!="running" || ($3!="" && $3!="healthy" && $1!="backup")')
    [ -z "$bad" ] && { ok=1; break; }
    echo -n .; sleep 5
  done; echo
  "${DC[@]}" ps --format 'table {{.Service}}\t{{.Status}}'
  [ $ok = 1 ] || die "not all parts are healthy after 5 min (above); see: ${DC[*]} logs <part>"
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
         "http://127.0.0.1:${HTTP_PORT:-80}/callc/login" -H "Host: $MOR_WEB_HOST" || true)
  echo "Web answers on port ${HTTP_PORT:-80} (HTTP $code, a 308 means it sends visitors on to https)."
fi

# 6. firewall ---------------------------------------------------------------------------------------
if step firewall; then
  say "6. Server firewall"
  if nft list table inet ringguru_host >/dev/null 2>&1; then
    echo "Already on; loading the current settings again."; YES=1 scripts/server-firewall.sh on >/dev/null
  else
    fw=${FIREWALL:-}
    if [ -z "$fw" ] && tty_in; then
      read -r -p "Switch on the server firewall now (only SSH, web, SIP, call audio open)? yes/no [yes]: " fw
      [ "${fw:-yes}" = yes ] && fw=on
    fi
    if [ "$fw" = on ]; then scripts/server-firewall.sh on
    else echo "Skipped. Later: sudo scripts/server-firewall.sh on"; fi
  fi
fi

# 7. alerts -----------------------------------------------------------------------------------------
if step alerts; then
  say "7. Alerts"
  scripts/server-alerts.sh on
fi

say "Done"
if step start || step db; then
  echo "Web:   https://$MOR_WEB_HOST   (certificate comes by itself once DNS points here)"
  echo "Login: admin"
  if [ -n "$shown_pw" ]; then
    echo "Admin password (shown only now, write it down, change it after the first login):"
    echo "       $shown_pw"
  fi
  echo "Next:  docs/INSTALL.md section 5 (email account, provider, first test call)."
fi
