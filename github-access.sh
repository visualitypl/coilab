#!/usr/bin/env bash
# Manages which GitHub repos the containers' account can reach. Containers
# use that account's key (in 1Password), so it should be a collaborator only
# on repos you trust agents with. Run it on the Mac as yourself (gh logged in
# as an admin of the repos).
#
#   ./github-access.sh grant  <account> <owner>/<repo>...   invite with the Write role
#   ./github-access.sh revoke <account> <owner>/<repo>...   remove access or the invitation
#   ./github-access.sh show   <account> <owner>/<repo>...   show its role (read-only)
#
# Inside a granted repo the account can do anything Write allows, deleting
# branches included; the only check is your approval of each request in
# 1Password (README, "GitHub access").
set -euo pipefail

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
note() { printf '    %s\n' "$*"; }
usage() { sed -n '7,9p' "$0" | sed 's/^# *//' >&2; exit 2; }

[ $# -ge 3 ] || usage
cmd="$1" account="$2"; shift 2
case "$cmd" in grant|revoke|show) ;; *) usage ;; esac

command -v gh >/dev/null || die "install the GitHub CLI: brew install gh"
me="$(gh api user --jq .login 2>/dev/null)" || die "log in to the GitHub CLI as yourself: gh auth login"
[ "$account" != "$me" ] || die "'$account' is your own account; use the containers' separate account"
gh api "users/$account" >/dev/null 2>&1 || die "GitHub user '$account' doesn't exist"

role() { # repo; prints the account's role there, "none", or "unknown" if GitHub didn't answer
  local r
  # A non-collaborator gets HTTP 200 with an empty role_name.
  r="$(gh api "repos/$1/collaborators/$account/permission" --jq .role_name 2>/dev/null)" || { echo unknown; return; }
  echo "${r:-none}"
}

invitation_id() { # repo; prints the id of a pending invitation, if any
  gh api --paginate "repos/$1/invitations" --jq ".[] | select(.invitee.login == \"$account\") | .id" 2>/dev/null | head -1
}

failed=0
for repo in "$@"; do
  printf '\n\033[1m==> %s\033[0m\n' "$repo"
  gh api "repos/$repo" >/dev/null 2>&1 || { note "not found, or no access"; failed=1; continue; }
  case "$cmd" in
    show)
      note "role: $(role "$repo")"
      [ -z "$(invitation_id "$repo")" ] || note "invitation pending" ;;
    grant)
      if ! gh api -X PUT "repos/$repo/collaborators/$account" -f permission=push >/dev/null; then
        note "couldn't invite '$account' (you need admin rights; an org policy may block outside collaborators)"
        failed=1; continue
      fi
      if [ -n "$(invitation_id "$repo")" ]; then
        note "invited with the Write role; accept it while signed in as '$account':"
        note "  https://github.com/$repo/invitations"
      else
        note "role: $(role "$repo")"
      fi ;;
    revoke)
      id="$(invitation_id "$repo")" || { note "couldn't list pending invitations"; failed=1; id=""; }
      if [ -n "$id" ] && ! gh api -X DELETE "repos/$repo/invitations/$id" >/dev/null; then
        note "couldn't cancel the pending invitation (error above)"; failed=1
      fi
      gh api -X DELETE "repos/$repo/collaborators/$account" >/dev/null ||
        { note "couldn't remove '$account' (error above)"; failed=1; }
      r="$(role "$repo")"
      case "$r" in
        none) note "no access as a collaborator (role: none)" ;;
        read) note "no write access; read access remains, through an org or a public repo (role: read)" ;;
        unknown) note "couldn't check the role afterwards; run: ./github-access.sh show $account $repo"; failed=1 ;;
        *) note "'$account' still has role '$r' here, through an org team or base permission"; failed=1 ;;
      esac ;;
  esac
done
exit $failed
