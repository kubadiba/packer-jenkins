#!/usr/bin/env bash
set -euo pipefail

LOCK_FILE="/var/lib/mariadb-creds-initialized"
CRED_FILE="/root/mariadb_credentials.txt"
DB_CLI=$(command -v mariadb || command -v mysql)

if [[ -f "$LOCK_FILE" ]] && [[ "$(cat "$LOCK_FILE")" == "1" ]]; then
  exit 0
fi

for i in $(seq 1 30); do
  if systemctl is-active --quiet mariadb && mariadb -u root -e "SELECT 1;" &>/dev/null; then
    break
  fi
  sleep 2
done

DB_USER="dbadmin"
DB_PASS=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 20)
ROOT_PASS=$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 20)

"$DB_CLI" -u root <<EOF
ALTER USER 'root'@'localhost' IDENTIFIED VIA mysql_native_password USING PASSWORD('${ROOT_PASS}');
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON *.* TO '${DB_USER}'@'localhost' WITH GRANT OPTION;
FLUSH PRIVILEGES;
EOF

cat <<EOF > "$CRED_FILE"
MARIADB_ROOT_PASSWORD=${ROOT_PASS}
MARIADB_USER=${DB_USER}
MARIADB_PASSWORD=${DB_PASS}
GENERATED_AT=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
EOF

chmod 600 "$CRED_FILE"
echo "1" > "$LOCK_FILE"
