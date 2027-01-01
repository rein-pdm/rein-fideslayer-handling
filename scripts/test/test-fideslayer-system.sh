#!/usr/bin/env bash
# fideslayer-system.sh against a stub gh and a stub MCP: before the move,
# after it, between two links, an unknown repository, and a gateway with no
# list tool. No live System is read or changed.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir "$T/lib"
cp "$here/../fideslayer-system.sh" "$T/"
cp "$here/../lib/pr-claim.sh" "$here/../lib/fideslayer-contract.sh" "$T/lib/"
mkdir "$T/bin"
cat >"$T/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "${REPO_ID:-22}"
GH
chmod +x "$T/bin/gh"
# The MCP stub. $T/links holds "system repository_id owner/name" lines.
# A system id that starts with x is in workspace w2.
# $T/later, when present, replaces links after the first list_workspaces.
cat >"$T/lib/fideslayer-mcp.sh" <<'MCP'
#!/usr/bin/env bash
T="$(dirname "$0")/.."
say() { jq -nc --arg t "$1" --argjson e "${2:-false}" '{result:{content:[{text:$t}],isError:$e}}'; }
if [[ "$1" == tools/list ]]; then
  names='["registry__get_system_github_repository","registry__list_systems"]'
  [[ -f "$T/old-gateway" ]] || names='["registry__list_system_github_repositories","registry__put_system_github_repository"]'
  jq -nc --argjson n "$names" '{result:{tools:[$n[]|{name:.}]}}'
  exit
fi
name="$(jq -r .name <<<"$2")"
echo "$name $2" >>"$T/calls"
s="$(jq -r '.arguments.path.system_id // empty' <<<"$2")"
items() { awk -v s="$s" '$1 == s' "$T/links" | jq -Rsc 'split("\n") | map(select(. != "") | split(" ") | {system_id:.[0],repository_id:.[1],repository:.[2]})'; }
case "$name" in
  registry__list_workspaces)
    if [[ -f "$T/seen" && -f "$T/later" ]]; then cp "$T/later" "$T/links"; fi
    : >"$T/seen"
    say '[{"id":"w1"},{"id":"w2"}]' ;;
  registry__list_systems)
    if [[ "$2" == *'"w2"'* ]]; then say '[{"id":"x1"}]'; else say '[{"id":"s1"},{"id":"s2"}]'; fi ;;
  registry__list_system_github_repositories) say "$(items)" ;;
  registry__get_system_github_repository)
    case "$(items | jq length)" in
      0) say "Service request failed (HTTP 404): not found" true ;;
      1) say "$(items | jq -c '.[0]')" ;;
      *) say "Service request failed (HTTP 409): many" true ;;
    esac ;;
  registry__put_system_github_repository) say '{}' ;;
esac
MCP
bad=0
run() { # run <links> [later links]
  rm -f "$T/calls" "$T/seen" "$T/later"
  printf '%s\n' "$1" >"$T/links"
  [[ $# -lt 2 ]] || printf '%s\n' "$2" >"$T/later"
  : >"$T/calls"
  out="$(PATH="$T/bin:$PATH" FIDESLAYER_LOOKUP_WAIT=0 bash "$T/fideslayer-system.sh" o/web#1)"
}
check() { # check <name> <jq test>
  if jq -e "$2" <<<"$out" >/dev/null; then echo "ok   $1"; else echo "FAIL $1: $out"; bad=1; fi
}
calls() { grep -c "^$1 " "$T/calls"; }
assert() { # assert <name> <command...>
  local n="$1"
  shift
  if "$@"; then echo "ok   $n"; else echo "FAIL $n"; bad=1; fi
}

before=$'s1 11 o/api\ns2 22 o/web'
after=$'s1 11 o/api\ns1 22 o/web\ns1 33 o/infra'
moving=$'s1 11 o/api\ns1 33 o/infra'
for gateway in new old; do
  rm -f "$T/old-gateway"
  [[ $gateway == new ]] || : >"$T/old-gateway"
  send=$([[ $gateway == new ]] && echo true || echo false)
  run "$before"
  check "$gateway gateway, before the move: its own System" \
    ".state == \"found\" and .system_id == \"s2\" and .repository_id == \"22\" and .send_repository_id == $send"
  assert "$gateway gateway, before the move: nothing linked" test "$(calls registry__put_system_github_repository)" = 0
done
rm -f "$T/old-gateway"
run "$after"
check "after the move: the one System over all links" '.state == "found" and .system_id == "s1"'
run "$before"$'\ns1 22 o/web\ns1 33 o/infra'
check "linked in two Systems: the one with most links" '.system_id == "s1"'
run "$moving" "$after"
check "between two links: waits and finds the new link" '.state == "found" and .system_id == "s1" and .reason == "linked"'
assert "between two links: nothing linked, no System created" \
  test "$(calls registry__put_system_github_repository)$(calls registry__create_system)" = 00
REPO_ID=44 run "$before"
check "unknown repository, no shared System: none" '.state == "none"'
assert "unknown repository: read three times" test "$(calls registry__list_workspaces)" = 3
assert "unknown repository: nothing written" \
  test "$(calls registry__put_system_github_repository)$(calls registry__create_system)" = 00
REPO_ID=44 run "$moving"
check "new repository: added to the present System" '.state == "found" and .system_id == "s1"'
assert "new repository: one link, no new System" \
  test "$(calls registry__put_system_github_repository)$(calls registry__create_system)" = 10
assert "new repository: linked with its id and name" \
  grep -q '"repository_id":"44"},"body":{"repository":"o/web"}' "$T/calls"
REPO_ID=44 run "$moving"$'\nx1 55 o/fake\nx1 66 o/fake2'
check "links of the owner in two Workspaces: nothing added" '.state == "none"'
REPO_ID=44 run $'s1 11 x/api\ns1 33 x/infra'
check "another owner's System takes no repository" '.state == "none"'
: >"$T/old-gateway"
run "$after"
check "old gateway, after the move: blocked, try later" \
  '.state == "blocked" and (.reason | contains("cannot list the links"))'
REPO_ID=44 run 's1 11 o/api'
check "old gateway, new repository: none" '.state == "none"'
assert "old gateway never writes a link" \
  test "$(calls registry__put_system_github_repository)$(calls registry__link_system_github_repository)" = 00
exit $bad
