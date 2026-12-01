#!/usr/bin/env bash
set -euxo pipefail

sudo apt-get update -y
sudo apt-get install -y nginx
sudo systemctl enable nginx
