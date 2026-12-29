#!/bin/sh
# Check fideslayer-mcp.sh with a fake curl: exit codes and the failure messages.
cd "$(dirname "$0")/../.." || exit 1
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home/.claude-a"
cat >"$tmp/bin/curl" <<'EOF2'
#!/bin/sh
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
  printf '{"mcpOAuth":{"fideslayer|a":{"accessToken":"tok","expiresAt":%s}}}' "$1" \
    >"$tmp/home/.claude-a/.credentials.json"
}
# t <name> <exit code> <text in stdout+stderr> [VAR=value...]
t() {
  name=$1 want=$2 text=$3
  shift 3
  got=$(env PATH="$tmp/bin:$PATH" FIDESLAYER_HOME="$tmp/home" CLAUDE_CODE_SESSION_ID=run-1 \
    "$@" bash scripts/lib/fideslayer-mcp.sh tools/list '{}' 2>&1)
  rc=$?
  case "$rc $got" in
    "$want "*"$text"*) echo "ok   $name" ;;
    *) echo "FAIL $name: rc=$rc out=$got"; fail=1 ;;
  esac
}

t "no login" 3 'blocked: no FidesLayer login exists'
cred 1
t "expired token" 3 'blocked: FidesLayer token expired'
cred 9.9e12
t "non-integer expiresAt is live" 0 '{"result":{}}'
t "401 blocks, with a run code" 3 'login fideslayer` Run code: run-1' FAKE_CODE=401
t "401 on initialize" 3 'blocked:' FAKE_INIT_CODE=401
t "403 fails" 1 'has access' FAKE_CODE=403
t "initialize JSON-RPC error" 1 'initialize returned a JSON-RPC error -1: boom' \
  FAKE_INIT='{"error":{"code":-1,"message":"boom"}}'
t "method JSON-RPC error" 1 'tools/list returned a JSON-RPC error -2: nope' \
  FAKE_REPLY='{"error":{"code":-2,"message":"nope"}}'
printf '#!/bin/sh\nexit 1\n' >"$tmp/bin/chmod"
chmod +x "$tmp/bin/chmod"
t "unguarded failure has a run code" 1 'stopped unexpectedly (exit 1). Fix'
rm "$tmp/bin/chmod"
cred '"soon"'
t "bad expiresAt is reported" 1 'could not read or parse'

exit $fail
