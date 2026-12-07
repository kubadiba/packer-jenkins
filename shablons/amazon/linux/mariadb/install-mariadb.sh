#!/usr/bin/env bash
set -euo pipefail

if command -v apt-get &>/dev/null; then
  sudo DEBIAN_FRONTEND=noninteractive apt-get update -y
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y mariadb-server openssl
  sudo apt-get clean
elif command -v dnf &>/dev/null; then
  sudo dnf install -y mariadb-server openssl
  sudo dnf clean all
elif command -v zypper &>/dev/null; then
  sudo cloud-init status --wait || true
  for i in $(seq 1 30); do
    if sudo zypper lr -E >/dev/null 2>&1; then
      break
    fi
    sleep 5
  done
  sudo zypper --non-interactive refresh
  sudo zypper --non-interactive install -y mariadb openssl
  sudo zypper clean --all
else
  echo "Unsupported package manager" >&2
  exit 1
fi

sudo systemctl enable mariadb
