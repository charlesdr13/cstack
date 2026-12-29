#!/usr/bin/env bash
# captain-start.sh — SessionStart after a compaction: a C13 captain's chat sees its open asks and jobs again
# (scripts/warcamp-start.py). Same conditions as captain-block.sh: a C13 chat's own call.
set -uo pipefail
[ -n "${T3CODE_THREAD_ID:-}" ] || exit 0
payload="$(cat)"
# quotes inside JSON strings are escaped, so only a real key matches: a helper's call
case "$payload" in *'"agent_id":'*) exit 0 ;; esac
python3 -I "${BASH_SOURCE[0]%/*}/../scripts/warcamp-start.py" <<<"$payload" || true
