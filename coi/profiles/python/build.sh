#!/usr/bin/env bash
# Builds coi-python on top of coi-base, i.e. coi-default (which already ships
# mise with Python 3, build-essential and libpq headers).
set -euo pipefail

CODE_USER=code

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  python3-dev libffi-dev libssl-dev zlib1g-dev libjpeg-dev

su - "$CODE_USER" -c "mise use --global uv@latest"
su - "$CODE_USER" -c "mise exec -- uv --version && mise exec -- python3 --version"

echo "coi-python build done"
