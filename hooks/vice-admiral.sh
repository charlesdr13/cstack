#!/usr/bin/env bash
# vice-admiral.sh — PreToolUse: a C13 captain's question to Charles is judged before he sees it
# (scripts/warcamp-vice.py). Same conditions as captain-block.sh: a C13 chat's own call.
set -uo pipefail
[ -n "${T3CODE_THREAD_ID:-}" ] || exit 0
payload="$(cat)"
# quotes inside JSON strings are escaped, so only a real key matches: a helper's call
case "$payload" in *'"agent_id":'*) exit 0 ;; esac
python3 -I "${BASH_SOURCE[0]%/*}/../scripts/warcamp-vice.py" <<<"$payload" || true
