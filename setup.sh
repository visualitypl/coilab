#!/usr/bin/env bash
# Sets up the coi VM on an Apple Silicon Mac from this repo. Safe to re-run:
# every step checks whether it's already done, so it also repairs a partial
# setup and upgrades coi after COI_VERSION changes.
#
#   ./setup.sh               coi-default, coi-base and every stack image
#   ./setup.sh rails node    coi-default, coi-base and only these stacks
#   ./setup.sh base          coi-default and coi-base only
#
# The README lists the same steps for doing them by hand.
set -euo pipefail

COI_VERSION="v0.13.0"
ALL_STACKS=(rails node rust python)
VM="${COI_VM:-coi}"

REPO="$(cd "$(dirname "$0")" && pwd)"
PROJECTS="$HOME/coi/projects"
TOKEN_FILE="$REPO/home/.claude-oauth-token"
OP_APP="/Applications/1Password.app"
OP_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
OP_AGENT_TOML="$HOME/.config/1Password/ssh/agent.toml"
OP_VAULT="coi"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
vm() { limactl shell --workdir / "$VM" -- "$@"; }
vm_running() { [ "$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null)" = "Running" ]; }

stacks=()
for arg in "$@"; do
  case "$arg" in
    base) ;;
    rails|node|rust|python) stacks+=("$arg") ;;
    *) die "unknown profile '$arg' (expected: base ${ALL_STACKS[*]})" ;;
  esac
done
[ $# -eq 0 ] && stacks=("${ALL_STACKS[@]}")

step "Checking the Mac"
[ "$(uname -s)" = "Darwin" ] || die "this setup is for macOS"
[ "$(uname -m)" = "arm64" ] || die "this setup is for Apple Silicon (lima.yaml uses vz and an arm64 image)"
# lima.yaml mounts ~/coi/configuration/{coi,home} and ~/coi/projects.
[ "$REPO" = "$HOME/coi/configuration" ] ||
  die "clone this repo to ~/coi/configuration (it is at $REPO); lima.yaml mounts that path"
git_name="$(git config --global user.name || true)"
git_email="$(git config --global user.email || true)"
[ -n "$git_name" ] && [ -n "$git_email" ] ||
  die "set git config --global user.name and user.email on the Mac; coi uses them for commits in containers"
if ! command -v limactl >/dev/null; then
  command -v brew >/dev/null || die "install Lima first: https://lima-vm.io/docs/installation/"
  note "installing Lima with Homebrew"
  brew install lima
fi
mkdir -p "$PROJECTS"
note "ok: $(limactl --version), projects in $PROJECTS"

step "1Password"
# Containers reach GitHub through 1Password's SSH agent (lima.yaml). The
# app asks for approval on every use; the key never leaves it.
if [ ! -d "$OP_APP" ]; then
  command -v brew >/dev/null || die "install 1Password first: https://1password.com/downloads/mac"
  note "installing 1Password with Homebrew"
  brew install --cask 1password
fi
# The agent is shared with every container, so it may offer only the keys in
# the "coi" vault. Without this file it offers every SSH key in the default
# vault, personal ones included.
if [ ! -e "$OP_AGENT_TOML" ]; then
  mkdir -p "$(dirname "$OP_AGENT_TOML")"
  cat > "$OP_AGENT_TOML" <<EOF
# Written by ~/coi/configuration/setup.sh. coi containers can use every key
# this agent offers, so it offers only the keys in the "$OP_VAULT" vault.
[[ssh-keys]]
vault = "$OP_VAULT"
EOF
  note "wrote $OP_AGENT_TOML (only the \"$OP_VAULT\" vault)"
elif ! grep -qx "vault = \"$OP_VAULT\"" "$OP_AGENT_TOML"; then
  note "WARNING: $OP_AGENT_TOML exists and doesn't name the \"$OP_VAULT\" vault."
  note "Containers can use every key it offers; limit it to [[ssh-keys]] vault = \"$OP_VAULT\"."
fi
note "ok: $OP_APP"

step "Lima VM '$VM'"
if ! limactl list --quiet 2>/dev/null | grep -qx "$VM"; then
  limactl create --name "$VM" --tty=false "$REPO/lima.yaml"
fi
vm_running || limactl start "$VM"
note "running"

step "coi $COI_VERSION"
installed="$(vm bash -c 'command -v coi >/dev/null && coi version | head -1' || true)"
upgraded=false
if [[ "$installed" != *" $COI_VERSION"* ]]; then
  note "installing (was: ${installed:-not installed})"
  # The installer exits non-zero on a fresh Lima VM, where Incus init fails;
  # the next step finishes that part.
  vm bash -c "curl -fsSL https://raw.githubusercontent.com/mensfeld/code-on-incus/$COI_VERSION/install.sh -o /tmp/coi-install.sh &&
    NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=$COI_VERSION bash /tmp/coi-install.sh" || true
  upgraded=true
  vm test -x /usr/local/bin/coi || die "the coi installer failed (output above); fix the cause and re-run ./setup.sh"
fi
# install.sh doesn't check the binary against the release's checksums.txt.
vm bash -c "set -e
  expected=\$(curl -fsSL https://github.com/mensfeld/code-on-incus/releases/download/$COI_VERSION/checksums.txt | awk '\$2 == \"coi-linux-arm64\" {print \$1}')
  actual=\$(sha256sum /usr/local/bin/coi | cut -d' ' -f1)
  if [ -z \"\$expected\" ] || [ \"\$expected\" != \"\$actual\" ]; then
    sudo rm -f /usr/local/bin/coi
    echo 'checksum mismatch: removed /usr/local/bin/coi' >&2
    exit 1
  fi" || die "the coi binary doesn't match checksums.txt for $COI_VERSION"
note "$(vm coi version | head -1), checksum ok"

step "Incus network and storage"
# On a fresh Lima VM the installer fails with "Failed to automatically find
# an unused IPv4 subnet" and leaves the default profile without devices.
devices="$(vm sudo incus profile device list default)"
if ! grep -qx eth0 <<<"$devices"; then
  vm sudo incus network show incusbr0 >/dev/null 2>&1 ||
    vm sudo incus network create incusbr0 ipv4.address=10.166.11.1/24 ipv4.nat=true ipv6.address=none
  vm sudo incus profile device add default eth0 nic network=incusbr0 name=eth0
fi
if ! grep -qx root <<<"$devices"; then
  vm sudo incus storage show btrfs-pool >/dev/null 2>&1 ||
    die "Incus storage pool 'btrfs-pool' is missing; re-run the coi installer in the VM"
  vm sudo incus profile device add default root disk pool=btrfs-pool path=/
fi
note "ok"

step "incus-admin group"
if ! vm id -nG | grep -qw incus-admin; then
  # The group applies to new logins only after a VM restart.
  [ -z "$(vm sudo incus list --format csv --columns n)" ] ||
    die "containers exist in the VM; restart it yourself (limactl stop $VM && limactl start $VM) and re-run"
  note "restarting the VM"
  limactl stop "$VM"
  limactl start "$VM"
fi
note "ok"

step "Git identity in the VM"
[ "$(vm git config --global user.name || true)" = "$git_name" ] || vm git config --global user.name "$git_name"
[ "$(vm git config --global user.email || true)" = "$git_email" ] || vm git config --global user.email "$git_email"
note "$git_name <$git_email>"

step "coi health fixes"
# Adds the passwordless sudo rules coi needs for network isolation.
vm coi health --fix >/dev/null 2>&1 || true
note "done"

step "Images"
build() {
  local image="$1"; shift
  if [ "$upgraded" = true ] || ! vm incus image info "$image" >/dev/null 2>&1; then
    note "building $image"
    vm coi build --force "$@"
  else
    note "$image exists"
  fi
}
build coi-default
build coi-base --profile base
# ${a[@]+...}: macOS bash 3.2 treats an empty array as unset under set -u.
for s in ${stacks[@]+"${stacks[@]}"}; do
  build "coi-$s" --profile "$s"
done
# Build containers leave firewall rules behind.
vm coi clean --orphans --force >/dev/null 2>&1 || true

step "Claude token"
if [ -s "$TOKEN_FILE" ]; then
  note "home/.claude-oauth-token exists (created $(stat -f %Sm -t %Y-%m-%d "$TOKEN_FILE"), valid for one year)"
elif [ -t 0 ]; then
  note "Sessions need a long-lived token. In another terminal, run:"
  note "  claude setup-token"
  note "(Claude Code on the Mac, signed in to your Claude plan). Paste the token here;"
  note "it isn't shown or sent anywhere, only saved to home/.claude-oauth-token."
  read -rsp "    token: " token; echo
  [ -n "$token" ] || die "no token entered; re-run ./setup.sh to try again"
  (umask 077 && printf '%s\n' "$token" > "$TOKEN_FILE")
  note "saved"
else
  note "MISSING: sessions won't start until you create it (README, \"Claude token\")"
fi

step "GitHub key in 1Password"
op_keys() { SSH_AUTH_SOCK="$OP_SOCK" ssh-add -L 2>/dev/null || true; }
keys="$(op_keys)"
while [ -z "$keys" ] && [ -t 0 ]; do
  note "1Password's SSH agent offers no key yet. In the 1Password app:"
  note "  1. Sign in (or create an account)."
  note "  2. Settings > Developer: turn on \"Use the SSH agent\", and set"
  note "     \"Ask approval for each new\" to \"For each new request\"."
  note "  3. Create a vault named \"$OP_VAULT\". In it: New Item > SSH Key > Generate"
  note "     (Ed25519), named e.g. \"coi GitHub\"."
  note "Then add its public key to the separate GitHub account for containers"
  note "(README, \"GitHub access\"), never to your own account."
  read -rp "    Press Enter when done (Ctrl-C to finish later): " _
  keys="$(op_keys)"
done
if [ -z "$keys" ]; then
  note "MISSING: containers have no GitHub access until you add a key (README, \"GitHub access\")"
else
  note "public key(s) offered to containers:"
  printf '%s\n' "$keys" | sed 's/^/      /'
  [ "$(printf '%s\n' "$keys" | wc -l)" -eq 1 ] ||
    note "WARNING: more than one key; containers can use each of them"
  vm ssh-add -l >/dev/null 2>&1 ||
    die "the VM can't reach 1Password's agent; restart the VM (limactl stop $VM && limactl start $VM) and re-run"
  note "the VM reaches the agent"
  if [ -t 0 ]; then
    note "Checking which GitHub account the key logs in as; approve the request in 1Password."
    out="$(vm ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -T git@github.com 2>&1 || true)"
    login="$(sed -n 's/^Hi \([^!]*\)!.*/\1/p' <<<"$out")"
    [ -n "$login" ] || die "GitHub didn't accept the key: $out"
    me="$(gh api user --jq .login 2>/dev/null || true)"
    [ "$login" != "$me" ] ||
      die "the key logs in as your own account ($me); containers must use a separate, restricted account"
    note "the key logs in as GitHub user '$login'"
  fi
fi

step "coi health"
vm coi health 2>/dev/null | grep -E '\[(FAIL|WARN)\]|^STATUS: ' || true

cat <<EOF

Done. Start a session:
  cd ~/coi/projects/<app>     # a clone of your project
  limactl shell $VM
  coi shell                   # rails; or --profile node|rust|python|base

Before a container may push to a repo, protect it and grant the container
account access (once per repo, as yourself):
  ./github-grant.sh <container-account> <owner>/<repo>
EOF
