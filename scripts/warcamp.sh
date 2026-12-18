#!/usr/bin/env bash
# warcamp.sh — push a soldier's work: check its rank against the real diff, push, open the PR.
#
#   warcamp push <dir> --title T --body-file F
#
# Prints `PUSHED <sha> <pr>` and exits 0, or `REFUSED: <reason>` / `FAILED: <step>` and exits 1.
# Exit 2 is a usage error. Needs git, gh and jq. Every try, allowed or not, is logged to the
# dispatch log. Hooks are off for every git command: a soldier can edit hook files.
# Ranks: ${WARCAMP_HOME:-~/.warcamp}/<project>/<soldier>/rank = rookie (default) | private | sergeant | lieutenant.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"
. "$SCRIPT_DIR/automerge-cfg.sh"

usage() { echo "usage: warcamp push <dir> --title T --body-file F" >&2; exit 2; }
[ "${1:-}" = push ] || usage; shift
DIR=""; TITLE=""; BODYF=""
while [ $# -gt 0 ]; do
  case "$1" in
    --title) [ $# -ge 2 ] || usage; TITLE="$2"; shift 2 ;;
    --body-file) [ $# -ge 2 ] || usage; BODYF="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$DIR" ] || usage; DIR="$1"; shift ;;
  esac
done
[ -d "$DIR" ] && [ -n "$TITLE" ] && [ -r "$BODYF" ] || usage
for t in git gh jq; do command -v "$t" >/dev/null 2>&1 || { echo "warcamp: $t is required" >&2; exit 2; }; done
DIR="$(cd "$DIR" && pwd -P)"; BODYF="$(realpath "$BODYF")"
ROOT="$(charles_run_root "$DIR")" || exit 2

GITENV=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE GIT_TERMINAL_PROMPT=0)
g() { "${GITENV[@]}" git -c core.hooksPath=/dev/null -C "$DIR" "$@"; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

SOLDIERS=(); RANK=""; SHA=""; BRANCH=""; PR=""
finish() { # finish ACTION REASON: log the try, say it, exit
  local rc=1 ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  case "$1" in pushed) echo "PUSHED $SHA $PR"; rc=0 ;; refused) echo "REFUSED: $2" ;; *) echo "FAILED: $2" ;; esac
  mkdir -p "$DIR/.charles" 2>/dev/null
  jq -nc --arg ts "$ts" --arg action "$1" --arg rank "$RANK" --arg head "$SHA" --arg branch "$BRANCH" --arg pr "$PR" --arg reason "${2:-}" \
    '{ts:$ts,event:"warcamp",action:$action,soldiers:$ARGS.positional,rank:$rank,head:$head,branch:$branch,pr:$pr,reason:$reason}' \
    --args ${SOLDIERS[@]+"${SOLDIERS[@]}"} | charles_append_receipt "$DIR" "$DIR/.charles/dispatches.jsonl" 2>/dev/null
  exit "$rc"
}
refuse() { finish refused "$1"; }

# ---- the open run and its soldiers ----------------------------------------------------------
# the run is the open one whose soldier lanes ran in DIR, so another run's review can't cover this tree
LOG="$ROOT/.charles/dispatches.jsonl"; RUN=""; open=0; n=0
for d in "$ROOT"/.charles/runs/*/; do
  [ -f "$d/RUN.md" ] && ! grep -q '^## Outcome' "$d/RUN.md" || continue
  open=1; id="$(basename "$d")"
  jq -rR --arg r "$id" --arg d "$DIR" 'fromjson? | select(type == "object" and .event == "end" and .rc == 0 and .flow_run_id == $r and .dir == $d) | .soldier // empty' "$LOG" 2>/dev/null | grep -q . || continue
  n=$((n+1)); RUN="$id"
done
[ "$open" -eq 1 ] || refuse "no open run"
[ "$n" -gt 0 ] || refuse "no soldier lane of an open run ran in $DIR"
[ "$n" -eq 1 ] || refuse "several open runs have soldier lanes in $DIR"
RUNMD="$ROOT/.charles/runs/$RUN/RUN.md"
mapfile -t SOLDIERS < <(jq -rR --arg r "$RUN" 'fromjson? | select(type == "object" and .event == "end" and .lane == "implement" and .rc == 0 and .flow_run_id == $r) | .soldier // empty' "$LOG" 2>/dev/null | sort -u)

# ---- the tree, the branch, the default branch -------------------------------------------------
[ -z "$(g status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] || refuse "the tree is not clean: commit first"
BRANCH="$(g symbolic-ref -q --short HEAD)" || refuse "HEAD is detached"
SHA="$(g rev-parse --verify -q HEAD)" || refuse "no commit on HEAD"   # the one sha checked and pushed
DEF="$(g ls-remote --symref origin HEAD 2>/dev/null | awk -F'\t' '$1 ~ /^ref: refs\/heads\// { sub(/^ref: refs\/heads\//, "", $1); print $1; exit }')"
[ -n "$DEF" ] || refuse "cannot tell the default branch of origin"
g fetch -q origin "refs/heads/$DEF" 2>/dev/null || refuse "cannot fetch origin"
BASE="$(g rev-parse --verify -q 'FETCH_HEAD^{commit}')" || refuse "cannot fetch origin"
[ "$BRANCH" != "$DEF" ] || refuse "HEAD is on the default branch ($DEF)"

# ---- the review (shared reading with ship.sh), then no soldier work after it -------------------
why="$(charles_review_passed "$RUNMD" "$ROOT" "$RUN")" || refuse "$why"
# by position in the append-only log, not by timestamp; anything but a clear "false" refuses
late="$(jq -nR --arg r "$RUN" '[inputs | fromjson? | select(type == "object" and .flow_run_id == $r)] as $L
  | ($L | map(.event == "start" and .lane == "review") | rindex(true)) as $s
  | $s == null or any($L[$s + 1:][]; .event == "end" and .rc == 0 and (.soldier // "") != "")' "$LOG" 2>/dev/null)"
[ "$late" = false ] || refuse "a soldier lane ended after the last review started: review again"

# ---- rank ---------------------------------------------------------------------------------------
low=3
for s in "${SOLDIERS[@]}"; do
  r=rookie
  if [[ "$s" =~ ^[a-z][a-z0-9-]*$ ]]; then { read -r r < "$(charles_soldier_dir "$ROOT" "$s")/rank"; } 2>/dev/null || true; r="${r%"${r##*[![:space:]]}"}"; fi
  case "$r" in lieutenant) k=3 ;; sergeant) k=2 ;; private) k=1 ;; *) k=0 ;; esac
  [ "$k" -ge "$low" ] || low=$k
done
names=(rookie private sergeant lieutenant); RANK="${names[$low]}"
case "$RANK" in
  rookie) refuse "rookie may not push" ;;
  private)
    cfg="$(g cat-file blob "$BASE:.charles.toml" 2>/dev/null)" && [ "$(grep -cE '^[[:space:]]*deploy_paths[[:space:]]*=' <<<"$cfg")" -eq 1 ] && am_arr_ok deploy_paths <<<"$cfg" \
      || refuse "private: deploy_paths is not set (or not readable) in .charles.toml on $DEF, so every path is deploying: set it"
    globs="$(am_arr deploy_paths <<<"$cfg")"
    mb="$(g merge-base "$BASE" "$SHA")" || refuse "no merge base with $DEF"
    g diff-tree -r -z --name-only --no-renames --no-ext-diff "$mb" "$SHA" > "$TMP/paths" || refuse "cannot list the changed paths"
    while IFS= read -r -d '' p; do
      if glob_match "$p" <<<$'.github/*\n.charles.toml\n.gitmodules' || glob_match "$p" <<<"$globs"; then
        refuse "private: '${p//[^[:print:]]/?}' is a deploying path"
      fi
    done < "$TMP/paths" ;;
esac

# ---- push exactly the checked sha, then the PR ------------------------------------------------------
g push -q origin "$SHA:refs/heads/$BRANCH" || finish failed "push of $BRANCH failed"
gh_() { (cd "$DIR" && "${GITENV[@]}" gh "$@"); }
PR="$(gh_ pr list --head "$BRANCH" --state open --json url -q '.[0].url // empty')" || finish failed "pushed, but could not list pull requests"
[ -n "$PR" ] || PR="$(gh_ pr create --head "$BRANCH" --base "$DEF" --title "$TITLE" --body-file "$BODYF" | tail -n 1)"
[[ "$PR" == http* ]] || { PR=""; finish failed "pushed, but opening the pull request failed"; }
finish pushed
