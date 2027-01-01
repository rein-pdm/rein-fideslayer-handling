#!/usr/bin/env bash
# usage: fideslayer-route.sh <pr-url | owner/repo#N> [head]
# [head] is the wanted head sha; "-" or none means the present head.
# Print one JSON line {"route": "run" | "not applicable" | "blocked", "reason"}
# for the agent's own FidesLayer validation of the PR head:
#   blocked         the head moved (checked first; posts nothing), the head was
#                   acted on before (the marker comment of this login says how
#                   it ended, or that the early Run beside the review is still
#                   in progress), every FidesLayer token is expired, the MCP
#                   fails, or the MCP has no registry__set_run_plan
#                   (fideslayer/registry#662): a run could not pass, so none is
#                   created. A later run tries again when the cause is gone. An
#                   earlier "MCP not connected" marker does not block.
#   not applicable  the diff is CI workflows, docs or tests only.
#   run             the agent creates, plans, executes, submits and reviews a run.
# It never creates a run itself. Any unexpected failure prints blocked.
set -uo pipefail

D="$(dirname "${BASH_SOURCE[0]}")"
source "$D/lib/pr-claim.sh" || exit 1
source "$D/lib/fideslayer-contract.sh"
if ! parse_pr_ref "${1:-}"; then
  echo "usage: fideslayer-route.sh <pr-url | owner/repo#N> [head]" >&2
  exit 2
fi
want="${2:--}"

say() { jq -nc --arg route "$1" --arg reason "$2" '{route:$route,reason:$reason}'; }

repo="$owner/$repo"
head_sha="$(gh api "repos/$repo/pulls/$number" --jq .head.sha)" ||
  { say blocked "the head sha could not be read"; exit 0; }
if [[ "$want" != - && "$want" != "$head_sha" ]]; then
  say blocked "head moved"
  exit 0
fi
login="$(gh api user --jq .login)" ||
  { say blocked "the GitHub login could not be read"; exit 0; }
bodies="$(gh api --paginate "repos/$repo/issues/$number/comments" --jq \
  ".[] | select(.user.login == \"$login\") | .body")" ||
  { say blocked "the PR comments could not be read"; exit 0; }
mark="$(printf '%s\n' "$bodies" | grep -F "🤖 FidesLayer act on $head_sha" |
  tail -n 1)"
if [[ "$mark" == *": blocked, "* ]]; then
  # Issue 613: a no-MCP marker does not block; the MCP is checked again below.
  if [[ "$mark" != *": blocked, FidesLayer MCP not connected" ]]; then
    say blocked "${mark#*: blocked, }"
    exit 0
  fi
elif [[ "$mark" == *": started "* ]]; then
  # The early Run beside the review (fideslayer-early.sh). After 2 hours with no
  # result its session is dead, so the route goes on.
  since="$(jq -rn --arg t "${mark##*: started }" '$t | fromdateiso8601' 2>/dev/null)" || since=0
  if (( $(date +%s) - since < 7200 )); then
    say blocked "the early FidesLayer Run of this head is still in progress; run this check again when it ends"
    exit 0
  fi
elif [[ -n "$mark" && "$mark" != *": ended, "* ]]; then
  say blocked "approval given but the check is not green yet"
  exit 0
fi

# The stderr of the helpers: it holds the cause of a failure.
err="$(mktemp)" ||
  { say blocked "mktemp failed. Check TMPDIR and free disk space"; exit 0; }
trap 'rm -f "$err"' EXIT

tools="$(bash "$D/lib/fideslayer-mcp.sh" tools/list '{}' 2>"$err")"
rc=$?
if [[ $rc != 0 ]]; then
  if [[ $rc == "$FIDESLAYER_EXIT_NO_ACCESS" ]]; then
    say blocked "${tools#"$FIDESLAYER_BLOCKED_PREFIX"}"
  else
    say blocked "the FidesLayer MCP call failed: $(tr '\n' ' ' <"$err")"
  fi
  exit 0
fi

kind="$(bash "$D/fideslayer-diff-kind.sh" "$1" 2>"$err")" ||
  { say blocked "the changed files could not be read: $(tr '\n' ' ' <"$err")"; exit 0; }
if [[ "$kind" == na ]]; then
  say "not applicable" "only CI workflow, doc or test files changed"
elif printf '%s' "$tools" | jq -e \
  '[.result.tools[].name] | index("registry__set_run_plan")' >/dev/null 2>&1; then
  say run "code changed and the MCP can save a run plan"
else
  say blocked "waits on fideslayer/registry#662: the MCP has no registry__set_run_plan"
fi
