#!/usr/bin/env bash
# Builds coi-node on top of coi-base, i.e. coi-default (which already ships
# Node LTS and mise; coi-base fixes pnpm).
set -euo pipefail

# System libraries for Playwright's Chromium (Playwright tests, Vitest browser
# mode). The browsers themselves follow each project's Playwright version:
# `pnpm exec playwright install chromium`. Uses the system Node (root's npx).
npx -y playwright@latest install-deps chromium

echo "coi-node build done"
