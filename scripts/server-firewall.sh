#!/bin/bash
# Firewall of the live server itself (Ubuntu 24.04, run as root in the project folder).
#   scripts/server-firewall.sh on        switch on (asks you to test a new SSH login first)
#   scripts/server-firewall.sh status    show the rules and how many packets each one counted
#   scripts/server-firewall.sh off       switch off
#
# Open from the internet: SSH, web (HTTP_PORT, HTTPS_PORT), SIP 5060 (UDP and TCP), call audio
# (RTP_PORTS). Everything else that reaches the server is dropped. New SSH connections are limited
# to 6 per minute from one address (slows password guessing to almost nothing).
# Settings in .env (optional): SSH_PORT (default: read from the SSH server), SSH_ALLOW_FROM (e.g.
# "203.0.113.5, 198.51.100.0/24": SSH only from these addresses; empty = from everywhere).
#
# It is a separate nftables table "ringguru_host" (input only): Docker's rules, the call firewall
# (table mor_firewall: Blocked IPs, call flood limit, SIP password guessing) and Ubuntu's own are not
# touched. A systemd service loads it again at every start of the server.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f .env ] && { set -a; . ./.env; set +a; }
TABLE=ringguru_host
CONF=${FIREWALL_CONF_DIR:-/etc/ringguru}/host-firewall.nft
UNIT=/etc/systemd/system/ringguru-firewall.service

ssh_port() {
  if [ -n "${SSH_PORT:-}" ]; then echo "$SSH_PORT"; return; fi
  local p; p=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2; exit}')
  echo "${p:-22}"
}

rules() {
  local ssh rtp v4="" v6="" a
  ssh=$(ssh_port); rtp=${RTP_PORTS:-10000-12999}
  for a in ${SSH_ALLOW_FROM:-}; do a=${a%,}
    case $a in *:*) v6+="$a, " ;; *) v4+="$a, " ;; esac
  done
  cat <<EOF
# Written by scripts/server-firewall.sh. Do not edit; change .env and run it again.
table inet $TABLE
delete table inet $TABLE
table inet $TABLE {
	set ssh4 { type ipv4_addr; flags dynamic; timeout 2m; }
	set ssh6 { type ipv6_addr; flags dynamic; timeout 2m; }
	chain input {
		type filter hook input priority 0; policy drop;
		iif lo accept
		ct state established,related accept
		ct state invalid drop
		iifname { "docker0", "br-*" } accept comment "Docker containers to the server"
		meta l4proto { icmp, ipv6-icmp } accept comment "ping, IPv6 neighbour discovery"
		udp dport { 68, 546 } accept comment "DHCP answers (server address)"
EOF
  if [ -n "$v4$v6" ]; then
    [ -n "$v4" ] && echo "		tcp dport $ssh ip saddr != { ${v4%, } } drop comment \"SSH only from SSH_ALLOW_FROM\""
    [ -z "$v4" ] && echo "		tcp dport $ssh meta nfproto ipv4 drop"
    [ -n "$v6" ] && echo "		tcp dport $ssh ip6 saddr != { ${v6%, } } drop comment \"SSH only from SSH_ALLOW_FROM\""
    [ -z "$v6" ] && echo "		tcp dport $ssh meta nfproto ipv6 drop"
  fi
  cat <<EOF
		tcp dport $ssh ct state new update @ssh4 { ip saddr limit rate over 6/minute burst 6 packets } counter drop comment "SSH guessing"
		tcp dport $ssh ct state new update @ssh6 { ip6 saddr limit rate over 6/minute burst 6 packets } counter drop comment "SSH guessing"
		tcp dport $ssh accept comment "SSH"
		tcp dport { ${HTTP_PORT:-80}, ${HTTPS_PORT:-443} } accept comment "web"
		udp dport ${HTTPS_PORT:-443} accept comment "web (HTTP/3)"
		meta l4proto { tcp, udp } th dport 5060 accept comment "SIP"
		udp dport $rtp accept comment "call audio"
		counter drop comment "everything else"
	}
}
EOF
}

case "${1:-}" in
  on)
    [ "$(id -u)" = 0 ] || { echo "Run as root (sudo)."; exit 1; }
    command -v nft >/dev/null || apt-get install -y nftables
    if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -c "Status: active" >/dev/null; then
      echo "ufw is on: two firewalls would confuse each other. Switch it off first: ufw disable"; exit 1
    fi
    mkdir -p "$(dirname "$CONF")"
    rules > "$CONF.new"
    nft -c -f "$CONF.new"            # check first: a mistake changes nothing
    had_old=0; [ -f "$CONF" ] && { cp "$CONF" "$CONF.old"; had_old=1; }
    mv "$CONF.new" "$CONF"
    nft -f "$CONF"
    echo "Firewall is on. SSH port: $(ssh_port)${SSH_ALLOW_FROM:+, only from ${SSH_ALLOW_FROM}}."
    if [ "${YES:-}" != 1 ]; then
      echo "Now open a NEW SSH login to this server (keep this one open)."
      if ! read -r -t 120 -p "Did the new login work? Type yes within 2 minutes: " a || [ "$a" != yes ]; then
        echo; echo "No yes: going back."
        if [ $had_old = 1 ]; then mv "$CONF.old" "$CONF"; nft -f "$CONF"; else nft delete table inet $TABLE; rm -f "$CONF"; fi
        exit 1
      fi
    fi
    rm -f "$CONF.old"
    cat > "$UNIT" <<EOF
[Unit]
Description=Ring.Guru server firewall (scripts/server-firewall.sh)
Wants=network-pre.target
Before=network-pre.target docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f $CONF
ExecStop=/usr/sbin/nft delete table inet $TABLE

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable ringguru-firewall.service >/dev/null
    echo "Kept, and loaded again at every start of the server." ;;
  status)
    nft list table inet $TABLE 2>/dev/null || echo "Firewall is off." ;;
  off)
    nft delete table inet $TABLE 2>/dev/null || true
    systemctl disable ringguru-firewall.service 2>/dev/null || true
    rm -f "$UNIT" "$CONF"; systemctl daemon-reload 2>/dev/null || true
    echo "Firewall is off (Docker's ports and the call firewall are unchanged)." ;;
  print) rules ;;
  *) sed -n '2,15p' "$0"; exit 2 ;;
esac
