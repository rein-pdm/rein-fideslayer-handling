#!/bin/sh
# Check fideslayer-mcp.sh with a fake curl: exit codes, the failure messages, and
# that the token never shows in the output.
cd "$(dirname "$0")/../.." || exit 1
. scripts/lib/fideslayer-contract.sh
ok=$FIDESLAYER_EXIT_OK failed=$FIDESLAYER_EXIT_FAILED
usage=$FIDESLAYER_EXIT_USAGE noaccess=$FIDESLAYER_EXIT_NO_ACCESS
blocked=$FIDESLAYER_BLOCKED_PREFIX
secret=SECRET-123
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home/.claude-a" "$tmp/home/.claude-b"
cat >"$tmp/bin/curl" <<'EOF2'
#!/bin/sh
echo >>"$FIDESLAYER_HOME/curl-ran"
[ -z "${FAKE_CURL_EXIT:-}" ] || exit "$FAKE_CURL_EXIT"
out= prev= step=other
for a in "$@"; do
  [ "$prev" = -o ] && out=$a
  [ "$prev" = -D ] && : >"$a"
  case "$a" in *'"method":"initialize"'*) step=init ;; esac
  prev=$a
done
if [ "$step" = init ]; then
  printf '%s' "${FAKE_INIT:-{\"result\":{\}\}}" >"$out"
  echo "${FAKE_INIT_CODE:-200}"
else
  printf '%s' "${FAKE_REPLY:-{\"result\":{\}\}}" >"$out"
  echo "${FAKE_CODE:-200}"
fi
EOF2
chmod +x "$tmp/bin/curl"
cred() { # cred <expiresAt>
  printf '{"mcpOAuth":{"fideslayer|a":{"accessToken":"%s","expiresAt":%s}}}' "$secret" "$1" \
    >"$tmp/home/.claude-a/.credentials.json"
}
# t <name> <exit code> <text in stdout+stderr> [VAR=value...]
t() {
  name=$1 want=$2 text=$3
  shift 3
  out=$(env PATH="$tmp/bin:$PATH" HOME="$tmp/home" FIDESLAYER_HOME="$tmp/home" \
    CLAUDE_CODE_SESSION_ID=run-1 "$@" \
    bash scripts/lib/fideslayer-mcp.sh tools/list "${PARAMS:-{\}}" 2>"$tmp/err")
  rc=$?
  got="$out
$(cat "$tmp/err")"
  bad=
  case "$rc $got" in "$want "*"$text"*) ;; *) bad=1 ;; esac
  case "$got" in *"$secret"*) bad=1 got="the token is in the output" ;; esac
  # NO_ACCESS, and only it, starts stdout with the blocked prefix.
  case "$out" in
    "$blocked"*) [ "$rc" = "$noaccess" ] || bad=1 ;;
    *) [ "$rc" != "$noaccess" ] || bad=1 ;;
  esac
  if [ -z "$bad" ]; then echo "ok   $name"; else
    echo "FAIL $name: rc=$rc out=$got"
    fail=1
  fi
}

t "no login" "$noaccess" "${blocked}no FidesLayer login exists. Sign in:"
PARAMS='{bad' t "bad params, before the token read" "$usage" 'not valid JSON'
cred 1
t "expired token" "$noaccess" "${blocked}FidesLayer token expired. Sign in:"
cred 1e30
t "unusable expiresAt is reported" "$noaccess" 'its expiresAt is not a usable number'
printf '{"mcpOAuth":{"fideslayer|a":{"accessToken":"%s","expiresAt":1e30},"fideslayer|b":{"accessToken":"%s","expiresAt":9.9e12}}}' \
  "$secret" "$secret" >"$tmp/home/.claude-a/.credentials.json"
t "1e30 next to a live token exits 0" "$ok" '{"result":{}}'
mkdir -p "$tmp/home/.claude-b"
printf '{"mcpOAuth":{"fideslayer|b":{"accessToken":"%s","expiresAt":1}}}' "$secret" \
  >"$tmp/home/.claude-b/.credentials.json"
cred 2e15
t "2e15 in another file is not usable" "$noaccess" 'FidesLayer token expired'
rm -r "$tmp/home/.claude-b"
{
  printf '{"mcpOAuth":{'
  i=0
  while [ "$i" -lt 100 ]; do
    [ "$i" -eq 0 ] || printf ','
    exp=1
    [ "$i" -ne 50 ] || exp=9.9e12
    printf '"fideslayer|%s":{"accessToken":"%s","expiresAt":%s}' "$i" "$secret" "$exp"
    i=$((i + 1))
  done
  printf '}}'
} >"$tmp/home/.claude-a/.credentials.json"
rm -f "$tmp/home/curl-ran"
t "100 entries make 3 curl calls" "$ok" '{"result":{}}'
calls=$(cat "$tmp/home/curl-ran" 2>/dev/null | wc -l | tr -d ' ')
[ "$calls" = 3 ] || {
  echo "FAIL 100 entries make 3 curl calls: curl calls=$calls"
  fail=1
}
cred 9.9e12
rm -f "$tmp/home/curl-ran"
PARAMS='{bad' t "bad params" "$usage" 'not valid JSON'
[ ! -e "$tmp/home/curl-ran" ] || {
  echo "FAIL bad params reached the server"
  fail=1
}
t "non-integer expiresAt is live" "$ok" '{"result":{}}'
t "401 blocks, with a run code" "$noaccess" \
  "${blocked}FidesLayer rejected the token (HTTP 401). Sign in: run \`claude mcp login fideslayer\`, then run again. Run code: run-1" FAKE_CODE=401
t "401 on initialize" "$noaccess" 'rejected the token' FAKE_INIT_CODE=401
t "403 is no access" "$noaccess" "${blocked}FidesLayer denied access (HTTP 403)." FAKE_CODE=403
t "400 names the params" "$failed" 'Check the method and params' FAKE_CODE=400
t "422 names the params" "$failed" 'Check the method and params' FAKE_CODE=422
t "404 names the URL" "$failed" 'Check the MCP URL' FAKE_CODE=404
t "429 says to wait" "$failed" 'Wait, then run again' FAKE_CODE=429
t "409" "$failed" 'Read the reply' FAKE_CODE=409
t "5xx fails" "$failed" 'The server failed' FAKE_CODE=503
t "curl failure" "$failed" 'curl exit 7' FAKE_CURL_EXIT=7
t "2xx with no result" "$failed" 'not a JSON-RPC response with a result' FAKE_REPLY='{"id":2}'
t "initialize JSON-RPC error" "$failed" 'initialize returned a JSON-RPC error -1: boom' \
  FAKE_INIT='{"error":{"code":-1,"message":"boom"}}'
t "method JSON-RPC error" "$failed" 'tools/list returned a JSON-RPC error -2: nope' \
  FAKE_REPLY='{"error":{"code":-2,"message":"nope"}}'
printf '#!/bin/sh\nexit 1\n' >"$tmp/bin/chmod"
chmod +x "$tmp/bin/chmod"
t "unguarded failure has a run code" "$failed" 'stopped unexpectedly (exit 1) at line 113: chmod 600 "$tmp/auth". Fix'
rm "$tmp/bin/chmod"
cred '"soon"'
t "bad expiresAt is reported" "$failed" 'could not read or parse'
: >"$tmp/home/.claude-a/.credentials.json"
t "empty credentials file" "$failed" 'could not read or parse'
cred 9.9e12
chmod 000 "$tmp/home/.claude-a/.credentials.json"
# root reads a mode-000 file, so the case cannot run as root.
[ "$(id -u)" = 0 ] || t "unreadable credentials file" "$failed" 'no permission to read'

exit $fail
