# Source this file. gh_retry runs gh with the given arguments. On a transient
# error it waits 15 s and runs gh once more: a TLS timeout, HTTP 401, 404 or
# 5xx, or a rate limit (HTTP 429, "API rate limit exceeded", "secondary rate
# limit", or HTTP 403 with "rate limit"). Any other error fails at once. stdout
# is gh's output, stderr is gh's error text, and the exit code is gh's last exit
# code. GH_RETRY_404=no leaves an HTTP 404 out of the retried errors, for a call
# where 404 is an answer. A rate limit waits longer before its one retry
# (GH_RETRY_RATE_SLEEP, default 60 s): a secondary limit clears in about a
# minute; a primary limit that lasts longer still fails after the retry. Empty
# output prints nothing, not a blank line.
# shortcut: one retry with a fixed wait, no backoff, GH_RETRY_SLEEP overrides the wait for tests.
gh_retry() {
  local err out rc=0
  err=$(mktemp) || return 1
  out=$(gh "$@" 2>"$err") || rc=$?
  local codes='401|404|429|5[0-9][0-9]'
  [ "${GH_RETRY_404:-}" = no ] && codes='401|429|5[0-9][0-9]'
  if [ "$rc" -ne 0 ] && grep -qiE "tls.*timeout|handshake timeout|HTTP ($codes)|API rate limit exceeded|secondary rate limit|HTTP 403.*rate limit|rate limit.*HTTP 403" "$err"; then
    cat "$err" >&2
    if grep -qiE 'HTTP 429|rate limit' "$err"; then
      sleep "${GH_RETRY_RATE_SLEEP:-60}"
    else
      sleep "${GH_RETRY_SLEEP:-15}"
    fi
    rc=0
    out=$(gh "$@" 2>"$err") || rc=$?
  fi
  cat "$err" >&2
  rm -f "$err"
  [ -n "$out" ] && printf '%s\n' "$out"
  return "$rc"
}
