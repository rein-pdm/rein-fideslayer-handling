#!/usr/bin/env bash
# A direct start of early.rein on a fork head ends before any plan or run.
cd "$(dirname "$0")/../.." || exit 1
fail=0
args=(step --root . --entry early --input pr=owner/repo#1
  --input head=1111111111111111111111111111111111111111 --json)
first=$(rein "${args[@]}" 2>&1)
# walk <fork answer>: the reply after the fork question.
walk() {
  rein "${args[@]}" --clock "$(jq -c .clock <<<"$first")" \
    --answer "early.from_fork=$1" 2>&1
}
check() { # check <name> <jq test> <reply>
  jq -e "$2" >/dev/null 2>&1 <<<"$3" && echo "ok   $1" ||
    { echo "FAIL $1: $3"; fail=1; }
}
check "the fork question comes first" '.key == "early.from_fork"' "$first"
check "a fork head ends the run" \
  '.instruction | contains("fideslayer-early.sh\" end")' "$(walk true)"
check "another head goes on to the plan" '.key == "early.planned"' "$(walk false)"
check "the plan is held to the given head" \
  '.instruction | gsub("\\s+"; " ") | contains("HEAD not 1111111111111111111111111111111111111111")' "$(walk false)"
exit $fail
