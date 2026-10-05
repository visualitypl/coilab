#!/usr/bin/env bash
# Builds coi-rust on top of coi-base, i.e. coi-default (which already ships
# mise and build-essential).
set -euo pipefail

CODE_USER=code

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq pkg-config libssl-dev clang lld

# rustup-managed stable toolchain via mise (includes cargo, clippy, rustfmt).
su - "$CODE_USER" -c "mise use --global rust@stable"
su - "$CODE_USER" -c "mise exec -- rustc --version && mise exec -- cargo --version"

echo "coi-rust build done"
