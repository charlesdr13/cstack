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
# linked worktree, or from a gone dir that is not the run root.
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
  done < <(jq -rR --arg r "$RUN" 'fromjson? | select(.event=="end" and .lane=="implement" and .rc==0 and .flow_run_id==$r) | .dir // empty' "$DIR/.charles/dispatches.jsonl" 2>/dev/null)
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
