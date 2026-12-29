#!/usr/bin/env bash
# Source this file. parse_pr_ref <ref> takes a full PR URL or owner/repo#N.
# On a match it sets owner, repo, number and pr_url (the canonical URL) and
# returns 0. Else it returns 1 and sets nothing.
parse_pr_ref() {
  local url_re='^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)/?$'
  local short_re='^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)#([0-9]+)$'
  [[ "${1:-}" =~ $url_re || "${1:-}" =~ $short_re ]] || return 1
  owner=${BASH_REMATCH[1]}
  repo=${BASH_REMATCH[2]}
  number=${BASH_REMATCH[3]}
  pr_url="https://github.com/$owner/$repo/pull/$number"
}
