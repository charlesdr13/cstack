#!/usr/bin/env bash
# warcamp-golive.sh — put merged code live, and undo it when the deploy or its check fails.
#
#   warcamp-golive.sh <dir> --deploy C --check C --undo C --undo-check C [--sql F]... [--approved KEY=WORDS]
#
# Prints `LIVE <sha>` and exits 0, or `REFUSED: <reason>` (nothing run) / `ROLLED BACK: <step>` /
# `UNDO FAILED: <step>` and exits 1. Exit 2 is a usage error. Needs git and jq.
# A command can hold secrets: its text is never printed or logged, its output goes to the log file only.
# A check that hangs for 60 s has failed; a deploy or an undo gets 30 minutes. --approved: see ship.sh.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"

usage() { echo "usage: warcamp-golive.sh <dir> --deploy C --check C --undo C --undo-check C [--sql F]... [--approved KEY=WORDS]" >&2; exit 2; }
APPROVED=""; DIR=""; DEPLOY=""; CHECK=""; UNDO=""; UNDO_CHECK=""; SQL=()
while [ $# -gt 0 ]; do
  case "$1" in
    --deploy|--check|--undo|--undo-check|--sql)
      [ $# -ge 2 ] && [ -n "$2" ] || usage
      case "$1" in --deploy) DEPLOY="$2" ;; --check) CHECK="$2" ;; --undo) UNDO="$2" ;; --undo-check) UNDO_CHECK="$2" ;; --sql) SQL+=("$2") ;; esac
      shift 2 ;;
    --approved) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9a-f]{12}=.*[^[:space:]] ]] || usage; APPROVED="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$DIR" ] || usage; DIR="$1"; shift ;;
  esac
done
[ -d "$DIR" ] && [ -n "$DEPLOY" ] && [ -n "$CHECK" ] && [ -n "$UNDO" ] && [ -n "$UNDO_CHECK" ] || usage
for t in git jq flock timeout; do command -v "$t" >/dev/null 2>&1 || { echo "golive: $t is required" >&2; exit 2; }; done
DIR="$(cd "$DIR" && pwd -P)"; ROOT="$(charles_run_root "$DIR")" || exit 2
WAIT=10; CHECK_MAX=60; DEPLOY_MAX=1800; OKD=""
[ "${CSTACK_GOLIVE_TEST:-}" != 1 ] || { WAIT="${CSTACK_GOLIVE_WAIT:-$WAIT}"; CHECK_MAX="${CSTACK_GOLIVE_MAX:-$CHECK_MAX}"; DEPLOY_MAX="${CSTACK_GOLIVE_MAX:-$DEPLOY_MAX}"; }

g() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE GIT_TERMINAL_PROMPT=0 git -c core.hooksPath=/dev/null -C "$DIR" "$@"; }
SHA=""; BRANCH=""; LOG=""; STEP=""
finish() { # finish RESULT: say it, log one event, exit
  local rc=1 ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  case "$1" in "LIVE "*) rc=0 ;; esac
  [ -z "$LOG" ] || echo "log: $LOG"
  echo "$1"
  mkdir -p "$DIR/.charles" 2>/dev/null
  jq -nc --arg ts "$ts" --arg head "$SHA" --arg branch "$BRANCH" --arg result "$1" --arg ok "$OKD" \
    '{ts:$ts,event:"warcamp",action:"golive",head:$head,branch:$branch,result:$result} + (if $ok == "" then {} else {approved:$ok} end)' \
    | charles_append_receipt "$DIR" "$DIR/.charles/dispatches.jsonl" 2>/dev/null
  exit "$rc"
}
refuse() { finish "REFUSED: $1"; }

# each command gets its own process group, so a signal can stop all of it before the undo starts
set -m
run() { # run CMD SECONDS: in DIR, output to the log; a trapped signal interrupts the wait
  (cd "$DIR" && exec timeout -k 5 "$2" bash -c "$1") </dev/null >>"$LOG" 2>&1 9>&- &
  wait "$!"
}
stop_child() {
  local _ p="${!:-}"
  [ -n "$p" ] && kill -TERM -- "-$p" 2>/dev/null || return 0
  kill -CONT -- "-$p" 2>/dev/null
  for _ in $(seq 50); do kill -0 -- "-$p" 2>/dev/null || return 0; sleep 0.1; done
  kill -KILL -- "-$p" 2>/dev/null
}
rollback() { # rollback STEP: runs once; signals are ignored from here, by the undo too
  trap '' INT TERM HUP QUIT
  stop_child
  if run "$UNDO" "$DEPLOY_MAX"; then finish "ROLLED BACK: $1"; else finish "UNDO FAILED: $1"; fi
}
on_signal() {
  trap '' INT TERM HUP QUIT
  [ -z "$STEP" ] || rollback "$STEP"
  stop_child
  refuse "interrupted"
}
trap '' PIPE # a closed terminal must not kill the script before the undo
trap on_signal INT TERM HUP QUIT

mkdir -p "$ROOT/.charles/golive" || refuse "cannot create $ROOT/.charles/golive"
exec 9>>"$ROOT/.charles/golive/lock" || refuse "cannot open the lock"
flock -n 9 || refuse "another golive is running in this repo"

status="$(g status --porcelain --untracked-files=all -- . ':(exclude).charles')" || refuse "cannot read the tree"
[ -z "$status" ] || refuse "the tree is not clean"
SHA="$(g rev-parse --verify -q HEAD)" || refuse "no commit on HEAD"
BRANCH="$(g symbolic-ref -q --short HEAD)" || BRANCH=""
DEF="$(g ls-remote --symref origin HEAD 2>/dev/null | awk -F'\t' '$1 ~ /^ref: refs\/heads\// { sub(/^ref: refs\/heads\//, "", $1); print $1; exit }')"
[ -n "$DEF" ] || refuse "cannot tell the default branch of origin"
g fetch -q origin "refs/heads/$DEF" 2>/dev/null || refuse "cannot fetch origin"
g merge-base --is-ancestor "$SHA" FETCH_HEAD 2>/dev/null || refuse "HEAD is not on origin's $DEF"
# an older commit would take back what someone else put live
[ "$SHA" = "$(g rev-parse --verify -q 'FETCH_HEAD^{commit}')" ] || refuse "origin's $DEF has newer commits: pull first"
if [ "${#SQL[@]}" -gt 0 ]; then
  why="$(cd "$DIR" && bash "$SCRIPT_DIR/destructive.sh" sql "${SQL[@]}" 2>&1)"; rc=$?
  key="$(sed -n 's/^key: //p' <<<"$why")"
  if [ "$rc" -ne 0 ]; then
    [ -n "$key" ] && [ "$key" = "${APPROVED%%=*}" ] || refuse "$(charles_destroys "$rc" "$why")${key:+ [key $key]}"
    OKD="$APPROVED"
  fi
fi

LOG="$(umask 077; mktemp "$ROOT/.charles/golive/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")" || { LOG=""; refuse "cannot create the log"; }
run "$UNDO_CHECK" "$CHECK_MAX" || refuse "--undo-check failed"
STEP=deploy
run "$DEPLOY" "$DEPLOY_MAX" || rollback deploy
STEP=check
for try in 1 2 3; do
  if run "$CHECK" "$CHECK_MAX"; then
    trap '' INT TERM HUP QUIT
    finish "LIVE $SHA"
  fi
  [ "$try" -eq 3 ] || { stop_child; run "sleep $WAIT" 60; }
done
rollback check
