#!/bin/bash
set -euo pipefail

WEB_DIR="/var/www/webissues"
REPO="mimecorg/webissues"
INIT_SCRIPT="/var/lib/cloud/scripts/per-instance/01-webissues-init.sh"

APACHE_SVC=""
APACHE_USER=""
VHOST_PATH=""

wait_for_apt() {
    cloud-init status --wait >/dev/null 2>&1 || true
    while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1 \
       || fuser /var/lib/apt/lists/lock >/dev/null 2>&1; do
        sleep 3
    done
}

wait_for_zypper() {
    cloud-init status --wait >/dev/null 2>&1 || true
    while pgrep -x zypper >/dev/null 2>&1 \
       || pgrep -x packagekitd >/dev/null 2>&1 \
       || { [ -f /var/run/zypp.pid ] && kill -0 "$(cat /var/run/zypp.pid 2>/dev/null)" >/dev/null 2>&1; }; do
        sleep 3
    done
}

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        wait_for_apt
        apt-get update -y
        wait_for_apt
        apt-get install -y \
            apache2 \
            mariadb-server \
            php \
            libapache2-mod-php \
            php-mysql \
            php-gd \
            php-mbstring \
            php-xml \
            php-curl \
            php-zip \
            curl \
            unzip \
            openssl

        APACHE_SVC="apache2"
        APACHE_USER="www-data"
        VHOST_PATH="/etc/apache2/sites-available/webissues.conf"

    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y \
            httpd \
            mariadb-server \
            php \
            php-mysqlnd \
            php-gd \
            php-mbstring \
            php-xml \
            php-zip \
            curl \
            unzip \
            openssl

        APACHE_SVC="httpd"
        APACHE_USER="apache"
        VHOST_PATH="/etc/httpd/conf.d/webissues.conf"

    elif command -v zypper >/dev/null 2>&1; then
        for attempt in 1 2 3 4 5; do
            wait_for_zypper
            zypper --non-interactive refresh && break
            [ "$attempt" -eq 5 ] && exit 1
            sleep 5
        done

        for attempt in 1 2 3 4 5; do
        wait_for_zypper
        zypper --non-interactive refresh && break
        [ "${attempt}" -eq 5 ] && exit 1
        sleep 5
    done

    for attempt in 1 2 3 4 5; do
        wait_for_zypper
        zypper --non-interactive install -y \
            apache2 \
            mariadb \
            php8 \
            apache2-mod_php8 \
            php8-mysql \
            php8-gd \
            php8-mbstring \
            php8-xmlreader \
            php8-xmlwriter \
            php8-curl \
            php8-zip \
            curl \
            unzip \
            openssl && break
        [ "${attempt}" -eq 5 ] && exit 1
        sleep 5
    done

        a2enmod php8 || true
        APACHE_SVC="apache2"
        APACHE_USER="wwwrun"
        VHOST_PATH="/etc/apache2/vhosts.d/webissues.conf"

    else
        exit 1
    fi
}

download_webissues() {
    local download_url=""
    local latest_url=""
    local tag=""
    local version=""
    local tmp_dir=""
    local src_dir=""

    download_url=$(
        curl -fsSL -H "Accept: application/vnd.github+json" -H "User-Agent: packer-build" \
            "https://api.github.com/repos/${REPO}/releases/latest" \
            | grep -oE 'https://[^"]+webissues-server-[^"]+\.zip' \
            | head -n 1
    ) || true

    if [ -z "${download_url}" ]; then
        latest_url=$(
            curl -fsSLI -o /dev/null -w '%{url_effective}' \
                "https://github.com/${REPO}/releases/latest"
        ) || true
        tag="${latest_url##*/}"
        version="${tag#v}"

        if [ -n "${tag}" ] && [ "${tag}" != "latest" ]; then
            download_url="https://github.com/${REPO}/releases/download/${tag}/webissues-server-${version}.zip"
        fi
    fi

    if [ -z "${download_url}" ]; then
        echo "Failed to resolve latest webissues-server release URL" >&2
        exit 1
    fi

    tmp_dir=$(mktemp -d)
    curl -fsSL "${download_url}" -o "${tmp_dir}/webissues.zip"
    unzip -q "${tmp_dir}/webissues.zip" -d "${tmp_dir}/extracted"

    src_dir=$(find "${tmp_dir}/extracted" -maxdepth 2 -name "index.php" -printf '%h\n' | head -n 1)

    mkdir -p "${WEB_DIR}"
    cp -a "${src_dir}/." "${WEB_DIR}/"
    rm -rf "${tmp_dir}"
}

configure_permissions() {
    mkdir -p "${WEB_DIR}/data"
    chown -R "${APACHE_USER}:${APACHE_USER}" "${WEB_DIR}"
    chmod -R 755 "${WEB_DIR}"
    chmod -R 775 "${WEB_DIR}/data"
}

configure_apache() {
    cat <<EOF > "${VHOST_PATH}"
<VirtualHost *:80>
    DocumentRoot ${WEB_DIR}
    <Directory ${WEB_DIR}>
        AllowOverride All
        Require all granted
    </Directory>
</VirtualHost>
EOF

    if command -v a2ensite >/dev/null 2>&1; then
        a2enmod rewrite
        a2dissite 000-default.conf || true
        a2ensite webissues.conf
    fi
}

configure_selinux() {
    if command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled; then
        setsebool -P httpd_can_network_connect_db 1 || true
        chcon -R -t httpd_sys_content_t "${WEB_DIR}" || true
        chcon -R -t httpd_sys_rw_content_t "${WEB_DIR}/data" || true
    fi
}

enable_services() {
    systemctl enable mariadb
    systemctl enable "${APACHE_SVC}"
}

create_init_script() {
    mkdir -p /var/lib/cloud/scripts/per-instance

    cat <<'EOF' > "${INIT_SCRIPT}"
#!/bin/bash
set -euo pipefail

CRED_FILE="/root/webissues-credentials.txt"
DB_NAME="webissues"
DB_USER="webissues_user"

generate_password() {
    local length="$1"
    openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c "${length}"
}

restart_apache() {
    if systemctl list-unit-files | grep -q "^httpd.service"; then
        systemctl restart httpd
    else
        systemctl restart apache2
    fi
}

main() {
    if [ -f "${CRED_FILE}" ]; then
        exit 0
    fi

    systemctl start mariadb

    local db_pass
    local root_pass
    local admin_pass

    db_pass=$(generate_password 18)
    root_pass=$(generate_password 18)
    admin_pass=$(generate_password 16)

    mysql -u root <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${db_pass}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
ALTER USER 'root'@'localhost' IDENTIFIED BY '${root_pass}';
FLUSH PRIVILEGES;
SQL

    cat <<CREDS > "${CRED_FILE}"
DB_HOST=localhost
DB_NAME=${DB_NAME}
DB_USER=${DB_USER}
DB_PASSWORD=${db_pass}
MARIADB_ROOT_PASSWORD=${root_pass}
WEBISSUES_ADMIN_PASSWORD=${admin_pass}
CREDS

    chmod 600 "${CRED_FILE}"
    restart_apache
}

main
EOF

    chmod 700 "${INIT_SCRIPT}"
}

main() {
    install_packages
    download_webissues
    configure_permissions
    configure_apache
    configure_selinux
    enable_services
    create_init_script
}

main