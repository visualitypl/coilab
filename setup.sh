#!/usr/bin/env bash
# Sets up the coi VM on an Apple Silicon Mac from this repo. Safe to re-run:
# every step checks whether it's already done, so it also repairs a partial
# setup and upgrades coi after COI_VERSION changes.
#
#   ./setup.sh               coi-default, coi-base and every stack image
#   ./setup.sh rails node    coi-default, coi-base and only these stacks
#   ./setup.sh base          coi-default and coi-base only
#   ./setup.sh --no-1password ...   containers get no GitHub access
#
# GitHub access for containers goes through ~/.ssh/coi-agent.sock, a link to
# 1Password's SSH agent (README, "GitHub access"). --no-1password points it
# at nothing; a link you point at another agent yourself is left alone.
#
# The README lists the same steps for doing them by hand.
set -euo pipefail

COI_VERSION="v0.13.0"
ALL_STACKS=(rails node rust python)
VM="${COI_VM:-coi}"

REPO="$(cd "$(dirname "$0")" && pwd)"
PROJECTS="$HOME/coi/projects"
TOKEN_FILE="$REPO/home/.claude-oauth-token"
AGENT_LINK="$HOME/.ssh/coi-agent.sock"   # lima.yaml forwards this into the VM
OP_APP="/Applications/1Password.app"
OP_GROUP="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password"
OP_SOCK="$OP_GROUP/t/agent.sock"
# Not a documented interface: read only to check two settings, skipped if absent.
OP_SETTINGS="$OP_GROUP/Library/Application Support/1Password/Data/settings/settings.json"
OP_AGENT_TOML="$HOME/.config/1Password/ssh/agent.toml"
OP_VAULT="coi"
OP_KEY_TITLE="coi GitHub"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
vm() { limactl shell --workdir / "$VM" -- "$@"; }
vm_running() { [ "$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null)" = "Running" ]; }

stacks=()
profiles_given=false
use_1password=true
for arg in "$@"; do
  case "$arg" in
    --no-1password) use_1password=false ;;
    base) profiles_given=true ;;
    rails|node|rust|python) profiles_given=true; stacks+=("$arg") ;;
    *) die "unknown argument '$arg' (expected: --no-1password, base ${ALL_STACKS[*]})" ;;
  esac
done
$profiles_given || stacks=("${ALL_STACKS[@]}")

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

step "SSH agent for containers"
# lima.yaml forwards $AGENT_LINK into the VM and coi forwards it into every
# container. By default it's 1Password's agent, which asks for approval on
# every use; "none" (a dangling link) means no GitHub access from containers.
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
agent_target="$(readlink "$AGENT_LINK" 2>/dev/null || true)"
[ -n "$agent_target" ] || [ ! -e "$AGENT_LINK" ] ||
  die "$AGENT_LINK exists and isn't a link; move it away and re-run"
if ! $use_1password && { [ -z "$agent_target" ] || [ "$agent_target" = "$OP_SOCK" ]; }; then
  agent_target=none
  ln -sfn none "$AGENT_LINK"
elif [ -z "$agent_target" ]; then
  agent_target="$OP_SOCK"
  ln -sfn "$OP_SOCK" "$AGENT_LINK"
fi
case "$agent_target" in
  "$OP_SOCK") agent=1password; note "1Password" ;;
  none) agent=none
    note "none: containers have no GitHub access; push from the Mac."
    note "For 1Password later: rm $AGENT_LINK && ./setup.sh" ;;
  *) agent=custom
    note "your own agent at $agent_target (left as it is)."
    note "Containers can use every key it offers; never one of your own GitHub account." ;;
esac

if [ "$agent" = 1password ]; then
step "1Password"
# brew_cask <cask>: install, or reinstall when Homebrew still lists it but
# its files are gone (e.g. the app was moved to the Trash).
brew_cask() {
  command -v brew >/dev/null || die "install Homebrew (https://brew.sh), or $1 by hand"
  if brew list --cask "$1" >/dev/null 2>&1; then
    note "reinstalling $1 with Homebrew (it's registered but missing)"
    HOMEBREW_NO_ENV_HINTS=1 brew reinstall --cask "$1"
  else
    note "installing $1 with Homebrew"
    HOMEBREW_NO_ENV_HINTS=1 brew install --cask "$1"
  fi
}
[ -d "$OP_APP" ] || brew_cask 1password
[ -d "$OP_APP" ] || die "1Password isn't in /Applications after installing it (output above)"
# The CLI creates the vault and the key once the app lets it (op_todo below).
command -v op >/dev/null || brew_cask 1password-cli
command -v op >/dev/null || die "the 1Password CLI (op) isn't on PATH after installing it (output above)"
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
note "ok: $OP_APP, $(op --version | sed 's/^/op /')"
fi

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

agent_keys() { SSH_AUTH_SOCK="$AGENT_LINK" ssh-add -L 2>/dev/null || true; }
count_lines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }
op_setting() { grep -Fq "\"$1\": $2" "$OP_SETTINGS"; }

# Prints the next thing to do in the 1Password app, or nothing when the
# agent offers exactly the keys of the vault. Creates the vault and the key
# itself once the CLI can reach the app.
op_todo() {
  if ! pgrep -xq 1Password; then
    if open "$OP_APP" 2>/dev/null; then
      echo "Step 1 of 4, in the 1Password app (it just opened): sign in, or create an account."
    else
      echo "Step 1 of 4: open 1Password ($OP_APP) and sign in, or create an account."
    fi
    return
  fi
  if [ -f "$OP_SETTINGS" ]; then
    op_setting sshAgent.enabled true || {
      echo "Step 2 of 4, in the 1Password app: turn on its SSH agent."
      echo "  1. Sign in, if you haven't yet."
      echo "  2. In the sidebar, click Developer, then SSH Agent, then \"Set up the SSH Agent\"."
      echo "  3. Asked about key names: click \"Use Key Names\"."
      echo "  4. Asked to change ~/.ssh/config: close that dialog with the X. Don't copy"
      echo "     or edit; your own ssh would then log in to GitHub as the containers' account."
      return
    }
    op_setting sshAgent.sshAuthorizatonModel '"request"' || {
      echo "Step 3 of 4, in the 1Password app: make it ask on every use of the key."
      echo "  1. Menu bar: 1Password > Settings... (Cmd-,), then the Developer tab."
      echo "  2. Under Advanced, set \"Ask approval for each new\" to \"request\"."
      return
    }
  fi
  [ -n "$(op account list 2>/dev/null)" ] || {
    echo "Step 4 of 4, in the 1Password app: let this script use the 1Password CLI."
    echo "  1. Menu bar: 1Password > Settings... (Cmd-,), then the Developer tab."
    echo "  2. Turn on \"Integrate with 1Password CLI\"."
    echo "  Then press Enter here: the script creates the vault \"$OP_VAULT\" with the SSH key"
    echo "  \"$OP_KEY_TITLE\" in it by itself. Approve 1Password's prompt; create nothing by hand."
    return
  }
  if ! op vault get "$OP_VAULT" >/dev/null 2>&1; then
    op vault create "$OP_VAULT" --icon wrench >/dev/null ||
      { echo "Couldn't create the \"$OP_VAULT\" vault; create it in 1Password (keep it unshared)."; return; }
    note "created the \"$OP_VAULT\" vault (keep it unshared)" >&2
  fi
  local items vault_keys
  items="$(op item list --vault "$OP_VAULT" --categories "SSH Key" --format json)" ||
    { echo "Couldn't list the \"$OP_VAULT\" vault with the 1Password CLI (error above)."; return; }
  vault_keys="$(grep -c '"id": "' <<<"$items" || true)"
  if [ "$vault_keys" -eq 0 ]; then
    op item create --category ssh --ssh-generate-key ed25519 --vault "$OP_VAULT" \
      --title "$OP_KEY_TITLE" >/dev/null ||
      { echo "Couldn't create the key; in the \"$OP_VAULT\" vault: New Item > SSH Key > Generate (Ed25519)."; return; }
    note "generated the \"$OP_KEY_TITLE\" key (Ed25519) in the \"$OP_VAULT\" vault" >&2
    vault_keys=1
    sleep 2   # the agent picks up new keys asynchronously
  fi
  local offered
  offered="$(count_lines "$(agent_keys)")"
  if [ "$offered" -gt "$vault_keys" ]; then
    echo "1Password's agent offers $offered keys but the \"$OP_VAULT\" vault has $vault_keys: it hasn't"
    echo "  applied $OP_AGENT_TOML. Quit 1Password (Cmd-Q), open it again and unlock it."
  elif [ "$offered" -lt "$vault_keys" ]; then
    echo "1Password's agent doesn't offer the \"$OP_VAULT\" keys yet: unlock 1Password."
  fi
}

step "GitHub key"
case "$agent" in
  none) note "skipped (no agent for containers)" ;;
  1password)
    while todo="$(op_todo)"; [ -n "$todo" ]; do
      printf '%s\n' "$todo" | sed 's/^/    /'
      [ -t 0 ] || break
      read -rp "    Press Enter when done (Ctrl-C to finish later): " _
    done ;;
esac
keys="$(agent_keys)"
if [ "$agent" != none ] && [ -z "$keys" ]; then
  note "MISSING: the agent offers no key, so containers have no GitHub access (README, \"GitHub access\")"
elif [ "$agent" != none ]; then
  note "public key(s) offered to containers:"
  printf '%s\n' "$keys" | sed 's/^/      /'
  [ "$(count_lines "$keys")" -eq 1 ] ||
    note "WARNING: more than one key; containers can use each of them"
  vm ssh-add -l >/dev/null 2>&1 ||
    die "the VM can't reach the agent; restart the VM (limactl stop $VM && limactl start $VM) and re-run"
  note "the VM reaches the agent"
  me="$(gh api user --jq .login 2>/dev/null || true)"
  while [ -t 0 ]; do
    note "Checking which GitHub account the key logs in as; approve the request."
    out="$(vm ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -T git@github.com 2>&1 || true)"
    login="$(sed -n 's/^Hi \([^!]*\)!.*/\1/p' <<<"$out")"
    if [ -n "$login" ]; then
      [ "$login" != "$me" ] ||
        die "the key logs in as your own account ($me), so containers would reach all your repos; put it on the containers' separate account"
      note "the key logs in as GitHub user '$login'"
      break
    fi
    if [[ "$out" == *"Permission denied"* ]] && [ "$(count_lines "$keys")" -eq 1 ]; then
      printf '%s' "$keys" | pbcopy
      note ""
      note "Last step, on GitHub: add the key to the containers' GitHub account."
      note "The key is ready in 1Password; there's nothing more to do there. GitHub"
      note "doesn't know it yet. Its public half (safe to share) is in your clipboard."
      note "  1. In a private browser window, sign in to GitHub as the containers'"
      note "     account, not your own (create it first if needed: https://github.com/signup)."
      note "  2. Open https://github.com/settings/ssh/new"
      note "  3. Title: coi. Key type: Authentication Key. Key: paste (Cmd-V)."
      note "     Click \"Add SSH key\"."
      note "Never add it to your own account: containers would reach all your repos."
    else
      note "GitHub didn't accept the key: $out"
    fi
    read -rp "    Press Enter when it's added, to check again (Ctrl-C to finish later): " _
  done
fi

step "coi health"
vm coi health 2>/dev/null | grep -E '\[(FAIL|WARN)\]|^STATUS: ' || true

cat <<EOF

Done. Start a session:
  cd ~/coi/projects/<app>     # a clone of your project
  limactl shell $VM
  coi shell                   # rails; or --profile node|rust|python|base

Containers reach only the repos the containers' GitHub account is invited
to (once per repo, as yourself):
  ./github-access.sh grant <account> <owner>/<repo>
EOF
