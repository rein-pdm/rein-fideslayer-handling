# The exit codes and stdout prefix of fideslayer-mcp.sh. Callers source this file.
# shellcheck shell=sh disable=SC2034
FIDESLAYER_EXIT_OK=0
FIDESLAYER_EXIT_FAILED=1
FIDESLAYER_EXIT_USAGE=2
# No login, an expired or rejected token, or no access; stdout has the reason.
FIDESLAYER_EXIT_NO_ACCESS=3
FIDESLAYER_BLOCKED_PREFIX="blocked: "
