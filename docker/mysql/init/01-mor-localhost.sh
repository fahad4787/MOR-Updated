#!/bin/bash
# The old database's triggers run as `mor`@`localhost`, so that account must exist too.
set -euo pipefail
mysql -uroot -p"$MYSQL_ROOT_PASSWORD" <<SQL
CREATE USER IF NOT EXISTS 'mor'@'localhost' IDENTIFIED BY '${MYSQL_PASSWORD}';
GRANT ALL PRIVILEGES ON mor.* TO 'mor'@'localhost';
FLUSH PRIVILEGES;
SQL
