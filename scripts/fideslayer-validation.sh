#!/usr/bin/env bash
# Print one JSON line with the state of the FidesLayer validation check on the
# PR head: none when there is no such check run (app slug fideslayer, name
# validation), green when its newest run succeeded, running while the newest run
# is still in progress, else not green: it finished without success, and the
# agent approves it. Any API error exits nonzero with no stdout.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/pr-claim.sh" || exit 1
if ! parse_pr_ref "${1:-}"; then
  echo "usage: fideslayer-validation.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi
repo="$owner/$repo"

head_sha="$(gh api "repos/$repo/pulls/$number" --jq '.head.sha')"
# The newest run by start time, so a rerun decides and no API order is assumed.
# --slurp: one jq over all pages, not one result per page.
newest="$(gh api --paginate --slurp "repos/$repo/commits/$head_sha/check-runs" |
  jq -r '[.[].check_runs[] | select(.app.slug == "fideslayer" and .name == "validation")]
  | sort_by(.started_at) | last // empty | [.status, (.conclusion // "null")] | @tsv')"
text=-
if [[ -z "$newest" ]]; then
  # none is on purpose: a repo without the FidesLayer App must not be blocked.
  state=none
else
  IFS=$'\t' read -r status conclusion <<<"$newest"
  if [[ "$status" != completed ]]; then
    state=running
    text="waiting for the FidesLayer run to finish"
  elif [[ "$conclusion" == success ]]; then
    state=green
  else
    state="not green"
    text="the FidesLayer run finished without success"
  fi
fi
printf '{"state":"%s","text":"%s"}\n' "$state" "$text"
