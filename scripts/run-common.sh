#!/usr/bin/env bash
# Shared run-root and requirement grammar for the flow scripts.

CHARLES_REQUIREMENT_REGEX='^[A-Z]+[0-9]+(\.[0-9]+)?[a-z]?$'

charles_run_root() {
  local dir="$1" git_common_dir
  dir="$(cd -- "$dir" && pwd)" || return 1
  if git_common_dir="$(git -C "$dir" rev-parse --git-common-dir 2>/dev/null)"; then
    case "$git_common_dir" in
      /*) ;;
      *) git_common_dir="$dir/$git_common_dir" ;;
    esac
    if git_common_dir="$(cd -- "$git_common_dir" 2>/dev/null && pwd -P)"; then
      dir="$(dirname -- "$git_common_dir")"
    fi
  fi
  printf '%s\n' "$dir"
}

# True when $2 (a resolved path) is inside $1 (a run root) or any linked
# worktree of it. The run root is the main checkout, but a flow writes its plan
# in the worktree it runs in.
charles_in_repo() {
  local root
  while IFS= read -r root; do
    root="$(cd -- "$root" 2>/dev/null && pwd -P)" || continue
    case "$2" in "$root"/*) return 0 ;; esac
  done < <(printf '%s\n' "$1"; git -C "$1" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}

# True when run $2 under run root $1 has an implement-lane end receipt (rc 0) from a
# linked worktree, or from a gone dir that is not the run root. A soldier lane also counts
# when the run's last review graded its dir after it ended; a C13 turn counts only that way.
charles_has_worktree_implement() {
  local DIR="$1" RUN="$2" d ok=""
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ -d "$d" ]; then
      [ "$(cd "$d" && pwd -P)" = "$DIR" ] && continue
      [ "$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null)" != "$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" ] && ok=1
    else
      [ "$d" = "$DIR" ] || ok=1
    fi
  done < <(jq -rnR --arg r "$RUN" '[inputs | fromjson? | select(type == "object" and .event == "end")] as $E
    | ([$E[] | .lane == "review" and .rc == 0 and .flow_run_id == $r] | rindex(true)) as $z
    | ($E[$z // 0].dir) as $g
    | range($E | length) as $n | $E[$n] | select(.lane == "implement" and .rc == 0)
    | select((.soldier and $z != null and $n < $z and $g != null and .dir == $g) or (.flow_run_id == $r and ((.task == "C13 thread" and .soldier != null) | not)))
    | .dir // empty' "$DIR/.charles/dispatches.jsonl" 2>/dev/null)
  [ -n "$ok" ]
}

# Append stdin to a dispatch log as whole lines, under flock so concurrent writers
# cannot interleave. A last line cut short (a full disk or a kill mid-write) gets
# its newline first, so the cut record stays alone instead of swallowing this one.
charles_append_line() { # charles_append_line FILE < lines
  local data
  data="$(cat)" || return 1
  [ -n "$data" ] || return 0
  (
    # No flock (stock macOS): append unlocked rather than lose the receipt.
    if command -v flock >/dev/null 2>&1; then flock -w 5 9 || exit 1; fi
    [ ! -s "$1" ] || [ -z "$(tail -c 1 -- "$1")" ] || data=$'\n'"$data"
    printf '%s\n' "$data" >&9
  ) 9>>"$1"
}

# Append one record to DIR's dispatch log FILE. In a linked worktree the same line
# also goes to the main checkout's log, so receipts outlive the worktree.
charles_append_receipt() { # charles_append_receipt DIR FILE < record
  local rec common gitdir main
  rec="$(cat)" || return 1
  [ -n "$rec" ] || return 0
  charles_append_line "$2" <<<"$rec" || return 1
  [ -n "$1" ] && command -v git >/dev/null 2>&1 || return 0
  local -a g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$1")
  common="$("${g[@]}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  gitdir="$("${g[@]}" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 0
  # Only a linked worktree of a normal repo has a separate main checkout to mirror to.
  [ "$gitdir" != "$common" ] && [ "$(basename "$common")" = ".git" ] || return 0
  main="$(dirname "$common")/.charles/dispatches.jsonl"
  [ "$(realpath -m "$main")" = "$(realpath -m "$2")" ] && return 0
  mkdir -p "$(dirname "$main")" 2>/dev/null && charles_append_line "$main" <<<"$rec" 2>/dev/null || true
}

# Keep one finished review or sailor turn, with its whole text, in the run root's private records.jsonl.
# On stdin: {kind,run,flow_run_id,commit,lane,engine,model,rc,text,findings}; round and ts are set here.
# A second record of the same run is not added. 1, said on stderr, when it is not saved.
charles_save_record() { # charles_save_record DIR < record
  local rec root f x excl
  rec="$(cat)"
  _unsaved() { echo "cstack: record NOT saved for $1: $2" >&2; return 1; }
  [ -n "$rec" ] || { _unsaved "$1" "empty record"; return 1; }
  root="$(unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; charles_run_root "$1")" && mkdir -p "$root/.charles" \
    || { _unsaved "$1" "no run folder"; return 1; }
  f="$root/.charles/records.jsonl"
  # Not every repo ignores .charles: this clone's exclude does, never the repo's .gitignore.
  local -a g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$root")
  if [ "$("${g[@]}" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
    # The line goes in even where a .gitignore covers .charles today: another branch's may not.
    excl="$("${g[@]}" rev-parse --path-format=absolute --git-path info/exclude)" && mkdir -p "${excl%/*}" \
      && { grep -qxF '**/.charles/records.*' "$excl" 2>/dev/null || charles_append_line "$excl" <<<'**/.charles/records.*'; } \
      || { _unsaved "$1" "cannot write this clone's info/exclude"; return 1; }
    for x in records.jsonl records.lock; do
      "${g[@]}" check-ignore -q ".charles/$x" \
        || { _unsaved "$1" "git does not ignore $root/.charles/$x (tracked, or un-ignored by a .gitignore)"; return 1; }
    done
  elif [ -e "$root/.git" ]; then
    _unsaved "$1" "git cannot read $root"; return 1
  fi
  (
    umask 077
    if command -v flock >/dev/null 2>&1; then flock -w 10 7 || exit 1; fi
    : >> "$f" || exit 1
    # seen: records of this run; done: finished reviews of its flow run
    # only the ids go on the command line: the whole record can be larger than one argument may be
    ids="$(jq -c '[.kind, .run, .flow_run_id]' <<<"$rec")" || exit 1
    read -r seen done_n < <(jq -nrR --argjson i "$ids" '[inputs | fromjson? | objects]
      | "\(map(select(.kind == $i[0] and .run == $i[1])) | length) \(map(select(.kind == "review" and .flow_run_id == $i[2])) | length)"' "$f") || exit 1
    [ "$seen" = 0 ] || exit 0
    line="$(jq -c --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson n "$done_n" '
      {kind, run, flow_run_id, round: (if .flow_run_id == null then null elif .kind == "review" then $n + 1 else $n end),
       commit, lane, engine, model, rc, ts: $ts, text, findings} + (if has("reviewer") then {reviewer} else {} end)' <<<"$rec")" && [ -n "$line" ] || exit 1
    charles_append_line "$f" <<<"$line"
  ) 7>>"$root/.charles/records.lock" || { _unsaved "$1" "cannot write $f"; return 1; }
}

# One soldier's folder: ${WARCAMP_HOME:-~/.warcamp}/<run root's basename>/<name>.
charles_soldier_dir() { # charles_soldier_dir ROOT NAME
  printf '%s/%s/%s\n' "${WARCAMP_HOME:-$HOME/.warcamp}" "$(basename -- "$1")" "$2"
}

# One `shipyard handout` pass when any project has a list, detached and silent: the caller's output and exit code
# stay its own. The child closes every inherited fd, so it keeps no caller's lock.
charles_handout() {
  compgen -G "${WARCAMP_HOME:-$HOME/.warcamp}/*/queue.jsonl" >/dev/null || return 0
  python3 -I -c 'import os, sys
os.setsid(); os.closerange(3, os.sysconf("SC_OPEN_MAX")); os.execv(sys.executable, [sys.executable, "-I", sys.argv[1], "handout"])' \
    "${BASH_SOURCE[0]%/*}/warcamp-handout.py" </dev/null >/dev/null 2>&1 &
}

# the recorded review phases, as run-state.sh writes them; a `- [x] review ...` checklist line is not one
charles_review_count() { grep -cE '^- \[[0-9]{2}:[0-9]{2}Z\] review' "$1"; }

# The review lanes of run $2 under run root $1, as "<started> <passed> <id of the last that passed>"
charles_review_lanes() { # charles_review_lanes ROOT RUN
  jq -rnR --arg r "$2" '[inputs | fromjson? | select(type == "object" and .lane == "review" and .flow_run_id == $r)] as $E
    | [$E[] | select(.event == "end" and .rc == 0) | .run] as $p
    | "\([$E[] | select(.event == "start")] | length) \($p | unique | length) \($p | last // "")"' "$1/.charles/dispatches.jsonl" 2>/dev/null
}

# The review reading ship.sh and warcamp.sh share: the last review proof ends `open: 0`, no
# CANNOT TELL, and the reviewer lane left as many receipts as there are review phases.
# Returns 0, or 1 with the reason on stdout.
charles_review_passed() { # charles_review_passed RUNMD ROOT RUN
  local runmd="$1" root="$2" run="$3" rev last nphase nrcpt
  # last fenced block under the last review phase
  rev="$(awk '
    /^## Open items/ { exit }
    /^- \[[^]]*\] review/ { seen=1; inrev=1; fence=0; have=0; blk=""; next }
    /^- \[/ { inrev=0 }
    inrev && /^  ```/ { if (fence) { fence=0; have=1; last=blk } else { fence=1; blk="" } next }
    inrev && fence { blk = (blk == "" ? $0 : blk "\n" $0) }
    END { if (!seen) print "NONE"; else if (!have) print "EMPTY"; else print last }' "$runmd")"
  [ "$rev" != NONE ] || { echo "no review recorded"; return 1; }
  last="$(tail -n 1 <<<"$rev")"
  if grep -q 'CANNOT TELL' <<<"$rev" || [ "$rev" = EMPTY ] || ! grep -qE '(^|; )open: 0[[:space:]]*$' <<<"$last"; then
    echo "review has open findings"; return 1
  fi
  # a review line anyone can type; the reviewer lane's receipt is written by a hook, not the model
  # shortcut: counts, not pairs; a re-dispatched review recorded once leaves one spare receipt; pair by ts if that bites
  nphase="$(charles_review_count "$runmd")"
  nrcpt="$(jq -rR --arg r "$run" 'fromjson? | select(.event=="end" and .lane=="review" and .rc==0 and .flow_run_id==$r) | .run' "$root/.charles/dispatches.jsonl" 2>/dev/null | sort -u | wc -l)"
  [ "$nrcpt" -ge "$nphase" ] || { echo "review not from the reviewer lane ($nrcpt receipts for $nphase reviews)"; return 1; }
}

# Files of commit $3 that the reviewer of commit $2 did not see, one per line, without the run's plan $5 and
# what came in from the base $4. A merge counts only where it differs from what git makes of it by itself.
# 1 when it cannot tell, also when commit $3 does not contain what was reviewed.
charles_unreviewed() { # charles_unreviewed DIR REVIEWED HEAD BASE PLAN
  local out
  [ -n "$2" ] && git --no-replace-objects -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null || return 1
  out="$(git --no-replace-objects -c core.hooksPath=/dev/null -c core.quotepath=off -C "$1" log --remerge-diff --no-ext-diff --no-renames --format= --name-only "$3" "^$2" "^$4" -- 2>/dev/null)" || return 1
  P="$5" awk 'NF && $0 != ENVIRON["P"] && !seen[$0]++' <<<"$out"
}

# destructive.sh's exit code $1 and whole output $2 on one line: the first thing it found, and how many more
charles_destroys() { # charles_destroys RC OUT
  awk -v rc="$1" '/^key: / { next } !n++ { l = $0 } END { sub(/^cannot tell:/, "cannot tell if it is destructive:", l)
    print (rc == 1 ? "destructive: " : "") l (n > 1 ? " (+" n - 1 " more)" : "") }' <<<"$2"
}
