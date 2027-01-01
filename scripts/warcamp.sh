#!/usr/bin/env bash
# warcamp.sh — push a soldier's work: check the review saw it, push, open the PR.
#
#   shipyard push <dir> --title T --body-file F
#   shipyard push <dir> --first [--false-alarm <fingerprint>]...
#                                       (HEAD becomes the default branch of an empty, private GitHub repo;
#                                        gitleaks must pass, no workflow files; no review, no PR)
#   shipyard next [<dir>]                (warcamp-next.sh)
#   shipyard rules [vice]                (rules/commander.md, then the page of this folder's project;
#                                        vice: rules/vice-chat.md alone)
#   shipyard golive ...                  (warcamp-golive.sh)
#   shipyard show | rank | recruit | page | ship ... (warcamp-roster.py)
#   shipyard inspector <project> [<name>|off]  (warcamp-roster.py)
#   shipyard reflect ...                 (warcamp-reflect.py)
#   shipyard block <project> on|off      (warcamp-block.py)
#   shipyard vice <project> | --brainstorm ... (warcamp-vice.py)
#   shipyard queue | handout ...         (warcamp-handout.py)
#   shipyard card <id> [<dir>]           (warcamp-card.py)
#   shipyard mover compare [<dir>]       (warcamp-mover.py)
#   shipyard idle [on|off|pass]          (warcamp-idle.py)
#   shipyard sweep [--dry-run]           (warcamp-sweep.py)
#
# Prints `PUSHED <sha> <pr>` (--first: the repo url) and exits 0, or `REFUSED: <reason>` / `FAILED: <step>` and exits 1.
# Exit 2 is a usage error. Needs git, gh and jq (--first: also gitleaks). Every try, allowed or not, is logged to the
# dispatch log. Hooks are off for every git command: a soldier can edit hook files.
# Ranks: ${WARCAMP_HOME:-~/.warcamp}/<project>/<soldier>/rank = rookie (default) | private | sergeant | lieutenant.
# A rank is logged with the push; it stops nothing.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"

usage() { echo "usage: shipyard push <dir> --title T --body-file F|--first [--false-alarm <fingerprint>]... | next [<dir>] | rules [vice] | golive ... | show | rank | recruit | page <project> [--file F] | ship <name> <repo dir>... | inspector <project> [<name>|off] | reflect <project> [<run>] | reflect --undo <project>/<soldier> | queue <dir> --file F|--drop <id> | card <id> [<dir>] | mover compare [<dir>] | handout [--replay] | idle [on|off|pass] | sweep [--dry-run] | block <project> on|off | vice <project> [on|off|undo <id>|test] | vice --brainstorm [<dir>]" >&2; exit 2; }
case "${1:-}" in
  show|rank|recruit|page|ship|inspector) exec python3 -I "$SCRIPT_DIR/warcamp-roster.py" "$@" ;;
  reflect) shift; exec python3 -I "$SCRIPT_DIR/warcamp-reflect.py" "$@" ;;
  mover) shift; exec python3 -I "$SCRIPT_DIR/warcamp-mover.py" "$@" ;;
  idle) shift; exec python3 -I "$SCRIPT_DIR/warcamp-idle.py" "$@" ;;
  sweep) shift; exec python3 -I "$SCRIPT_DIR/warcamp-sweep.py" "$@" ;;
  block) exec python3 -I "$SCRIPT_DIR/warcamp-block.py" "$@" ;;
  vice) exec python3 -I "$SCRIPT_DIR/warcamp-vice.py" "$@" ;;
  queue|handout) exec python3 -I "$SCRIPT_DIR/warcamp-handout.py" "$@" ;;
  card) [ $# -eq 2 ] || [ $# -eq 3 ] || usage; exec python3 -I "$SCRIPT_DIR/warcamp-card.py" show "${3:-.}" "$2" ;;
  next|golive) sub="$1"; shift; exec bash "$SCRIPT_DIR/warcamp-$sub.sh" "$@" ;;
  rules)
    case "$#:${2:-}" in 1:) f=commander ;; 2:vice) f=vice-chat ;; *) usage ;; esac
    f="$SCRIPT_DIR/../rules/$f.md"
    v="$(jq -r .version "$SCRIPT_DIR/../.claude-plugin/plugin.json" 2>/dev/null)" && [ -r "$f" ] \
      || { echo "Rules unreadable: no $f or plugin version"; exit 1; }
    sha="$(sha256sum < "$f")"
    printf 'Rules %s %s\n' "$v" "${sha:0:8}"; cat "$f" || exit 1
    [ $# -eq 2 ] || python3 -I "$SCRIPT_DIR/warcamp-roster.py" here 2>/dev/null; exit 0 ;;
esac
[ "${1:-}" = push ] || usage; shift
DIR=""; TITLE=""; BODYF=""; FIRST=""; PRTEXT=""; ALARMS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --title) [ $# -ge 2 ] || usage; TITLE="$2"; PRTEXT=1; shift 2 ;;
    --body-file) [ $# -ge 2 ] || usage; BODYF="$2"; PRTEXT=1; shift 2 ;;
    --first) FIRST=1; shift ;;
    --false-alarm) [ $# -ge 2 ] && [ -n "$2" ] || usage; ALARMS+=("$2"); shift 2 ;;
    -*) usage ;;
    *) [ -z "$DIR" ] || usage; DIR="$1"; shift ;;
  esac
done
[ -d "$DIR" ] || usage
[ -n "$FIRST" ] || [ "${#ALARMS[@]}" -eq 0 ] || usage
if [ -n "$FIRST" ]; then [ -z "$PRTEXT" ] || usage; else [ -n "$TITLE" ] && [ -r "$BODYF" ] || usage; fi
for t in git gh jq; do command -v "$t" >/dev/null 2>&1 || { echo "shipyard: $t is required" >&2; exit 2; }; done
DIR="$(cd "$DIR" && pwd -P)"; [ -n "$FIRST" ] || BODYF="$(realpath "$BODYF")"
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
  [ "$1" != pushed ] || charles_handout
  exit "$rc"
}
refuse() { finish refused "$1"; }
gh_() { (cd "$DIR" && "${GITENV[@]}" gh "$@"); }

# ---- --first: the first upload to an empty private repo; there is nothing to review it against -------
if [ -n "$FIRST" ]; then
  GITENV=(env -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS "${GITENV[@]:1}" GIT_NO_REPLACE_OBJECTS=1)
  [ -z "$(g status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] || refuse "the tree is not clean: commit first"
  SHA="$(g rev-parse --verify -q HEAD)" || refuse "no commit on HEAD"
  mapfile -t urls < <(g config --get-all remote.origin.pushurl)
  [ "${#urls[@]}" -gt 0 ] || mapfile -t urls < <(g config --get-all remote.origin.url)
  [ "${#urls[@]}" -eq 1 ] && [[ "${urls[0]}" =~ ^(https://github\.com/|ssh://git@github\.com/|git@github\.com:)([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)$ ]] \
    || refuse "origin's push address is not exactly one GitHub address"
  URL="${urls[0]}"; slug="${BASH_REMATCH[2]}/${BASH_REMATCH[3]%.git}"
  # Scan and push from an empty repo that only borrows the objects: no config, attribute, graft or ignore file
  # of the real one can hide a file or redirect the push. A set pushurl also switches pushInsteadOf off.
  C="$TMP/clean.git"; c() { "${GITENV[@]}" git -c core.hooksPath=/dev/null -C "$C" "$@"; }
  { "${GITENV[@]}" git init -q --bare --template= "$C" && g rev-parse --path-format=absolute --git-path objects > "$C/objects/info/alternates" \
    && c config remote.up.url "$URL" && c config remote.up.pushurl "$URL"; } || refuse "cannot make a clean repo to scan"
  c rev-list --objects "$SHA" >/dev/null 2>&1 || refuse "the whole history is not here (a shallow or partial clone?)"
  refs="$(c ls-remote up 2>/dev/null)" || refuse "cannot read origin"
  [ -z "$refs" ] || refuse "origin is not empty: --first is only for a repo without any branch or tag"
  info="$(gh_ api --hostname github.com "repos/$slug" 2>/dev/null)" || refuse "cannot ask GitHub about $slug"
  [ "$(jq -r .visibility <<<"$info" 2>/dev/null)" = private ] || refuse "GitHub does not say $slug is private"
  DEF="$(jq -r '.default_branch // empty' <<<"$info")"
  { [ -n "$DEF" ] && g check-ref-format "refs/heads/$DEF"; } || refuse "GitHub reports no default branch for $slug"
  BRANCH="$DEF"
  wf="$(g ls-tree -r --full-tree --name-only "$SHA" -- .github/workflows)" || refuse "cannot list the files of HEAD"
  [ -z "$wf" ] || refuse "HEAD holds .github/workflows, which would run unreviewed: add it in the next, reviewed push"

  command -v gitleaks >/dev/null 2>&1 || refuse "gitleaks is not installed"
  mkdir "$TMP/ign"; ign="$TMP/ign/.gitleaksignore"; : > "$ign"
  [ -z "$(c ls-tree "$SHA" -- .gitleaksignore)" ] || c cat-file blob "$SHA:.gitleaksignore" > "$ign" || refuse "cannot read .gitleaksignore"
  cleared="$(grep -avE '^[[:space:]]*(#|$)' "$ign")"
  # without the commit, an entry clears that line in every commit
  [ -z "$cleared" ] || ! grep -qavE '^[0-9a-f]{40}:.+:[^:]+:[0-9]+$' <<<"$cleared" || refuse ".gitleaksignore may hold only exact fingerprints: <commit>:<file>:<rule>:<line>"
  printf '[extend]\nuseDefault = true\n' > "$TMP/rules.toml"
  leaks() { # leaks SAID COMMAND ARG...: sets n; a scan that broke still says "no leaks found" and exits 0
    local said="$1" cmd="$2" rc; shift 2
    "${GITENV[@]}" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null gitleaks "$cmd" "$@" -c "$TMP/rules.toml" -i "$TMP/ign" \
      --ignore-gitleaks-allow --redact --no-banner --no-color -l info -f json -r "$TMP/leaks.json" > "$TMP/scan" 2>&1; rc=$?
    n="$(jq 'if type == "array" then length else error("not a list") end' "$TMP/leaks.json" 2>/dev/null)" && [ -n "$n" ] \
      && ! grep -qE '(^| )ERR ' "$TMP/scan" && grep -qE "(^| )$said" "$TMP/scan" && { [ "$rc" -eq 0 ] || [ "$n" -gt 0 ]; } \
      || refuse "the gitleaks scan broke: nothing is proven"
  }
  # -m: merge commits; --text: the user's own attributes file cannot hide text either
  leaks '[1-9][0-9]* commits scanned' git "$C" --log-opts="-m --root --text $SHA"
  # jq compares whole strings; -j with a space each, so even an empty fingerprint counts as open
  unknown="$(jq -j '($ARGS.positional - [.[].Fingerprint])[] | "\(.) "' --args -- ${ALARMS[@]+"${ALARMS[@]}"} < "$TMP/leaks.json")" || refuse "cannot read the gitleaks report"
  [ -z "$unknown" ] || refuse "--false-alarm names what this scan does not report: ${unknown% }"
  fps="$(jq -j '([.[].Fingerprint] | unique - $ARGS.positional)[] | "\(.) "' --args -- ${ALARMS[@]+"${ALARMS[@]}"} < "$TMP/leaks.json")" || refuse "cannot read the gitleaks report"
  # "at", no colon: chat apps blank out what follows "secrets:", and the captain must copy it
  [ -z "$fps" ] || refuse "gitleaks found secrets at ${fps}(remove them from history; once the checker proves one false, add --false-alarm <fingerprint>)"
  c log --format=%B "$SHA" > "$TMP/messages" || refuse "cannot read the commit messages"
  leaks 'scanned ~[1-9]' stdin < "$TMP/messages"
  [ "$n" -eq 0 ] || refuse "gitleaks found a secret in a commit message: reword it"
  cleared="$(printf '%s\n' "$cleared" ${ALARMS[@]+"${ALARMS[@]}"} | grep . | tr '\n' ' ')"; cleared="${cleared% }"

  c push -q --no-follow-tags --no-recurse-submodules up "$SHA:refs/heads/$DEF" || finish failed "push of $DEF failed"
  { g fetch -q origin 2>/dev/null && g remote set-head origin "$DEF" >/dev/null 2>&1; } || echo "shipyard: pushed, but could not fetch origin or set origin/HEAD" >&2
  PR="https://github.com/$slug"
  [ -z "$cleared" ] || echo "cleared as false alarm: $cleared"
  finish pushed "${cleared:+cleared: $cleared}"
fi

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
if [ -z "$DEF" ]; then
  refs="$(g ls-remote origin 2>/dev/null)" && [ -z "$refs" ] && refuse "origin is empty: upload the first commit with shipyard push <dir> --first"
  refuse "cannot tell the default branch of origin"
fi
g fetch -q origin "refs/heads/$DEF" 2>/dev/null || refuse "cannot fetch origin"
BASE="$(g rev-parse --verify -q 'FETCH_HEAD^{commit}')" || refuse "cannot fetch origin"
[ "$BRANCH" != "$DEF" ] || refuse "HEAD is on the default branch ($DEF)"

# ---- the review (shared reading with ship.sh), and no soldier work it did not see ---------------
why="$(charles_review_passed "$RUNMD" "$ROOT" "$RUN")" || refuse "$why"
# Soldier work counts from this run and from any run in this folder; other folders come in below, by commit.
# By position in the append-only log, not by timestamp. rc 125 and up, or no end at all, may have changed
# the tree (see soldier-lane.sh).
# shortcut: a reused folder keeps its old soldiers in the record; use a fresh worktree per run
facts="$(jq -cnR --arg r "$RUN" --arg d "$DIR" --arg b "$BRANCH" '
  def soldier: (.soldier // "") != "";
  [inputs | fromjson? | select(type == "object")] as $all
  | ($all | map(select(.event == "end") | .run)) as $ended
  | def dead: .event == "start" and soldier and (.run as $x | any($ended[]; . == $x) | not);
    def worked: dead or (.event == "end" and soldier and ((.rc // 143) | . == 0 or . >= 125));
  ($all | map(select(.flow_run_id == $r or (soldier and .dir == $d)))) as $L
  | ($L | map(.event == "start" and .lane == "review" and .flow_run_id == $r) | rindex(true)) as $i
  | {soldiers: ($L | map(select(worked) | .soldier) | unique),
     worked: ($all | map(select(worked) | [.soldier, .dir]) | unique),
     dirs: ($all | map(.dir // empty) | unique), review_head: ($L[$i // 0].head // ""), review_at: ($L[$i // 0].ts | fromdateiso8601? // 9e15),
     reviews: ($L | map(select(.event == "end" and .lane == "review" and .rc == 0 and .flow_run_id == $r) | .run) | unique | length),
     why: (if $i == null or $L[$i].dir != $d then "the last review of run \($r) graded another folder: review \($d)"
       elif $L[$i].branch != $b then "the last review graded another branch: review \($b)"
       elif any($L[$i:][]; .event == "end" and .rc == 0 and .run == $L[$i].run) | not then "the last review has not finished: review again"
       elif any($L[]; dead and (.flow_run_id == $r or .dir == $d)) then "a soldier lane is running, or died without an end in the log: start a new run in a new worktree if it is dead"
       elif any($L[$i + 1:][]; worked) then "a soldier lane ended after the last review started: review again"
       else "" end)}' "$LOG" 2>/dev/null)"
[ -n "$facts" ] || refuse "cannot read $LOG"
mapfile -t SOLDIERS < <(jq -r '.soldiers[]' <<<"$facts")
why="$(jq -r .why <<<"$facts")"; [ -z "$why" ] || refuse "$why"
# a finished review nobody recorded may hold findings
[ "$(jq -r .reviews <<<"$facts")" -eq "$(charles_review_count "$RUNMD")" ] || refuse "a finished review is not recorded in run $RUN: record each one"

# ---- who made each commit this push sends, and did the review see it -------------------------------
# Each worktree's HEAD log says what was committed in it, so a commit leads to a folder and its soldiers,
# whatever happened to the branches since. Only entries that make new work count: a rebase, cherry-pick or
# fast-forward brings in commits made elsewhere.
# shortcut: a moved folder is refused below until a lane is logged at its new path; don't move a soldier's folder
# shortcut: work copied as files (merge --squash, reset --soft, a patch) counts as made where it was committed
while IFS= read -r w; do
  f="$(g -C "$w" rev-parse --path-format=absolute --git-path logs/HEAD 2>/dev/null)" && [ -r "$f" ] || continue
  W="$w" awk -F'\t' '$2 ~ /^(commit( \((initial|amend|merge)\))?|revert): / || $2 !~ /^pull( .*)? \((pick|reword|edit|squash|fixup|merge|continue)\): / && $2 ~ /^(merge|pull)( .*)?: (Merge made by the .* strategy\.|In-index merge)$/ {
    n = split($1, a, " "); print a[2] "\t" a[n-1] "\t" ($2 ~ /^commit \(amend\)/ ? a[1] : "") "\t" ENVIRON["W"] }' "$f"
done < <(g worktree list --porcelain | sed -n 's/^worktree //p') > "$TMP/made"
# commits the remote branch already has are not sent by this push
SENT=""; ! g fetch -q origin "refs/heads/$BRANCH" 2>/dev/null || SENT="$(g rev-parse --verify -q 'FETCH_HEAD^{commit}')"
RH="$(jq -r .review_head <<<"$facts")"
g rev-list "$SHA" "^$BASE" ${SENT:+"^$SENT"} > "$TMP/out" || refuse "cannot list the commits"
{ [ -n "$RH" ] && g rev-list "$RH" "^$BASE" > "$TMP/seen" 2>/dev/null; } || : > "$TMP/seen"
# any other commit is fine only as a fix made in this folder after the review started; an amend, only of such work
D="$DIR" AT="$(jq -r .review_at <<<"$facts")" awk -F'\t' '
  function follow(c,  i) { if (c in done) return; done[c]
    if (!(c in n)) { print "unknown\t" c; return }
    for (i = 1; i <= n[c]; i++) { print "folder\t" dir[c, i]; if (from[c, i] != "") follow(from[c, i]) } }
  function ok(c,  i) { if (c in seen) return 1; if (c in vis) return 0; vis[c]
    for (i = 1; i <= n[c]; i++) if (dir[c, i] == ENVIRON["D"] && at[c, i] + 0 >= ENVIRON["AT"] + 0 && (from[c, i] == "" || ok(from[c, i]))) return 1
    return 0 }
  FILENAME == ARGV[1] { i = ++n[$1]; at[$1, i] = $2; from[$1, i] = $3; dir[$1, i] = $4; next }
  FILENAME == ARGV[2] { seen[$1]; next }
  { follow($1); delete vis; if (!ok($1)) print "late\t" $1 }' "$TMP/made" "$TMP/seen" "$TMP/out" | sort -u > "$TMP/trace" || refuse "cannot trace the commits"
c="$(awk -F'\t' '$1 == "unknown" { print substr($2, 1, 12); exit }' "$TMP/trace")"
[ -z "$c" ] || refuse "cannot tell who made commit $c: it was rebased or cherry-picked, or its folder is gone. Undo that (git reflog) and use git merge"
mapfile -t dirs < <(jq -r '.dirs[]' <<<"$facts"); realpath -m -- "${dirs[@]}" > "$TMP/dirs"
c="$(awk -F'\t' '$1 == "folder" { print $2 }' "$TMP/trace" | grep -vxFf "$TMP/dirs" | head -1)"
[ -z "$c" ] || refuse "no lane ever ran in $c, where part of this was committed: if the folder was moved, move it back; if not, review it there first"
c="$(awk -F'\t' '$1 == "late" { print substr($2, 1, 12); exit }' "$TMP/trace")"
[ -z "$c" ] || refuse "commit $c came in after the last review started: review again"
while IFS=$'\t' read -r s w; do
  grep -qxF "folder"$'\t'"$(realpath -m -- "$w")" "$TMP/trace" && [[ " ${SOLDIERS[*]-} " != *" $s "* ]] && SOLDIERS+=("$s")
done < <(jq -r '.worked[] | @tsv' <<<"$facts")
[ "${#SOLDIERS[@]}" -gt 0 ] || refuse "no soldier made this work (run $RUN)"

# ---- rank: the lowest one, for the record ------------------------------------------------------
low=4
for s in "${SOLDIERS[@]}"; do
  r=rookie
  if [[ "$s" =~ ^[a-z][a-z0-9-]*$ ]]; then { read -r r < "$(charles_soldier_dir "$ROOT" "$s")/rank"; } 2>/dev/null || true; r="${r%"${r##*[![:space:]]}"}"; fi
  case "$r" in "first mate") k=4 ;; lieutenant) k=3 ;; sergeant) k=2 ;; private) k=1 ;; *) k=0 ;; esac
  [ "$k" -ge "$low" ] || low=$k
done
names=(rookie private sergeant lieutenant "first mate"); RANK="${names[$low]}"

# ---- push exactly the checked sha, then the PR ------------------------------------------------------
g push -q origin "$SHA:refs/heads/$BRANCH" || finish failed "push of $BRANCH failed"
PR="$(gh_ pr list --head "$BRANCH" --state open --json url -q '.[0].url // empty')" || finish failed "pushed, but could not list pull requests"
[ -n "$PR" ] || PR="$(gh_ pr create --head "$BRANCH" --base "$DEF" --title "$TITLE" --body-file "$BODYF" | tail -n 1)"
[[ "$PR" == http* ]] || { PR=""; finish failed "pushed, but opening the pull request failed"; }
finish pushed
