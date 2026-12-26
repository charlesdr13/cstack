#!/usr/bin/env bash
# captain-block.sh — PreToolUse: a C13 captain's chat plans and runs nothing else (scripts/warcamp-block.py).
# Runs on every tool call, so Python starts only for a C13 chat's own call.
set -uo pipefail
[ -n "${T3CODE_THREAD_ID:-}" ] || exit 0
payload="$(cat)"
# quotes inside JSON strings are escaped, so only a real key matches: a helper's call
case "$payload" in *'"agent_id":'*) exit 0 ;; esac
python3 -I "${BASH_SOURCE[0]%/*}/../scripts/warcamp-block.py" <<<"$payload" || true
