#!/usr/bin/env bash
# Builds coi-node on top of coi-base, i.e. coi-default (which already ships
# Node LTS and mise).
set -euo pipefail

CODE_USER=code

# coi-default installs pnpm as `npm:pnpm`; from pnpm 12 the npm package is a
# stub that its postinstall replaces with a native binary, which doesn't
# happen under mise (`pnpm -v` → SyntaxError). Use mise's standalone pnpm.
su - "$CODE_USER" -c "mise unuse --global npm:pnpm && mise use --global pnpm@latest"
su - "$CODE_USER" -c "mise exec -- pnpm --version"

echo "coi-node build done"
