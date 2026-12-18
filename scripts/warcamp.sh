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

# ---- the run: the one whose review graded DIR last, so another tree's review can't cover this one ---
LOG="$ROOT/.charles/dispatches.jsonl"
RUN="$(jq -rnR --arg d "$DIR" '[inputs | fromjson? | select(type == "object" and .event == "start" and .lane == "review" and .dir == $d) | .flow_run_id // ""] | last // ""' "$LOG" 2>/dev/null)"
[ -n "$RUN" ] || refuse "no review of $DIR in a run"
RUNMD="$ROOT/.charles/runs/$RUN/RUN.md"
[ -f "$RUNMD" ] && ! grep -q '^## Outcome' "$RUNMD" || refuse "no open run: $RUN, which reviewed $DIR, is closed"

# ---- the tree, the branch, the default branch -------------------------------------------------
[ -z "$(g status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] || refuse "the tree is not clean: commit first"
BRANCH="$(g symbolic-ref -q --short HEAD)" || refuse "HEAD is detached"
SHA="$(g rev-parse --verify -q HEAD)" || refuse "no commit on HEAD"   # the one sha checked and pushed
DEF="$(g ls-remote --symref origin HEAD 2>/dev/null | awk -F'\t' '$1 ~ /^ref: refs\/heads\// { sub(/^ref: refs\/heads\//, "", $1); print $1; exit }')"
[ -n "$DEF" ] || refuse "cannot tell the default branch of origin"
g fetch -q origin "refs/heads/$DEF" 2>/dev/null || refuse "cannot fetch origin"
BASE="$(g rev-parse --verify -q 'FETCH_HEAD^{commit}')" || refuse "cannot fetch origin"
[ "$BRANCH" != "$DEF" ] || refuse "HEAD is on the default branch ($DEF)"

# ---- the review (shared reading with ship.sh), and no soldier work it did not see ---------------
why="$(charles_review_passed "$RUNMD" "$ROOT" "$RUN")" || refuse "$why"
# Soldier work counts from this run, and from any run in this folder or on this branch: the push sends
# every commit on it. By position in the append-only log, not by timestamp. rc 125 and up, or no end at
# all, may have changed the tree (see soldier-lane.sh). A killed lane's end has no branch: its start does.
# shortcut: a reused folder keeps its old soldiers, so a past rookie blocks it; use a fresh worktree per run
facts="$(jq -cnR --arg r "$RUN" --arg d "$DIR" --arg b "$BRANCH" '
  def soldier: (.soldier // "") != "";
  def mine: .flow_run_id == $r or (soldier and (.dir == $d or .branch == $b));
  [inputs | fromjson? | select(type == "object")] as $raw
  | ($raw | map(select(.event == "start" and soldier)) | INDEX(.run)) as $st
  | ($raw | map(if .event == "end" and soldier then ($st[.run // ""] // {}) + . else . end)) as $all
  | ($all | map(select(.event == "end") | .run)) as $ended
  | def dead: .event == "start" and soldier and (.run as $x | any($ended[]; . == $x) | not);
    def worked: dead or (.event == "end" and soldier and ((.rc // 143) | . == 0 or . >= 125));
  ($all | map(select(mine))) as $L
  | ($L | map(.event == "start" and .lane == "review" and .flow_run_id == $r) | rindex(true)) as $i
  | ($L | map(select(worked) | .soldier) | unique) as $S
  | {soldiers: $S, review_head: ($L[$i // 0].head // ""),
     others: ($all | map(select(worked and (mine | not) and (.branch // "") != "") | [.soldier, .branch, .head // ""]) | unique),
     reviews: ($L | map(select(.event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r) | .run) | unique | length),
     why: (if $i == null or $L[$i].dir != $d then "the last review of run \($r) graded another folder: review \($d)"
       elif $L[$i].branch != $b then "the last review graded another branch: review \($b)"
       elif any($L[$i:][]; .event == "end" and .rc == 0 and .run == $L[$i].run) | not then "the last review has not finished: review again"
       elif any($L[]; dead and (.flow_run_id == $r or .dir == $d)) then "a soldier lane is running, or died without an end in the log: start a new run in a new worktree if it is dead"
       elif any($L[$i + 1:][]; worked) then "a soldier lane ended after the last review started: review again"
       elif $S == [] then "no soldier lane in run \($r)"
       else "" end)}' "$LOG" 2>/dev/null)"
[ -n "$facts" ] || refuse "cannot read $LOG"
mapfile -t SOLDIERS < <(jq -r '.soldiers[]' <<<"$facts")
why="$(jq -r .why <<<"$facts")"; [ -z "$why" ] || refuse "$why"
# a finished review nobody recorded may hold findings
[ "$(jq -r .reviews <<<"$facts")" -eq "$(charles_review_count "$RUNMD")" ] || refuse "a finished review is not recorded in run $RUN: record each one"

# A branch cut from a soldier's branch, or one it was merged into, carries that soldier's commits too:
# the two share a commit that is neither on the default branch nor where the soldier started.
# shortcut: needs the soldier's branch to exist; a deleted or renamed one, or a cherry-pick, isn't traced
anc() { g merge-base --is-ancestor "$1" "$2" 2>/dev/null; }
while IFS=$'\t' read -r s b h; do
  tip="$(g rev-parse --verify -q "refs/heads/$b^{commit}")" || continue
  for m in $(g merge-base --all "$tip" "$SHA"); do
    ! anc "$m" "$BASE" && ! anc "$m" "$h" || continue
    anc "$m" "$(jq -r .review_head <<<"$facts")" || refuse "commits from $b ($s) came in after the last review started: review again"
    [[ " ${SOLDIERS[*]} " == *" $s "* ]] || SOLDIERS+=("$s")
  done
done < <(jq -r '.others[] | @tsv' <<<"$facts")

# ---- rank ---------------------------------------------------------------------------------------
low=3; who=""
for s in "${SOLDIERS[@]}"; do
  r=rookie
  if [[ "$s" =~ ^[a-z][a-z0-9-]*$ ]]; then { read -r r < "$(charles_soldier_dir "$ROOT" "$s")/rank"; } 2>/dev/null || true; r="${r%"${r##*[![:space:]]}"}"; fi
  case "$r" in lieutenant) k=3 ;; sergeant) k=2 ;; private) k=1 ;; *) k=0 ;; esac
  [ "$k" -ge "$low" ] || { low=$k; who=" ($s)"; }
done
names=(rookie private sergeant lieutenant); RANK="${names[$low]}"
case "$RANK" in
  rookie) refuse "rookie$who may not push" ;;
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
