#!/usr/bin/env bash
# usage: fideslayer-mcp.sh <method> '<params json>'
# Calls the FidesLayer MCP over JSON-RPC and prints the one response line. The
# call needs no sign-in: it takes the FidesLayer OAuth token with the latest
# expiresAt out of every ~/.claude*/.credentials.json (key fideslayer|...). The
# token goes only into a mode-600 header file, which is deleted at exit; it is
# never printed and never in a command line. A Mcp-Session-Id is kept when sent.
# Exit 0: the response is on stdout. Exit 3: every token is expired (or the
# server refuses it); stdout has the blocked reason. Exit 2: bad arguments.
# Exit 1: another failure. Each failure says why on stderr, with a run code.
set -euo pipefail
umask 077

run_code="${CLAUDE_CODE_SESSION_ID:-$(date -u +%Y%m%dT%H%M%SZ)}"
warn() { echo "fideslayer-mcp.sh: $1 Run code: $run_code" >&2; }
fail() { # fail <exit code> <message>
  warn "$2"
  exit "$1"
}

method="${1:-}"
params="${2:-}"
if [[ -z "$method" || -z "$params" ]]; then
  fail 2 "usage: fideslayer-mcp.sh <method> '<params json>'."
fi

url=https://mcp.fideslayer.com/mcp
expired="blocked: FidesLayer token expired; owner signs in once with \`claude mcp login fideslayer\`"

# The token with the latest expiresAt that has not run out yet, else empty. Each
# file is read alone: one unreadable file never hides another file's token.
now_ms=$(($(date +%s) * 1000))
best=""
best_exp=0
broken=""
for f in "${FIDESLAYER_HOME:-$HOME}"/.claude*/.credentials.json; do
  [[ -f "$f" ]] || continue
  # -s: an empty (truncated) file is an error here, not a file with no token.
  line="$(jq -rs '(if length == 1 then .[0] else error("not one JSON value") end)
    | [(.mcpOAuth // {}) | to_entries[]
    | select(.key | startswith("fideslayer|"))
    | select((.value.accessToken // "") != "")
    | {at: .value.accessToken, exp: (.value.expiresAt // 0)}]
    | max_by(.exp) // empty | [.exp, .at] | @tsv' "$f" 2>/dev/null)" || {
    # jq's own text is dropped: it can quote the file, which holds tokens.
    warn "could not read or parse $f (jq exit $?)."
    broken+=" $f"
    continue
  }
  [[ -n "$line" ]] || continue
  exp="${line%%$'\t'*}"
  if [[ "$exp" =~ ^[0-9]+$ ]] && ((exp > best_exp)); then
    best_exp=$exp
    best="${line#*$'\t'}"
  fi
done
# A broken file can hold the only live token, so it is not "expired".
if [[ -n "$broken" ]] && ((best_exp <= now_ms)); then
  fail 1 "no unexpired token found, and these credentials files could not be read or parsed:$broken."
fi
if [[ -z "$best" ]] || ((best_exp <= now_ms)); then
  echo "$expired"
  fail 3 "no unexpired FidesLayer token in any credentials file."
fi

tmp="$(mktemp -d)" || fail 1 "mktemp could not make a temp directory."
trap 'rm -rf "$tmp"' EXIT
printf 'Authorization: Bearer %s\n' "$best" >"$tmp/auth"
chmod 600 "$tmp/auth"
unset best

post() { # post <body> [extra curl args]: the body goes in; the reply comes out
  local body="$1"
  shift
  curl -sS -m 40 -H "@$tmp/auth" -H "Content-Type: application/json" \
    -H "Accept: application/json, text/event-stream" "$@" -d "$body" "$url"
}

# send <step> <body> [curl args]: sets $code and writes the reply to $tmp/reply.
send() {
  local step=$1
  shift
  # curl may leave the file alone on an empty body, so empty it first.
  : >"$tmp/reply"
  code="$(post "$@" -o "$tmp/reply" -w '%{http_code}')" ||
    fail 1 "$step: the request did not complete (curl exit $?)."
}
# A 401 is an expired token (exit 3); any other HTTP error, 403 too, is a failed
# call (exit 1).
check() { # check <step>
  [[ "$code" =~ ^2 ]] && return
  local why
  why="$1 failed (HTTP $code). Reply: $(cat "$tmp/reply")"
  if [[ "$code" == 401 ]]; then
    echo "$expired"
    fail 3 "$why"
  fi
  fail 1 "$why"
}

send initialize '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"fideslayer-handling","version":"1"}}}' \
  -D "$tmp/head"
check initialize
[[ "$code" == 200 ]] || fail 1 "initialize failed (HTTP $code)."
sid="$(tr -d '\r' <"$tmp/head" | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')"
# A stateless server sends no session id: then none is sent back.
sess=()
[[ -n "$sid" ]] && sess=(-H "Mcp-Session-Id: $sid")

# A notification has no reply: a 202 with an empty body is fine.
send notifications/initialized '{"jsonrpc":"2.0","method":"notifications/initialized"}' ${sess[@]+"${sess[@]}"}
check notifications/initialized
body="$(jq -nc --arg m "$method" --argjson p "$params" \
  '{jsonrpc: "2.0", id: 2, method: $m, params: $p}' 2>/dev/null)" ||
  fail 2 "the params argument is not valid JSON."
send "$method" "$body" ${sess[@]+"${sess[@]}"}
check "$method"
out="$(sed 's/^data: *//' "$tmp/reply" | { grep -v -e '^event:' -e '^$' -e '^:' -e '^id:' -e '^retry:' || true; })"
kind="$(printf '%s' "$out" | jq -rs 'if any(.[]; type == "object" and .error != null) then "error"
  elif any(.[]; type == "object" and has("result")) then "result" else "none" end' 2>/dev/null)" ||
  kind=none
case "$kind" in
  result) printf '%s\n' "$out" ;;
  error)
    printf '%s\n' "$out"
    fail 1 "$method returned a JSON-RPC error. Read the error message in the reply on stdout, fix the cause, then run the call again."
    ;;
  *) fail 1 "$method: the HTTP $code reply is empty or is not a JSON-RPC response with a result. Reply: $out" ;;
esac
