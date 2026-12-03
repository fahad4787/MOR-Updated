#!/usr/bin/env bash
# Sets the admin user's password in the LOCAL Docker database to MOR_TEST_ADMIN_PASSWORD from .env,
# so the imported copy can be logged into. Never run against a real server.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
: "${MOR_TEST_ADMIN_PASSWORD:?set MOR_TEST_ADMIN_PASSWORD in .env}"
docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot mor \
  -e "UPDATE users SET password = SHA1('$MOR_TEST_ADMIN_PASSWORD') WHERE username = 'admin' AND id = 0; SELECT ROW_COUNT() AS updated;"
