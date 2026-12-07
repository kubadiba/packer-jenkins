#!/usr/bin/env bash
set -euo pipefail

readonly MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
readonly ADOPTIUM_API="https://api.adoptium.net/v3/binary/latest"
readonly JAVA_DIR="/opt/java"
readonly MC_HOME="/opt/minecraft"
readonly MC_DIR="${MC_HOME}/server"
readonly MC_USER="minecraft"
readonly MC_MEMORY="1024M"
readonly SERVICE_FILE="/etc/systemd/system/minecraft.service"

wait_for_zypper_repos() {
  sudo cloud-init status --wait || true
  for _ in $(seq 1 30); do
    if sudo zypper lr -E >/dev/null 2>&1; then
      return 0
    fi
    sleep 5
  done
}

install_packages() {
  if command -v apt-get &>/dev/null; then
    sudo DEBIAN_FRONTEND=noninteractive apt-get update -y
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y curl jq wget tar gzip
    sudo apt-get clean
  elif command -v dnf &>/dev/null; then
    sudo dnf install -y jq wget tar gzip
    command -v curl &>/dev/null || sudo dnf install -y curl
    sudo dnf clean all
  elif command -v zypper &>/dev/null; then
    wait_for_zypper_repos
    sudo zypper --non-interactive refresh
    sudo zypper --non-interactive install -y curl jq wget tar gzip
    sudo zypper clean --all
  else
    echo "Unsupported package manager" >&2
    exit 1
  fi
}

fetch_release_metadata() {
  local latest_version version_url version_json

  latest_version=$(curl -fsS "$MANIFEST_URL" | jq -r '.latest.release')
  version_url=$(
    curl -fsS "$MANIFEST_URL" \
      | jq -r --arg v "$latest_version" '.versions[] | select(.id == $v) | .url'
  )
  version_json=$(curl -fsS "$version_url")

  SERVER_URL=$(jq -r '.downloads.server.url' <<< "$version_json")
  JAVA_MAJOR=$(jq -r '.javaVersion.majorVersion' <<< "$version_json")
}

install_java() {
  local java_url="${ADOPTIUM_API}/${JAVA_MAJOR}/ga/linux/x64/jdk/hotspot/normal/eclipse"

  sudo mkdir -p "$JAVA_DIR"
  sudo curl -fsSL "$java_url" -o /tmp/jdk.tar.gz
  sudo tar -xzf /tmp/jdk.tar.gz -C "$JAVA_DIR" --strip-components=1
  sudo rm -f /tmp/jdk.tar.gz
  sudo ln -sf "${JAVA_DIR}/bin/java" /usr/bin/java
}

prepare_minecraft_files() {
  sudo useradd -r -m -U -d "$MC_HOME" -s /bin/false "$MC_USER" || true
  sudo mkdir -p "$MC_DIR"
  sudo wget -q -O "${MC_DIR}/server.jar" "$SERVER_URL"
  sudo chown -R "${MC_USER}:${MC_USER}" "$MC_HOME"
}

bootstrap_world() {
  sudo -u "$MC_USER" bash -c "cd '${MC_DIR}' && /usr/bin/java -jar server.jar nogui || true"
  sudo -u "$MC_USER" bash -c "echo 'eula=true' > '${MC_DIR}/eula.txt'"

  sudo -u "$MC_USER" bash -c "
    cd '${MC_DIR}'
    /usr/bin/java -Xmx${MC_MEMORY} -Xms${MC_MEMORY} -jar server.jar nogui > server.out 2>&1 &
    pid=\$!
    for _ in \$(seq 1 100); do
      grep -q 'Done' server.out && break
      sleep 3
    done
    kill -SIGTERM \$pid || true
    wait \$pid || true
  "
}

configure_systemd_service() {
  sudo tee "$SERVICE_FILE" > /dev/null <<UNIT
[Unit]
Description=Minecraft Java Edition Server
After=network.target

[Service]
User=${MC_USER}
WorkingDirectory=${MC_DIR}
ExecStart=/usr/bin/java -Xmx${MC_MEMORY} -Xms${MC_MEMORY} -jar server.jar nogui
Restart=always
RestartSec=10s

[Install]
WantedBy=multi-user.target
UNIT

  sudo systemctl daemon-reload
  sudo systemctl enable minecraft.service
}

main() {
  install_packages
  fetch_release_metadata
  install_java
  prepare_minecraft_files
  bootstrap_world
  configure_systemd_service
}

main "$@"
