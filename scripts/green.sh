#!/usr/bin/env bash
# green.sh — run this repo's green command and report the result.
#
# The debug loop's exit condition used to be prose: "run the green command until
# it passes". That made the loop's termination depend on a model remembering to
# parse a TOML string. This executes it, so the exit condition is a real exit
# code and the output is the proof line the protocol demands.
#
#   green.sh [dir]           run it, stream output, exit with its status
#   green.sh [dir] --quiet   only the last 20 lines and the verdict
set -uo pipefail

DIR="${1:-$PWD}"
[ "${DIR}" = "--quiet" ] && DIR="$PWD"
QUIET=0
for a in "$@"; do [ "$a" = "--quiet" ] && QUIET=1; done

[ -d "$DIR" ] || { echo "green.sh: no such directory: $DIR" >&2; exit 2; }
DIR="$(cd "$DIR" && pwd)"

root="$DIR"
root="$(realpath -m "$root" 2>/dev/null || echo "$root")"
while [ "$root" != "/" ] && [ ! -f "$root/.charles.toml" ]; do
  parent="$(dirname "$root")"; [ "$parent" = "$root" ] && break; root="$parent"
done
if [ ! -f "$root/.charles.toml" ]; then
  echo "green.sh: no .charles.toml at or above $DIR — run /cstack:init" >&2
  exit 2
fi

cfg() { # cfg KEY DEFAULT  — read `key = value` from .charles.toml
  local v; v="$(sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([0-9]+)[[:space:]]*(#.*)?[[:space:]]*$/\1/p" "$root/.charles.toml" 2>/dev/null | head -1)"
  if [ -z "$v" ] && grep -qE "^[[:space:]]*$1[[:space:]]*=" "$root/.charles.toml" 2>/dev/null; then
    echo "green.sh: WARN: invalid $1; using default $2" >&2
  fi
  echo "${v:-$2}"
}

green="$(grep -oE '^[[:space:]]*green[[:space:]]*=[[:space:]]*".*"' "$root/.charles.toml" \
         | head -1 | sed 's/.*=[[:space:]]*"//; s/"[[:space:]]*$//')"
green_timeout="$(cfg green_timeout 480)"

if [ -z "$green" ]; then
  echo "green.sh: no green command set in $root/.charles.toml" >&2
  echo "green.sh: set it before running a debug loop — an unverifiable loop cannot terminate honestly" >&2
  exit 2
fi

echo "green.sh: $green" >&2
t0="$(date +%s)"
# What is being tested, read before the command: it may commit or change files itself.
g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$root")
head="$("${g[@]}" rev-parse --verify -q HEAD 2>/dev/null || true)"
dirty=null
if st="$("${g[@]}" status --porcelain 2>/dev/null)"; then
  dirty=false; [ -z "$(grep -v ' \.charles/$' <<<"$st" || true)" ] || dirty=true
fi
if command -v timeout >/dev/null 2>&1; then
  out="$(cd "$root" && timeout "${green_timeout}s" bash -c "$green" 2>&1)"
else
  echo "green.sh: WARN: timeout binary not found; running unbounded" >&2
  out="$(cd "$root" && eval "$green" 2>&1)"
fi
rc=$?
secs=$(( $(date +%s) - t0 ))

if [ "$QUIET" -eq 1 ]; then printf '%s\n' "$out" | tail -20; else printf '%s\n' "$out"; fi

if [ $rc -eq 0 ]; then
  echo "GREEN — \`$green\` passed" >&2
elif [ $rc -eq 124 ]; then
  echo "RED (rc 124 — timed out at ${green_timeout}s, or the command itself returned 124)" >&2
else
  echo "RED (exit $rc) — \`$green\` failed" >&2
fi

# Record the run for mission.sh. Best effort: nothing here may change the output or
# exit code. Like log_start it writes under .charles/, but a repo that neither has
# that folder nor ignores it is left alone, so no stray untracked folder appears.
(
  . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/run-common.sh" || exit 0
  command -v jq >/dev/null 2>&1 || exit 0
  [ -d "$root/.charles" ] || "${g[@]}" check-ignore -q .charles/dispatches.jsonl 2>/dev/null || exit 0
  mkdir -p "$root/.charles" || exit 0
  jq -nc --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson rc "$rc" --arg head "$head" \
     --argjson dirty "$dirty" --arg dir "$root" --argjson secs "$secs" \
     '{ts:$ts,event:"green",rc:$rc,head:($head | if . == "" then null else . end),dirty:$dirty,dir:$dir,secs:$secs}' \
    | charles_append_receipt "$root" "$root/.charles/dispatches.jsonl"
) >/dev/null 2>&1 || true
exit $rc
