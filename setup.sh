#!/usr/bin/env bash
# Sets up the coi VM on an Apple Silicon Mac from this repo. Safe to re-run:
# every step checks whether it's already done, so it also repairs a partial
# setup and upgrades coi after COI_VERSION changes. Options: ./setup.sh --help
#
# Stacks (coi/profiles/) are images coi-<stack> built on coi-base. Setup
# builds none: coilab builds a stack's image the first time a project needs
# it (or --add-stack builds it here). A stack counts as installed when its
# image is in the VM, so every run keeps (and after a coi upgrade, rebuilds)
# all of them.
#
# GitHub access for containers goes through ~/.ssh/coi-agent.sock, a link to
# 1Password's SSH agent (README, "GitHub access"). --no-1password points it
# at nothing; a link you point at another agent yourself is left alone, flag
# or not (remove it first to turn that agent off).
#
# The README lists the same steps for doing them by hand.
set -euo pipefail

COI_VERSION="v0.20.0"
COI_REPO="coipond/coi"   # moved from mensfeld/code-on-incus in v0.14.0
# sha256 of that version's installer (install.sh at the tag) and of its
# coi-linux-arm64 binary (the release's checksums.txt). Written down here,
# so a tag or a release that is changed later doesn't get installed. On an
# upgrade, replace both along with COI_VERSION (CLAUDE.md, "coi upgrade").
COI_INSTALL_SHA256="a80a1694c0ea108057df71b7b371519cc8bd0da4410a050acc70011b942f55e9"
COI_SHA256="8825870b987109079fed6f9686090b383b31e6b2591e649f7018f2a4af89132e"
ALL_STACKS=(rails node rust python)
# Containers live in one storage pool in the VM; the VM's disk is the pool
# plus room for Ubuntu, the image tarballs and builds. Both are sparse files
# on the Mac, so these are caps, used only as they fill.
POOL_DEFAULT_GIB=250
VM_OVERHEAD_GIB=30
VM="${COI_VM:-coi}"

REPO="$(cd "$(dirname "$0")" && pwd)"
PROJECTS="$HOME/coilab/projects"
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
die() {
  printf '\n\033[31mSetup stopped:\033[0m %s\n' "$1" >&2
  shift
  local line
  for line in "$@"; do printf '    %s\n' "$line" >&2; done
  exit 1
}
vm() { limactl shell --workdir / "$VM" -- "$@"; }
vm_running() { [ "$(limactl list --format '{{.Status}}' "$VM" 2>/dev/null)" = "Running" ]; }
# Waits for Enter; the text says what the user should have done first.
pause() { read -rp "    $1 (Ctrl-C stops setup; run it again to continue): " _; }
# Like pause, for steps that can wait: typing "later" returns 1, and setup
# goes on without the step (listed at the end; the next run asks again).
pause_or_later() {
  local answer
  read -rp "    $1, or type 'later' to skip this for now: " answer
  [ "$answer" != later ]
}
# Things that still need the user after this run; listed at the end.
pending=()

# in_list <word> <list...>
in_list() { local x="$1" y; shift; for y in "$@"; do [ "$x" = "$y" ] && return 0; done; return 1; }

usage() {
  cat <<EOF
Usage: ./setup.sh [options]

Sets up, repairs or upgrades the coi VM on this Mac. Safe to run again at any
time: steps already done are skipped, installed stacks are kept.

Stacks are the images projects run in, one per language: ${ALL_STACKS[*]}.
Setup installs the base images only; a project without code needs no more.
'cl' builds a stack the first time a project uses it (5-10 minutes), and
every later run of setup keeps the installed ones.

Options:
  --add-stack <stack>   Build this stack now instead of on first use
                        ($(IFS='|'; echo "${ALL_STACKS[*]}")). Repeat for more:
                        --add-stack node --add-stack rust
  --no-1password        Containers get no GitHub access through 1Password
                        (README, "Without 1Password").
  --reset               Delete the VM first, with every container, image and
                        database in it, and set it up from scratch. Asks before
                        deleting. Keeps project clones (they're on the Mac), the
                        Claude token, 1Password and the GitHub CLI.
  -h, --help            Show this help.

Examples:
  ./setup.sh                          first install, or repair / upgrade
  ./setup.sh --add-stack node         build the node stack ahead of its first use
  ./setup.sh --reset                  start over
EOF
}
usage_error() {
  printf '\n\033[31m%s\033[0m\n\n' "$1" >&2
  usage >&2
  exit 2
}

ARGS=("$@")        # the original options, for re-running from another place
stacks=()          # stacks to add, from --add-stack
use_1password=true
reset=false
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --add-stack|--add-stack=*)
      if [ "$1" = --add-stack ]; then
        [ $# -ge 2 ] || usage_error "--add-stack needs a stack name (${ALL_STACKS[*]})."
        s="$2"; shift
      else
        s="${1#--add-stack=}"
      fi
      in_list "$s" "${ALL_STACKS[@]}" ||
        usage_error "--add-stack: '$s' isn't a stack; choose from: ${ALL_STACKS[*]}."
      in_list "$s" ${stacks[@]+"${stacks[@]}"} || stacks+=("$s") ;;
    --no-1password) use_1password=false ;;
    --reset) reset=true ;;
    *) usage_error "Unknown option '$1'." ;;
  esac
  shift
done

step "Checking the Mac"
[ "$(uname -s)" = "Darwin" ] || die "this setup is for macOS."
[ "$(uname -m)" = "arm64" ] || die "this setup needs a Mac with Apple Silicon; Intel Macs aren't supported."

# git comes with Apple's Command Line Tools.
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install >/dev/null 2>&1 || true
  die "macOS needs its Command Line Tools (they include git)." \
      "An installer window just opened; when it has finished, run ./setup.sh again."
fi
note "Command Line Tools (git): installed."

# lima.yaml mounts ~/coilab/{coi,home} and ~/coilab/projects.
if [ "$REPO" != "$HOME/coilab" ]; then
  [ ! -e "$HOME/coilab" ] ||
    die "this copy is at $REPO, but the VM reads its configuration from" \
        "~/coilab, which already exists. Run ./setup.sh from there," \
        "and delete this copy if you don't need it."
  step "Moving this repository to ~/coilab"
  note "The VM reads its configuration from exactly ~/coilab, so setup"
  note "moves this repository there (moved, not copied):"
  note "  from: $REPO"
  note "  to:   $HOME/coilab"
  note "Afterwards $REPO no longer exists. Your terminal stays in that"
  note "deleted folder: when setup finishes, run  cd ~/coilab"
  [ -t 0 ] ||
    die "moving the repository needs your confirmation; run ./setup.sh in a terminal," \
        "or move it yourself:  mv \"$REPO\" ~/coilab"
  pause "Press Enter to move it"
  mv "$REPO" "$HOME/coilab" ||
    die "couldn't move the repository (error above). Move it yourself:" \
        "  mv \"$REPO\" ~/coilab" \
        "then run ~/coilab/setup.sh"
  note "Moved. Continuing from ~/coilab."
  COI_SETUP_MOVED_FROM="$REPO" exec "$HOME/coilab/setup.sh" ${ARGS[@]+"${ARGS[@]}"}
fi
note "This repository is at ~/coilab, where the VM expects it."

# Homebrew installs Lima, 1Password and the GitHub CLI.
if ! command -v brew >/dev/null; then
  if [ ! -x /opt/homebrew/bin/brew ]; then
    [ -t 0 ] || die "Homebrew is missing; run ./setup.sh in a terminal to install it."
    note "Installing Homebrew, the package manager setup uses for everything else."
    note "Its installer asks for your Mac password and explains what it does."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi
  eval "$(/opt/homebrew/bin/brew shellenv)"
  if ! grep -qs 'brew shellenv' "$HOME/.zprofile"; then
    # shellcheck disable=SC2016  # written literally, expanded by zsh later
    echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> "$HOME/.zprofile"
    note "Added Homebrew to ~/.zprofile, so 'brew' works in new terminals."
  fi
fi
export HOMEBREW_NO_ENV_HINTS=1
note "Homebrew: installed."

# Commits made in containers use the Mac's git name and email.
git_name="$(git config --global user.name || true)"
git_email="$(git config --global user.email || true)"
if [ -z "$git_name" ] || [ -z "$git_email" ]; then
  [ -t 0 ] ||
    die "set your git name and email on the Mac first; commits made in containers use them:" \
        "  git config --global user.name \"Your Name\"" \
        "  git config --global user.email \"you@example.com\""
  note "Git has no name and email yet. Commits (on the Mac and in containers) use them."
  while [ -z "$git_name" ]; do read -rp "    Your name, e.g. Jane Doe: " git_name; done
  while [ -z "$git_email" ]; do read -rp "    Your email (the one GitHub knows): " git_email; done
  git config --global user.name "$git_name"
  git config --global user.email "$git_email"
fi
note "Git identity: $git_name <$git_email>."

if ! command -v limactl >/dev/null; then
  note "Installing Lima (runs the Linux VM) with Homebrew."
  brew install lima
fi
mkdir -p "$PROJECTS"
note "Lima $(limactl --version | awk '{print $NF}') is installed. Put project clones in $PROJECTS."

# Mac commands (mac/coilab.sh): `coilab` (alias `cl`), which starts and
# drives project sessions, and `coi`, which runs coi in the VM in the current
# folder. Loaded only while the file exists.
if ! grep -qsF 'coilab/mac/coilab.sh' "$HOME/.zshrc"; then
  # shellcheck disable=SC2016  # written literally, expanded by zsh later
  printf '\n%s\n' '[ -f "$HOME/coilab/mac/coilab.sh" ] && . "$HOME/coilab/mac/coilab.sh"   # coilab, cl and coi commands' >> "$HOME/.zshrc"
  note "Added the 'coilab' (short: 'cl') and 'coi' commands to ~/.zshrc (mac/coilab.sh)."
  note "They work in terminals opened from now on."
fi

step "GitHub access for containers"
# lima.yaml forwards $AGENT_LINK into the VM and coi forwards it into every
# container. By default it's 1Password's agent, which asks for approval on
# every use; "none" (a dangling link) means no GitHub access from containers.
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
agent_target="$(readlink "$AGENT_LINK" 2>/dev/null || true)"
[ -n "$agent_target" ] || [ ! -e "$AGENT_LINK" ] ||
  die "$AGENT_LINK exists but isn't a symbolic link." \
      "Setup uses that path to connect containers to an SSH agent. Check what the file" \
      "is, rename it, then run ./setup.sh again."
# Whether agent.toml limits 1Password's agent to the "coi" vault and nothing
# else. Every container reaches this agent, so any other vault or key entry in
# it is a key containers could use. Absent is fine: setup writes a safe one
# below. Anything that isn't exactly one [[ssh-keys]] block naming the "coi"
# vault counts as unsafe, so a line setup doesn't recognise can't widen it.
op_agent_toml_safe() {
  [ -e "$OP_AGENT_TOML" ] || return 0
  local line headers=0 vaults=0
  while IFS= read -r line; do
    line="${line%%#*}"
    line="$(printf '%s' "$line" | tr -d '[:space:]')"
    [ -z "$line" ] && continue
    case "$line" in
      "[[ssh-keys]]") headers=$((headers + 1)) ;;
      "vault=\"$OP_VAULT\"") vaults=$((vaults + 1)) ;;
      *) return 1 ;;
    esac
  done < "$OP_AGENT_TOML"
  [ "$headers" = 1 ] && [ "$vaults" = 1 ]
}
if ! $use_1password && { [ -z "$agent_target" ] || [ "$agent_target" = "$OP_SOCK" ]; }; then
  agent_target=none
  ln -sfn none "$AGENT_LINK"
elif [ -z "$agent_target" ] || [ "$agent_target" = "$OP_SOCK" ]; then
  # Heading for 1Password's agent, which every container reaches. Refuse to
  # wire it in (or to leave it wired) while agent.toml could offer a key
  # outside the "coi" vault — the later check only warned, after the link.
  op_agent_toml_safe ||
    die "$OP_AGENT_TOML exists but doesn't limit 1Password to the \"$OP_VAULT\" vault alone." \
        "Every coi container can use every key that file lets the agent offer, so setup won't" \
        "connect containers to 1Password until it names only the \"$OP_VAULT\" vault. Make it" \
        "exactly two lines —  [[ssh-keys]]  and  vault = \"$OP_VAULT\"  — or remove the file and" \
        "let setup write it, then run ./setup.sh again."
  agent_target="$OP_SOCK"
  ln -sfn "$OP_SOCK" "$AGENT_LINK"
fi
case "$agent_target" in
  "$OP_SOCK") agent=1password
    note "Containers will use an SSH key kept in 1Password, and 1Password will ask you"
    note "to approve every use. The app setup comes at the end of this run." ;;
  none) agent=none
    note "Off: containers can't reach GitHub; you push from the Mac."
    note "To turn on 1Password later: rm $AGENT_LINK && ./setup.sh" ;;
  *) agent=custom
    note "Containers use your own SSH agent at $agent_target (left as it is)."
    note "They can use every key it holds, so it should hold only the key of the"
    note "containers' GitHub account." ;;
esac

if [ "$agent" = 1password ]; then
  step "Installing 1Password"
  # brew_cask <cask> <name>: install, or reinstall when Homebrew still lists
  # it but its files are gone (e.g. the app was moved to the Trash).
  brew_cask() {
    command -v brew >/dev/null ||
      die "Homebrew is needed to install $2: https://brew.sh (or install $2 yourself)," \
          "then run ./setup.sh again."
    if brew list --cask "$1" >/dev/null 2>&1; then
      note "Reinstalling $2: Homebrew lists it, but its files are missing."
      HOMEBREW_NO_ENV_HINTS=1 brew reinstall --cask "$1"
    else
      note "Installing $2 with Homebrew."
      HOMEBREW_NO_ENV_HINTS=1 brew install --cask "$1"
    fi
  }
  [ -d "$OP_APP" ] || brew_cask 1password "the 1Password app"
  [ -d "$OP_APP" ] ||
    die "the installation finished, but $OP_APP isn't there." \
        "Check the Homebrew output above, then run ./setup.sh again."
  # The CLI creates the vault and the key once the app lets it (op_todo below).
  command -v op >/dev/null || brew_cask 1password-cli "the 1Password command-line tool (op)"
  command -v op >/dev/null ||
    die "the installation finished, but this terminal can't find 'op'," \
        "the 1Password command-line tool. Check the Homebrew output above."
  # The agent is shared with every container, so it may offer only the keys in
  # the "coi" vault. Without this file it offers every SSH key in the default
  # vault, personal ones included.
  if [ ! -e "$OP_AGENT_TOML" ]; then
    mkdir -p "$(dirname "$OP_AGENT_TOML")"
    cat > "$OP_AGENT_TOML" <<EOF
# Written by ~/coilab/setup.sh. coi containers can use every key
# this agent offers, so it offers only the keys in the "$OP_VAULT" vault.
[[ssh-keys]]
vault = "$OP_VAULT"
EOF
    note "Wrote $OP_AGENT_TOML: 1Password will offer only the keys"
    note "in a vault named \"$OP_VAULT\", so containers never see your other SSH keys."
  elif ! grep -qx "vault = \"$OP_VAULT\"" "$OP_AGENT_TOML"; then
    note "WARNING: $OP_AGENT_TOML exists and doesn't name the \"$OP_VAULT\" vault."
    note "Containers can use every key it lets 1Password offer. Review it; this entry"
    note "limits 1Password to the \"$OP_VAULT\" vault:  [[ssh-keys]]  vault = \"$OP_VAULT\""
    pending+=("Review $OP_AGENT_TOML: containers can use every key it allows.")
  fi
  note "Installed: the 1Password app and its command-line tool ($(op --version))."
fi

if $reset && limactl list --quiet 2>/dev/null | grep -qx "$VM"; then
  step "Deleting the VM '$VM' (--reset)"
  note "This deletes the VM with every container in it: installed gems and packages,"
  note "databases, Claude's session history. Kept: the project clones in $PROJECTS"
  note "(they're on the Mac), the Claude token, 1Password and the GitHub CLI."
  if vm_running; then
    running="$(vm incus list --format csv --columns n 2>/dev/null || true)"
    [ -z "$running" ] || { note "Containers in it now:"; printf '%s\n' "$running" | sed 's/^/      /'; }
  fi
  [ -t 0 ] || die "--reset asks for confirmation; run it in a terminal."
  read -rp "    Type 'delete' to delete the VM: " answer
  [ "$answer" = delete ] || die "not confirmed; nothing was deleted."
  limactl delete --force "$VM"
  note "Deleted."
fi

step "Starting the Linux VM '$VM' (Lima)"
if ! limactl list --quiet 2>/dev/null | grep -qx "$VM"; then
  pool_gib="$POOL_DEFAULT_GIB"
  if [ -t 0 ]; then
    note "Every project's container (packages, gems, databases) lives in one storage"
    note "pool in the VM. Its size is a cap: space on the Mac is used only as it fills."
    while :; do
      read -rp "    Pool size in GiB, at least 50 [$POOL_DEFAULT_GIB]: " answer
      answer="${answer:-$POOL_DEFAULT_GIB}"
      case "$answer" in
        *[!0-9]*) note "A whole number of GiB, please." ;;
        *) if [ "$answer" -ge 50 ]; then pool_gib="$answer"; break; fi
           note "At least 50." ;;
      esac
    done
  fi
  # Size the VM from this Mac: half its memory (at least 6 GiB), and all
  # CPUs but two (at least 4). Change later with limactl edit (CLAUDE.md).
  mac_gib=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
  vm_mem=$(( mac_gib / 2 )); [ "$vm_mem" -ge 6 ] || vm_mem=6
  vm_cpus=$(( $(sysctl -n hw.ncpu) - 2 )); [ "$vm_cpus" -ge 4 ] || vm_cpus=4
  note "The VM gets $vm_cpus CPUs and $vm_mem GiB of memory (this Mac: $mac_gib GiB)."
  limactl create --name "$VM" --tty=false --cpus "$vm_cpus" --memory "$vm_mem" \
    --disk "$((pool_gib + VM_OVERHEAD_GIB))" "$REPO/lima.yaml"
fi
vm_running || limactl start "$VM"
note "The VM is running."

step "Installing coi $COI_VERSION in the VM"
installed="$(vm bash -c 'command -v coi >/dev/null && coi version | head -1' || true)"
if [[ "$installed" != *" $COI_VERSION"* ]]; then
  note "Installing coi, which manages the development containers (was: ${installed:-not installed})."
  # The installer copies over /usr/local/bin/coi, which fails ("Text file
  # busy") while a session runs it. Moving it aside works; running sessions
  # keep the old program, and it comes back if the install fails.
  vm bash -c '[ ! -e /usr/local/bin/coi ] || sudo mv -f /usr/local/bin/coi /usr/local/bin/coi.previous'
  # The installer runs only when it is the file written down above. It exits
  # non-zero on a fresh Lima VM, where Incus init fails; the next step
  # finishes that part.
  vm bash -c "curl -fsSL https://raw.githubusercontent.com/$COI_REPO/$COI_VERSION/install.sh -o /tmp/coi-install.sh &&
    echo '$COI_INSTALL_SHA256  /tmp/coi-install.sh' | sha256sum -c --quiet -" ||
    {
      vm bash -c '[ ! -e /usr/local/bin/coi.previous ] || sudo mv /usr/local/bin/coi.previous /usr/local/bin/coi'
      die "the coi installer for $COI_VERSION couldn't be downloaded, or isn't the file this setup expects" \
          "(COI_INSTALL_SHA256 in setup.sh). It was not run. Check the network and run ./setup.sh again;" \
          "if it stays, the tag was changed after this setup was written: don't install it unchecked."
    }
  vm bash -c "NONINTERACTIVE=1 COI_ASSUME_YES=1 VERSION=$COI_VERSION bash /tmp/coi-install.sh" || true
  if ! vm test -x /usr/local/bin/coi; then
    vm bash -c '[ ! -e /usr/local/bin/coi.previous ] || sudo mv /usr/local/bin/coi.previous /usr/local/bin/coi'
    die "the coi installer failed; see its output above." \
        "If it says 'Could not resolve host: pkgs.zabbly.com', see README.md, \"Setup\"." \
        "Then run ./setup.sh again."
  fi
  vm sudo rm -f /usr/local/bin/coi.previous
fi
# The binary has to be the one written down above (COI_SHA256, taken from the
# release's checksums.txt when this version was chosen), on every run.
vm bash -c "[ \"\$(sha256sum /usr/local/bin/coi | cut -d' ' -f1)\" = $COI_SHA256 ] || {
    sudo rm -f /usr/local/bin/coi
    echo 'The coi program is not the one this setup expects; removed /usr/local/bin/coi from the VM.' >&2
    exit 1
  }" ||
  die "coi doesn't match the checksum recorded for $COI_VERSION (COI_SHA256 in setup.sh; see above)." \
      "Run ./setup.sh again to reinstall it. If it stays, the release was changed after this" \
      "setup was written: don't use it unchecked."
note "$(vm coi version | head -1) is installed; its checksum is the recorded one."

step "Container networking and storage (Incus)"
# On a fresh Lima VM the installer fails with "Failed to automatically find
# an unused IPv4 subnet" and leaves the default profile without devices.
# Asked per device: the layout of `incus profile device list` differs
# between Incus versions (plain names before, a table since 7.x).
has_device() { vm sudo incus profile device get default "$1" type >/dev/null 2>&1; }
if ! has_device eth0; then
  vm sudo incus network show incusbr0 >/dev/null 2>&1 ||
    vm sudo incus network create incusbr0 ipv4.address=10.166.11.1/24 ipv4.nat=true ipv6.address=none
  vm sudo incus profile device add default eth0 nic network=incusbr0 name=eth0
fi
if ! has_device root; then
  # The installer creates zfs-pool, or btrfs-pool where ZFS isn't available.
  pool=""
  for p in zfs-pool btrfs-pool; do
    if vm sudo incus storage show "$p" >/dev/null 2>&1; then pool="$p"; break; fi
  done
  [ -n "$pool" ] ||
    die "the container storage (zfs-pool or btrfs-pool) is missing in the VM." \
        "Repair the coi installation (README.md, \"Setup by hand\"), then run ./setup.sh again."
  vm sudo incus profile device add default root disk pool="$pool" path=/
fi
# The installer sizes the pool at half the VM disk; grow it to the disk minus
# the overhead (the size chosen at VM creation). A grown VM disk
# (limactl edit --disk) grows the pool on the next run. Never shrinks.
pool="$(vm sudo incus profile device get default root pool)"
pool_size="$(vm sudo incus storage get "$pool" size)"   # e.g. 50GiB
pool_gib=$(( $(limactl list --format '{{.Disk}}' "$VM") / 1024 / 1024 / 1024 - VM_OVERHEAD_GIB ))
if [[ "$pool_size" =~ ^[0-9]+GiB$ ]] && [ "$pool_gib" -gt "${pool_size%GiB}" ]; then
  vm sudo incus storage set "$pool" size="${pool_gib}GiB"
  pool_size="${pool_gib}GiB"
fi
note "Networking and storage are configured; containers can use up to $pool_size ($pool)."

step "Permission to manage containers"
if ! vm id -nG | grep -qw incus-admin; then
  # The group applies to new logins only after a VM restart.
  [ -z "$(vm sudo incus list --format csv --columns n)" ] ||
    die "the VM needs a restart to apply this permission, but it has containers." \
        "When you can stop them, run on the Mac:" \
        "  limactl stop $VM && limactl start $VM" \
        "Then run ./setup.sh again."
  note "Restarting the VM to apply it."
  limactl stop "$VM"
  limactl start "$VM"
fi
note "Your VM user can manage containers."

step "Name and email for commits in containers"
[ "$(vm git config --global user.name || true)" = "$git_name" ] || vm git config --global user.name "$git_name"
[ "$(vm git config --global user.email || true)" = "$git_email" ] || vm git config --global user.email "$git_email"
note "$git_name <$git_email> (from your Mac's git config)"

step "coi's automatic repairs"
# Adds the passwordless sudo rules coi needs for network isolation.
vm coi health --fix >/dev/null 2>&1 || true
note "Done; the final check at the end shows anything left."

step "Container images"
note "Images are the starting point of each container. The first run builds them"
note "(10-15 minutes, no input needed); later runs keep them until coi is upgraded"
note "or a profile's build script changes."
# The VM records what the images were last built with: the coi version and
# the profiles' build scripts (a change to one, such as the gateway relay in
# base, needs new images). Written only after every build has succeeded, so
# an interrupted rebuild resumes on the next run.
IMAGES_MARK='$HOME/.coi-images-built-with'
images_version="$COI_VERSION $(cat "$REPO"/coi/profiles/*/build.sh | shasum -a 256 | cut -c1-12)"
rebuild=false
[ "$(vm bash -c "cat $IMAGES_MARK 2>/dev/null" || true)" = "$images_version" ] || rebuild=true
build() {
  local image="$1"; shift
  if $rebuild || ! vm incus image info "$image" >/dev/null 2>&1; then
    note "Building $image."
    vm coi build --force "$@"
  else
    note "Keeping $image."
  fi
}
# The stacks to have: those already installed (their image is in the VM) plus
# the ones asked for. None is fine: coilab builds a stack on first use.
# ${a[@]+...}: macOS bash 3.2 treats an empty array as unset under set -u.
wanted=()
for s in "${ALL_STACKS[@]}"; do
  if in_list "$s" ${stacks[@]+"${stacks[@]}"} || vm incus image info "coi-$s" >/dev/null 2>&1; then
    wanted+=("$s")
  fi
done
build coi-default
build coi-base --profile base
for s in ${wanted[@]+"${wanted[@]}"}; do
  build "coi-$s" --profile "$s"
done
$rebuild && vm bash -c "echo '$images_version' > $IMAGES_MARK"
# Each build keeps the previous versions (about 1.5 GB each); three of every
# image filled the VM's disk. Keep only the current one: containers created
# from an older one are unaffected.
for p in default base "${ALL_STACKS[@]}"; do
  vm coi image cleanup "coi-$p-" --keep 1 >/dev/null 2>&1 || true
done
# Build containers leave firewall rules behind.
vm coi clean --orphans --force >/dev/null 2>&1 || true
not_installed=()
for s in "${ALL_STACKS[@]}"; do
  in_list "$s" ${wanted[@]+"${wanted[@]}"} || not_installed+=("$s")
done
note "Installed stacks: ${wanted[*]:-none yet (only the base images)}."
[ ${#not_installed[@]} -eq 0 ] ||
  note "The others (${not_installed[*]}) are built when a project first needs one."

step "Claude sign-in for containers"
if [ -s "$TOKEN_FILE" ]; then
  chmod 600 "$TOKEN_FILE"
  note "Using the saved token in home/.claude-oauth-token, created"
  note "$(stat -f %Sm -t %Y-%m-%d "$TOKEN_FILE"). Tokens last one year; replace it sooner if sessions"
  note "stop signing in (README, \"Claude token\")."
elif [ -t 0 ]; then
  # Anthropic's installer (checks the download against its manifest), the
  # same install the containers use. It puts claude in ~/.local/bin.
  if ! command -v claude >/dev/null && [ ! -x "$HOME/.local/bin/claude" ]; then
    note "Installing Claude Code on the Mac (it creates the token) with Anthropic's installer."
    curl -fsSL https://claude.ai/install.sh | bash
  fi
  claude_bin="$(command -v claude || echo "$HOME/.local/bin/claude")"
  # macOS kills a program it can't verify ("zsh: killed", "Apple could not
  # verify..."); find out here, not in the other terminal.
  "$claude_bin" --version >/dev/null 2>&1 ||
    die "Claude Code ($claude_bin) is installed but macOS won't run it." \
        "Reinstall it with Anthropic's installer (if it came from Homebrew, first" \
        "brew uninstall --cask claude-code):" \
        "  curl -fsSL https://claude.ai/install.sh | bash" \
        "Then run ./setup.sh again."
  note "Containers need a Claude token to start sessions. Keep this terminal open,"
  note "and in another terminal on the Mac run:"
  note "  $claude_bin setup-token"
  note "(Claude Code, signed in to your Claude plan). It opens the browser, then prints"
  note "a token. Copy it, come back here, paste it and press Enter. Nothing is shown"
  note "while you paste. It's saved to home/.claude-oauth-token for the containers."
  read -rsp "    Paste the token, then press Enter: " token; echo
  [ -n "$token" ] || die "no token was entered. Run ./setup.sh again to try again."
  (umask 077 && printf '%s\n' "$token" > "$TOKEN_FILE")
  note "Saved."
else
  note "Missing, and this run can't ask for it (no terminal input)."
  pending+=("Claude token: run ./setup.sh in a terminal, or see README.md, \"Claude token\".")
fi

step "Gateway: the containers' only way out"
# Containers have no network (coi/config.toml). Each reaches one Unix socket
# of the gateway in the VM: a small proxy (coi/gateway/coilab-gateway.py)
# that lets through the hosts on the project's list, and Caddy, which sends
# Claude's requests on to Anthropic with the token, so the token never enters
# a container. Both run from the read-only coi/ mount, as your VM user.
if ! vm bash -c 'command -v caddy >/dev/null'; then
  note "Installing Caddy in the VM (Ubuntu's package)."
  # Masked first, so the package can't start its own web server on port 80.
  vm sudo systemctl mask caddy.service >/dev/null 2>&1
  vm sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq caddy >/dev/null
fi
vm_user="$(vm id -un)"
# The projects' lists of allowed hosts; coilab writes them (cl policy).
vm sudo install -d -o "$vm_user" -g "$vm_user" -m 700 /etc/coilab-gateway /etc/coilab-gateway/policies
# install_unit <name>: the unit from stdin; prints "changed" when it differs.
install_unit() {
  vm sudo bash -c 'f="/etc/systemd/system/$1"; new="$(cat)"
    [ "$new" = "$(cat "$f" 2>/dev/null)" ] && exit 0
    printf "%s\n" "$new" > "$f"; echo changed' _ "$1"
}
units_changed="$(
  install_unit coilab-anthropic.service <<EOF
[Unit]
Description=coilab gateway: Claude's requests, sent on to Anthropic with the token
RequiresMountsFor=$REPO/coi $REPO/home
After=network-online.target
Wants=network-online.target

[Service]
User=$vm_user
RuntimeDirectory=coilab-anthropic
RuntimeDirectoryMode=0700
ExecStart=/bin/sh $REPO/coi/gateway/anthropic-proxy.sh
Restart=always
RestartSec=5
RestartPreventExitStatus=78
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
EOF
  install_unit coilab-gateway.service <<EOF
[Unit]
Description=coilab gateway: the containers' way out, one socket per project
RequiresMountsFor=$REPO/coi
After=network-online.target coilab-anthropic.service
Wants=network-online.target coilab-anthropic.service

[Service]
User=$vm_user
RuntimeDirectory=coilab-gateway
RuntimeDirectoryMode=0700
ExecStart=/usr/bin/python3 -I $REPO/coi/gateway/coilab-gateway.py --socket-dir /run/coilab-gateway/sockets --policy-dir /etc/coilab-gateway/policies --anthropic-socket /run/coilab-anthropic/anthropic.sock
Restart=always
RestartSec=2
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
EOF
)"
[ -z "$units_changed" ] || vm sudo systemctl daemon-reload
vm sudo systemctl enable --quiet coilab-anthropic.service coilab-gateway.service
if [ -s "$TOKEN_FILE" ]; then
  # A restart cuts the requests of running sessions, so only when it's needed:
  # a changed unit, a service that is down, or a token newer than the proxy
  # that read it (it reads the token once, at start).
  if [ -n "$units_changed" ] ||
     ! vm systemctl is-active --quiet coilab-anthropic.service coilab-gateway.service ||
     vm bash -c '[ "$(stat -c %Y "$1")" -gt "$(date -d "$(systemctl show -p ActiveEnterTimestamp --value coilab-anthropic.service)" +%s)" ]' _ "$TOKEN_FILE"; then
    vm sudo systemctl restart coilab-anthropic.service coilab-gateway.service
    sleep 3
  fi
  vm systemctl is-active --quiet coilab-anthropic.service coilab-gateway.service ||
    die "the gateway didn't start in the VM, so sessions would reach nothing." \
        "Its log: limactl shell $VM -- sudo journalctl -u coilab-anthropic -u coilab-gateway -n 30"
  note "Running. Containers reach Claude and their project's allowed hosts through it;"
  note "the Claude token stays in the VM. 'cl policy <project>' shows a project's list."
else
  note "Installed. It starts once the Claude token is saved: run ./setup.sh again then."
fi

agent_keys() { SSH_AUTH_SOCK="$AGENT_LINK" ssh-add -L 2>/dev/null || true; }
count_lines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }
op_setting() { grep -Fq "\"$1\": $2" "$OP_SETTINGS"; }

# Prints the next thing to do in the 1Password app, or nothing when the
# agent offers exactly the keys of the vault. Creates the vault and the key
# itself once the CLI can reach the app.
op_todo() {
  if ! pgrep -xq 1Password; then
    echo "Step 1 of 4: sign in to 1Password"
    if open "$OP_APP" 2>/dev/null; then
      echo "  The 1Password app just opened. Sign in, or create an account if you have none."
    else
      echo "  Open 1Password from Applications. Sign in, or create an account if you have none."
    fi
    echo "  The containers' SSH key will be kept in this account."
    echo "  When you see your vaults, come back here."
    return
  fi
  if [ -f "$OP_SETTINGS" ]; then
    op_setting sshAgent.enabled true || {
      echo "Step 2 of 4: turn on 1Password's SSH agent"
      echo "  It lets containers use the key without the key ever leaving 1Password."
      echo "  In the 1Password app (signed in):"
      echo "  1. In the sidebar, click Developer, then SSH Agent."
      echo "  2. Click \"Set up the SSH Agent\"."
      echo "  3. Asked about key names: click \"Use Key Names\" (prompts then name the key)."
      echo "  4. Shown a snippet for ~/.ssh/config: close that dialog with the X."
      echo "     Don't copy it or let it edit the file: setup connects the containers"
      echo "     itself, and that change would make your own ssh on the Mac use 1Password."
      return
    }
    op_setting sshAgent.sshAuthorizatonModel '"request"' || {
      echo "Step 3 of 4: make 1Password ask before every use of the key"
      echo "  Then nothing reaches GitHub from a container without your Touch ID."
      echo "  1. In the Mac menu bar: 1Password > Settings... (or Cmd-,)."
      echo "  2. Open the Developer tab and find the Advanced section."
      echo "  3. Set \"Ask approval for each new\" to \"request\"."
      return
    }
  fi
  # Already done: the agent offers exactly one key, and agent.toml limits it
  # to the vault (checked above). No op calls, so no CLI access prompt.
  [ "$(count_lines "$(agent_keys)")" -ne 1 ] || return 0
  [ -n "$(op account list 2>/dev/null)" ] || {
    echo "Step 4 of 4: let setup create the key for you"
    echo "  Setup creates a vault \"$OP_VAULT\" with an SSH key \"$OP_KEY_TITLE\" in it, using"
    echo "  1Password's command-line tool (op). The app has to allow that tool once:"
    echo "  1. In the Mac menu bar: 1Password > Settings... (or Cmd-,)."
    echo "  2. Open the Developer tab and turn on \"Integrate with 1Password CLI\"."
    echo "     (In some versions it's in the sidebar instead: Developer > View CLI.)"
    echo "  3. Come back here and press Enter. 1Password then asks you to allow"
    echo "     access (Touch ID); approve it, and setup creates the vault and the key."
    echo "  Don't create the vault or the key yourself."
    return
  }
  # Create the vault only when a successful listing lacks it: a failed
  # lookup (CLI access not granted yet, locked app) isn't a missing vault.
  local vaults
  vaults="$(op vault list --format json)" || {
    echo "Setup couldn't list your 1Password vaults (error above)."
    echo "  Unlock 1Password and approve its request (\"Allow ... CLI access\"), then press Enter."
    return
  }
  if ! grep -q "\"name\": *\"$OP_VAULT\"" <<<"$vaults"; then
    op vault create "$OP_VAULT" --icon wrench >/dev/null || {
      echo "Setup couldn't create the \"$OP_VAULT\" vault (error above)."
      echo "  Create it yourself in 1Password: a vault named \"$OP_VAULT\", shared with nobody."
      return
    }
    note "Created the vault \"$OP_VAULT\" in 1Password. Don't share it with anyone." >&2
  fi
  local items vault_keys
  items="$(op item list --vault "$OP_VAULT" --categories "SSH Key" --format json)" || {
    echo "Setup couldn't read the \"$OP_VAULT\" vault (error above)."
    echo "  Unlock 1Password and approve its request, if it shows one."
    return
  }
  # One "title" per item ("id" also appears in each item's vault object).
  vault_keys="$(grep -c '"title":' <<<"$items" || true)"
  if [ "$vault_keys" -eq 0 ]; then
    op item create --category ssh --ssh-generate-key ed25519 --vault "$OP_VAULT" \
      --title "$OP_KEY_TITLE" >/dev/null || {
      echo "Setup couldn't create the SSH key (error above). Create it yourself:"
      echo "  in 1Password, open the \"$OP_VAULT\" vault, New Item > SSH Key > Generate a New Key,"
      echo "  type Ed25519, title \"$OP_KEY_TITLE\"."
      return
    }
    note "Created the SSH key \"$OP_KEY_TITLE\" in the \"$OP_VAULT\" vault." >&2
    vault_keys=1
    sleep 2   # the agent picks up new keys asynchronously
  fi
  local offered
  offered="$(count_lines "$(agent_keys)")"
  if [ "$offered" -gt "$vault_keys" ]; then
    echo "1Password offers $offered SSH keys, but the \"$OP_VAULT\" vault has $vault_keys."
    echo "  It hasn't loaded $OP_AGENT_TOML yet, which limits it to that vault."
    echo "  Quit 1Password (Cmd-Q), open it again and unlock it."
  elif [ "$offered" -lt "$vault_keys" ]; then
    echo "1Password doesn't offer the key yet. Unlock 1Password."
  fi
}

if [ "$agent" != none ]; then
  step "GitHub CLI, signed in as you"
  # Used below to make sure the containers' key isn't on your own account,
  # and by ./github-access.sh to invite the containers' account to repos.
  if ! command -v gh >/dev/null; then
    note "Installing the GitHub CLI (gh) with Homebrew."
    brew install gh
  fi
  if ! gh auth status -h github.com >/dev/null 2>&1 && [ -t 0 ]; then
    note "Sign in with YOUR OWN GitHub account here, not the containers' one."
    note "Setup uses it to check that the containers' key isn't on your account, and"
    note "./github-access.sh uses it to invite the containers' account to repos."
    note "Git on this Mac will use SSH (clones like git@github.com:owner/repo). If gh"
    note "offers to generate or upload an SSH key, that's your own key for your own"
    note "account; the containers' key stays in 1Password and never goes there."
    gh auth login -h github.com -w -p ssh || true
  fi
  if gh_login="$(gh api user --jq .login 2>/dev/null)"; then
    note "Signed in as '$gh_login'."
  else
    note "Not signed in."
    pending+=("GitHub CLI: sign in as yourself with 'gh auth login', then run ./setup.sh again.")
  fi
fi

step "Containers' SSH key for GitHub"
case "$agent" in
  none) note "Skipped: GitHub access for containers is off." ;;
  custom) note "Using the keys of your own SSH agent." ;;
  1password)
    note "Two parts: first a few settings in the 1Password app, after which setup"
    note "creates the key there; then you register that key on GitHub. Setup shows"
    note "only what's left to do, so steps it finds done are skipped."
    while todo="$(op_todo)"; [ -n "$todo" ]; do
      echo
      printf '%s\n' "$todo" | sed 's/^/    /'
      [ -t 0 ] || break
      pause_or_later "Press Enter when done" || break
    done
    if [ -z "$todo" ]; then
      echo
      note "1Password part done: the key is ready."
    else
      pending+=("1Password: not finished, so containers can't reach GitHub yet. Everything else works. To finish: ./setup.sh")
    fi ;;
esac
keys="$(agent_keys)"
if [ "$agent" = 1password ] && [ -n "$todo" ]; then
  :   # the GitHub check needs the 1Password steps done first
elif [ "$agent" = custom ] && [ -z "$keys" ]; then
  pending+=("Containers' SSH key: your agent at $agent_target holds no key.")
elif [ -n "$keys" ]; then
  [ "$(count_lines "$keys")" -eq 1 ] || {
    note "WARNING: containers can use each of these keys:"
    printf '%s\n' "$keys" | sed 's/^/      /'
  }
  vm ssh-add -l >/dev/null 2>&1 ||
    die "the VM can't reach the SSH agent on the Mac. Restart the VM, on the Mac:" \
        "  limactl stop $VM && limactl start $VM" \
        "Then run ./setup.sh again."
  me="$(gh api user --jq .login 2>/dev/null || true)"
  login=""
  while [ -t 0 ]; do
    echo
    note "Checking which GitHub account the key belongs to (no code is fetched or pushed)."
    [ "$agent" != 1password ] || note "Approve 1Password's request for \"$OP_KEY_TITLE\"."
    out="$(vm ssh -o StrictHostKeyChecking=accept-new -o BatchMode=yes -T git@github.com 2>&1 || true)"
    login="$(sed -n 's/^Hi \([^!]*\)!.*/\1/p' <<<"$out")"
    if [ -n "$login" ]; then
      [ "$login" != "$me" ] ||
        die "the key belongs to your own GitHub account ($me)." \
            "Containers would reach every repo you can. On GitHub, remove it from your" \
            "account (Settings > SSH and GPG keys), add it to the containers' account" \
            "instead, then run ./setup.sh again."
      note "GitHub knows the key as the account '$login'."
      if [ -z "$me" ]; then
        note "Setup couldn't compare it with your own account: the GitHub CLI isn't"
        note "signed in (gh auth login). Make sure '$login' isn't your own account."
      fi
      break
    fi
    if [[ "$out" == *"Permission denied"* ]] && [ "$(count_lines "$keys")" -eq 1 ]; then
      printf '%s' "$keys" | pbcopy
      note "GitHub doesn't know the key yet. Register it on GitHub:"
      echo
      note "The key itself stays in 1Password; there's nothing more to do there. GitHub"
      note "needs only its public half, which setup has copied to your clipboard."
      note "  1. Open a private browser window and sign in to GitHub as the containers'"
      note "     account, e.g. <your-name>-coi. Not your own account. No such account"
      note "     yet? Create one at https://github.com/signup"
      note "  2. Open https://github.com/settings/ssh/new"
      note "  3. Title: coi. Key type: Authentication Key. Key: paste it (Cmd-V)."
      note "  4. Click \"Add SSH key\"."
      note "On your own account the key would reach every repo you can; that's why"
      note "containers get their own account."
      pause_or_later "Press Enter once GitHub shows the key, to check again" || break
    else
      note "GitHub didn't accept the connection:"
      note "  $out"
      pause_or_later "Press Enter to try again" || break
    fi
  done
  [ -n "$login" ] ||
    pending+=("GitHub access for containers: the key isn't confirmed on GitHub, so containers can't reach GitHub yet. Everything else works. To finish: ./setup.sh")
fi

step "Test session"
# Starts a throwaway container the way a real session does: from a folder in
# ~/coilab/projects, which must reach the container as /workspace, and with
# the project's gateway socket. Catches a missing projects mount, containers
# that don't start and a gateway that Claude's requests don't get through.
if [ -s "$TOKEN_FILE" ]; then
  check_dir="$PROJECTS/smoke-setup"
  check_log="$(mktemp -t coi-setup-check)"
  mkdir -p "$check_dir" && : > "$check_dir/.setup-check"
  before="$(vm incus list --format csv --columns n)"
  note "Starting a test container from $check_dir (about a minute)."
  check_ok=true
  check_profile="$("$REPO/bin/coilab" profile smoke-setup 2>"$check_log")" &&
    limactl shell --workdir "$check_dir" "$VM" -- coi run --profile "$check_profile" -- \
      bash -c 'test -f /workspace/.setup-check || { echo "no /workspace/.setup-check"; exit 1; }
        code="$(curl -s -o /dev/null -m 20 -w "%{http_code}" "$ANTHROPIC_BASE_URL/api/hello")"
        case "$code" in 000|403|502) echo "Anthropic not reached through the gateway ($ANTHROPIC_BASE_URL/api/hello: $code)"; exit 1 ;; esac' \
      >>"$check_log" 2>&1 || check_ok=false
  # The container the test created (a container is keyed by its folder).
  for c in $(comm -13 <(sort <<<"$before") <(vm incus list --format csv --columns n | sort)); do
    $check_ok || vm incus info --show-log "$c" >>"$check_log" 2>&1 || true
    vm coi shutdown "$c" >/dev/null 2>&1 || true
  done
  rm -rf "$check_dir" 2>/dev/null || true
  vm bash -c 'rm -rf /etc/coilab-gateway/policies/smoke-setup.hosts "$HOME"/.coi/profiles/smoke-setup--*' || true
  if $check_ok; then
    rm -f "$check_log"
    note "A container started, sees its project folder as /workspace and reaches"
    note "Anthropic through the gateway."
  else
    tail -25 "$check_log" | sed 's/^/      /'
    pending+=("The test session failed (above; full log: $check_log).")
  fi
else
  note "Skipped: it needs the Claude token."
fi

step "Final check (coi health)"
# Exit status: 0 healthy, 1 warnings, 2 failures (or coi couldn't run).
health_rc=0
health="$(vm coi health 2>&1)" || health_rc=$?
problems="$(grep -E '\[(FAIL|WARN)\]' <<<"$health" || true)"
if [ -n "$problems" ]; then
  printf '%s\n' "$problems" | sed 's/^ */    /'
  pending+=("coi health reports the problems above (limactl shell $VM coi health).")
elif [ "$health_rc" -ne 0 ]; then
  printf '%s\n' "$health" | tail -5 | sed 's/^ */    /'
  pending+=("coi health failed (exit $health_rc); see above (limactl shell $VM coi health).")
else
  note "No problems found."
fi

echo
if [ ${#pending[@]} -gt 0 ]; then
  printf '\033[1mSetup finished, but these still need you:\033[0m\n'
  for p in "${pending[@]}"; do note "- $p"; done
else
  printf '\033[1mSetup finished. Everything is ready.\033[0m\n'
fi
if [ -n "${COI_SETUP_MOVED_FROM:-}" ]; then
  echo
  printf '\033[1mThis repository was moved\033[0m from %s\n' "$COI_SETUP_MOVED_FROM"
  echo "to ~/coilab, its only copy now. This terminal is still in the old,"
  echo "deleted folder; run:  cd ~/coilab"
fi
echo
echo "Next, on the Mac:"
if [ "$agent" != none ]; then
  cat <<EOF
  1. Give the containers' GitHub account access to each repo you trust agents with.
     You need admin rights on the repo (it uses the GitHub CLI signed in above).
     From ~/coilab:
       ./github-access.sh grant <containers-account> <owner>/<repo>
     Then accept the invitation on GitHub, signed in as the containers' account.
     Not an admin? Ask one to invite that account to the repo.
  2. Add a project and open a session in it:
EOF
else
  echo "  Add a project and open a session in it:"
fi
cat <<EOF
       cl new <project> git@github.com:<owner>/<project>.git
       cl shell <project>         # interactive; or start the hub: cd ~/coilab && claude
     In a new terminal ('cl' = 'coilab'; this one doesn't know it yet). 'cl help'
     lists the rest. Projects live in ~/coilab/projects: the VM sees no other folder.
     'cl new' picks the project's stack from its files (${ALL_STACKS[*]}; 'base'
     for a folder without code) and 'cl' builds that stack's image on first use.
EOF
