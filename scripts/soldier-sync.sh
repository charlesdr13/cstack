#!/usr/bin/env bash
# soldier-sync.sh — carry work between a soldier's worktree and the copy its Claude runs in.
#
#   soldier-sync.sh in|out|recover <worktree> <copy>
#   soldier-sync.sh links <worktree> <dir>   # NUL-separated gitlinks of HEAD; rc 1 unless <dir> holds nothing at each
#
# `in` lands the commander's changes in the copy, `out` lands the soldier's in the worktree, `recover`
# finishes a landing that was cut short. rc 0: done. rc 1: one line on stdout says why, nothing changed.
# rc 2: bad usage. The copy's .git is never used: every git command gets the worktree's git dir.
set -uo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

usage() { echo "usage: soldier-sync.sh in|out|recover|links <worktree> <copy>" >&2; exit 2; }
[ $# -eq 3 ] && [ -d "$2" ] && { [ -d "$3" ] || [ "$1" = recover ]; } || usage
MODE="$1"; case "$MODE" in in|out|recover|links) ;; *) usage ;; esac
WT="$(cd "$2" && pwd -P)"; CP="$(realpath -m -- "$3")"
GD="$(git -C "$WT" rev-parse --absolute-git-dir 2>/dev/null)" || usage

TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
die() { local m="$*"; printf '%s\n' "${m//$'\n'/ }"; exit 1; }
why() { head -n1 "$TMP/err"; }
# names FILE: the NUL-separated names in it, quoted so that one line holds them
names() { local n=() out; mapfile -d '' -t n < "$1"; printf -v out '%q ' "${n[@]:0:20}"; [ "${#n[@]}" -le 20 ] || out="${out}and $((${#n[@]} - 20)) more"; printf '%s' "${out% }"; }
# at DIR INDEX git-args...: the worktree's git data over DIR with a scratch index, hooks and fsmonitor off
at() { local d="$1" i="$2"; shift 2
  GIT_DIR="$GD" GIT_WORK_TREE="$d" GIT_INDEX_FILE="$TMP/$i" git -C "$d" -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }
ref() { at "$WT" refs.idx "$@"; }
# gc run from another checkout does not see refs/worktree/*, so each ref has a shared twin that keeps its objects
KEEP="refs/warcamp/${GD##*/}"
setref() { ref update-ref "$KEEP/$1" "$2" && ref update-ref "refs/worktree/warcamp-$1" "$2"; }
delref() { ref update-ref -d "refs/worktree/warcamp-$1" && ref update-ref -d "$KEEP/$1"; }
getref() { ref rev-parse -q --verify "refs/worktree/warcamp-$1"; }
# A gitlink without .gitmodules is vendored code nothing fetches. Its folder must hold nothing: git would run the
# config of a repo planted there, and carries nothing else below it back. So look before any git command on DIR.
LINKS=()
links() { # links DIR: sets LINKS
  local d="$1" e p q modules=0
  ref ls-tree -r -z HEAD > "$TMP/tree" 2>"$TMP/err" || die "cannot read HEAD of $WT: $(why)"
  LINKS=()
  while IFS= read -r -d '' e; do
    p="${e#*$'\t'}"
    [ "$p" != .gitmodules ] || modules=1
    [[ "$e" != 160000\ * ]] || LINKS+=("$p")
  done < "$TMP/tree"
  [ "${#LINKS[@]}" -gt 0 ] || return 0
  [ "$modules" = 0 ] && [ ! -e "$d/.gitmodules" ] && [ ! -L "$d/.gitmodules" ] || die "submodules in $d"
  for p in "${LINKS[@]}"; do
    q="$p"
    while :; do
      [ ! -L "$d/$q" ] || die "a symlink on the way to the gitlink $p in $d"
      [[ "$q" == */* ]] || break; q="${q%/*}"
    done
    [ ! -e "$d/$p" ] || { [ -d "$d/$p" ] && [ -r "$d/$p" ] && [ -x "$d/$p" ] && [ -z "$(ls -A -- "$d/$p")" ]; } \
      || die "the gitlink $p in $d is not an empty folder"
  done
}
# gitlinks stay out of every tree compared here, so nothing lands on them
unlink_all() { # unlink_all DIR INDEX
  at "$1" "$2" ls-files -s -z > "$TMP/staged" 2>"$TMP/err" || return 1
  local e; while IFS= read -r -d '' e; do [[ "$e" != 160000\ * ]] || printf '%s\0' "${e#*$'\t'}"; done < "$TMP/staged" > "$TMP/unlink"
  at "$1" "$2" update-index -z --force-remove --stdin < "$TMP/unlink" 2>"$TMP/err"
}
# snap DIR INDEX BASE: print DIR as a tree, and leave INDEX equal to it
# [.] because git add fails when an ignored path matches an exclude written plainly
PRIVATE=(':(top,exclude)[.]charles' ':(top,exclude)[.]charles/*' ':(top,exclude)[.]claude' ':(top,exclude)[.]claude/*' ':(top,exclude)[.]mcp.json')
snap() { rm -f "$TMP/$2"
  at "$1" "$2" read-tree "$3" 2>"$TMP/err" \
    && unlink_all "$1" "$2" \
    && at "$1" "$2" add -A -- . "${PRIVATE[@]}" >/dev/null 2>"$TMP/err" \
    && at "$1" "$2" write-tree 2>"$TMP/err"; }
# git would carry a nested repo over as an empty folder
no_nested() { [ -z "$(ref ls-tree -r "$1" | awk '$1 == "160000"')" ] || die "there is a git repo inside $2: move it away"; }

# git's read-tree silently overwrites an ignored or untracked file in the way, so look first
blockers() { # blockers DIR INDEX FROM TO
  ref diff-tree -r -z --name-only --no-renames --diff-filter=d "$3" "$4" > "$TMP/paths" \
    && at "$1" "$2" ls-files -o -z > "$TMP/others" \
    && python3 -I -c '
import sys
def read(p): return [x.rstrip(b"/") for x in open(p, "rb").read().split(b"\0") if x]
def above(p): return (p[:i] for i, c in enumerate(p) if c == 47)
paths = set(read(sys.argv[1]))
parents = {a for p in paths for a in above(p)}
for u in read(sys.argv[2]):
    if u in paths or u in parents or any(a in paths for a in above(u)):
        sys.stdout.buffer.write(u + b"\0")
' "$TMP/paths" "$TMP/others" > "$TMP/blockers" || die "cannot check $1 for files in the way"
  [ ! -s "$TMP/blockers" ] || die "untracked or ignored files are in the way in $1, move them aside: $(names "$TMP/blockers")"
}

# The landing runs in its own session with the signals ignored, so stopping the caller does not cut it.
write_tree_to() { # write_tree_to DIR INDEX FROM TO
  GIT_DIR="$GD" GIT_WORK_TREE="$1" GIT_INDEX_FILE="$TMP/$2" \
    setsid -w git -C "$1" -c core.hooksPath=/dev/null -c core.fsmonitor=false read-tree -m -u "$3" "$4" >/dev/null 2>"$TMP/err"
}
drop() { delref from && delref to; }
head_of() { ref symbolic-ref -q HEAD || ref rev-parse HEAD || die "cannot read HEAD of $WT"; }
# the soldier's work belongs to the branch the worktree had at the last `in`
same_branch() { local was now # same_branch [WHAT TO DO]
  [ -f "$GD/warcamp-branch" ] || return 0
  was="$(cat "$GD/warcamp-branch")" && now="$(head_of)" || die "${now:-cannot read $GD/warcamp-branch}"
  [ "$was" = "$now" ] || die "the branch of $WT changed during the turn (was $was, is $now)${1:-}"; }

recover() {
  local from to side dir before target meta path mode sha p linked
  from="$(getref from)" && to="$(getref to)" || return 0
  side="$(cat "$GD/warcamp-landing" 2>/dev/null)"
  case "$side" in worktree) dir="$WT"; same_branch ", and a landing on the first was cut short: switch back to it" ;; copy) dir="$CP"; [ -d "$CP" ] || { drop; return; } ;; *) die "cannot tell where the cut landing went: no $GD/warcamp-landing" ;; esac
  links "$dir"
  ref diff-tree -r -z --no-renames "$from" "$to" > "$TMP/raw" || die "cannot read the cut landing"
  snap "$dir" here.idx "$from" >/dev/null || die "cannot read the files in $dir: $(why)"
  # what the landing already wrote may be ignored by now: keep it in the -before tree too
  while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    [ -f "$dir/$path" ] || [ -L "$dir/$path" ] || continue
    p="$path"; linked=0; while [[ "$p" == */* ]]; do p="${p%/*}"; [ ! -L "$dir/$p" ] || linked=1; done
    [ "$linked" = 1 ] || printf '%s\0' "$path"
  done < "$TMP/raw" > "$TMP/present"
  [ ! -s "$TMP/present" ] || at "$dir" here.idx --literal-pathspecs add -f --pathspec-from-file="$TMP/present" --pathspec-file-nul 2>"$TMP/err" \
    || die "cannot read the files in $dir: $(why)"
  before="$(at "$dir" here.idx write-tree 2>"$TMP/err")" || die "cannot read the files in $dir: $(why)"
  # the state found, with exactly the landing's paths as `to` has them: removals first, so a file can become a folder
  while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    read -r _ mode _ sha _ <<<"$meta"
    if [ "$mode" = 000000 ]; then printf '0 %s\t%s\0' "$sha" "$path" >&3; else printf '%s %s\t%s\0' "$mode" "$sha" "$path" >&4; fi
  done < "$TMP/raw" 3>"$TMP/gone" 4>"$TMP/new"
  target="$(at "$dir" target.idx read-tree "$before" && cat "$TMP/gone" "$TMP/new" | at "$dir" target.idx update-index -z --index-info \
    && at "$dir" target.idx write-tree)" || die "cannot work out how to finish the cut landing"
  blockers "$dir" here.idx "$before" "$target"
  setref before "$before" || die "cannot keep what is in $dir"
  ( trap '' TERM INT HUP
    write_tree_to "$dir" here.idx "$before" "$target" || die "cannot finish the cut landing in $dir: $(why)"
    drop ) || exit 1
}

# land DIR INDEX FROM TO SIDE BASE: DIR holds FROM (INDEX equals it) and gets TO; BASE is the next common ancestor
land() {
  local dir="$1" idx="$2" from="$3" to="$4"
  if [ "$from" = "$to" ]; then setref base "$6" || die "cannot record the base"; return 0; fi
  blockers "$dir" "$idx" "$from" "$to"
  # a file edited since the snapshot is found here, before anything is recorded or written
  at "$dir" "$idx" read-tree -n -m -u "$from" "$to" >/dev/null 2>"$TMP/err" || die "git would not write into $dir: $(why)"
  trap '' TERM INT HUP
  # from and to before the first write: a landing that stops is finished by recover
  # shortcut: an edit between the dry run and the write is treated as such a stop; recover keeps it at -before
  printf '%s\n' "$5" > "$GD/warcamp-landing" && setref from "$from" && setref to "$to" \
    && setref base "$6" || die "cannot record the landing"
  write_tree_to "$dir" "$idx" "$from" "$to" || die "the landing in $dir stopped part way, the next run finishes it: $(why)"
  drop || die "cannot clear the landing record"
}

if [ "$MODE" = links ]; then
  links "$CP"
  [ "${#LINKS[@]}" -eq 0 ] || printf '%s\0' "${LINKS[@]}"
  exit 0
fi
recover
[ "$MODE" != recover ] || exit 0

branch="$(head_of)" || die "$branch"
[ "$MODE" != out ] || same_branch

base="$(getref base || ref rev-parse -q --verify 'HEAD^{tree}')" || die "$WT has no commit"
links "$WT"; links "$CP"
w="$(snap "$WT" w.idx "$base")" || die "cannot read the files in $WT: $(why)"
c="$(snap "$CP" c.idx "$base")" || die "cannot read the files in $CP: $(why)"
no_nested "$w" "$WT"; no_nested "$c" "$CP"

rc=0
ref merge-tree --write-tree --name-only --no-messages -z --merge-base="$base" "$w" "$c" > "$TMP/merge" 2>"$TMP/err" || rc=$?
if [ "$rc" -eq 1 ]; then
  tail -z -n +2 "$TMP/merge" > "$TMP/conflicts"
  die "the commander and the soldier changed the same lines: $(names "$TMP/conflicts")"
fi
[ "$rc" -eq 0 ] || die "cannot merge: $(why)"
IFS= read -r -d '' m < "$TMP/merge"

if [ "$MODE" = out ]; then
  land "$WT" w.idx "$w" "$m" worktree "$c"
else
  # the base is the worktree's tree: with the merged one, soldier work that never landed would look deleted by the commander
  land "$CP" c.idx "$c" "$m" copy "$w"
  printf '%s\n' "$branch" > "$GD/warcamp-branch" || die "cannot record the branch"
fi
exit 0
