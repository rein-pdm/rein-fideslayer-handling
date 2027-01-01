#!/usr/bin/env bash
# usage: fideslayer-system.sh <pr-url | owner/repo#N>
# Find the FidesLayer System of the pull request's repository, by the
# repository id over every link of every System. Print one JSON line:
#   {"state","system_id","workspace_id","repository_id","send_repository_id","reason"}
#   found    one System links the repository (the one with most links wins).
#   none     no System links it. Nothing may be created for it.
#   blocked  a read failed, or the MCP cannot list the links of a System with
#            many repositories yet. A later run tries again.
# A repository with no link is read again (FIDESLAYER_LOOKUP_TRIES times,
# FIDESLAYER_LOOKUP_WAIT seconds apart; by default about 1 minute of waits),
# because a move unlinks before it links. Still none: it is added to the one
# System that already links two or more repositories of the same owner, and only
# when every link of that owner is in one Workspace. This script never creates a System and
# never uses the single link to write, which could replace a link.
# send_repository_id is true when the MCP takes repository_id in a verdict.
set -uo pipefail
D="$(dirname "${BASH_SOURCE[0]}")"
source "$D/lib/pr-claim.sh" || exit 1
source "$D/lib/fideslayer-contract.sh"
if ! parse_pr_ref "${1:-}"; then
  echo "usage: fideslayer-system.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
full="$owner/$repo"
run_code="${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}"
many=false
repository_id=-
say() { # say <state> <reason> [system] [workspace]
  jq -nc --arg state "$1" --arg reason "$2" --arg s "${3:--}" \
    --arg w "${4:--}" --arg id "$repository_id" --argjson send "$many" \
    '{state:$state,system_id:$s,workspace_id:$w,repository_id:$id,send_repository_id:$send,reason:$reason}'
  exit 0
}
repository_id="$(gh api "repos/$full" --jq .id)" ||
  { repository_id=-; say blocked "the repository id could not be read"; }

# The cause of a failed call: a file, because call runs in subshells.
why="$(mktemp)" || say blocked "mktemp failed. Check TMPDIR and free disk space. Run code: $run_code"
trap 'rm -f "$why"' EXIT
# mcp <method> <params>: print the helper's reply; on failure print the cause.
mcp() {
  local out rc=0
  out="$(bash "$D/lib/fideslayer-mcp.sh" "$@" 2>"$why")" || rc=$?
  if [[ $rc == 0 ]]; then
    printf '%s\n' "$out"
    return
  fi
  if [[ $rc == "$FIDESLAYER_EXIT_NO_ACCESS" ]]; then
    printf '%s\n' "${out#"$FIDESLAYER_BLOCKED_PREFIX"}"
  else
    echo "the FidesLayer MCP call failed: $(tr '\n' ' ' <"$why")"
  fi
  return 1
}
tools="$(mcp tools/list '{}')" || say blocked "$tools"
has() { jq -e --arg n "$1" '[.result.tools[].name] | index($n)' <<<"$tools" >/dev/null 2>&1; }
has registry__list_system_github_repositories && many=true

# call <tool> <arguments json>: print the tool's text. Exit 4 for HTTP 404,
# 5 for HTTP 409, 1 for any other failure, with the cause in $why.
call() {
  local out text
  out="$(mcp tools/call \
    "$(jq -nc --arg n "$1" --argjson a "$2" '{name:$n,arguments:$a}')")" ||
    { printf '%s\n' "$out" >"$why"; return 1; }
  text="$(jq -r '.result.content[0].text // empty' <<<"$out")" ||
    { echo "$1: the reply could not be read. Run code: $run_code" >"$why"; return 1; }
  if [[ "$(jq -r '.result.isError // false' <<<"$out")" == true ]]; then
    case "$text" in
      *"HTTP 404"*) return 4 ;;
      *"HTTP 409"*) return 5 ;;
      *) echo "$1 failed: ${text:0:200}. Run code: $run_code" >"$why"; return 1 ;;
    esac
  fi
  printf '%s\n' "$text"
}

# Every link as "workspace<TAB>system<TAB>repository_id<TAB>repository".
# Sets unlisted=true when a System has many links and only the single read
# exists.
read_links() {
  local workspaces systems w s out rc tool=registry__get_system_github_repository
  [[ $many == true ]] && tool=registry__list_system_github_repositories
  links=""
  unlisted=false
  workspaces="$(call registry__list_workspaces '{}')" || return 1
  workspaces="$(jq -r '.[].id' <<<"$workspaces")" ||
    { echo "registry__list_workspaces: the reply could not be read. Run code: $run_code" >"$why"; return 1; }
  for w in $workspaces; do
    systems="$(call registry__list_systems "{\"workspace_id\":\"$w\",\"query\":{}}")" || return 1
    systems="$(jq -r '.[].id' <<<"$systems")" ||
      { echo "registry__list_systems: the reply could not be read. Run code: $run_code" >"$why"; return 1; }
    for s in $systems; do
      out="$(call "$tool" "{\"workspace_id\":\"$w\",\"path\":{\"system_id\":\"$s\"}}")"
      rc=$?
      case $rc in
        0) ;;
        4) continue ;;
        5) unlisted=true && continue ;;
        *) return 1 ;;
      esac
      out="$(jq -r --arg w "$w" --arg s "$s" \
        '(if type == "array" then .[] else . end)
         | [$w, $s, (.repository_id | tostring), .repository] | @tsv' <<<"$out")" ||
        { echo "$tool: the reply could not be read. Run code: $run_code" >"$why"; return 1; }
      [[ -z "$out" ]] || links+="$out"$'\n'
    done
  done
}

# The System that links the repository, the one with most links first.
match() {
  awk -F'\t' -v id="$repository_id" '
    { n[$2]++; if ($3 == id) w[$2] = $1 }
    END { for (s in w) print n[s] "\t" s "\t" w[s] }' <<<"$links" |
    sort -k1,1nr -k2 | head -n 1
}
found() { # found <reason>
  local n system workspace
  IFS=$'\t' read -r n system workspace <<<"$(match)"
  [[ -n "${system:-}" ]] && say found "$1" "$system" "$workspace"
}

for ((try = 1; try <= ${FIDESLAYER_LOOKUP_TRIES:-3}; try++)); do
  [[ $try == 1 ]] || sleep "${FIDESLAYER_LOOKUP_WAIT:-30}"
  read_links || say blocked "the System links could not be read: $(cat "$why")"
  found "linked"
  [[ $unlisted == false ]] ||
    say blocked "the MCP cannot list the links of a System with many repositories yet"
done

# The present System of the Workspace: it links two or more repositories of
# this owner. With none or several, or links of this owner in more than one
# Workspace, nothing is added.
target="$(awk -F'\t' -v o="$owner/" '
  index(tolower($4), tolower(o)) == 1 { n[$1 "\t" $2]++; w[$1] }
  END { if (length(w) == 1) for (k in n) if (n[k] > 1) print k }' <<<"$links")"
none="no System links this repository"
[[ $many == true && -n "$target" && "$(wc -l <<<"$target")" -eq 1 ]] &&
  has registry__put_system_github_repository || say none "$none"
IFS=$'\t' read -r workspace system <<<"$target"
call registry__put_system_github_repository "$(jq -nc --arg w "$workspace" \
  --arg s "$system" --arg id "$repository_id" --arg r "$full" \
  '{workspace_id:$w,path:{system_id:$s,repository_id:$id},body:{repository:$r}}')" \
  >/dev/null || say none "$none, and it could not be added to the present System: $(cat "$why")"
say found "added to the present System" "$system" "$workspace"
