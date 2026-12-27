#!/bin/sh
# Started by coilab-anthropic.service in the VM (setup.sh). Reads the Claude
# token from home/.claude-oauth-token, next to coi/ in the read-only mount,
# and runs the proxy that adds it to Claude's requests (Caddyfile). The token
# is read once: after replacing it, restart the service (`cl gateway restart`
# or ./setup.sh).
here="$(cd "$(dirname "$0")" && pwd)"
token_file="$here/../../home/.claude-oauth-token"
COILAB_TOKEN="$(grep -m1 '[^[:space:]]' "$token_file" 2>/dev/null | tr -d '[:space:]')"
[ -n "$COILAB_TOKEN" ] || {
  echo "coilab-anthropic: no Claude token in $token_file (README, \"Claude token\")" >&2
  exit 78
}
export COILAB_TOKEN
exec caddy run --config "$here/Caddyfile" --adapter caddyfile
