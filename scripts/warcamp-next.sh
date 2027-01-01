#!/usr/bin/env bash
# warcamp-next.sh — every open piece of a project and the next command for each, read from disk and GitHub.
#
#   shipyard next [<dir>]
#
# A piece is a worktree where a soldier lane ran and whose work is not both merged and closed. It writes
# nothing in the project and never fetches. What it cannot read is said, with the reason. Exit 1 when the
# pieces cannot be listed at all. Needs git, gh, jq and timeout. Without <dir>, in a repo of a ship
# (`shipyard ship`), the pieces of the ship's other repos follow, each under its heading.
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE
export GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0   # status must not rewrite the index

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"

[ $# -le 1 ] && [ -d "${1:-$PWD}" ] || { echo "usage: shipyard next [<dir>]" >&2; exit 2; }
for t in git gh jq timeout; do command -v "$t" >/dev/null 2>&1 || { echo "shipyard: $t is required" >&2; exit 2; }; done
DIR="$(cd "${1:-$PWD}" && pwd -P)"
GH_TIMEOUT="${WARCAMP_GH_TIMEOUT:-20}"
rules="$(bash "$SCRIPT_DIR/warcamp.sh" rules)"; echo "${rules%%$'\n'*}"

clean() { LC_ALL=C tr -d '\000-\011\013-\037\177'; }   # records and replies are untrusted: no terminal escapes
cannot() { printf 'cannot list pieces: %s\n' "$1" | clean; exit 1; }
g() { timeout 10 git -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }

trees="$(g -C "$DIR" worktree list --porcelain 2>&1)" || cannot "$(head -n 1 <<<"$trees")"
ROOT="$(charles_run_root "$DIR")" || cannot "no run root for $DIR"
LOG="$ROOT/.charles/dispatches.jsonl"
TMP="$(mktemp -d)" || cannot "no temp folder"; trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/.charles"; EV="$TMP/.charles/dispatches.jsonl"; : > "$EV"

# the log is read once; EV keeps only the lane events, and is itself a log charles_review_passed can read
[ ! -d "$ROOT/.charles" ] || [ -x "$ROOT/.charles" ] || cannot "cannot read $ROOT/.charles"
if [ -e "$LOG" ]; then
  timeout 20 jq -cR 'fromjson? | select(type == "object" and (.lane == "implement" or .lane == "review") and (.event == "start" or .event == "end"))
    | {event, lane, run, dir, branch, ts, rc, soldier, flow_run_id, head}' "$LOG" > "$EV" 2>"$TMP/err" \
    || cannot "cannot read $LOG ($(head -n 1 "$TMP/err"))"
fi
while IFS= read -r d; do printf '%s\t%s\n' "$(realpath -m -- "$d")" "$d"; done \
  < <(jq -r 'select(.event == "start" and .lane == "implement" and (.soldier // "") != "") | .dir // empty' "$EV" | sort -u) > "$TMP/dirs"

# the default branch as last fetched
DEF=""
for r in "$(g -C "$ROOT" symbolic-ref -q refs/remotes/origin/HEAD)" refs/remotes/origin/main refs/remotes/origin/master; do
  [ -n "$r" ] && g -C "$ROOT" rev-parse -q --verify "$r" >/dev/null && { DEF="${r#refs/remotes/}"; break; }
done

# True when every change in $1 is the `## Run outcome` that run-state.sh close appends to a plan.
outcome_only() { # outcome_only WORKTREE STATUS
  local line
  while IFS= read -r line; do
    [ "${line:0:3}" = " M " ] || return 1
    g -C "$1" diff --no-ext-diff --no-color -U0 -- "${line:3}" | awk '
      /^@@/ { hunk = 1; next } !hunk { next }
      /^-/ { exit bad = 1 }
      !seen && /^\+./ { if ($0 !~ /^\+## Run outcome /) exit bad = 1; seen = 1 }
      END { exit bad || !seen }' || return 1
  done <<<"$2"
}

# ---- one piece (runs in a subshell of its own) ------------------------------------------------------
fact() { # fact STATE NEXT: what this says of the piece, for its card
  printf '%s\0' "$1" "$2" "$W" "$BRANCH" "$HEAD" "${RUN:-}" "${RHEAD:-}" "$SOLD" > "$CARD"
}
gone() { fact "done" "nothing: this piece is done"; exit 0; }   # merged and closed: next shows no line
say() { # say STATE [NEXT]
  printf '%s  %s  %s  (review rounds: %s)\n' "${BRANCH:-(detached ${HEAD:0:12})}" "$SOLD" "$1" "$ROUNDS"
  printf 'next: %s\n' "${2:-fix that, then run shipyard next again}"
  fact "$1" "${2:-fix that, then run shipyard next again}"
  exit 0
}
run_is_closed() { grep -q '^## Outcome' "$ROOT/.charles/runs/$1/RUN.md"; }
close_cmd() { printf 'CHARLES_RUN=%s bash %q/run-state.sh close %q "<outcome>"' "$1" "$SCRIPT_DIR" "$W"; }
merged_next() {
  say "$1, run still open" "if it needs a deploy by hand: shipyard golive $(printf %q "$ROOT") --deploy \"<cmd>\" --check \"<cmd>\" --undo \"<cmd>\" --undo-check \"<cmd>\" [--sql <file>]; then: $(close_cmd "$RUN")"
}
send_findings() { # send_findings WHICH WHAT-TO-DO-WITH-A-FAULT
  printf 'send every %s to %s at once, word for word (j5_send_message), with this instruction: run each Repro before touching the code; where it shows the fault, %s; where it does not, change nothing and send back the command and its output' "$1" "$SOLD" "$2"
}
FIX="write a test that fails, then fix it"
review_next() { # review_next STATE: the run first if there is none, then the reviewer
  local spec="" first=""
  [ -z "$RUN" ] || [ "$CLOSED" = 1 ] || spec="$(sed -n 's/^- spec: //p' "$ROOT/.charles/runs/$RUN/RUN.md" | head -n 1)"
  case "$spec" in ""|/*) ;; *) spec="$W/$spec" ;; esac
  if [ -z "$RUN" ] || [ "$CLOSED" = 1 ]; then
    # a piece queued with must has its plan written by script; any other, by hand
    if first="$(timeout 10 python3 -I "$SCRIPT_DIR/warcamp-handout.py" plan --command "$W" 2>/dev/null)"; then
      spec="${first%%$'\n'*}"; first="${first#*$'\n'}, commit everything, then "
    else first="bash $(printf %q "$SCRIPT_DIR")/run-state.sh init $(printf %q "$W") fast-flow \"<goal>\" --spec <plan>, commit everything, then "
    fi
  else first="for run $RUN, "
  fi
  say "$1" "${first}Agent tool, subagent_type cstack:claude-reviewer, and in the same step have cstack:claude-checker (Agent tool) run the piece's proof commands, unless it is a small fix. The reviewer's prompt starts:
charles-dir: $W
charles-plan: ${spec:-<plan>}
charles-base: $DEF"
}

piece() { # piece WORKTREE BRANCH HEAD RAW-DIRS-JSON
  W="$1"; BRANCH="$2"; HEAD="$3"; SOLD="?"; ROUNDS="?"; RUN=""; CLOSED=0
  local facts TURN DEAD RRUN RBRANCH RHEAD RSTATE AFTER
  facts="$(jq -rs --argjson d "$4" '
    def soldier: .lane == "implement" and (.soldier // "") != "";
    def recent: (now - (.ts | fromdateiso8601? // 0)) <= 7200;
    . as $all | [$all[] | select(.event == "end") | .run] as $ended
    | def unended: .run as $r | any($ended[]; . == $r) | not;
    [$all[] | select(.dir as $x | any($d[]; . == $x))] as $L
    | [$L[] | select(soldier and .event == "start")] as $S
    | ($L | map(.event == "start" and .lane == "review" and (.flow_run_id // "") != "") | rindex(true)) as $z
    | (if $z == null then {} else $L[$z] end) as $v
    | [$all[] | select(.event == "end" and .lane == "review" and $z != null and .run == $v.run)] as $ve
    | @sh "SOLD=\([$S[].soldier] | unique | join(",")) TURN=\(if any($S[]; unended and recent) then "working" elif ($S | last | unended) then "stopped" else "" end) DEAD=\(if any($S[]; unended) then 1 else 0 end) RRUN=\($v.flow_run_id // "") RBRANCH=\($v.branch // "") RHEAD=\($v.head // "") RSTATE=\(if $z == null then "none" elif any($ve[]; .rc == 0) then "done" elif ($ve | length) > 0 then "failed" elif ($v | recent) then "running" else "stopped" end) AFTER=\(if $z != null and any($L[$z + 1:][]; soldier and .event == "end" and ((.rc // 143) | . == 0 or . >= 125)) then 1 else 0 end)"
    ' "$EV")" || say "cannot read its lane records"
  eval "$facts"

  # ---- its run: the open one that reviewed this branch, else the open one whose plan is in this folder ----
  local reviewed=0 runmd="" r
  [ "$RSTATE" = none ] || [ "$RBRANCH" != "$BRANCH" ] || RUN="$RRUN"
  if [ -z "$RUN" ] || { [ -r "$ROOT/.charles/runs/$RUN/RUN.md" ] && run_is_closed "$RUN"; }; then
    while IFS= read -r r; do
      grep -q '^## Outcome' "$r" || { r="${r%/RUN.md}"; RUN="${r##*/}"; }
    done < <(grep -lF -- "- spec: $W/" "$ROOT"/.charles/runs/*/RUN.md 2>/dev/null)
  fi
  [ -z "$RUN" ] || [ "$RUN" != "$RRUN" ] || [ "$RBRANCH" != "$BRANCH" ] || reviewed=1
  ROUNDS=0
  if [ -n "$RUN" ]; then
    runmd="$ROOT/.charles/runs/$RUN/RUN.md"
    [ -r "$runmd" ] || { ROUNDS="?"; say "cannot read $runmd"; }
    ROUNDS="$(charles_review_count "$runmd")"
    run_is_closed "$RUN" && CLOSED=1
  fi

  # ---- the folder ----
  [ "$TURN" != working ] || say "soldier working" "wait for $SOLD: call t3_thread_wait on its thread"
  stopped() { [ "$TURN" != stopped ] || say "soldier stopped without a result" "have cstack:claude-checker (Agent tool) read what it left in $(printf %q "$W"), then give the piece to a soldier in a new worktree: shipyard push refuses a folder with a lane that never ended"; }
  local q status; q="$(printf %q "$W")"
  [ -d "$W" ] && [ -x "$W" ] || say "cannot read the folder $W: it is gone or closed to you"
  status="$(g -C "$W" status --porcelain --untracked-files=all -- . ':(exclude).charles' 2>&1)" \
    || say "cannot read git status: $(head -n 1 <<<"${status:-timed out}")"
  [ -z "$status" ] || outcome_only "$W" "$status" || { stopped; false; } || say "uncommitted work" "check it: git -C $q status; only files of the piece may have changed; then: git -C $q add -A && git -C $q reset -q -- .charles && git -C $q commit -m \"$SOLD: $BRANCH\""

  # ---- GitHub ----
  [ -n "$DEF" ] || say "cannot tell the default branch: no origin/HEAD, origin/main or origin/master here"
  [ -n "$BRANCH" ] || say "HEAD is detached, so its pull request cannot be looked up" "git -C $q switch <branch>"
  local reply rc pr merged="" open="" covers="" checks="" failed="" err="$TMP/gh.$BASHPID" enc
  ask() { # ask GH-ARGS...: sets reply and rc
    reply="$(cd "$W" && timeout -k 2 "$GH_TIMEOUT" gh "$@" 2>"$err")"; rc=$?
    [ "$rc" -ne 124 ] || say "cannot read GitHub: timed out after ${GH_TIMEOUT}s"
  }
  gh_failed() { say "cannot read GitHub: $(head -n 1 "$err")"; }
  parse() { # parse JQ-ARGS...: evals the assignments jq makes of the reply
    pr="$(jq -r "$@" <<<"$reply" 2>/dev/null)" && [ -n "$pr" ] || say "cannot read GitHub: unreadable reply"
    eval "$pr"
  }
  get() { # get PATH [--cache 3m]: a kept reply that is no list is asked once more, a failed call is not
    ask api "$@"
    [ "$rc" -ne 0 ] || [ $# -eq 1 ] || [ "$(jq -r type <<<"$reply" 2>/dev/null)" = array ] || ask api "$1"
  }
  # %3A, not a colon: gh api reads :repo, :owner and :branch as placeholders, also at the start of a branch name
  enc="$(jq -rn --arg b "$BRANCH" '$b | @uri')"
  pulls() { # pulls [--cache 3m]: sets merged, open and covers; ends the piece when it is merged and not covered
    get "repos/{owner}/{repo}/pulls?head={owner}%3A$enc&state=all&per_page=10" "$@"
    [ "$rc" -eq 0 ] || gh_failed
    # merged: a merged PR ends at HEAD; open: the open PR; covers: it ends at HEAD
    parse --arg h "$HEAD" 'if type != "array" then error("not a list") else . end
      | ([.[] | select(.state == "open")] | first) as $o
      | @sh "merged=\([.[] | select(.merged_at != null and .head.sha == $h)] | first | .number // "") open=\($o.number // "") covers=\(if $o.head.sha == $h then 1 else "" end)"'

    # else HEAD may be inside a pull request: another branch's, or a newer open one on this branch used again
    if [ -z "$covers" ] && { [ -z "$merged" ] || [ -n "$open" ]; }; then
      get "repos/{owner}/{repo}/commits/$HEAD/pulls" "$@"
      if [ "$rc" -ne 0 ]; then
        case "$(cat "$err")" in *"No commit found"*"(HTTP 422)"*|*"(HTTP 409)"*) reply='[]' ;; *) gh_failed ;; esac
      fi
      # merge_commit_sha = HEAD is the default branch as that merge left it (a fresh worktree), not merged work
      parse --arg h "$HEAD" --arg o "$open" --arg m "$merged" 'if type != "array" then error("not a list") else . end
        | @sh "merged=\([.[] | select(.merged_at != null and .merge_commit_sha != $h)] | first | .number // $m) covers=\(if any(.[]; .state == "open" and (.number | tostring) == $o) then 1 else "" end)"'
    fi

    if [ -n "$merged" ] && [ -z "$covers" ]; then
      [ -n "$RUN" ] && [ "$CLOSED" = 0 ] || gone
      merged_next "merged (#$merged)"
    fi
  }
  pulls --cache 3m
  if [ -z "$open" ] && g -C "$W" merge-base --is-ancestor "$HEAD" "$DEF"; then
    [ "$CLOSED" = 0 ] || gone
    stopped
    [ "$reviewed" = 0 ] || [ "$AFTER" = 1 ] || merged_next "merged into $DEF"
    say "no commits beyond $DEF" "send the piece to $SOLD (j5_send_message), or remove the worktree if it is not wanted"
  fi

  stopped

  # ---- the review ----
  [ "$reviewed" = 1 ] || review_next "never reviewed"
  case "$RSTATE" in
    running) say "review running" "wait for the reviewer to finish" ;;
    failed|stopped) review_next "never reviewed (the last review $RSTATE)" ;;
  esac
  local n why late plan record fix="$FIX" sent=""
  # before the sailor's later work: its answer must not hide the missing record
  n="$(jq -r --arg r "$RUN" 'select(.event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r) | .run' "$EV" | sort -u | wc -l)"
  if [ "$n" -gt "$ROUNDS" ]; then
    record="CHARLES_RUN=$RUN bash $(printf %q "$SCRIPT_DIR")/run-state.sh phase $q review"
    [ "$ROUNDS" -lt 2 ] || fix="do not patch: rebuild that part another way, or cut it"
    [ "$AFTER" = 0 ] || sent="$SOLD worked after it: if that was its answer to the findings, do not send them again, go on with the checker. "
    say "a finished review is not recorded" "${sent}With nothing Critical or Required in it and no failed proof command, record: $record \"0 proven, 0 dropped; open: 0\"; else $(send_findings "Critical and Required finding and failed proof" "$fix"); when it answers, have cstack:claude-checker (Agent tool) run only the Repros $SOLD calls wrong and every one on money, sign-in or data loss; k is the proven ones not fixed; then: $record \"<n> proven, <m> dropped; open: <k>\""
  fi
  [ "$AFTER" = 0 ] || review_next "soldier work after the last review"
  plan="$(sed -n 's/^- spec: //p' "$runmd" | head -n 1)"; plan="${plan#"$W"/}"; plan="${plan#"$ROOT"/}"
  late="$(charles_unreviewed "$W" "$RHEAD" "$HEAD" "$DEF" "${plan#./}")" || review_next "cannot tell what the last review saw"
  [ -z "$late" ] || review_next "$(head -n 1 <<<"$late") changed after the last review"
  if ! why="$(charles_review_passed "$runmd" "$TMP" "$RUN")"; then
    [ "$why" = "review has open findings" ] || review_next "$why"
    [ "$ROUNDS" -lt 3 ] || say "findings open" "stop patching and change the approach: $ROUNDS rounds have not closed it, so have $SOLD rebuild that part another way, or cut it"
    say "findings open" "$(send_findings "proven finding" "$FIX")"
  fi

  # ---- push, checks, merge ----
  pulls   # a kept answer never decides a step from here on
  if [ -z "$covers" ]; then
    [ "$CLOSED" = 0 ] || say "run closed, not merged" "bash $(printf %q "$SCRIPT_DIR")/run-state.sh reopen $(printf %q "$ROOT") --run $RUN, or remove the worktree if it is not wanted"
    [ "$DEAD" = 0 ] || say "reviewed and not pushed" "shipyard push refuses a folder with a lane that never ended: move the work to a new worktree and run"
    say "reviewed and not pushed${open:+ (#$open lacks the last commit)}" "shipyard push $q --title \"<title>\" --body-file <file>"
  fi
  # checks, read as ship.sh reads them
  ask pr view "$open" --json statusCheckRollup
  [ "$rc" -eq 0 ] || gh_failed
  parse 'def nm: ((.name // .context // "") | if . == "" then "?" else . end);
    def res: if .__typename == "StatusContext"
        then (if .state == "SUCCESS" then "pass" elif (.state == "PENDING" or .state == "EXPECTED") then "pending" else "fail" end)
        else (if .status != "COMPLETED" then "pending" elif (.conclusion | IN("SUCCESS", "NEUTRAL", "SKIPPED")) then "pass" else "fail" end) end;
    if type != "object" or (has("statusCheckRollup") | not) then error("no checks") else .statusCheckRollup // [] end
    | . as $c | @sh "checks=\(if ($c | length) == 0 then "none" elif any($c[]; res == "fail") then "failed" elif any($c[]; res == "pending") then "running" else "passed" end) failed=\([$c[] | select(res == "fail") | nm] | join(", "))"'

  local ship lock lpid=""
  ship="bash $(printf %q "$SCRIPT_DIR")/ship.sh $(printf %q "$ROOT") $open --run $RUN --commander \"<why a revert puts everything back>\""
  [ "$CLOSED" = 0 ] || ship="bash $(printf %q "$SCRIPT_DIR")/run-state.sh reopen $(printf %q "$ROOT") --run $RUN, then $ship"
  # ship.sh shows every hold before it waits for the tests, so it starts at once; its lock is a pid file, one per PR
  lock="$ROOT/.charles/ship-$open.lock"; { read -r lpid < "$lock"; } 2>/dev/null
  [[ "$lpid" =~ ^[1-9][0-9]*$ ]] && kill -0 "$lpid" 2>/dev/null && say "pull request #$open open, checks $checks" "ship.sh is already on it (pid $lpid in $lock) and merges when the tests pass: wait for it, then run shipyard next again"
  case "$checks" in
    none) say "pull request #$open open, no checks yet" "wait a minute, then shipyard next again; if it stays, this repo runs no tests on GitHub and ship.sh will not merge it: tell Charles" ;;
    running) say "pull request #$open open, checks running" "$ship --timeout 5400" ;;
    failed) say "pull request #$open open, checks failed ($failed)" "cd $q && gh pr checks $open, and send the failure to $SOLD; a red status that is not the repo's own tests: $ship --skip-check <name>" ;;
    passed) say "pull request #$open open, checks passed" "$ship" ;;
  esac
}

# ---- all pieces at once ------------------------------------------------------------------------------
# no folder given: the ship's other repos too, started first so all are read together
m=0; mates=(); folder=(); mpids=()
if [ $# -eq 0 ]; then
  while IFS=$'\t' read -r p f; do
    m=$((m+1)); mates[m]="$p"; folder[m]="$f"
    # ends before this command does, with its whole process group
    timeout -k 2 $((SECONDS < 54 ? 55 - SECONDS : 1)) bash "$SCRIPT_DIR/warcamp-next.sh" "$f" </dev/null >"$TMP/mate.$m" 2>&1 &
    mpids[m]=$!
  done < <(python3 -I "$SCRIPT_DIR/warcamp-roster.py" mates 2>/dev/null)
fi
n=0; W=""; BRANCH=""; HEAD=""; pids=(); names=()
# what `shipyard reflect` would take now, by its own rule; read beside the pieces
timeout -k 1 10 python3 -I "$SCRIPT_DIR/warcamp-reflect.py" --pending "$ROOT" >"$TMP/reflect" 2>/dev/null &
while IFS= read -r line; do
  case "$line" in
    "worktree "*) W="${line#worktree }"; BRANCH=""; HEAD="" ;;
    "HEAD "*) HEAD="${line#HEAD }" ;;
    "branch refs/heads/"*) BRANCH="${line#branch refs/heads/}" ;;
    "")
      raw="$(W="$(realpath -m -- "$W")" awk -F'\t' '$1 == ENVIRON["W"] { print $2 }' "$TMP/dirs" | jq -Rnc '[inputs]')"
      if [ "$raw" != "[]" ]; then
        n=$((n+1)); names[n]="${BRANCH:-$W}"
        ( CARD="$TMP/card.$n"; piece "$W" "$BRANCH" "$HEAD" "$raw" ) </dev/null >"$TMP/out.$n" 2>/dev/null &
        pids[n]=$!
      fi ;;
  esac
done <<<"$trees"$'\n'

# the whole command ends within 60 s, whatever hangs
running() { jobs -rp | grep -vxFf <(printf '%s\n' "${mpids[@]}"); }   # the other repos have their own limit
while [ "$SECONDS" -lt 50 ] && [ -n "$(running)" ]; do sleep 0.1; done
late="$(running)"; [ -z "$late" ] || kill $late 2>/dev/null

open=0
for ((i = 1; i <= n; i++)); do
  if grep -qxF "${pids[i]}" <<<"$late"; then printf '%s  cannot read it: timed out\n' "${names[i]}" | clean
  elif [ -s "$TMP/out.$i" ]; then clean < "$TMP/out.$i"
  else
    wait "${pids[i]}" || { printf '%s  cannot read it: the lookup failed\n' "${names[i]}" | clean; open=1; }
    continue
  fi
  open=1
done
[ "$open" = 1 ] || echo "no open pieces"
# what the last hand-out pass left waiting, as it wrote it; next starts nothing
f="${WARCAMP_HOME:-$HOME/.warcamp}/${ROOT##*/}/waiting"
if [ -f "$f" ] && waiting="$(LC_ALL=C grep -a '^waiting: ' "$f" | clean)"; then printf '%s\nnext: shipyard handout\n' "$waiting"; fi
if read -r due < "$TMP/reflect" && [[ "$due" =~ ^[1-9][0-9]*$ ]]; then
  printf 'reflect: %s shipped, not reflected on yet\nnext: shipyard reflect %q\n' "$due" "${ROOT##*/}" | clean
fi
# the cards of a project with a list, and the one line on missing answers
if [ -f "${WARCAMP_HOME:-$HOME/.warcamp}/${ROOT##*/}/queue.jsonl" ]; then
  timeout -k 1 5 python3 -I "$SCRIPT_DIR/warcamp-card.py" refresh "$ROOT" --facts "$TMP" --next 2>"$TMP/cards.err" >"$TMP/cards" \
    || echo "cards not written" >>"$TMP/cards.err"
  clean < "$TMP/cards"; clean < "$TMP/cards.err" >&2
  # writes down the next steps, does none of them (warcamp-mover.py)
  timeout -k 1 5 python3 -I "$SCRIPT_DIR/warcamp-mover.py" log "$ROOT" --facts "$TMP" >/dev/null 2>"$TMP/mover.err" \
    || { clean < "$TMP/mover.err"; echo "next steps not logged"; } >&2
fi
for ((i = 1; i <= m; i++)); do
  wait "${mpids[i]}"; rc=$?
  printf '\n== %s (%s)\n' "${mates[i]}" "${folder[i]}" | clean
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then echo "cannot list pieces: timed out"
  elif [ ! -d "${folder[i]}" ]; then printf 'cannot list pieces: no folder at %s\n' "${folder[i]}" | clean
  else sed '1{/^Rules /d}' "$TMP/mate.$i" | clean
  fi
done
exit 0
