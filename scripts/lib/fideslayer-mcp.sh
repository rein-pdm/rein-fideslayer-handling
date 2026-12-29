#!/usr/bin/env bash
# usage: fideslayer-mcp.sh <method> '<params json>'
# Calls the FidesLayer MCP over JSON-RPC and prints the one response line. The
# call needs no sign-in: it takes the FidesLayer OAuth token with the latest
# expiresAt out of every ~/.claude*/.credentials.json (key fideslayer|...). The
# token goes only into a mode-600 header file, which is deleted at exit; it is
# never printed and never in a command line. A Mcp-Session-Id is kept when sent.
# Exit 0: the response is on stdout. Exit 3: every token is expired (or the
# server refuses it); stdout has the blocked reason. Exit 1: another failure.
set -euo pipefail
umask 077

method="${1:-}"
params="${2:-}"
if [[ -z "$method" || -z "$params" ]]; then
  echo "usage: fideslayer-mcp.sh <method> '<params json>'" >&2
  exit 2
fi

url=https://mcp.fideslayer.com/mcp
expired="blocked: FidesLayer token expired; owner signs in once with \`claude mcp login fideslayer\`"

# The token with the latest expiresAt that has not run out yet, else empty. Each
# file is read alone: one unreadable file never hides another file's token.
now_ms=$(($(date +%s) * 1000))
best=""
best_exp=0
for f in "${FIDESLAYER_HOME:-$HOME}"/.claude*/.credentials.json; do
  [[ -f "$f" ]] || continue
  line="$(jq -r '[(.mcpOAuth // {}) | to_entries[]
    | select(.key | startswith("fideslayer|"))
    | select((.value.accessToken // "") != "")
    | {at: .value.accessToken, exp: (.value.expiresAt // 0)}]
    | max_by(.exp) // empty | [.exp, .at] | @tsv' "$f" 2>/dev/null)" || continue
  [[ -n "$line" ]] || continue
  exp="${line%%$'\t'*}"
  if [[ "$exp" =~ ^[0-9]+$ ]] && ((exp > best_exp)); then
    best_exp=$exp
    best="${line#*$'\t'}"
  fi
done
if [[ -z "$best" ]] || ((best_exp <= now_ms)); then
  echo "$expired"
  exit 3
fi

tmp="$(mktemp -d)"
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

code="$(post '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"fideslayer-handling","version":"1"}}}' \
  -D "$tmp/head" -o /dev/null -w '%{http_code}')" || exit 1
if [[ "$code" == 401 || "$code" == 403 ]]; then
  echo "$expired"
  exit 3
fi
sid="$(tr -d '\r' <"$tmp/head" | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')"
# A stateless server sends no session id: then none is sent back.
sess=()
[[ -n "$sid" ]] && sess=(-H "Mcp-Session-Id: $sid")
if [[ "$code" != 200 ]]; then
  echo "FidesLayer MCP initialize failed (HTTP $code)" >&2
  exit 1
fi
# A 401 or 403 after initialize is an expired token too (exit 3); any other
# HTTP error is a failed call (exit 1).
call() { # call <body>: the reply goes to $tmp/reply, the HTTP code to stdout
  post "$1" ${sess[@]+"${sess[@]}"} -o "$tmp/reply" -w '%{http_code}'
}
check() { # check <http code>
  if [[ "$1" == 401 || "$1" == 403 ]]; then
    echo "$expired"
    exit 3
  fi
  [[ "$1" =~ ^2 ]] || exit 1
}
check "$(call '{"jsonrpc":"2.0","method":"notifications/initialized"}')" || exit 1
body="$(jq -nc --arg m "$method" --argjson p "$params" \
  '{jsonrpc: "2.0", id: 2, method: $m, params: $p}')" || exit 2
check "$(call "$body")"
out="$(sed 's/^data: //' "$tmp/reply" | { grep -v -e '^event:' -e '^$' || true; })"
printf '%s\n' "$out"
# A JSON-RPC error is a failed call: exit 1 (the reply is printed above).
if printf '%s' "$out" | jq -e 'select(.error)' >/dev/null 2>&1; then
  exit 1
fi
