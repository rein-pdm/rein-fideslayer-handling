#!/bin/sh
# Check fideslayer-validation.sh with a fake gh: no validation run (none, which
# passes the gate on purpose), a succeeded run, a failed run, a run in progress,
# a rerun that ends green, a rerun listed first, another app's run, an API
# error, and a bad link.
cd "$(dirname "$0")/../.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
# The --jq filter of a JSON fixture is applied with jq, as gh applies it.
jqf= prev=
for a in "$@"; do [ "$prev" = --jq ] && jqf=$a; prev=$a; done
case "$*" in
  *pulls/*) echo "$FAKE_HEAD" ;;
  *check-runs*)
    if [ "${FAKE_FAIL:-}" = runs ]; then
      echo "gh: HTTP 502 Bad Gateway" >&2
      exit 1
    fi
    printf '%s' "$FAKE_RUNS_JSON" | jq -r "$jqf" ;;
  *) echo "stub: unrouted $*" >&2; exit 1 ;;
esac
EOF2
chmod +x "$tmp/bin/gh"
PR=owner/repo#1
HEAD_SHA=1111111111111111111111111111111111111111
DONE_TEXT='"the FidesLayer run finished without success"'
RUN_TEXT='"waiting for the FidesLayer run to finish"'

# check <name> <want> [FAKE_VAR=value ...]: the default is no check run.
check() {
  name=$1 want=$2
  shift 2
  out=$(env PATH="$tmp/bin:$PATH" FAKE_HEAD="$HEAD_SHA" \
    FAKE_RUNS_JSON='{"check_runs":[]}' "$@" \
    bash scripts/fideslayer-validation.sh "$PR" 2>/dev/null)
  if [ "$out" = "$want" ]; then echo "ok   $name"; else
    echo "FAIL $name: want $want, got: $out"; fail=1; fi
}
# FIDES <conclusion> <status> <started_at>: one FidesLayer validation run.
FIDES() {
  printf '{"check_runs":[{"conclusion":%s,"status":"%s","started_at":"%s","name":"validation","app":{"slug":"fideslayer"}}]}' "$1" "$2" "$3"
}
check "no validation run is none, which passes the gate on purpose: repos without the FidesLayer App are not blocked" \
  '{"state":"none","text":"-"}'
check "another app's run is not the FidesLayer validation run" \
  '{"state":"none","text":"-"}' \
  FAKE_RUNS_JSON='{"check_runs":[{"conclusion":"failure","status":"completed","started_at":"2026-12-05T10:00:00Z","name":"validation","app":{"slug":"other"}}]}'
check "a succeeded FidesLayer validation run is green" \
  '{"state":"green","text":"-"}' FAKE_RUNS_JSON="$(FIDES '"success"' completed 2026-12-05T10:00:00Z)"
check "a failed FidesLayer validation run is not green" \
  "{\"state\":\"not green\",\"text\":$DONE_TEXT}" FAKE_RUNS_JSON="$(FIDES '"failure"' completed 2026-12-05T10:00:00Z)"
check "a FidesLayer validation run in progress is running, not failed" \
  "{\"state\":\"running\",\"text\":$RUN_TEXT}" FAKE_RUNS_JSON="$(FIDES null in_progress 2026-12-05T10:00:00Z)"
check "a rerun that ends green is green" '{"state":"green","text":"-"}' \
  FAKE_RUNS_JSON='{"check_runs":[{"conclusion":"failure","status":"completed","started_at":"2026-12-05T10:00:00Z","name":"validation","app":{"slug":"fideslayer"}},{"conclusion":"success","status":"completed","started_at":"2026-12-05T11:00:00Z","name":"validation","app":{"slug":"fideslayer"}}]}'
check "the newest rerun decides even when the API lists it first" '{"state":"green","text":"-"}' \
  FAKE_RUNS_JSON='{"check_runs":[{"conclusion":"success","status":"completed","started_at":"2026-12-05T11:00:00Z","name":"validation","app":{"slug":"fideslayer"}},{"conclusion":"failure","status":"completed","started_at":"2026-12-05T10:00:00Z","name":"validation","app":{"slug":"fideslayer"}}]}'

out=$(env PATH="$tmp/bin:$PATH" FAKE_HEAD="$HEAD_SHA" FAKE_FAIL=runs \
  bash scripts/fideslayer-validation.sh "$PR" 2>/dev/null); status=$?
if [ "$status" -ne 0 ] && [ -z "$out" ]; then
  echo "ok   an API error is nonzero with no stdout"
else
  echo "FAIL an API error: status $status, out: $out"; fail=1
fi

out=$(bash scripts/fideslayer-validation.sh not-a-link 2>/dev/null); status=$?
if [ "$status" -eq 2 ] && [ -z "$out" ]; then
  echo "ok   a bad link is a usage error"
else
  echo "FAIL a bad link is a usage error: status $status, out: $out"; fail=1
fi
exit $fail
