#!/usr/bin/env bash
# usage: fideslayer-early.sh <pr-url | owner/repo#N>
#        fideslayer-early.sh end <pr-url | owner/repo#N> <head sha>
# Decide if a FidesLayer Run starts now, beside the review. Print one JSON line
# {"start": true|false, "head", "reason"}. It starts only when the head is not
# in a fork, has a FidesLayer validation check that is not green (a running one
# counts as not green), and fideslayer-route.sh gives run. Then it posts the marker
# "🤖 FidesLayer act on <head>: started <time>" before it prints, so the merge
# part sees the Run and creates no second one. Any error prints start false:
# the review never depends on it.
# Each posted comment ends with a line that names the agent. The marker stays
# the first line, so its readers match it as before.
# end: the Run stopped. A marker that still says started gets an ended line, so
# a later run tries again. An approved or blocked marker stays.
set -uo pipefail

D="$(dirname "${BASH_SOURCE[0]}")"
source "$D/lib/pr-claim.sh" || exit 1
mode=start
if [[ "${1:-}" == end ]]; then mode=end; shift; fi
if ! parse_pr_ref "${1:-}" ||
  [[ "$mode" == end && ! "${2:-}" =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: fideslayer-early.sh [end] <pr-url | owner/repo#N> [<head sha>]" >&2
  exit 2
fi
repo="$owner/$repo"

if [[ "$mode" == end ]]; then
  login="$(gh_retry api user --jq .login)" || exit 1
  bodies="$(gh_retry api --paginate "repos/$repo/issues/$number/comments" --jq \
    ".[] | select(.user.login == \"$login\") | .body")" || exit 1
  mark="$(grep -F "🤖 FidesLayer act on $2" <<<"$bodies" | tail -n 1)"
  if [[ "$mark" == *": started "* ]]; then
    actor="$(agent_actor)" || exit 1
    gh_retry pr comment "$pr_url" --body \
      "🤖 FidesLayer act on $2: ended, no result. A later run tries again.
🤖 Written by $actor" >/dev/null || exit 1
    echo ended
  else
    echo kept
  fi
  exit 0
fi

head_sha=-
say() {
  jq -nc --argjson start "$1" --arg head "$head_sha" --arg reason "$2" \
    '{start:$start,head:$head,reason:$reason}'
  exit 0
}

facts="$(gh_retry api "repos/$repo/pulls/$number" \
  --jq '[.head.sha, (.head.repo.full_name // "-"), .base.repo.full_name] | @tsv')" ||
  say false "the pull request could not be read"
IFS=$'\t' read -r head_sha head_repo base_repo <<<"$facts"
[[ "$head_repo" == "$base_repo" ]] || say false "the head is in a fork"

state="$(bash "$D/fideslayer-validation.sh" "$1" | jq -r .state)" ||
  say false "the validation check could not be read"
case "$state" in
  none) say false "no FidesLayer check on the head" ;;
  green) say false "the validation check is green" ;;
esac

route="$(bash "$D/fideslayer-route.sh" "$1" "$head_sha")" ||
  say false "the route script failed"
[[ "$(jq -r .route <<<"$route")" == run ]] ||
  say false "$(jq -r .reason <<<"$route")"

actor="$(agent_actor)" || say false "the owner name could not be read"
gh_retry pr comment "$pr_url" --body \
  "🤖 FidesLayer act on $head_sha: started $(date -u +%Y-%m-%dT%H:%M:%SZ)
🤖 Written by $actor" >/dev/null ||
  say false "the started marker could not be posted"
say true "the Run starts beside the review"
