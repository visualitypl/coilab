#!/usr/bin/env bash
# Gives the containers' GitHub account push access to a repo, after first
# protecting the repo against that account. Run it on the Mac as yourself
# (gh logged in as an admin of the repo). Safe to re-run.
#
#   ./github-grant.sh [--team <org>/<team>] <account> <owner>/<repo>...
#   ./github-grant.sh --check [--team <org>/<team>] <account> <owner>/<repo>...
#
# Per repo, two rulesets, with repo admins (and --team, if given) as the only
# bypass actors:
#   "coi: protected branches"  PROTECTED below + the default branch: no
#                              creation, update, deletion or force push
#   "coi: all branches"        every branch: no deletion or force push
# Then the account is invited with the Write role. Rulesets bind everyone not
# on the bypass list, so teammates without admin rights are restricted too,
# unless they are in --team. --check only verifies, changes nothing.
set -euo pipefail

PROTECTED=(main master staging develop uat testing)
RS_PROTECTED="coi: protected branches"
RS_ALL="coi: all branches"
ADMIN_ROLE_ID=5   # RepositoryRole actor id of the admin role

die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
note() { printf '    %s\n' "$*"; }
usage() { sed -n '6,7p' "$0" | sed 's/^# *//' >&2; exit 2; }

check_only=false
team=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check_only=true; shift ;;
    --team) [ $# -ge 2 ] || usage; team="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) die "unknown option $1" ;;
    *) break ;;
  esac
done
[ $# -ge 2 ] || usage
account="$1"; shift

command -v gh >/dev/null || die "install the GitHub CLI: brew install gh"
me="$(gh api user --jq .login 2>/dev/null)" || die "log in to the GitHub CLI as yourself: gh auth login"
[ "$account" != "$me" ] || die "'$account' is your own account; use the separate container account"
gh api "users/$account" >/dev/null 2>&1 || die "GitHub user '$account' doesn't exist"

bypass="{\"actor_id\":$ADMIN_ROLE_ID,\"actor_type\":\"RepositoryRole\",\"bypass_mode\":\"always\"}"
if [ -n "$team" ]; then
  case "$team" in */*) ;; *) die "--team takes <org>/<team-slug>" ;; esac
  team_id="$(gh api "orgs/${team%/*}/teams/${team#*/}" --jq .id)" || die "team $team not found"
  # A member of the bypass team would bypass the rulesets.
  ! gh api "orgs/${team%/*}/teams/${team#*/}/memberships/$account" >/dev/null 2>&1 ||
    die "'$account' is in $team; remove it from the team first"
  bypass="$bypass,{\"actor_id\":$team_id,\"actor_type\":\"Team\",\"bypass_mode\":\"always\"}"
fi

refs="\"~DEFAULT_BRANCH\""
for b in "${PROTECTED[@]}"; do refs="$refs,\"refs/heads/$b\""; done

ruleset_json() { # name, include, rule types...
  local name="$1" include="$2"; shift 2
  local rules="" t
  for t in "$@"; do rules="$rules${rules:+,}{\"type\":\"$t\"}"; done
  printf '{"name":"%s","target":"branch","enforcement":"active","bypass_actors":[%s],"conditions":{"ref_name":{"include":[%s],"exclude":[]}},"rules":[%s]}' \
    "$name" "$bypass" "$include" "$rules"
}

ruleset_id() { # repo, name; prints the id, or nothing if there's none
  local out
  if ! out="$(gh api "repos/$1/rulesets?includes_parents=false" \
      --jq ".[] | select(.name == \"$2\") | .id" 2>&1)"; then
    note "can't read rulesets: ${out##*gh: }" >&2
    return 1
  fi
  printf '%s\n' "$out" | head -1
}

# Fails unless the repo has ruleset <name>, active, with these rule types
# and no bypass actors besides ours.
verify_ruleset() { # repo, name, rule types...
  local repo="$1" name="$2"; shift 2
  local id types t actors
  id="$(ruleset_id "$repo" "$name")" || return 1
  [ -n "$id" ] || { note "MISSING ruleset \"$name\""; return 1; }
  [ "$(gh api "repos/$repo/rulesets/$id" --jq .enforcement)" = active ] ||
    { note "ruleset \"$name\" is not active"; return 1; }
  types=" $(gh api "repos/$repo/rulesets/$id" --jq '[.rules[].type] | join(" ")') "
  for t in "$@"; do
    [[ "$types" == *" $t "* ]] || { note "ruleset \"$name\" lacks rule '$t'"; return 1; }
  done
  actors="$(gh api "repos/$repo/rulesets/$id" --jq '[.bypass_actors[] | "\(.actor_type):\(.actor_id)"] | sort | join(",")')"
  local want="RepositoryRole:$ADMIN_ROLE_ID"
  [ -z "$team" ] || want="$(printf '%s\n' "$want" "Team:$team_id" | sort | paste -sd, -)"
  [ "$actors" = "$want" ] || { note "ruleset \"$name\" has other bypass actors: $actors"; return 1; }
}

verify_repo() { # repo
  local repo="$1" ok=true role
  verify_ruleset "$repo" "$RS_PROTECTED" creation update deletion non_fast_forward || ok=false
  verify_ruleset "$repo" "$RS_ALL" deletion non_fast_forward || ok=false
  # Admin or Maintain would bypass or weaken the rules; Write is the most.
  role="$(gh api "repos/$repo/collaborators/$account/permission" --jq .role_name 2>/dev/null)" || role=none
  case "${role:-none}" in
    write|read|triage|none) ;;
    *) note "'$account' has role '$role' here; it must be Write"; ok=false ;;
  esac
  $ok
}

apply_ruleset() { # repo, name, include, rule types...
  local repo="$1" name="$2" id
  id="$(ruleset_id "$repo" "$name")" || return 1
  if [ -n "$id" ]; then
    ruleset_json "$name" "${@:3}" | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null
  else
    ruleset_json "$name" "${@:3}" | gh api -X POST "repos/$repo/rulesets" --input - >/dev/null
  fi
}

failed=0
for repo in "$@"; do
  printf '\n\033[1m==> %s\033[0m\n' "$repo"
  if ! admin="$(gh api "repos/$repo" --jq .permissions.admin 2>/dev/null)"; then
    note "not found, or no access"; failed=1; continue
  fi
  if $check_only; then
    if verify_repo "$repo"; then note "ok"; else failed=1; fi
    continue
  fi
  [ "$admin" = true ] || { note "you aren't an admin here; ask one to run this"; failed=1; continue; }
  # Rulesets first: the account must never have access to an unprotected repo.
  if ! apply_ruleset "$repo" "$RS_PROTECTED" "$refs" creation update deletion non_fast_forward ||
     ! apply_ruleset "$repo" "$RS_ALL" '"~ALL"' deletion non_fast_forward; then
    note "couldn't create the rulesets (private repos need GitHub Pro, Team or Enterprise)"
    failed=1; continue
  fi
  verify_repo "$repo" || { note "not granting access"; failed=1; continue; }
  note "rulesets active"
  if ! gh api -X PUT "repos/$repo/collaborators/$account" -f permission=push >/dev/null; then
    note "couldn't invite '$account' (an org policy may block outside collaborators)"
    failed=1; continue
  fi
  verify_repo "$repo" || { failed=1; continue; }
  note "'$account' invited with the Write role; accept it while signed in as '$account':"
  note "  https://github.com/$repo/invitations"
done
exit $failed
