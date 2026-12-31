#!/usr/bin/env bash
# ship.sh — merge a PR when a mechanical gate passes, else stop with one line.
#
#   ship.sh <repo-dir> <pr> [--run ID] [--timeout SECS] [--check] [--chat-built] [--commander REASON [--skip-check NAME]... [--approved KEY=WORDS]]
#
# --chat-built is for a small job one chat wrote itself: in place of the builder's receipt it wants the
# last review from a linked worktree, on the PR's branch, covering its head. An s/ branch, or a builder's or
# sailor's receipt for that worktree, holds.
# --commander passes the risky-path and merge-deploys holds for soldiers' work that destroys no data;
# with it, --skip-check lets a failed commit status (never a check run) of that name pass, and --approved
# passes a destructive hold after Charles's yes: KEY is the one that hold printed, WORDS are his.
# Every path holds on a change after the last passing review, on a later review that did not finish, on a
# passed review nobody recorded, and on a receipt line that cannot be read.
# A git remote named no-mistakes holds unless --commander has a passed review of soldiers' work at the PR head.
#
# Prints `MERGE <sha>` (`WOULD MERGE <sha>` under --check; ` (chat-built)` follows under --chat-built) and exits 0, or
# `HOLD: <condition>` and exits 1. Exit 2 is a usage error. Needs gh and jq.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"
RSH="$SCRIPT_DIR/run-state.sh"
. "$SCRIPT_DIR/automerge-cfg.sh"

REPO_DIR=""; PR=""; RUN_ARG=""; TIMEOUT=1800; CHECK=0; HOLD_NOWRITE=0; COMMANDER=""; SKIPS=(); APPROVED=""; PASSED=(); GATE=""; CI_SKIPPED=(); CHAT=0; CMDR=0; SEEN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --run) [ $# -ge 2 ] || { echo "ship.sh: --run needs an id" >&2; exit 2; }; RUN_ARG="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || { echo "ship.sh: --timeout needs seconds" >&2; exit 2; }; TIMEOUT="$2"; shift 2 ;;
    --check) CHECK=1; shift ;;
    --chat-built) CHAT=1; shift ;;
    --commander) [ $# -ge 2 ] || { echo "ship.sh: --commander needs a reason" >&2; exit 2; }; CMDR=1; COMMANDER="${2//[$'\n\r']/ }"; [ -n "${COMMANDER//[[:space:]]/}" ] || COMMANDER=""; shift 2 ;;
    --skip-check) [ $# -ge 2 ] || { echo "ship.sh: --skip-check needs a name" >&2; exit 2; }; SKIPS+=("$2"); shift 2 ;;
    --approved) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9a-f]{12}=.*[^[:space:]] ]] || { echo "ship.sh: --approved needs <key>=<his words>" >&2; exit 2; }; APPROVED="${2//[$'\n\r']/ }"; shift 2 ;;
    -*) echo "ship.sh: unknown option '$1'" >&2; exit 2 ;;
    *) if [ -z "$REPO_DIR" ]; then REPO_DIR="$1"; elif [ -z "$PR" ]; then PR="$1"; else echo "ship.sh: extra argument '$1'" >&2; exit 2; fi; shift ;;
  esac
done
[ -z "$APPROVED" ] || [ -n "$COMMANDER" ] || { echo "ship.sh: --approved needs --commander" >&2; exit 2; }
[ -d "$REPO_DIR" ] && [ -n "$PR" ] || { echo "usage: ship.sh <repo-dir> <pr> [--run ID] [--timeout SECS] [--check] [--chat-built]" >&2; exit 2; }
case "$TIMEOUT" in ''|*[!0-9]*) echo "ship.sh: --timeout must be whole seconds" >&2; exit 2 ;; esac
command -v jq >/dev/null 2>&1 || { echo "ship.sh: jq is required" >&2; exit 2; }

POLL=20; SETTLE=30; EMPTY_GRACE=120
if [ "${CSTACK_SHIP_TEST:-}" = 1 ]; then
  POLL="${CSTACK_SHIP_POLL:-$POLL}"; SETTLE="${CSTACK_SHIP_SETTLE:-$SETTLE}"; EMPTY_GRACE="${CSTACK_SHIP_EMPTY_GRACE:-$EMPTY_GRACE}"
fi

DIR="$(charles_run_root "$REPO_DIR")" || { echo "ship.sh: cannot resolve $REPO_DIR" >&2; exit 2; }
URL=""; REPO=""; NUM=""; RUN=""; RUN_ERR=""; J=""; REPOJ=""; UPDATED=0; T0=$SECONDS

rs() { CHARLES_NO_TASKS=1 CHARLES_RUN= command bash "$RSH" "$@"; }

TMPD="$(mktemp -d)"; LOCK=""
cleanup() { rm -rf "$TMPD"; [ -z "$LOCK" ] || rm -f "$LOCK"; }
trap cleanup EXIT
trap 'exit 143' TERM INT

hold() {
  echo "HOLD: $1"
  if [ "$CHECK" -eq 0 ] && [ -n "$RUN" ] && [ -n "$URL" ] && [ "${HOLD_NOWRITE:-0}" -eq 0 ]; then
    rs resolve "$REPO_DIR" --run "$RUN" "merge $URL? held:" "superseded" >/dev/null 2>&1
    rs item "$REPO_DIR" --run "$RUN" PENDING-DECISION "merge $URL? held: $1" >/dev/null 2>&1 || true
    echo "  drop: run-state.sh resolve $REPO_DIR --run $RUN \"merge $URL? held:\" \"<note>\""
  fi
  exit 1
}

# ---- --commander: two holds become PASSED lines for soldiers' work that destroys no data ----------
cg() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE GIT_TERMINAL_PROMPT=0 git -c core.hooksPath=/dev/null -C "$REPO_DIR" "$@" </dev/null; }
have_commit() { # $1 sha, $2 ref that carries it
  [[ "$1" =~ ^[0-9a-f]{40,64}$ ]] || return 1
  cg cat-file -e "$1^{commit}" 2>/dev/null && return 0
  cg fetch -q origin "$1" 2>/dev/null || cg fetch -q origin "$2" 2>/dev/null
  cg cat-file -e "$1^{commit}" 2>/dev/null
}
review_covers() { # $1 reviewed commit, $2 hold when head or base cannot be had; sets the caller's head and base
  local why
  head="$(jf .headRefOid)"
  base="$(cg ls-remote origin "refs/heads/$BASE" 2>/dev/null | awk 'NR == 1 { print $1 }')"
  { have_commit "$base" "refs/heads/$BASE" && have_commit "$head" "refs/pull/$NUM/head"; } || hold "$2"
  # what merges is what the review saw
  have_commit "$1" "refs/pull/$NUM/head" && why="$(charles_unreviewed "$REPO_DIR" "$1" "$head" "$base" "$PLAN_REL")" \
    || hold "cannot tell what the last review saw: review again"
  [ -z "$why" ] || hold "$(head -n 1 <<<"$why") changed after the last review: review again"
}
# Holds on a receipt line that cannot be read (it may be a later review) and on a passed lane nobody recorded
# (its findings are unknown): every passed lane needs a record, and the last record must name the last lane
# that passed (its review-of line, written by run-state.sh). Else fills REVIEW with last_review's lines. $1 prefixes the hold.
read_review() {
  local log="$DIR/.charles/dispatches.jsonl" n of last
  readable_log "$log" || hold "${1}$(unread "$log")"
  n="$(jq -rR --arg r "$RUN" 'fromjson? | select(.event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r) | .run' "$log" | sort -u | wc -l)" \
    && [ "$n" -le "$(charles_review_count "$RUNMD")" ] || hold "${1}a review ran that is not recorded: record its result"
  of="$(awk '/^## Open items/ { exit }
    /^- \[[0-9][0-9]:[0-9][0-9]Z\] / { on = ($3 ~ /^review/); if (on) of = ""; next }
    on && /^  review-of: / { of = $2 }
    END { print of }' "$RUNMD")"
  read -r _ _ last <<<"$(charles_review_lanes "$DIR" "$RUN")"
  [ -n "$of" ] && [ "$of" = "$last" ] || hold "${1}a review ran that is not recorded: review again and record its result"
  mapfile -t REVIEW < <(last_review)
}
# Of the last passing review of this run, four lines: its start row's head, dir and branch, and whether a
# later review started or ended with an error without ever passing. The one reading all merge paths share.
last_review() {
  jq -rnR --arg r "$RUN" '[inputs | fromjson? | select(type == "object" and .lane == "review")] as $E
    | ([range($E | length) | select($E[.] | .event == "end" and .rc == 0 and .flow_run_id == $r)] | last) as $z
    | (if $z == null then null
       else [range($z) | select($E[.] | .event == "start" and .run == $E[$z].run and .flow_run_id == $r)] | last end) as $i
    | (if $i == null then {} else $E[$i] end | .head // "", .dir // "", .branch // ""),
      ($i != null and any(range($i + 1; $E | length); . as $n | $E[$n]
        | .flow_run_id == $r and (.event == "start" or (.event == "end" and .rc != 0))
        and (.run as $x | any($E[$n + 1:][]; .event == "end" and .rc == 0 and .run == $x and .flow_run_id == $r) | not)))' "$DIR/.charles/dispatches.jsonl" 2>/dev/null
}
LATER="a later review did not finish: review again"
captain_review() { # soldier work, reviewed up to the PR head; holds, else sets the caller's head and base
  # soldier work: a finished soldier implement lane in the folder this run's last review graded, before it
  jq -enR --arg r "$RUN" '[inputs | fromjson? | select(type == "object")] as $E
    | ([$E[] | .event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r] | rindex(true)) as $z
    | $z != null and ($E[$z].dir as $g | $g != null and any($E[:$z][];
        .event == "end" and .lane == "implement" and .rc == 0 and (.soldier // "") != "" and .dir == $g))' \
    "$DIR/.charles/dispatches.jsonl" >/dev/null 2>&1 || hold "--commander is for soldiers' work"
  read_review ""
  [ "${REVIEW[3]:-}" = false ] || hold "$LATER"
  review_covers "${REVIEW[0]:-}" "cannot tell if it is destructive"
}
# a question, not a gate: in a subshell, where a failed check writes nothing and is only a "no"
captain_passed() (
  HOLD_NOWRITE=1
  charles_review_passed "$RUNMD" "$DIR" "$RUN" || exit 1
  PLAN_REL="$(plan_rel "$(sed -n 's/^- spec: //p' "$RUNMD" | head -1)")"
  captain_review
) >/dev/null 2>&1
commander_gate() { # on the exact head that would be merged; holds, else sets GATE
  local head base out rc key why
  captain_review
  out="$(bash "$SCRIPT_DIR/destructive.sh" diff "$REPO_DIR" "$base" "$head" </dev/null 2>&1)"; rc=$?
  GATE=1
  [ "$rc" -ne 0 ] || return 0
  why="$(charles_destroys "$rc" "$out")"
  key="$(sed -n 's/^key: //p' <<<"$out")"
  [ -n "$key" ] && [ "$key" = "${APPROVED%%=*}" ] || hold "$why${key:+ [key $key]}"
  PASSED+=("$why (approved: ${APPROVED#*=})")
}
pass_or_hold() { # the two holds a commander may pass
  [ -n "$COMMANDER" ] || hold "$1"
  [ -n "$GATE" ] || commander_gate
  PASSED+=("$1")
}
passed() { # every hold and status passed, once each
  local n
  { [ "${#PASSED[@]}" -eq 0 ] || printf '%s\n' "${PASSED[@]}"
    for n in ${CI_SKIPPED[@]+"${CI_SKIPPED[@]}"}; do printf 'failed status %s\n' "$n"; done; } | awk '!seen[$0]++'
}

jf() { jq -r "$1" <<<"$J"; }

unread() { # $1 a receipt log readable_log refused: what is wrong with it and what to do
  local n passed # counted here: input_line_number counts newlines, so it misses a cut-off last line
  n="$(jq -nrR 'first(foreach inputs as $l (0; . + 1; select($l | test("\\S") and ((fromjson? | type == "object") // false | not))))' "$1" 2>/dev/null)"
  if [ -n "$n" ]; then
    # fewer readable passes than records: the broken line was a recorded review's receipt, and no review brings it back
    passed=""; [ "$1" != "$DIR/.charles/dispatches.jsonl" ] || [ -z "$RUN" ] || read -r _ passed _ <<<"$(charles_review_lanes "$DIR" "$RUN")"
    if [ -n "$passed" ] && [ "$(charles_review_count "$RUNMD")" -gt "$passed" ]; then
      echo "cannot read every line of $1: line $n is broken and a recorded review of this run has lost its receipt, so remove that line and start a new run"
    else echo "cannot read every line of $1: line $n is broken, so remove it and review again"; fi
  elif [ -f "$1" ] && [ -r "$1" ]; then echo "cannot read every line of $1: it has no records, so remove the empty file and review again"
  else echo "cannot read every line of $1: it cannot be opened, so fix that and review again"; fi
}

# ---- --chat-built: stands in for the builder's receipt; review_covers runs once the plan is known ----
readable_log() { jq -enR '[inputs | select(test("\\S")) | fromjson | type == "object"] | length > 0 and all' "$1" >/dev/null 2>&1; }
chat_built() {
  local log="$DIR/.charles/dispatches.jsonl" logs dir branch own f d dirs at gitdir common worked pr
  local no="--chat-built: cannot read the builder and sailor receipts"
  [ "$CMDR" -eq 0 ] || hold "--chat-built cannot be used with --commander"
  read_review "--chat-built: "
  SEEN="${REVIEW[0]:-}"; dir="${REVIEW[1]:-}"; branch="${REVIEW[2]:-}"
  [ -n "$SEEN" ] || hold "--chat-built: the last review records no commit"
  [ "${REVIEW[3]:-}" = false ] || hold "--chat-built: $LATER"
  # the folder has to be there: a removed worktree takes its own receipts with it
  [ -z "$dir" ] || [ -d "$dir" ] || hold "--chat-built: the reviewed worktree is gone: keep it until the merge"
  local unlinked="--chat-built: the last review did not run in a linked worktree of this repo"
  [ -n "$dir" ] && [ "$(cd "$dir" && pwd -P)" != "$DIR" ] && [ "$(charles_run_root "$dir")" = "$DIR" ] || hold "$unlinked"
  gitdir="$(git -C "$dir" rev-parse --absolute-git-dir)" || hold "$unlinked"
  common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir)" || hold "$unlinked"
  [ "$gitdir" != "$common" ] || hold "$unlinked"
  own="$(git -C "$dir" rev-parse --show-toplevel)" || hold "$no"
  logs=("$log")
  for f in "$own/.charles/dispatches.jsonl" "$dir/.charles/dispatches.jsonl"; do
    [ -e "$f" ] || [ -L "$f" ] || { [ -L "${f%/*}" ] && [ ! -e "${f%/*}" ]; } || continue # a dead link fails the read below
    readable_log "$f" || hold "--chat-built: $(unread "$f")"
    logs+=("$f")
  done
  # jq reads each file itself: cat glued a last line with no newline to the next one
  worked="$(jq -c 'select(.lane == "implement" or .soldier)' "${logs[@]}")" || hold "$no"
  jq -se --arg r "$RUN" 'any(.[]; .flow_run_id == $r and (.dir // "") == "") | not' <<<"$worked" >/dev/null \
    || hold "--chat-built: a builder or sailor receipt of this run names no folder"
  dirs="$(jq -r '.dir // empty' <<<"$worked" | sort -u)" || hold "$no"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    at="$(realpath -m -- "$d")" || hold "$no"
    [[ "$at" != "$own" && "$at" != "$own"/* ]] || hold "--chat-built: a builder or sailor worked in the reviewed folder"
  done <<<"$dirs"
  pr="$(jf '.headRefName // ""')"
  [[ "$pr" != s/* ]] || hold "--chat-built: an s/ branch is a sailor's"
  [ -n "$pr" ] && [ "$pr" = "$branch" ] || hold "--chat-built: the PR branch is not the one the last review graded"
}
timed_out() { [ $((SECONDS - T0)) -ge "$TIMEOUT" ]; }

# ---- PR identity -----------------------------------------------------------
URL=""; for _ in 1 2 3; do URL="$(cd "$REPO_DIR" && gh pr view "$PR" --json url -q .url 2>/dev/null)" && break; URL=""; sleep "${CSTACK_SHIP_POLL:-5}"; done
if [[ "$URL" =~ ^https?://[^/]+/([^/]+/[^/]+)/pull/([0-9]+)$ ]]; then
  REPO="${BASH_REMATCH[1]}"; NUM="${BASH_REMATCH[2]}"
else
  hold "cannot read PR $PR"
fi

# ---- lock: a pid file, so a killed ship.sh cannot leave children holding it ---
# Check-and-write runs under a short flock on a guard file (fd 9, closed right after),
# so two instances cannot both take over a dead pid.
if [ "$CHECK" -eq 0 ]; then
  mkdir -p "$DIR/.charles" || { echo "ship.sh: cannot create $DIR/.charles" >&2; exit 2; }
  L="$DIR/.charles/ship-$NUM.lock"; busy=0
  exec 9>"$L.guard" && flock -w 5 9 || { echo "ship.sh: cannot take the lock guard $L.guard" >&2; exit 2; }
  if ! ( set -C; echo $$ > "$L" ) 2>/dev/null; then
    lpid=""; read -r lpid < "$L" 2>/dev/null
    if [[ "$lpid" =~ ^[0-9]+$ ]] && kill -0 "$lpid" 2>/dev/null; then busy=1
    else echo $$ > "$L" || { echo "ship.sh: cannot take lock $L" >&2; exit 2; }; fi
  fi
  exec 9>&-
  [ "$busy" -eq 0 ] || { HOLD_NOWRITE=1; hold "ship.sh already running for $NUM"; }
  LOCK="$L"
fi

# ---- run (R8, first half) --------------------------------------------------
find_run() {
  local runs="$DIR/.charles/runs" d n=0 found=""
  if [ -n "$RUN_ARG" ]; then
    case "$RUN_ARG" in */*|.|..) RUN_ERR="no cstack run"; return ;; esac
    if [ -f "$runs/$RUN_ARG/RUN.md" ] && ! grep -q '^## Outcome' "$runs/$RUN_ARG/RUN.md"; then RUN="$RUN_ARG"; else RUN_ERR="no cstack run"; fi
    return
  fi
  for d in "$runs"/*/; do
    [ -f "$d/RUN.md" ] || continue
    grep -q '^## Outcome' "$d/RUN.md" && continue
    n=$((n+1)); found="$(basename "$d")"
  done
  if [ "$n" -eq 1 ]; then RUN="$found"; elif [ "$n" -eq 0 ]; then RUN_ERR="no cstack run"; else RUN_ERR="several open runs; pass --run"; fi
}
find_run
RUNMD=""; [ -n "$RUN" ] && RUNMD="$DIR/.charles/runs/$RUN/RUN.md"

try_fetch() {
  J="$(gh pr view "$NUM" -R "$REPO" --json state,isDraft,isCrossRepository,author,reviewDecision,baseRefName,headRefName,headRefOid,mergeStateStatus,statusCheckRollup,mergeCommit 2>/dev/null)" \
    && jq -e . >/dev/null 2>&1 <<<"$J"
}
fetch_pr() { # a network blip must not stop an ask: 3 tries, POLL apart
  local _; for _ in 1 2; do try_fetch && return 0; sleep "$POLL"; done
  try_fetch || hold "cannot read PR"
}

# ---- receipt (R10) ---------------------------------------------------------
receipt() { # $1 head sha, $2 merge commit, $3 merge method when known
  local head="$1" mc="$2" parents m="" tag=""
  if [ "${3:-}" = --merge ]; then m="-m 1 "
  elif [ -z "${3:-}" ]; then # landed later by a queue: read the commit
    parents="$(gh api "repos/$REPO/commits/$mc" -q '.parents | length' 2>/dev/null)" || parents=1
    [ "${parents:-1}" -gt 1 ] && m="-m 1 "
  fi
  rs resolve "$REPO_DIR" --run "$RUN" "merge $URL? held:" "merged" >/dev/null 2>&1
  local proof; proof="$(printf 'pr: %s\nhead: %s\nmerge commit: %s\nrevert: git revert %s%s' "$URL" "$head" "$mc" "$m" "$mc")"
  # written before the merge call, so a merge that lands later keeps it too
  [ ! -f "$DIR/.charles/runs/$RUN/commander-$NUM" ] || proof+=$'\n'"$(cat "$DIR/.charles/runs/$RUN/commander-$NUM")"
  if [ -f "$DIR/.charles/runs/$RUN/chat-built-$NUM" ]; then tag=" (chat-built)"; proof+=$'\n'"chat-built: one chat wrote it, no builder receipt"; fi
  rs phase "$REPO_DIR" --run "$RUN" ship "$proof" >/dev/null 2>&1 \
    || echo "ship.sh: WARN could not record the ship phase" >&2
  echo "MERGE $head$tag"
  exit 0
}

fetch_pr
if [ "$(jf .state)" = MERGED ]; then
  [ -n "$RUN" ] || hold "PR is MERGED"
  openitems="$(grep '^- \[ \] ' "$RUNMD" 2>/dev/null)"
  if [ "$CHECK" -eq 0 ] && grep -qF -- "merge $URL? held: merge did not land" <<<"$openitems"; then
    receipt "$(jf .headRefOid)" "$(jf '.mergeCommit.oid // ""')"
  fi
  hold "PR is MERGED"
fi

# ---- config (R2) -----------------------------------------------------------
CFG="${XDG_CONFIG_HOME:-$HOME/.config}/cstack/automerge.toml"

# GET a file from the base branch. 0 found (decoded in BF), 1 no such file; holds when unreadable.
BF=""
base_read() { # $1 path [$2 ref, default the base branch]
  local out rc
  out="$(gh api --method GET "repos/$REPO/contents/$1" -f "ref=${2:-$BASE}" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    case "$out" in *404*|*"Not Found"*) return 1 ;; esac
    hold "cannot read base $1"
  fi
  jq -e '.type == "file" and .encoding == "base64"' >/dev/null 2>&1 <<<"$out" || hold "cannot read base $1"
  BF="$(jq -r .content <<<"$out" | base64 -d 2>/dev/null)" || hold "cannot read base $1"
  return 0
}
LIST=""
base_list() { # LIST = file paths in a base directory; 0 listed, 1 none; holds when unreadable
  local out rc; LIST=""
  out="$(gh api --method GET "repos/$REPO/contents/$1" -f "ref=$BASE" 2>&1)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    case "$out" in *404*|*"Not Found"*) return 1 ;; esac
    hold "cannot read base $1"
  fi
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$out" || hold "cannot read base $1"
  LIST="$(jq -r '.[] | select(.type == "file") | .path' <<<"$out")"
}

# whole base tree once: BLOBS/TREES files in $TMPD
load_tree() {
  local out
  out="$(gh api "repos/$REPO/git/trees/$BASE?recursive=1" 2>/dev/null)" && jq -e '.tree | type == "array"' >/dev/null 2>&1 <<<"$out" || hold "cannot read base tree"
  [ "$(jq -r '.truncated' <<<"$out")" = true ] && hold "too many files to read"
  jq -r '.tree[] | select(.type == "blob") | .path' <<<"$out" > "$TMPD/blobs"
  jq -r '.tree[] | select(.type == "tree") | .path' <<<"$out" > "$TMPD/trees"
}
# a whole-line comment runs nothing; -a so a bad byte cannot hide the lines after it
COMMENT_RE='^[[:space:]]*(#+|//+)([[:space:]]|$)'
deploy_lines() { grep -avE "$COMMENT_RE" | grep -aiE "$DEPLOY_RE"; }
# guides and tests run no deploy; a test that is itself a script still counts
docfile() { [[ "$1" =~ \.mdx?$ ]] || { [[ "${1##*/}" =~ \.(test|spec)\. ]] && ! scriptlike "$1"; }; }
# repo paths a text names: every delimited token that is a blob (also under a working-directory);
# a directory adds its action.yml; `make` adds Makefile; npm/pnpm run and yarn add package.json
named_paths() {
  local text; text="$(grep -avE "$COMMENT_RE" | sed -E 's#\$\{\{[[:space:]]*github\.workspace[[:space:]]*\}\}/##g; s#\$\{?GITHUB_WORKSPACE\}?/##g')"
  sed -nE 's/^[[:space:]-]*working-directory:[[:space:]]*//p' <<<"$text" | tr -d "\"'" | sed 's#^\./##; s#/$##; s/[[:space:]]*#.*$//' > "$TMPD/wds"
  grep -oE '(^|[;&|[:space:]])cd[[:space:]]+[^;&|[:space:]]+' <<<"$text" | awk '{print $NF}' | tr -d "\"'" | sed 's#^\./##; s#/$##' >> "$TMPD/wds"
  tr -s ' \t\r\n"\047;(),|&`<>=' '\n' <<<"$text" | sed 's#^\./##; s#/$##' | awk -v bf="$TMPD/blobs" -v tf="$TMPD/trees" -v wf="$TMPD/wds" '
    function try(p) { if (p in b) print p; if (p in t) { if ((p "/action.yml") in b) print p "/action.yml"; if ((p "/action.yaml") in b) print p "/action.yaml" } }
    function tryall(x,  i) { try(x); for (i = 1; i <= n; i++) try(wd[i] "/" x) }
    BEGIN { while ((getline l < bf) > 0) b[l] = 1; while ((getline l < tf) > 0) t[l] = 1; while ((getline l < wf) > 0) wd[++n] = l }
    $0 == "" { next }
    { tryall($0)
      if ($0 == "make") tryall("Makefile")
      if ($0 ~ /^(npm|pnpm|yarn|bun|npx)$/) tryall("package.json")
      prev = $0 }' | sort -u
}

CT=""; BASE=""; DEPLOY_RE='deploy|wrangler|kubectl|helm|flux|docker push|docker/build-push-action|ghcr\.io|vercel|netlify|flyctl|railway|npm publish|twine upload|cargo publish|terraform apply|pulumi up|gcloud|aws s3'

check_scope() { # R2
  local k
  [ "${CSTACK_AUTOMERGE:-}" = 0 ] && hold "automerge off (CSTACK_AUTOMERGE=0)"
  [ -f "$CFG" ] || hold "automerge off (no config)"
  case "$(am_bool enabled <"$CFG")" in false) hold "automerge off (config)" ;; bad) hold "bad config: enabled" ;; esac
  for k in allow deny risky_paths deploy_ok; do am_arr_ok "$k" <"$CFG" || hold "bad config: $k"; done
  glob_match "$REPO" < <(am_arr allow <"$CFG") || hold "repo not allowed ($REPO)"
  glob_match "$REPO" < <(am_arr deny <"$CFG") && hold "repo denied ($REPO)"
  CT=""
  if base_read .charles.toml; then
    CT="$BF"
    case "$(am_bool automerge <<<"$CT")" in false) hold "automerge off (.charles.toml)" ;; bad) hold "bad config: automerge" ;; esac
  fi
}

check_pr() { # R3
  local st me def
  st="$(jf .state)"; [ "$st" = OPEN ] || hold "PR is $st"
  [ "$(jf .isDraft)" = false ] || hold "PR is a draft"
  [ "$(jf .isCrossRepository)" = false ] || hold "PR is from a fork"
  me="$(gh api user -q .login 2>/dev/null)" && [ -n "$me" ] || hold "cannot read gh user"
  [ "$(jf .author.login)" = "$me" ] || hold "PR author is not $me"
  [ "$(jf .reviewDecision)" = CHANGES_REQUESTED ] && hold "changes requested"
  REPOJ="$(gh repo view "$REPO" --json defaultBranchRef,squashMergeAllowed,mergeCommitAllowed,rebaseMergeAllowed 2>/dev/null)" || hold "cannot read repo"
  def="$(jq -r '.defaultBranchRef.name // ""' <<<"$REPOJ")"
  [ -n "$def" ] && [ "$BASE" = "$def" ] || hold "base is not the default branch"
}

check_run() { # R8 second half
  local flow pend why
  if git -C "$REPO_DIR" remote get-url no-mistakes >/dev/null 2>&1; then
    { [ -n "$COMMANDER" ] && [ "$CHAT" -eq 0 ] && [ -n "$RUN" ] && captain_passed; } || hold "no-mistakes repo: use its pipeline"
  fi
  [ -n "$RUN" ] || hold "$RUN_ERR"
  flow="$(sed -n 's/^- flow: //p' "$RUNMD" | head -1)"
  case "$flow" in release|ops) hold "flow is $flow" ;; esac
  # before anything counts receipts: a row that cannot be read is named, not read as no review
  local log="$DIR/.charles/dispatches.jsonl"
  [ ! -s "$log" ] || readable_log "$log" || hold "$([ "$CHAT" -eq 0 ] || echo '--chat-built: ')$(unread "$log")"
  if ! why="$(charles_review_passed "$RUNMD" "$DIR" "$RUN")"; then
    case "$why" in "review not from the reviewer lane"*) why+=": this run has more review records than passing reviews, so start a new run" ;; esac
    hold "$why"
  fi
  # by log position, as `shipyard push` does: the reviewer never saw work a soldier finished after it began
  jq -enR --arg r "$RUN" '[inputs | fromjson? | select(type == "object")] as $E
    | ([$E[] | .event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r] | rindex(true)) as $z
    | $z != null and ($E[$z] as $v | ([$E[] | .event == "start" and .lane == "review" and .run == $v.run] | rindex(true) // $z) as $i
      | any($E[$i:][]; .event == "end" and .lane == "implement" and .soldier and $v.dir != null and .dir == $v.dir
          and ((.rc // 143) | . == 0 or . >= 125)))' "$DIR/.charles/dispatches.jsonl" >/dev/null 2>&1
  [ $? -eq 1 ] || hold "a soldier lane ended after the last review started: review again" # 1 is jq's plain "no": an error holds too
  # implement work must come from a linked worktree, not the run root
  if [ "$CHAT" -eq 1 ]; then chat_built
  else charles_has_worktree_implement "$DIR" "$RUN" || hold "no implement-lane receipt from a worktree"; fi
  grep -qE '^- \[ \] \*\*(FAILED|BLOCKED-HUMAN)\*\*' "$RUNMD" && hold "open item: $(grep -E '^- \[ \] \*\*(FAILED|BLOCKED-HUMAN)\*\*' "$RUNMD" | head -1 | sed -E 's/^- \[ \] \*\*([A-Z-]+)\*\*.*/\1/')"
  pend="$(grep -E '^- \[ \] \*\*PENDING-DECISION\*\*' "$RUNMD")"
  [ -n "$pend" ] && grep -qvE '\*\* — merge [^ ]+\? held:' <<<"$pend" && hold "open item: PENDING-DECISION"
}

FILES=""; PLAN_REL=""
plan_rel() { # $1 the run's spec, repo-relative: strip the run root or any checkout of it
  local rel="${1#./}" root
  if [[ "$1" == /* ]]; then
    while IFS= read -r root; do
      [ -n "$root" ] && [[ "$1" == "$root"/* ]] && { rel="${1#"$root"/}"; break; }
    done < <({ git -C "$REPO_DIR" rev-parse --show-toplevel; printf '%s\n' "$DIR"; git -C "$REPO_DIR" worktree list --porcelain | sed -n 's/^worktree //p'; } 2>/dev/null)
  fi
  printf '%s\n' "$rel"
}
check_plan() { # R9
  local spec f hit="" sp reason rel
  spec="$(sed -n 's/^- spec: //p' "$RUNMD" | head -1)"
  [ -n "$spec" ] || hold "no plan bound"
  FILES="$(gh api --paginate "repos/$REPO/pulls/$NUM/files" 2>/dev/null | jq -s 'add // []')" && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$FILES" || hold "cannot read PR files"
  rel="$(plan_rel "$spec")"
  jq -e --arg r "$rel" 'any(.[]; .filename == $r)' >/dev/null 2>&1 <<<"$FILES" && hit=1
  [ -n "$hit" ] || hold "PR is not this run's: its plan $rel is not in the PR"
  PLAN_REL="$rel"
  # the PR's copy, not a local one: a run root can hold an older plan than the worktree the PR carries
  base_read "$rel" "$(jf .headRefOid)" || hold "cannot read plan $spec"
  reason="$(awk '/^```/ { f = !f; next } !f && /^merge: hold/ { sub(/^merge: hold[[:space:]:,-]*/, ""); print "H " $0; exit }' <<<"$BF")"
  [ -z "$reason" ] || hold "plan says merge: hold (${reason#H })"
  # run-state.sh close refuses a plan with no Sign-off, which would strand the shipped run
  grep -q '^## Sign-off$' <<<"$BF" || hold "plan $rel has no ## Sign-off section (add it before merging)"
  sed -n '/^## Sign-off$/,/^## /p' <<<"$BF" | grep -q '^- \[ \] ' && hold "plan $rel has an unticked ## Sign-off box (tick it before merging)"
}

INVOKED=""
check_workflows_and_paths() { # R6 + R7
  local nfiles f wf cand dir hit deploy_ok=0 risky_re extra deploy_hit="" tdeploy rc globs top
  nfiles="$(jq 'length' <<<"$FILES")"
  [ "$nfiles" -ge 3000 ] && hold "too many files to read"
  # R7 part 1: every base-branch workflow (any trigger), plus one hop down into the repo files it names
  load_tree
  # a file the PR adds is not in the base tree, yet a base workflow may name it: count it as a path
  jq -r '.[].filename' <<<"$FILES" >> "$TMPD/blobs"
  INVOKED=""
  base_list .github/workflows; rc=$?
  [ "$rc" -eq 0 ] || LIST=""
  while IFS= read -r wf; do
    [ -n "$wf" ] || continue
    case "$wf" in *.yml|*.yaml) ;; *) continue ;; esac
    base_read "$wf" || continue
    [ -z "$deploy_hit" ] && grep -qiE "$DEPLOY_RE" <<<"$BF" && deploy_hit="$wf"
    while IFS= read -r cand; do
      [ -n "$cand" ] || continue
      INVOKED="$INVOKED"$'\n'"$cand"
      [ -n "$deploy_hit" ] && continue
      if base_read "$cand"; then grep -qiE "$DEPLOY_RE" <<<"$BF" && deploy_hit="$cand"; fi
    done < <(named_paths <<<"$BF")
  done <<<"$LIST"
  # R6
  # default-deny: a root .charles.toml edit passes only when every changed line is blank, a comment or a *_timeout key
  toml_timeout_only() {
    local patch line
    [ "$(jq -r --arg f "$1" '.[] | select(.filename==$f) | .status' <<<"$FILES")" = modified ] || return 1
    patch="$(jq -r --arg f "$1" '.[] | select(.filename==$f) | .patch // empty' <<<"$FILES")"
    [ -n "$patch" ] || return 1
    while IFS= read -r line; do
      case "$line" in [+-]*) ;; *) continue ;; esac
      line="${line:1}"
      [[ "$line" =~ ^[[:space:]]*(#.*)?$ || "$line" =~ ^[A-Za-z0-9_]*_timeout[[:space:]]*=[[:space:]]*[0-9]+[[:space:]]*(#.*)?$ ]] || return 1
    done <<<"$patch"
  }
  extra="$(am_arr risky_paths <"$CFG" | paste -sd'|' -)"
  risky_re='(^|/)migrations?/|(^|/)supabase/|schema\.prisma$|\.sql$|auth|billing|payment|^\.github/|\.tf$|(^|/)(k8s|flux|helm|charts)/|(^|/)\.env|(^|/)\.charles\.toml$|(^|/)CODEOWNERS$'
  [ -n "$extra" ] && risky_re="$risky_re|$extra"
  grep -E "$risky_re" </dev/null >/dev/null 2>&1; [ $? -eq 2 ] && hold "bad config: risky_paths"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if grep -qiE "$risky_re" <<<"$f" && ! { [ "$f" = .charles.toml ] && { [ -z "$extra" ] || ! grep -qiE -e "$extra" <<<"$f"; } && toml_timeout_only "$f"; }; then pass_or_hold "risky path: $f"; fi
    while IFS= read -r cand; do
      [ -n "$cand" ] || continue
      hit=""
      case "$cand" in */action.yml|*/action.yaml) dir="${cand%/*}"; [[ "$f" == "$dir"/* ]] && hit=1 ;; esac
      [ "$f" = "$cand" ] && hit=1
      # a file CI runs is risky only when the PR's version deploys or publishes (or is gone)
      if [ -n "$hit" ]; then
        base_read "$f" "$(jf .headRefOid)" || { pass_or_hold "risky path: $f (CI runs it; removed or renamed)"; continue; }
        ! docfile "$f" || continue
        HF="$BF"; base_read "$f" || BF=""
        # holds only on a deploy line the PR adds (lines already in the base version are not new)
        added="$(deploy_lines <<<"$HF" | grep -avxFf <(printf '%s\n' "$BF"))"  # no grep -q: SIGPIPE under pipefail would skip the hold
        [ -n "$added" ] && hold "risky path: $f (CI runs it; deploy step)"
      fi
    done <<<"$INVOKED"
  done < <(jq -r '.[] | .filename, (.previous_filename // empty)' <<<"$FILES")
  [ -z "$COMMANDER" ] || [ -n "$GATE" ] || commander_gate
  [ "${#PASSED[@]}" -eq 0 ] || commander_deploy_lines
  # R7
  glob_match "$REPO" < <(am_arr deploy_ok <"$CFG") && deploy_ok=1
  tdeploy="$(am_bool deploy_on_merge <<<"$CT")"
  [ "$tdeploy" = bad ] && hold "bad config: deploy_on_merge"
  if [ "$deploy_ok" -eq 0 ]; then
    [ "$tdeploy" = true ] && pass_or_hold "merging deploys (.charles.toml)"
    [ -n "$deploy_hit" ] || return 0
    # the base branch's deploy_paths (CT, above any [table]) narrows the hold to PRs that change what goes live
    globs=""; top="$(sed '/^[[:space:]]*\[/,$d' <<<"$CT")"
    am_arr_ok deploy_paths <<<"$CT" && globs="$(am_arr deploy_paths <<<"$top")"
    [ -n "$globs" ] || { pass_or_hold "merging deploys ($deploy_hit)"; return 0; }
    while IFS= read -r f; do
      ! glob_match "$f" <<<"$globs" || pass_or_hold "merging deploys ($f)"
      # a file CI runs that already deploys decides what goes live, listed or not
      if grep -qxF -e "$f" <<<"$INVOKED" && base_read "$f" && grep -qiE "$DEPLOY_RE" <<<"$BF"; then pass_or_hold "merging deploys ($f)"; fi
    done < <(jq -r '.[] | .filename, (.previous_filename // empty)' <<<"$FILES")
  fi
}

# With a risky path passed, a deploy or publish line the PR adds to a workflow or a file CI runs still holds,
# including what only the PR's own workflows run.
scriptlike() { [[ "${1##*/}" != *.* || "$1" =~ (\.(sh|bash|ya?ml|mk)|(^|/)package\.json)$ ]]; }
in_list() { grep -qxF -e "$1" <<<"$2"; }
wf_when() { awk '/^["\047]?on["\047]?:/ { on = 1; print; next } /^[^[:space:]#]/ { on = 0 } on || /^[[:space:]-]*if:/' | sort; } # when a workflow's jobs run
commander_deploy_lines() {
  local head changed f new cand n=0 ran="$INVOKED" when queue=()
  head="$(jf .headRefOid)"
  changed="$(jq -r '.[].filename' <<<"$FILES")"
  awk -F/ '{ p = $1; for (i = 2; i <= NF; i++) { print p; p = p "/" $i } }' <<<"$changed" >> "$TMPD/trees"
  # what CI runs before this PR, through scripts it leaves alone: those files and their deploy lines are not new
  while IFS= read -r f; do [ -z "$f" ] || queue+=("$f"); done <<<"$INVOKED"
  while [ "$n" -lt "${#queue[@]}" ]; do
    f="${queue[n]}"; n=$((n+1))
    [ "$n" -le 150 ] || hold "CI runs too many files to read"
    ! in_list "$f" "$changed" && scriptlike "$f" && base_read "$f" || continue
    while IFS= read -r cand; do
      [ -z "$cand" ] || in_list "$cand" "$ran" || { ran+=$'\n'"$cand"; queue+=("$cand"); }
    done < <(named_paths <<<"$BF")
  done
  # from each changed file CI runs, follow the scripts it names, however deep
  queue=(); n=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [[ "$f" =~ ^\.github/(workflows|actions)/ ]] || in_list "$f" "$ran"; then queue+=("$f"); fi
  done <<<"$changed"
  while [ "$n" -lt "${#queue[@]}" ]; do
    f="${queue[n]}"; n=$((n+1))
    [ "$n" -le 150 ] || hold "CI runs too many files to read"
    ! docfile "$f" || continue
    base_read "$f" "$head" || continue # gone in the PR; base_read holds when it cannot read
    new="$(deploy_lines <<<"$BF" | LC_ALL=C sort)"; when="$(wf_when <<<"$BF")"
    # any file can run another; past the changed ones, only a script's own names are followed
    if in_list "$f" "$changed" || scriptlike "$f"; then
      while IFS= read -r cand; do
        [ -n "$cand" ] || continue
        if ! in_list "$cand" "$changed" && in_list "$cand" "$ran"; then continue; fi
        in_list "$cand" "$(printf '%s\n' "${queue[@]}")" || queue+=("$cand")
      done < <(named_paths <<<"$BF")
    fi
    [ -n "$new" ] || continue
    # only what CI ran before has old deploy lines, and a workflow only while it runs at the same times
    if in_list "$f" "$changed" && { [[ "$f" =~ ^\.github/(workflows|actions)/ ]] || in_list "$f" "$ran"; } && base_read "$f" \
      && { [[ "$f" != .github/workflows/* ]] || [ "$when" = "$(wf_when <<<"$BF")" ]; }; then
      new="$(LC_ALL=C comm -23 <(printf '%s\n' "$new") <(deploy_lines <<<"$BF" | LC_ALL=C sort))"
    fi
    [ -z "$new" ] || hold "risky path: $f (CI runs it; deploy step)"
  done
}

cheap_checks() {
  BASE="$(jf .baseRefName)"; PASSED=(); GATE=""
  check_scope; check_pr; check_run; check_plan
  # --commander compares in commander_gate, which every one of its merges passes
  if [ "$CHAT" -eq 1 ] || [ -z "$COMMANDER" ]; then
    local head base
    if [ "$CHAT" -eq 0 ]; then
      read_review ""
      SEEN="${REVIEW[0]:-}"
      [ -n "$SEEN" ] || hold "the last review records no commit: review again"
      [ "${REVIEW[3]:-}" = false ] || hold "$LATER"
    fi
    review_covers "$SEEN" "cannot tell what the last review saw: review again"
  fi
  check_workflows_and_paths
}

# ---- CI (R4) ---------------------------------------------------------------
ci_eval() {
  local out skip='[]'
  [ -z "$COMMANDER" ] || [ "${#SKIPS[@]}" -eq 0 ] || skip="$(jq -nc '$ARGS.positional' --args "${SKIPS[@]}")"
  out="$(jq -r --argjson skip "$skip" '
    (.statusCheckRollup // []) as $r |
    def nm: ((.name // .context // "") | if . == "" then "?" else . end);
    def res: if .__typename == "StatusContext"
        then (if .state == "SUCCESS" then "pass" elif (.state == "PENDING" or .state == "EXPECTED") then "pending"
              elif (.state == "FAILURE" or .state == "ERROR") and (.context as $c | any($skip[]; . == $c)) then "skipped" else "fail" end)
        else (if .status != "COMPLETED" then "pending"
              elif (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "pass" else "fail" end) end;
    [($r | length),
     ([$r[] | select(res == "fail")] | length),
     ([$r[] | select(res == "fail") | nm] | .[0] // ""),
     (if ([$r[] | select(res == "pending")] | length) > 0 then 1 else 0 end),
     ([$r[] | nm] | unique | join(","))] + [$r[] | select(res == "skipped") | nm] | .[]' <<<"$J")" || hold "cannot read checks"
  { read -r CI_N; read -r CI_NFAIL; read -r CI_FAIL; read -r CI_PEND; read -r CI_NAMES; mapfile -t CI_SKIPPED; } <<<"$out"
}

# ---- the gate (R4, R5, R10) ------------------------------------------------
while :; do
  fetch_pr; HEAD="$(jf .headRefOid)"
  cheap_checks
  CI0=$SECONDS; settled=""
  while :; do
    fetch_pr
    if [ "$(jf .headRefOid)" != "$HEAD" ]; then
      [ "$CHECK" -eq 0 ] || hold "head moved"
      timed_out && hold "CI pending"; sleep "$POLL"; continue 2
    fi
    [ "$(jf .state)" = OPEN ] || hold "PR is $(jf .state)"
    ci_eval
    [ "$CI_N" -ge 100 ] && hold "too many checks to read"
    [ "$CI_NFAIL" -eq 0 ] || hold "CI failed: $CI_FAIL"
    if [ "$CI_N" -eq 0 ]; then
      [ "$CHECK" -eq 0 ] || hold "CI pending"
      [ $((SECONDS - CI0)) -lt "$EMPTY_GRACE" ] || hold "no CI"
      timed_out && hold "CI pending"
      sleep "$POLL"; continue
    fi
    if [ "$CI_PEND" -eq 1 ]; then
      [ "$CHECK" -eq 0 ] || hold "CI pending"
      timed_out && hold "CI pending"
      sleep "$POLL"; continue
    fi
    if [ "$CHECK" -eq 0 ] && [ "$settled" != "$CI_NAMES" ]; then
      timed_out && hold "CI pending"
      settled="$CI_NAMES"; sleep "$SETTLE"; continue
    fi
    ms="$(jf .mergeStateStatus)"
    # GitHub calls a PR with a failed optional status UNSTABLE; every other check passed to get here
    [ "$ms" != UNSTABLE ] || [ "${#CI_SKIPPED[@]}" -eq 0 ] || ms=CLEAN
    case "$ms" in CLEAN|HAS_HOOKS)
      behind="$(gh api "repos/$REPO/compare/$BASE...$HEAD" -q .behind_by 2>/dev/null)" || hold "cannot compare with base"
      [[ "$behind" =~ ^[0-9]+$ ]] || hold "cannot compare with base"
      [ "$behind" -gt 0 ] && ms=BEHIND ;;
    esac
    case "$ms" in
      CLEAN|HAS_HOOKS) break ;;
      UNKNOWN)
        [ "$CHECK" -eq 0 ] || hold "merge state UNKNOWN"
        timed_out && hold "merge state UNKNOWN"
        sleep "$POLL"; continue ;;
      BEHIND)
        { [ "$CHECK" -eq 1 ] || [ "$UPDATED" -eq 1 ]; } && hold "branch behind base"
        gh pr update-branch "$NUM" -R "$REPO" >/dev/null 2>&1 || hold "update-branch failed"
        UPDATED=1
        while :; do
          sleep "$POLL"; fetch_pr
          [ "$(jf .headRefOid)" != "$HEAD" ] && continue 2
          timed_out && hold "branch behind base"
        done ;;
      DIRTY) hold "merge conflicts" ;;
      BLOCKED) hold "branch protection blocks merge" ;;
      *) hold "merge state $ms" ;;
    esac
  done
  [ "$CHECK" -eq 0 ] || { passed | sed 's/^/PASSED: /'; tag=""; [ "$CHAT" -eq 0 ] || tag=" (chat-built)"; echo "WOULD MERGE $HEAD$tag"; exit 0; }
  # one merge at a time per repo, held to the exit: two PRs that both contain the base would land a mix no test ran on
  { exec 9>"$DIR/.charles/merge.lock" && flock -w 300 9; } || hold "another merge in this repo did not finish"
  [ "$(gh api "repos/$REPO/compare/$BASE...$HEAD" -q .behind_by 2>/dev/null)" = 0 ] || { exec 9>&-; sleep "$POLL"; continue; }
  fetch_pr
  [ "$(jf .headRefOid)" = "$HEAD" ] || { timed_out && hold "CI pending"; exec 9>&-; sleep "$POLL"; continue; }
  cheap_checks
  break
done

# ---- merge -----------------------------------------------------------------
if [ "$(jq -r .squashMergeAllowed <<<"$REPOJ")" = true ]; then METHOD=--squash
elif [ "$(jq -r .mergeCommitAllowed <<<"$REPOJ")" = true ]; then METHOD=--merge
elif [ "$(jq -r .rebaseMergeAllowed <<<"$REPOJ")" = true ]; then METHOD=--rebase
else hold "no merge method allowed"; fi

rm -f "$DIR/.charles/runs/$RUN/commander-$NUM" "$DIR/.charles/runs/$RUN/chat-built-$NUM"
[ "$CHAT" -eq 0 ] || : > "$DIR/.charles/runs/$RUN/chat-built-$NUM" || hold "cannot record that it was chat-built"
if [ -n "$COMMANDER" ]; then
  passed | sed 's/^/PASSED: /'
  { printf 'commander: %s\n' "$COMMANDER"; passed | sed 's/^/passed: /'; } > "$DIR/.charles/runs/$RUN/commander-$NUM" \
    || hold "cannot record what was passed"
fi

# recorded first so a kill mid-merge is recoverable by the receipt path
rs resolve "$REPO_DIR" --run "$RUN" "merge $URL? held:" "superseded" >/dev/null 2>&1
rs item "$REPO_DIR" --run "$RUN" PENDING-DECISION "merge $URL? held: merge did not land (in flight)" >/dev/null 2>&1 \
  || hold "cannot record in-flight item"
gh pr merge "$NUM" -R "$REPO" "$METHOD" --match-head-commit "$HEAD" >&2 || echo "ship.sh: gh pr merge failed" >&2
# a failed re-read must not touch run state: the in-flight item is what lets a re-run write the receipt
ok=0; for _ in 1 2 3 4 5; do try_fetch && { ok=1; break; }; sleep "$POLL"; done
[ "$ok" -eq 1 ] || { echo "HOLD: cannot read PR after merge"; exit 1; }
st="$(jf .state)"
[ "$st" = MERGED ] || hold "merge did not land ($st)"
receipt "$HEAD" "$(jf '.mergeCommit.oid // ""')" "$METHOD"
