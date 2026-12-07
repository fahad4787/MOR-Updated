#!/bin/bash
# Copies this project from the Mac to the live server (over SSH), ready for scripts/server-install.sh.
#   scripts/copy-to-server.sh root@203.0.113.5              into /opt/ringguru on the server
#   scripts/copy-to-server.sh root@203.0.113.5:/srv/ring    into another folder
#   scripts/copy-to-server.sh /some/local/folder            into a folder on this Mac (for testing)
#
# Copies what git knows about (committed or not yet committed, never ignored files) plus the empty
# database (db/fresh/fresh-install.sql.gz, git-ignored). Never copied: .env (the server makes its
# own), reference/, the old database dump, logs. Running it again updates the files (for an update:
# copy, then run scripts/server-install.sh again on the server).
set -euo pipefail
cd "$(dirname "$0")/.."
dest=${1:?where to? e.g. root@203.0.113.5  (see the top of this script)}

[ -f db/fresh/fresh-install.sql.gz ] || { echo "db/fresh/fresh-install.sql.gz missing: run db/fresh/make-fresh.sh first"; exit 1; }
list=$(mktemp); trap 'rm -f "$list"' EXIT
{ git ls-files -co --exclude-standard; echo db/fresh/fresh-install.sql.gz; } \
  | while read -r f; do [ -f "$f" ] && echo "$f"; done | grep -v -E '^(reference|\.env)|(^|/)\._|\.DS_Store' > "$list"
echo "Copying $(wc -l < "$list" | tr -d ' ') files ($(tr '\n' '\0' < "$list" | xargs -0 du -ck | tail -1 | cut -f1) KB)"

export COPYFILE_DISABLE=1   # no macOS "._" files
case $dest in
  /*) mkdir -p "$dest"; tar --no-mac-metadata --no-xattrs -czf - -T "$list" | tar -xzf - -C "$dest"; where=$dest ;;
  *)  host=${dest%%:*}; dir=/opt/ringguru; [ "$host" != "$dest" ] && dir=${dest#*:}
      tar --no-mac-metadata --no-xattrs -czf - -T "$list" | ssh "$host" "mkdir -p '$dir' && tar -xzf - -C '$dir' --no-same-owner"
      where="$host:$dir" ;;
esac
echo "Done: $where"
echo "Next, on the server:  cd ${where#*:} && sudo scripts/server-install.sh"
