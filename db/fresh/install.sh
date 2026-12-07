#!/bin/bash
# Loads the empty database into a MySQL database and sets the first admin password and the names.
#   db/fresh/install.sh [database]          (default: DB_NAME from .env, else "mor")
# Needs in .env: MYSQL_ROOT_PASSWORD, ADMIN_PASSWORD (first admin, user "admin");
# AMI_SECRET (same as the engine uses), SIP_PUBLIC_ADDRESS (server's public IP, shown to customers);
# optional PRODUCT_NAME (default Ring.Guru), COMPANY_NAME (default Fixelcloud).
# Refuses to overwrite a database that already has tables.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
DB=${1:-${DB_NAME:-mor}}
C=${MYSQL_CONTAINER:-mor-next-mysql-1}
: "${ADMIN_PASSWORD:?set ADMIN_PASSWORD in .env (first admin password)}"
: "${AMI_SECRET:?set AMI_SECRET in .env}"
[ ${#ADMIN_PASSWORD} -ge 12 ] || { echo "ADMIN_PASSWORD must be at least 12 characters"; exit 1; }
PRODUCT=${PRODUCT_NAME:-Ring.Guru}; COMPANY=${COMPANY_NAME:-Fixelcloud}
my() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$C" mysql -uroot "$@"; }
sq() { printf "%s" "$1" | sed "s/'/''/g; s/\\\\/\\\\\\\\/g"; }

my -e "CREATE DATABASE IF NOT EXISTS \`$DB\` CHARACTER SET utf8mb3 COLLATE utf8mb3_general_ci"
n=$(my -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB'")
[ "$n" = 0 ] || { echo "STOP: database $DB already has $n tables; not touching it"; exit 1; }

echo "Loading empty database into $DB"
gunzip -c db/fresh/fresh-install.sql.gz | my "$DB"
my "$DB" <<SQL
UPDATE users SET password = SHA1('$(sq "$ADMIN_PASSWORD")') WHERE id = 0 AND username = 'admin';
UPDATE conflines SET value = '$(sq "$COMPANY")' WHERE name = 'Company' AND owner_id = 0;
UPDATE conflines SET value = '$(sq "$PRODUCT")' WHERE name = 'Admin_Browser_Title' AND owner_id = 0;
UPDATE conflines SET value = ' by $(sq "$COMPANY")' WHERE name = 'Copyright_Title' AND owner_id = 0;
UPDATE conflines SET value = '$(sq "$PRODUCT")' WHERE name = 'Version' AND owner_id = 0;
UPDATE conflines SET value = '$(sq "$AMI_SECRET")' WHERE name = 'AMI_Secret' AND owner_id = 0;
UPDATE servers SET ami_secret = '$(sq "$AMI_SECRET")' WHERE id = 1;
UPDATE conflines SET value = '$(sq "${SIP_PUBLIC_ADDRESS:-127.0.0.1}")' WHERE name = 'Asterisk_Server_IP' AND owner_id = 0;
SQL
echo "Done: $DB has $(my -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB'") tables; log in as admin."
echo "Next: scripts/set-email.sh (sending email account)."
