#!/usr/bin/env bash
# Builds coi-rails on top of coi-base, i.e. coi-default (which already ships
# mise, Node, build-essential, libpq/libyaml/sqlite dev headers,
# postgresql-client, redis-tools, imagemagick, Docker and gh; coi-base fixes
# pnpm).
set -euo pipefail

CODE_USER=code
RUBY_VERSIONS="4.0.7 3.4"
MONGODB_VERSION="9.0"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  postgresql postgresql-contrib \
  redis-server memcached \
  libvips-dev libjemalloc2 \
  pkg-config libvips-tools ghostscript gnupg

# MongoDB (Mongoid apps) from MongoDB's own apt repo; Ubuntu doesn't ship it.
codename="$(. /etc/os-release && echo "$VERSION_CODENAME")"
curl -fsSL --retry 5 --retry-delay 5 "https://pgp.mongodb.com/server-${MONGODB_VERSION%%.*}.asc" |
  gpg --dearmor --yes -o /usr/share/keyrings/mongodb.gpg
echo "deb [signed-by=/usr/share/keyrings/mongodb.gpg] https://repo.mongodb.org/apt/ubuntu ${codename}/mongodb-org/${MONGODB_VERSION} multiverse" \
  > /etc/apt/sources.list.d/mongodb-org.list
apt-get update -qq
apt-get install -y -qq mongodb-org

systemctl enable postgresql redis-server memcached mongod

# Local Postgres role for the code user (trust over the unix socket, like
# Postgres.app on the Mac), so a default database.yml just works.
systemctl start postgresql
su - postgres -c "psql -tc \"SELECT 1 FROM pg_roles WHERE rolname='${CODE_USER}'\" | grep -q 1 || createuser --superuser ${CODE_USER}"
systemctl stop postgresql

# System libraries for Playwright's Chromium (system tests, JS tests in
# browser mode). The browsers themselves follow each project's Playwright
# version: `pnpm exec playwright install chromium`. Uses the system Node.
npx -y playwright@latest install-deps chromium

# Ruby via mise. Projects' .ruby-version is honored through
# MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS (coi/profiles/base/config.toml).
for v in $RUBY_VERSIONS; do
  su - "$CODE_USER" -c "mise install ruby@${v}"
done
su - "$CODE_USER" -c "mise use --global ruby@4.0.7"
su - "$CODE_USER" -c "mise exec -- gem install --no-document bundler rails foreman"
# overmind: a Procfile runner (tmux-based) that many bin/dev scripts use.
su - "$CODE_USER" -c "mise use --global overmind@latest && mise exec -- overmind --version"

echo "coi-rails build done"
