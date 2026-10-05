#!/usr/bin/env bash
# Builds coi-rails on top of coi-base, i.e. coi-default (which already ships
# mise, Node, build-essential, libpq/libyaml/sqlite dev headers,
# postgresql-client, redis-tools, imagemagick, Docker and gh).
set -euo pipefail

CODE_USER=code
RUBY_VERSIONS="4.0.7 3.4"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq \
  postgresql postgresql-contrib \
  redis-server \
  libvips-dev libjemalloc2 \
  pkg-config libvips-tools

systemctl enable postgresql redis-server

# Local Postgres role for the code user (trust over the unix socket, like
# Postgres.app on the Mac), so a default database.yml just works.
systemctl start postgresql
su - postgres -c "psql -tc \"SELECT 1 FROM pg_roles WHERE rolname='${CODE_USER}'\" | grep -q 1 || createuser --superuser ${CODE_USER}"
systemctl stop postgresql

# Ruby via mise. Projects' .ruby-version is honored through
# MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS (coi/profiles/base/config.toml).
for v in $RUBY_VERSIONS; do
  su - "$CODE_USER" -c "mise install ruby@${v}"
done
su - "$CODE_USER" -c "mise use --global ruby@4.0.7"
su - "$CODE_USER" -c "mise exec -- gem install --no-document bundler rails foreman"

echo "coi-rails build done"
