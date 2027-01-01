#!/usr/bin/env bash
# usage: fideslayer-diff-kind.sh <pr-url | owner/repo#N>
# Print "na" when every changed file is a CI workflow, a doc or a test: no
# FidesLayer flow needs a run for it. Print "code" when any file is something
# else. Exit nonzero with no stdout when the file list cannot be read or is empty.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/pr-claim.sh" || exit 1
if ! parse_pr_ref "${1:-}"; then
  echo "usage: fideslayer-diff-kind.sh <pr-url | owner/repo#N>" >&2
  exit 2
fi

# One line per file: the new name, and the old name of a renamed file.
files="$(gh api --paginate "repos/$owner/$repo/pulls/$number/files" \
  --jq '.[] | [.filename, .previous_filename // empty] | join("\t")')"
# The files API stops at 3000 files: a short list must not decide.
total="$(gh api "repos/$owner/$repo/pulls/$number" --jq .changed_files)"
if (( $(grep -c . <<<"$files") < total )); then
  if (( total > 3000 )); then
    echo "the pull request has more than 3000 changed files, so this script cannot classify them: run a FidesLayer flow" >&2
  else
    # Under the API limit: the head changed between the two reads.
    echo "the list of changed files is incomplete: run this check again" >&2
  fi
  exit 1
fi
files="$(tr '\t' '\n' <<<"$files")"
if [[ -z "$files" ]]; then
  echo "no changed files" >&2
  exit 1
fi

# Markdown that an agent reads as behavior (a skill, a prompt) is code.
behavior="$(printf '%s\n' "$files" | grep -E \
  -e '(^|/)(SKILL|CLAUDE|AGENTS)\.md$' -e '^\.claude/' -e '(^|/)prompts?/' ||
  true)"
# One path per line. A line that matches no pattern below is code.
other="$(printf '%s\n' "$files" | grep -Ev \
  -e '^\.github/(workflows|ISSUE_TEMPLATE)/' \
  -e '^\.github/[A-Za-z_]+\.md$' \
  -e '\.(md|mdx|rst)$' \
  -e '^docs?/.*\.(md|mdx|rst|png|jpe?g|gif|svg)$' \
  -e '^(LICENSE[A-Za-z.-]*|CODEOWNERS|\.github/CODEOWNERS)$' \
  -e '(^|/)(tests?|__tests__|spec|e2e)/' \
  -e '\.(test|spec)\.[A-Za-z]+$' \
  -e '(^|/)test-[^/]*\.sh$' || true)"
other="$behavior$other"

if [[ -z "$other" ]]; then
  echo na
else
  echo code
fi
