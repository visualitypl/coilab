#!/usr/bin/env bash
# Builds coi-node on top of coi-base, i.e. coi-default (which already ships
# Node LTS and mise; coi-base fixes pnpm).
set -euo pipefail

# Chromium's system libraries (Playwright tests, Vitest browser mode) come
# with coi-base, which installs a Chromium for screenshots. The browsers for
# tests follow each project's Playwright version:
# `pnpm exec playwright install chromium`.

echo "coi-node build done"
