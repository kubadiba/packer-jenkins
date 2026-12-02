#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

sudo apt-get update -y
sudo apt-get install -y curl jq wget tar

MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
LATEST_VERSION=$(curl -fsS "$MANIFEST_URL" | jq -r '.latest.release')

VERSION_URL=$(curl -fsS "$MANIFEST_URL" | jq -r --arg VERSION "$LATEST_VERSION" '.versions[] | select(.id == $VERSION) | .url')
VERSION_JSON=$(curl -fsS "$VERSION_URL")

SERVER_URL=$(echo "$VERSION_JSON" | jq -r '.downloads.server.url')
JAVA_MAJOR=$(echo "$VERSION_JSON" | jq -r '.javaVersion.majorVersion')

JAVA_URL="https://api.adoptium.net/v3/binary/latest/${JAVA_MAJOR}/ga/linux/x64/jdk/hotspot/normal/eclipse"
sudo mkdir -p /opt/java
sudo curl -fsSL "$JAVA_URL" -o /tmp/jdk.tar.gz
sudo tar -xzf /tmp/jdk.tar.gz -C /opt/java --strip-components=1
sudo rm -f /tmp/jdk.tar.gz
sudo ln -sf /opt/java/bin/java /usr/bin/java

sudo useradd -r -m -U -d /opt/minecraft -s /bin/false minecraft || true
sudo mkdir -p /opt/minecraft/server
sudo wget -q -O /opt/minecraft/server/server.jar "$SERVER_URL"
sudo chown -R minecraft:minecraft /opt/minecraft

sudo -u minecraft bash -c 'cd /opt/minecraft/server && /usr/bin/java -jar server.jar nogui || true'
sudo -u minecraft bash -c 'cd /opt/minecraft/server && echo "eula=true" > eula.txt'

sudo -u minecraft bash -c '
cd /opt/minecraft/server
/usr/bin/java -Xmx1024M -Xms1024M -jar server.jar nogui > server.out 2>&1 &
PID=$!
for i in $(seq 1 100); do
  if grep -q "Done" server.out; then
    break
  fi
  sleep 3
done
kill -SIGTERM $PID || true
wait $PID || true
'

sudo tee /etc/systemd/system/minecraft.service > /dev/null <<'UNIT'
[Unit]
Description=Minecraft Java Edition Server
After=network.target

[Service]
User=minecraft
WorkingDirectory=/opt/minecraft/server
ExecStart=/usr/bin/java -Xmx1024M -Xms1024M -jar server.jar nogui
Restart=always
RestartSec=10s

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable minecraft.service
