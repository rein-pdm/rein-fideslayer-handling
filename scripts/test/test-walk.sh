#!/usr/bin/env bash
# Walk the program from main with rein step: the fork stop, the three routes,
# the wanted head on to the route and the plan, and the record step with its
# fork refusal, head check and diff-kind guard. No gh or MCP call is made: the
# walk stops at each request and shows its text.
cd "$(dirname "$0")/../.." || exit 1
fail=0
PR=owner/repo#1
HEAD_SHA=1111111111111111111111111111111111111111
WANT=2222222222222222222222222222222222222222

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1: $2"; fail=1; }
# has <name> <text the instruction must hold> <instruction>
has() {
  case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "want [$2] in [$3]" ;; esac
}
# is <name> <want> <got>
is() { [ "$2" = "$3" ] && ok "$1" || bad "$1" "want [$2] got [$3]"; }
ins() { jq -r '.instruction // ""' <<<"$1"; }
key() { jq -r '.key // ""' <<<"$1"; }

# rstep <head> <step> <text> [--clock c] [--answer a]...: one rein step call.
rstep() {
  local hd=$1 st=$2 tx=$3
  shift 3
  rein step --root . --input pr="$PR" --input head="$hd" --input step="$st" \
    --input text="$tx" --json "$@" 2>&1
}
# walk <head> <step> <text> [key=json]...: the reply after each answer, sent
# with the clock of the reply before it.
walk() {
  local hd=$1 st=$2 tx=$3
  shift 3
  local reply clock a
  local -a ans=()
  reply=$(rstep "$hd" "$st" "$tx")
  for a in "$@"; do
    ans+=(--answer "$a")
    clock=$(jq -c .clock <<<"$reply")
    reply=$(rstep "$hd" "$st" "$tx" --clock "$clock" "${ans[@]}")
  done
  printf '%s\n' "$reply"
}

# A fork head stops before any route or record.
r=$(walk "$HEAD_SHA" act - 'main.from_fork=true')
has "a fork head stops with the fork reason" \
  'the head is from a fork: no agent runs its code' "$(ins "$r")"
has "a fork head is not approved" \
  'approved false, no_mcp false, no_flow false' "$(ins "$r")"
is "a fork head asks no route" "" "$(key "$r")"

# The three routes.
r=$(walk "$HEAD_SHA" act - 'main.from_fork=false' \
  'act.route={"route":"blocked","reason":"the token expired","no_mcp":false}')
has "route blocked stops with its reason" \
  'and reason exactly this line: the token expired' "$(ins "$r")"
has "route blocked is no flow" 'no_flow false' "$(ins "$r")"
r=$(walk "$HEAD_SHA" act - 'main.from_fork=false' \
  'act.route={"route":"not applicable","reason":"docs only","no_mcp":false}')
has "route not applicable stops with no flow" 'no_flow true' "$(ins "$r")"
has "route not applicable gives its reason" \
  'and reason exactly this line: docs only' "$(ins "$r")"
r=$(walk "$HEAD_SHA" act - 'main.from_fork=false' \
  'act.route={"route":"run","reason":"code changed","no_mcp":false}')
is "route run goes on to the plan" "act.planned" "$(key "$r")"

# The wanted head goes to the route command and to the plan text.
r=$(walk "$WANT" act - 'main.from_fork=false')
has "the wanted head is passed to the route command" \
  "fideslayer-route.sh\" '$PR' '$WANT'" "$(ins "$r")"
r=$(walk "$WANT" act - 'main.from_fork=false' \
  'act.route={"route":"run","reason":"code changed","no_mcp":false}')
has "the wanted head is in the plan text" \
  "HEAD not $WANT, and that is not -" "$(ins "$r" | tr -s '[:space:]' ' ')"

# The record step, through main.
r=$(walk "$HEAD_SHA" 'not applicable' 'the check fails' 'main.from_fork=false')
has "the record names the pull request and the check" \
  "No FidesLayer flow applies to $PR. The check is not green: the check fails." \
  "$(ins "$r")"
has "the record checks the head first" \
  "HEAD not $HEAD_SHA, and that is not -" "$(ins "$r")"
has "the record runs the diff-kind guard" \
  "fideslayer-diff-kind.sh\" '$PR'" "$(ins "$r")"
has "the guard lets only na record" 'Only na may' "$(ins "$r")"
t=$(ins "$r")
[[ "$t" == *"3b. Call registry__get_not_applicable_setting"*"3c. Run bash"*\
"3d. Read the head sha again"*"4. Call registry__record_not_applicable"* ]] &&
  ok "the guards come before the record" ||
  bad "the guards come before the record" "order in [$t]"
one=$(tr -s '[:space:]' ' ' <<<"$t")
has "a switched-off setting records nothing" \
  'When it reads off: recorded false, switched_off true' "$one"
has "a moved head records nothing" \
  'Not HEAD: recorded false, switched_off false, reason "head moved". Stop.' "$one"

# A fork head is refused the record and records nothing.
r=$(walk "$HEAD_SHA" 'not applicable' 'the check fails' 'main.from_fork=true')
has "a fork head is refused the record" \
  'recorded false, switched_off false' "$(ins "$r")"
has "the fork refusal gives the fork reason" \
  'the head is from a fork: no agent runs its code' "$(ins "$r")"
case "$(ins "$r")" in
  *registry__record_not_applicable*) bad "a fork records nothing" "record in text" ;;
  *) ok "a fork records nothing" ;;
esac

exit $fail
