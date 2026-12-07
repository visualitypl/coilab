#!/usr/bin/env bash
# Builds coi-base on top of coi-default. Every stack image (coi-rails,
# coi-node, ...) builds on coi-base, so build this one first.
# coi pushes only this file into the build container, so the status line
# script is embedded below instead of living next to it.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq jq git openssh-client curl

# coi-default installs pnpm as `npm:pnpm`; from pnpm 12 the npm package is a
# stub that its postinstall replaces with a native binary, which doesn't
# happen under mise (`pnpm -v` → SyntaxError). Use mise's standalone pnpm,
# here so every stack (Rails apps with a JS toolchain too) gets it.
su - code -c "mise unuse --global npm:pnpm && mise use --global pnpm@latest"
su - code -c "mise exec -- pnpm --version"

# GitHub over SSH, through the 1Password agent coi forwards into the
# container. Host keys come from GitHub's API over HTTPS, so the first
# connection needs no trust-on-first-use prompt.
curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors https://api.github.com/meta |
  jq -r '.ssh_keys[] | "github.com " + .' > /etc/ssh/ssh_known_hosts
grep -q '^github.com ssh-ed25519 ' /etc/ssh/ssh_known_hosts
# Pushes to https://github.com/ remotes go over SSH (no credentials for HTTPS
# here). Fetches stay on HTTPS: public repos (Claude Code's plugin
# marketplaces, gems from GitHub) need no key, so they cause no 1Password
# prompt. Private repos need an SSH remote (git@github.com:...) to fetch.
git config --system url."git@github.com:".pushInsteadOf "https://github.com/"

# The 1Password approval prompt on the Mac shows only "ssh" and the key, not
# what git is doing. git runs this wrapper instead of ssh: while the prompt
# waits, it shows the operation, repo and git command in a popup in the coi
# session (tmux), and on stderr; then the result in the status line.
# Information only: anything in the container could still call ssh directly.
apt-get install -y -qq procps tmux
cat > /usr/local/bin/coi-git-ssh <<'GITSSH'
#!/usr/bin/env bash
# git's SSH command (core.sshCommand in /etc/gitconfig); see coi-base build.sh.
remote_cmd="${*: -1}"   # e.g. git-receive-pack 'owner/repo.git'
case "$remote_cmd" in
  git-receive-pack*) op=push ;;
  git-upload-pack*) op=fetch ;;
  git-upload-archive*) op=archive ;;
  *) exec ssh "$@" ;;
esac
repo="${remote_cmd#* }"; repo="${repo//\'/}"; repo="${repo#/}"; repo="${repo%.git}"
git_cmd="$(ps -o args= -p "$PPID" 2>/dev/null | cut -c1-70)"
case "$op" in
  push) what="PUSH to" ;;
  fetch) what="FETCH (clone/fetch/pull) from" ;;
  *) what="download an archive of" ;;
esac
echo "coi: git wants to $what $repo${git_cmd:+ ($git_cmd)} - waiting for approval in 1Password" >&2
# stdin/stdout are git's channel to GitHub: tmux must never touch them.
tm() { tmux "$@" </dev/null >/dev/null 2>&1; }
popup=false
if [ -n "${TMUX:-}" ]; then
  shown_cmd="${git_cmd//\'/}"
  # Stays open until ssh returns (closed below), at most 5 minutes.
  tm display-popup -x C -y C -w 74 -h 8 -T " GitHub request " -E \
    "printf ' git wants to %s\n %s\n\n command: %s\n\n Approve in 1Password only if you expect this.\n Deny makes git fail; nothing is sent.\n' '$what' '$repo' '$shown_cmd'; sleep 300" &
  popup=true
fi
ssh "$@"; rc=$?
if $popup; then
  tm display-popup -C || true
  if [ "$rc" -eq 0 ]; then
    tm display-message -d 8000 "GitHub $op $repo: done" || true
  else
    tm display-message -d 15000 "GitHub $op $repo: failed or denied (exit $rc)" || true
  fi
fi
exit "$rc"
GITSSH
chmod 755 /usr/local/bin/coi-git-ssh
git config --system core.sshCommand /usr/local/bin/coi-git-ssh

# Claude Code status line, referenced by statusLine in
# home/.claude/settings.json.
cat > /usr/local/bin/claude-statusline <<'STATUSLINE'
#!/usr/bin/env bash
# Global Claude Code status line for all projects.
# Override per-project by adding a "statusLine" block to that project's
# .claude/settings.json (project settings take precedence over ~/.claude).
#
# Shows (single line):
#   folder · ⎇ git branch · model · effort · context usage · 5h usage · 7d usage
# where each usage segment is a % (+ reset countdown for rate limits) and the
# context segment is "ctx NN% (used/window)" from the live context window.
#
# Data comes from the JSON Claude Code pipes on stdin. See:
# https://code.claude.com/docs/en/statusline

# Force C numeric locale so printf parses "23.5" (some locales use a comma separator).
export LC_NUMERIC=C

input=$(cat)

# Pull every field in a single jq pass. Join with the Unit Separator (US, )
# rather than @tsv: read's IFS collapses consecutive whitespace (tabs included),
# which would shift fields whenever any value is empty (e.g. context after a
# /compact, or absent rate_limits). US is non-whitespace, so empties survive.
IFS=$'\037' read -r MODEL DIR EFFORT FIVE_PCT FIVE_RESET WEEK_PCT WEEK_RESET CTX_PCT CTX_USED CTX_SIZE <<EOF
$(printf '%s' "$input" | jq -r '[
  (.model.display_name // "?"),
  (.workspace.current_dir // .cwd // ""),
  (.effort.level // ""),
  (.rate_limits.five_hour.used_percentage  // ""),
  (.rate_limits.five_hour.resets_at        // ""),
  (.rate_limits.seven_day.used_percentage  // ""),
  (.rate_limits.seven_day.resets_at        // ""),
  (.context_window.used_percentage         // ""),
  (.context_window.total_input_tokens      // ""),
  (.context_window.context_window_size     // "")
] | map(tostring) | join("")')
EOF

# Colors (ANSI-C quoting embeds real escape chars, so plain echo prints them).
RESET=$'\033[0m'; BOLD=$'\033[1m'; DIM=$'\033[2m'
RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; CYAN=$'\033[36m'; MAGENTA=$'\033[35m'
GRAY=$'\033[37m'  # light gray, used for the reset countdown

NOW=$(date +%s)

# Compact "resets in" string from an epoch-seconds timestamp.
fmt_reset() {
  local at=$1
  [ -z "$at" ] && { printf '%s' "?"; return; }
  local rem=$(( at - NOW ))
  [ "$rem" -le 0 ] && { printf '%s' "now"; return; }
  local d=$(( rem / 86400 )) h=$(( (rem % 86400) / 3600 )) m=$(( (rem % 3600) / 60 ))
  if   [ "$d" -gt 0 ]; then printf '%dd %dh' "$d" "$h"
  elif [ "$h" -gt 0 ]; then printf '%dh %dm' "$h" "$m"
  else                      printf '%dm' "$m"
  fi
}

# Color a percentage: green < 50, yellow < 80, red >= 80.
pct_color() {
  local p=$1
  if   [ "$p" -ge 80 ]; then printf '%s' "$RED"
  elif [ "$p" -ge 50 ]; then printf '%s' "$YELLOW"
  else                       printf '%s' "$GREEN"
  fi
}

# Compact token count: 231456 -> "231k", 1000000 -> "1M", 200000 -> "200k".
fmt_tokens() {
  local n=$1
  [ -z "$n" ] && { printf '?'; return; }
  if   [ "$n" -ge 1000000 ]; then
    awk "BEGIN{v=$n/1000000; if (v==int(v)) printf \"%dM\", v; else printf \"%.1fM\", v}"
  elif [ "$n" -ge 1000 ]; then printf '%dk' "$(( n / 1000 ))"
  else                         printf '%d' "$n"
  fi
}

# Build a "ctx NN% (used/window)" segment, or a dim placeholder when absent
# (used_percentage is null before the first API call and right after /compact).
ctx_seg() {
  local pct=$1 used=$2 size=$3
  if [ -z "$pct" ]; then
    printf '%s' "${GRAY}ctx${RESET} ${DIM}—${RESET}"
    return
  fi
  local p; p=$(printf '%.0f' "$pct")
  local c; c=$(pct_color "$p")
  printf '%s' "${GRAY}ctx${RESET} ${c}${p}%${RESET} ${DIM}($(fmt_tokens "$used")/$(fmt_tokens "$size"))${RESET}"
}

# Build a "<label> NN% (↺ resets)" segment, or a dim placeholder when absent.
usage_seg() {
  local label=$1 pct=$2 reset=$3
  if [ -z "$pct" ]; then
    printf '%s' "${GRAY}${label}${RESET} ${DIM}—${RESET}"
    return
  fi
  local p; p=$(printf '%.0f' "$pct")
  local c; c=$(pct_color "$p")
  printf '%s' "${GRAY}${label}${RESET} ${c}${p}%${RESET} ${BOLD}(↺ $(fmt_reset "$reset"))${RESET}"
}

# --- single line: folder · branch · model · effort · ctx · 5h · 7d -----------
DIR_NAME="${DIR##*/}"; [ -z "$DIR_NAME" ] && DIR_NAME="?"
EFFORT_DISP="${EFFORT:-—}"
SEP="  ${DIM}·${RESET}  "

# Git branch of the current dir; segment is omitted entirely outside a repo.
BRANCH=$(git -C "${DIR:-.}" rev-parse --abbrev-ref HEAD 2>/dev/null)
BRANCH_SEG=""
[ -n "$BRANCH" ] && BRANCH_SEG="${SEP}${GREEN}⎇ ${BRANCH}${RESET}"

printf '%s\n' "${GRAY}${DIR_NAME}${RESET}${BRANCH_SEG}${SEP}${CYAN}${MODEL}${RESET}${SEP}${MAGENTA}${EFFORT_DISP}${RESET}${SEP}$(ctx_seg "$CTX_PCT" "$CTX_USED" "$CTX_SIZE")${SEP}$(usage_seg "5h" "$FIVE_PCT" "$FIVE_RESET")${SEP}$(usage_seg "7d" "$WEEK_PCT" "$WEEK_RESET")"
STATUSLINE
chmod 755 /usr/local/bin/claude-statusline
