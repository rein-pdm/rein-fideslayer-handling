# Source this file. It loads parse_pr_ref and gh_retry from the pr-claim
# package. PR_CLAIM_DIR overrides where the package is.
_claim="${PR_CLAIM_DIR:-$HOME/.config/rein/programs/npm/node_modules/pr-claim}/scripts"
[[ -r "$_claim/pr-ref.sh" && -r "$_claim/gh-retry.sh" ]] || {
  echo "pr-claim is not installed: pr-ref.sh and gh-retry.sh are not in $_claim. Install pr-claim or set PR_CLAIM_DIR. Run code: ${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}" >&2
  return 1
}
source "$_claim/pr-ref.sh"
source "$_claim/gh-retry.sh"
