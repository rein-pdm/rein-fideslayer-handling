#!/bin/sh
# Check the agent's own FidesLayer validation scripts with a fake gh and curl:
# the token pick (latest expiresAt, never printed, never in a command line),
# an expired token, a refused token, the diff kind (CI/docs/tests only or code),
# and the route: blocked on an expired token, blocked on a missing
# registry__set_run_plan (registry#662), a prior marker, not applicable, run.
cd "$(dirname "$0")/../.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
NOW=$(($(date +%s) * 1000))
FUTURE=$((NOW + 3600000))
PAST=$((NOW - 3600000))

cat >"$tmp/bin/gh" <<'EOF2'
#!/bin/sh
[ -n "${FAKE_GH_LOG:-}" ] && echo "$*" >>"$FAKE_GH_LOG"
case "$*" in
  "pr comment"*) echo "$*" >>"$FAKE_POSTED"; exit "${FAKE_POST_RC:-0}" ;;
  *head.repo.full_name*) printf '%s\t%s\towner/repo\n' \
    1111111111111111111111111111111111111111 "${FAKE_HEAD_REPO:-owner/repo}" ;;
  *--slurp*check-runs*)
    run=
    [ -z "$FAKE_CHECK" ] || run=$(printf '{"name":"validation","app":{"slug":"fideslayer"},"status":"completed","conclusion":"%s","started_at":"2026-12-05T10:00:00Z"}' "$FAKE_CHECK")
    printf '[{"check_runs":[%s]}]\n' "$run" ;;
  *pulls/1/files*) printf '%s\n' "$FAKE_FILES" ;;
  *changed_files*) printf '%s\n' "$FAKE_FILES" | grep -c . ;;
  *pulls/*) echo 1111111111111111111111111111111111111111 ;;
  "api user"*) echo agent ;;
  *comments*) printf '%s\n' "$FAKE_COMMENTS" ;;
  *) echo "stub: unrouted $*" >&2; exit 1 ;;
esac
EOF2
cat >"$tmp/bin/curl" <<'EOF2'
#!/bin/sh
# Log every argument, so a test can see that no token is in a command line.
printf '%s\n' "$@" >>"$FAKE_CURL_LOG"
want_code= head_file= out_file= prev=
for a in "$@"; do
  [ "$prev" = -D ] && head_file=$a
  [ "$prev" = -o ] && out_file=$a
  [ "$a" = '%{http_code}' ] && want_code=1
  prev=$a
done
code=${FAKE_CODE:-200}
case "$*" in
  *tools/list*)
    code=${FAKE_CODE_CALL:-200}
    [ -n "${FAKE_TOOLS_FAIL:-}" ] && code=500
    body=$(printf 'event: message\ndata: %s\n\n' "$FAKE_TOOLS") ;;
  *registry__boom*) body=$(printf 'event: message\ndata: {"error":{"code":-1}}\n\n') ;;
  *) body= ;;
esac
# initialize must hold a result.
case "$*" in *'"id":1'*) body='{"result":{}}' ;; esac
# A reply for the call itself (not initialize or the notification), and a
# transport failure.
case "$*" in *'"id":2'*) [ -n "${FAKE_REPLY+x}" ] && body=$FAKE_REPLY ;; esac
[ -n "${FAKE_CURL_RC:-}" ] && exit "$FAKE_CURL_RC"
[ -n "$head_file" ] && echo "mcp-session-id: s1" >"$head_file"
if [ -n "$out_file" ] && [ "$out_file" != /dev/null ]; then
  printf '%s' "$body" >"$out_file"
fi
if [ -n "$want_code" ]; then echo "$code"; else printf '%s' "$body"; fi
exit 0
EOF2
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"
PR=owner/repo#1
export FIDESLAYER_HOME="$tmp/home"
# pr-claim's post queue keeps its state here, not in the real /tmp files.
export REIN_GH_POST_TEST=1 REIN_GH_POST_TEST_DIR="$tmp" GAP=0
export FAKE_CURL_LOG="$tmp/curl.log"
BASE_TOOLS='{"result":{"tools":[{"name":"registry__list_flows"}]}}'
PLAN_TOOLS='{"result":{"tools":[{"name":"registry__set_run_plan"}]}}'

cred() { # cred <file> <exp ms> <token>
  mkdir -p "$tmp/home/.claude-$1"
  printf '{"mcpOAuth":{"fideslayer|a":{"accessToken":"%s","expiresAt":%s}}}' \
    "$3" "$2" >"$tmp/home/.claude-$1/.credentials.json"
}
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1: $2"; fail=1; }
# has <name> <text the output must hold> <output>
has() {
  case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "want [$2] in [$3]" ;; esac
}
run() { env PATH="$tmp/bin:$PATH" "$@"; }

# Token pick.
rm -rf "$tmp"/home/.claude-*
cred old "$PAST" tok-old
out=$(run bash scripts/lib/fideslayer-mcp.sh tools/list '{}'); rc=$?
[ "$rc" = 3 ] && ok "expired token exits 3" || bad "expired token exits 3" "rc=$rc"
has "expired token says how to sign in" 'claude mcp login fideslayer' "$out"
cred old "$PAST" tok-old
cred mid "$((FUTURE - 1000))" tok-mid
cred new "$FUTURE" tok-new
: >"$FAKE_CURL_LOG"
out=$(run FAKE_TOOLS="$BASE_TOOLS" bash scripts/lib/fideslayer-mcp.sh tools/list '{}'); rc=$?
[ "$rc" = 0 ] && ok "valid token exits 0" || bad "valid token exits 0" "rc=$rc"
has "the response is printed" registry__list_flows "$out"
case "$out $(cat "$FAKE_CURL_LOG")" in
  *tok-*) bad "token never printed" "a token showed" ;;
  *) ok "token is never printed or in a command line" ;;
esac
out=$(run FAKE_CODE=401 bash scripts/lib/fideslayer-mcp.sh tools/list '{}'); rc=$?
[ "$rc" = 3 ] && ok "refused token exits 3" || bad "refused token exits 3" "rc=$rc"
out=$(run FAKE_CODE_CALL=401 bash scripts/lib/fideslayer-mcp.sh tools/list '{}'); rc=$?
[ "$rc" = 3 ] && ok "a token refused after initialize exits 3" || bad "late 401" "rc=$rc"

out=$(run bash scripts/lib/fideslayer-mcp.sh tools/call '{"name":"registry__boom"}'); rc=$?
[ "$rc" = 1 ] && ok "a JSON-RPC error over SSE exits 1" || bad "rpc error" "rc=$rc out=$out"

# A bad credentials file never hides another file's valid token.
mkdir -p "$tmp/home/.claude-bad"
echo 'not json' >"$tmp/home/.claude-bad/.credentials.json"
out=$(run FAKE_TOOLS="$BASE_TOOLS" bash scripts/lib/fideslayer-mcp.sh tools/list '{}'); rc=$?
[ "$rc" = 0 ] && ok "a bad credentials file is skipped" || bad "bad creds" "rc=$rc"
rm -rf "$tmp/home/.claude-bad"

# Failures say why on stderr, with a run code.
# fails <name> <rc> <stderr text> [VAR=value...]
fails() {
  n=$1 want=$2 text=$3
  shift 3
  run CLAUDE_CODE_SESSION_ID=run-1 "$@" bash scripts/lib/fideslayer-mcp.sh \
    tools/list "${PARAMS:-{\}}" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  [ "$rc" = "$want" ] && ok "$n exits $want" || bad "$n exits $want" "rc=$rc"
  has "$n says why" "$text" "$(cat "$tmp/err")"
  has "$n has a run code" 'Run code: run-1' "$(cat "$tmp/err")"
}
fails "an empty reply" 1 'reply is empty' FAKE_REPLY=
fails "a non-JSON reply" 1 'oops' FAKE_REPLY=oops
fails "a reply without a result" 1 'not a JSON-RPC response' FAKE_REPLY='{"id":2}'
fails "a non-2xx call" 1 'tools/list failed (HTTP 500). Reply: x' FAKE_CODE_CALL=500 FAKE_TOOLS=x
fails "a 403" 3 'HTTP 403' FAKE_CODE_CALL=403
has "a 403 keeps the blocked line" 'blocked: FidesLayer denied access (HTTP 403)' "$(cat "$tmp/out")"
fails "a transport failure" 1 'initialize: the request did not complete (curl exit 7)' FAKE_CURL_RC=7
PARAMS=nope
fails "invalid params" 2 'params argument is not valid JSON'
PARAMS=
rm -rf "$tmp"/home/.claude-*
mkdir -p "$tmp/home/.claude-bad"
echo 'tok-secret' >"$tmp/home/.claude-bad/.credentials.json"
fails "only a corrupt credentials file" 1 '.claude-bad/.credentials.json'
case "$(cat "$tmp/out" "$tmp/err")" in
  *tok-secret*) bad "a corrupt file is never quoted" "content showed" ;;
  *) ok "a corrupt file is never quoted" ;;
esac
rm -rf "$tmp/home/.claude-bad"
cred new "$FUTURE" tok-new

# Diff kind.
kind() { run FAKE_FILES="$1" bash scripts/fideslayer-diff-kind.sh "$PR"; }
[ "$(kind '.github/workflows/ci.yml
README.md')" = na ] && ok "workflow and doc files are na" || bad "ci docs na" x
[ "$(kind 'src/app.test.ts
tests/a.rs
docs/x.png')" = na ] && ok "test and docs files are na" || bad "tests na" x
[ "$(kind 'README.md
src/app.ts')" = code ] && ok "any code file is code" || bad "code" x
[ "$(kind 'scripts/run.sh')" = code ] && ok "a script is code" || bad "script" x
[ "$(kind 'docs/SKILL.md')" = code ] && ok "a skill file is code" || bad "skill" x
[ "$(kind 'docs/src/app.ts')" = code ] && ok "code under docs/ is code" || bad "docs code" x
[ "$(kind 'requirements.txt')" = code ] && ok "a .txt file is code" || bad "txt" x
run FAKE_FILES= bash scripts/fideslayer-diff-kind.sh "$PR" >/dev/null 2>&1 &&
  bad "empty list fails" x || ok "an empty file list fails"

# Route.
route() { run FAKE_TOOLS="$1" FAKE_FILES="$2" FAKE_COMMENTS="$3" \
  bash scripts/fideslayer-route.sh "$PR"; }
HEAD=1111111111111111111111111111111111111111
rm -rf "$tmp"/home/.claude-*
cred old "$PAST" tok-old
has "an expired token blocks the route" '"route":"blocked"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' '')"
has "the blocked reason names the sign-in" 'claude mcp login fideslayer' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' '')"
cred new "$FUTURE" tok-new
r=$(route "$BASE_TOOLS" 'src/a.ts' '')
has "no set_run_plan blocks a code diff" 'waits on fideslayer/registry#662' "$r"
has "no set_run_plan is blocked" '"route":"blocked"' "$r"
has "a doc-only diff is not applicable without set_run_plan" \
  '"route":"not applicable"' "$(route "$BASE_TOOLS" 'README.md' '')"
has "an MCP HTTP failure is not read as registry#662" 'MCP call failed' \
  "$(run FAKE_TOOLS_FAIL=1 FAKE_FILES=src/a.ts FAKE_COMMENTS= \
    bash scripts/fideslayer-route.sh "$PR")"
has "a code diff with set_run_plan runs" '"route":"run"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' '')"
has "a blocked marker of this head blocks again" 'no flow applies' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "🤖 FidesLayer act on $HEAD: blocked, no flow applies")"
has "an approved marker blocks with its own reason" \
  'approval given but the check is not green' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "🤖 FidesLayer act on $HEAD: approved")"
has "a no-MCP marker does not block (issue 613)" '"route":"run"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "🤖 FidesLayer act on $HEAD: blocked, FidesLayer MCP not connected")"
has "a marker of an older head does not count" '"route":"run"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' '🤖 FidesLayer act on 0000: blocked, x')"

# The early Run beside the review (#818): one Run per head, on a marker.
NOW_ISO=$(jq -rn 'now - 60 | floor | todateiso8601')
OLD_ISO=$(jq -rn 'now - 7300 | floor | todateiso8601')
STARTED="🤖 FidesLayer act on $HEAD: started $NOW_ISO"
r=$(route "$PLAN_TOOLS" 'src/a.ts' "$STARTED")
has "a Run in progress blocks a second one at the merge" '"route":"blocked"' "$r"
has "a Run in progress says when to run again" 'run this check again when it ends' "$r"
has "a started marker older than 2 hours does not count" '"route":"run"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "🤖 FidesLayer act on $HEAD: started $OLD_ISO")"
has "an ended Run with no result runs again" '"route":"run"' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "$STARTED
🤖 FidesLayer act on $HEAD: ended, no result. A later run tries again.")"
has "an approval after the start decides" 'approval given' \
  "$(route "$PLAN_TOOLS" 'src/a.ts' "$STARTED
🤖 FidesLayer act on $HEAD: approved")"

export FAKE_POSTED="$tmp/posted"
# early <check conclusion> <comments> [VAR=value...]
early() {
  c=$1 m=$2; shift 2
  : >"$FAKE_POSTED"
  run GH_RETRY_SLEEP=0 GH_RETRY_RATE_SLEEP=0 FAKE_TOOLS="$PLAN_TOOLS" \
    FAKE_FILES=src/a.ts FAKE_CHECK="$c" FAKE_COMMENTS="$m" "$@" \
    bash scripts/fideslayer-early.sh "$PR" 2>/dev/null
}
# quiet <name> <output>: no Run starts and nothing is posted.
quiet() {
  has "$1" '"start":false' "$2"
  [ -s "$FAKE_POSTED" ] && bad "$1: posts nothing" "$(cat "$FAKE_POSTED")"
}
has "a red check on code starts a Run for the head" \
  "\"start\":true,\"head\":\"$HEAD\"" "$(early failure '')"
early failure '' >/dev/null
has "the started marker is posted" "act on $HEAD: started 2" "$(cat "$FAKE_POSTED")"
has "a new head gets its own Run" '"start":true' \
  "$(early failure '🤖 FidesLayer act on 0000: approved')"
o=$(early failure "$STARTED"); quiet "a head with a Run starts no second one" "$o"
o=$(early failure "🤖 FidesLayer act on $HEAD: blocked, x"); quiet "a blocked head starts no Run" "$o"
o=$(early '' ''); quiet "a PR outside FidesLayer starts no Run" "$o"
o=$(early success ''); quiet "a green check starts no Run" "$o"
o=$(early failure '' FAKE_HEAD_REPO=other/repo); quiet "a fork starts no Run" "$o"
o=$(early failure '' FAKE_FILES=README.md); quiet "a doc diff starts no Run" "$o"
has "a marker that cannot be posted starts no Run" '"start":false' \
  "$(early failure '' FAKE_POST_RC=1)"

end() {
  : >"$FAKE_POSTED"
  run FAKE_COMMENTS="$1" bash scripts/fideslayer-early.sh end "$PR" "$HEAD"
}
[ "$(end "$STARTED")" = ended ] && grep -q "$HEAD: ended, " "$FAKE_POSTED" &&
  ok "a Run with no result frees its head" || bad "end frees the head" x
[ "$(end "$STARTED
🤖 FidesLayer act on $HEAD: blocked, step 2 failed")" = kept ] && [ ! -s "$FAKE_POSTED" ] &&
  ok "the end keeps a blocked result" || bad "end keeps a result" x

# The wanted head: another head stops first, posts nothing, reads nothing else.
GHLOG="$tmp/gh.log"
: >"$FAKE_POSTED"; : >"$GHLOG"
r=$(run FAKE_GH_LOG="$GHLOG" FAKE_TOOLS="$PLAN_TOOLS" FAKE_FILES=src/a.ts \
  FAKE_COMMENTS= bash scripts/fideslayer-route.sh "$PR" 2222222222222222222222222222222222222222)
has "another head is blocked as head moved" '"reason":"head moved"' "$r"
has "another head answers route blocked" '"route":"blocked"' "$r"
[ "$(wc -l <"$GHLOG")" = 1 ] && grep -q 'pulls/1 ' "$GHLOG" &&
  ok "another head reads only the head sha" || bad "another head reads nothing else" "$(cat "$GHLOG")"
[ ! -s "$FAKE_POSTED" ] && ok "another head posts nothing" || bad "another head posts" "$(cat "$FAKE_POSTED")"
has "the wanted head equal to the present one runs" '"route":"run"' \
  "$(run FAKE_TOOLS="$PLAN_TOOLS" FAKE_FILES=src/a.ts FAKE_COMMENTS= \
    bash scripts/fideslayer-route.sh "$PR" "$HEAD")"
has "the wanted head - means the present head" '"route":"run"' \
  "$(run FAKE_TOOLS="$PLAN_TOOLS" FAKE_FILES=src/a.ts FAKE_COMMENTS= \
    bash scripts/fideslayer-route.sh "$PR" -)"

# Every failed gh_retry call ends with a run code.
: >"$FAKE_POSTED"
err=$(run CLAUDE_CODE_SESSION_ID=run-1 GH_RETRY_SLEEP=0 GH_RETRY_RATE_SLEEP=0 \
  FAKE_POST_RC=1 FAKE_COMMENTS="$STARTED" \
  bash scripts/fideslayer-early.sh end "$PR" "$HEAD" 2>&1 >/dev/null)
has "a failed gh call has a run code" 'gh_retry: gh pr failed (exit 1). The gh error is above. Run code: run-1' "$err"

# An empty credentials file is a read failure, not an expired token.
rm -rf "$tmp"/home/.claude-*
mkdir -p "$tmp/home/.claude-empty"
: >"$tmp/home/.claude-empty/.credentials.json"
run bash scripts/lib/fideslayer-mcp.sh tools/list '{}' >/dev/null 2>&1; rc=$?
[ "$rc" = 1 ] && ok "an empty credentials file exits 1" || bad "empty creds" "rc=$rc"

exit $fail
