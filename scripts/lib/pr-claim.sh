# Source this file. It loads parse_pr_ref and gh_retry from the pr-claim
# package, and agent_actor. PR_CLAIM_DIR overrides where the package is.
_claim="${PR_CLAIM_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-claim}/scripts"
[[ -r "$_claim/pr-ref.sh" && -r "$_claim/gh-retry.sh" && -r "$_claim/actor.sh" ]] || {
  echo "pr-claim is not installed: pr-ref.sh, gh-retry.sh and actor.sh are not all in $_claim. Install pr-claim or set PR_CLAIM_DIR. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" >&2
  return 1
}
source "$_claim/pr-ref.sh"
source "$_claim/gh-retry.sh"
source "$_claim/actor.sh"
declare -F gh_retry >/dev/null || {
  echo "pr-claim is broken: $_claim/gh-retry.sh does not define gh_retry. Update pr-claim. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" >&2
  return 1
}
# pr-claim passes a failed call's gh error text on as it is: add the run code.
eval "_claim_$(declare -f gh_retry)"
gh_retry() {
  local rc=0
  _claim_gh_retry "$@" || rc=$?
  [[ $rc == 0 ]] ||
    echo "gh_retry: gh $1 failed (exit $rc). The gh error is above. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" >&2
  return "$rc"
}
declare -F agent_actor >/dev/null || {
  echo "pr-claim is broken: $_claim/actor.sh does not define agent_actor. Update pr-claim. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" >&2
  return 1
}
