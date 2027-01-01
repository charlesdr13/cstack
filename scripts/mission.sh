#!/usr/bin/env bash
# mission.sh — write one machine-readable record of a flow run.
#
#   mission.sh <dir> [--run ID]   -> <run root>/.charles/runs/<id>/mission.json
#
# Derived from disk each time: RUN.md plus the dispatch log. Nothing is guessed; an
# unknown value is null and named in `missing`. Prints one line:
#   mission <id>: complete   |   mission <id>: missing <names>
# The same inputs give a byte-identical file.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"

DIR=""; RUN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --run) [ $# -ge 2 ] && [ -n "$2" ] || { echo "mission.sh: --run requires a run id" >&2; exit 2; }; RUN="$2"; shift 2 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    -*) echo "mission.sh: unknown flag $1" >&2; exit 2 ;;
    *) [ -z "$DIR" ] || { echo "usage: mission.sh <dir> [--run ID]" >&2; exit 2; }; DIR="$1"; shift ;;
  esac
done
[ -d "$DIR" ] || { echo "usage: mission.sh <dir> [--run ID]" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "mission.sh: jq is required" >&2; exit 2; }
ROOT="$(charles_run_root "$DIR")" || exit 2
RUNS="$ROOT/.charles/runs"

if [ -n "$RUN" ]; then
  case "$RUN" in */*|.|..) echo "mission.sh: unknown run id '$RUN'" >&2; exit 2 ;; esac
  d="$RUNS/$RUN"
else
  d="$(ls -1d "$RUNS"/*/ 2>/dev/null | sort | tail -1)"; d="${d%/}"
fi
MD="$d/RUN.md"
[ -n "$d" ] && [ -f "$MD" ] || { echo "mission.sh: no run in $ROOT" >&2; exit 2; }
ID="${d##*/}"

field() { sed -n "s/^- $1: //p" "$MD" | head -1; }
# last fenced block under the last phase named $1 (same reading as ship.sh)
phase_block() {
  awk -v name="$1" '
    /^## Open items/ { exit }
    $0 ~ "^- \\[[^]]*\\] " name { inp=1; fence=0; have=0; blk=""; next }
    /^- \[/ { inp=0 }
    inp && /^  ```/ { if (fence) { fence=0; have=1; last=blk } else { fence=1; blk="" } next }
    inp && fence { blk = (blk == "" ? $0 : blk "\n" $0) }
    END { if (have) print last }' "$MD"
}

state=open
grep -q '^## Outcome' "$MD" && state=closed
grep -q '^## Abandoned$' "$MD" && state=abandoned
reopened="$(grep -c '^## Previous outcome (superseded by reopen' "$MD" || true)"
started="$(field started)"
closed=""; [ "$state" = open ] || closed="$(sed -n 's/^closed: //p' "$MD" | tail -1)"
flow="$(field flow)"; goal="$(field goal)"; spec="$(field spec)"

spec_sha=""; plan_ids=""
if [ -n "$spec" ]; then
  case "$spec" in /*) sp="$spec" ;; *) sp="$ROOT/$spec" ;; esac
  [ -f "$sp" ] && spec_sha="$( (sha256sum "$sp" 2>/dev/null || shasum -a 256 "$sp" 2>/dev/null) | cut -d' ' -f1)"
  # the plan's requirement ids, same grammar as codex-run.sh; Sign-off is proof, not scope
  re="${CHARLES_REQUIREMENT_REGEX#^}"
  [ -f "$sp" ] && plan_ids="$(sed '/^## Sign-off[[:space:]]*$/q' "$sp" \
    | sed -nE "s/^- (\[[ xX]\] )?\*\*(${re%\$})(\*\*|[[:space:]]|[.]([^0-9]|$)).*/\2/p")"
fi

# Lanes, reviews, base and green all come from the log. Times are compared as instants.
# The mirror can log one event twice, so a lane is counted once, by its run id.
LJ="$(jq -nR --arg run "$ID" --arg started "$started" --arg closed "$closed" --arg plan "$plan_ids" '
  def ep: try fromdateiso8601 catch null;
  def dist: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
  [inputs | fromjson? | select(type == "object")] as $L
  | ($started | ep) as $t0 | ($closed | ep) as $t1
  # a soldier lane belongs to the run whose review was the first to grade its folder after it ended, whatever run its line names
  | [$L[] | select(.event == "end" and .lane == "review" and .rc == 0 and .dir and (.flow_run_id // "") != "")] as $V
  | (reduce ($L[] | select(.event == "end" and .lane == "implement" and .soldier)) as $e ({}; .[$e.run | tostring] = $e.ts)) as $T
  | [$L[] | select(.event == "start" and .lane == "implement" and .soldier and ($t1 == null or (.ts | ep) <= $t1))
      | . as $s | (($T[.run | tostring] // .ts) | ep) as $done
      | select([$V[] | select(.dir == $s.dir and (.ts | ep) >= $done)] | min_by(.ts | ep) | .flow_run_id == $run)
      | .run] as $S
  | [$L[] | select((.event == "start" or .event == "end")
      and (.run as $r | if .lane == "implement" and .soldier then $S | index([$r]) else .flow_run_id == $run end))] as $E
  | (reduce $E[] as $e ({o: [], s: {}, e: {}};
      .o |= (if index([$e.run]) then . else . + [$e.run] end)
      | if $e.event == "start" then .s[$e.run] //= $e else .e[$e.run] = $e end)) as $R
  | [$R.o[] as $r | $R.s[$r] | select(.lane == "implement")] as $I
  | [$E[] | .dir] as $dirs
  | {
    # a C13 turn logs no ids: a soldier run with none takes them from its plan
    req: ([$I[] | .req[]?] | if . == [] and any($I[]; .soldier) then ($plan | split("\n")) else . end | dist),
    base: ($I[0].head // null),
    branch: ($I[0].branch // null),
    soldier: ([$I[] | .soldier // empty] | dist | if length == 0 then "plain" else join(",") end),
    lanes: [$R.o[] as $r | $R.s[$r] as $s | $R.e[$r] as $x | {
      run: $r, lane: ($s.lane // $x.lane), model: ($x.model // null),
      start: ($s.ts // null), end: ($x.ts // null),
      minutes: (try ((($x.ts | ep) - ($s.ts | ep)) / 6 | round / 10) catch null),
      rc: ($x.rc // null) }],
    reviews: [$R.o[] as $r | $R.e[$r] | select(.lane == "review" and has("review")) | .review],
    # a review that finished but left no findings: the record must not read as complete
    unread: any($R.o[] as $r | $R.e[$r] | select(.lane == "review" and .rc == 0); has("review") | not),
    # a soldier can run green before the run is opened: its first turn in that folder also opens the window
    green: ([$L[] | select(.event == "green" and ((.dir // "") as $d | $dirs | index([$d]))
        and (.dir as $d | (.ts | ep) as $t | $t != null and $t0 != null and ($t1 == null or $t <= $t1)
          and ($t >= $t0 or any($I[]; .soldier and .dir == $d and ((.ts | ep) as $s | $s != null and $t >= $s)))))] | last // null)
  }' "$ROOT/.charles/dispatches.jsonl" 2>/dev/null)" || LJ=""
[ -n "$LJ" ] || LJ='{"req":null,"base":null,"branch":null,"soldier":"plain","lanes":null,"reviews":null,"unread":false,"green":null}'
branch="$(jq -r '.branch // ""' <<<"$LJ")"

# The last review's proof: "<n> proven, <m> dropped; open: <n>", or the old "...; open: <n>".
proof="$(phase_block review | tail -n 1)"
proven=""; dropped=""; open=""
if [[ "$proof" =~ (^|[^0-9])([0-9]+)\ proven,\ ([0-9]+)\ dropped\;\ open:\ ([0-9]+)[[:space:]]*$ ]]; then
  proven="${BASH_REMATCH[2]}"; dropped="${BASH_REMATCH[3]}"; open="${BASH_REMATCH[4]}"
elif [[ "$proof" =~ (^|\;\ )open:\ ([0-9]+)[[:space:]]*$ ]]; then
  open="${BASH_REMATCH[2]}"
fi

# pr and merge commit: the ship phase when ship.sh merged, else a single PR on the branch.
ship="$(phase_block ship)"
pr="$(sed -n 's/^pr: //p' <<<"$ship" | head -1)"
mc="$(sed -n 's/^merge commit: //p' <<<"$ship" | head -1)"
# ship.sh merges only when GitHub's checks passed on this head; taken before the gh lookup can fill mc
head=""; [ -z "$mc" ] || head="$(sed -n 's/^head: //p' <<<"$ship" | head -1)"
if [ -z "$mc" ]; then
  pr=""
  if [ -n "$branch" ] && [ -n "$started" ] && command -v gh >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
    # a hung or failing gh is just "unknown"
    out="$(cd "$ROOT" && timeout 20 gh pr list --head "$branch" --state all --json url,createdAt,mergeCommit 2>/dev/null)" || out=""
    sel="$(jq -r --arg s "$started" '
      def ep: try fromdateiso8601 catch null;
      [.[] | select((.createdAt | ep) != null and (.createdAt | ep) > ($s | ep))]
      | if length == 1 then .[0] | [.url, (.mergeCommit.oid // "")] | @tsv else empty end' <<<"$out" 2>/dev/null)" || sel=""
    if [ -n "$sel" ]; then pr="${sel%%$'\t'*}"; mc="${sel#*$'\t'}"; fi
  fi
fi

tmp="$d/.mission.json.$$"
jq --arg run "$ID" --arg flow "$flow" --arg goal "$goal" --arg state "$state" \
  --argjson reopened "${reopened:-0}" --arg spec "$spec" --arg sha "$spec_sha" \
  --arg proven "$proven" --arg dropped "$dropped" --arg open "$open" --arg pr "$pr" --arg mc "$mc" --arg head "$head" '
  def s: if . == "" then null else . end;
  def n: if . == "" then null else tonumber end;
  . as $l
  | {run: $run, flow: ($flow | s), goal: ($goal | s), state: $state, reopened: $reopened,
   spec: ($spec | s), spec_sha256: ($sha | s), req: $l.req, base: $l.base, branch: $l.branch, soldier: $l.soldier,
   lanes: $l.lanes, reviews: $l.reviews, proven: ($proven | n), dropped: ($dropped | n), open: ($open | n),
   green: (if $head != "" and ($l.green == null or $l.green.rc != 0) then {event: "green", source: "github", rc: 0, head: $head, pr: ($pr | s)} else $l.green end), pr: ($pr | s), merge_commit: ($mc | s)}
  | . as $o | . + {missing: [$o | to_entries[] | select(.value == null or .value == [] or (.key == "reviews" and $l.unread)) | .key]}' <<<"$LJ" > "$tmp" \
  && mv -f "$tmp" "$d/mission.json" || { rm -f "$tmp"; echo "mission.sh: cannot write $d/mission.json" >&2; exit 1; }

# every review of this repo with its outcomes; run `warcamp-roster.py reviews <dir>` again to see a later revert
if command -v timeout >/dev/null 2>&1; then
  timeout 8 python3 -I "$SCRIPT_DIR/warcamp-roster.py" reviews "$ROOT" >/dev/null
  [ $? -ne 124 ] || echo "mission.sh: the review outcomes were not written: it ran past 8 seconds" >&2
else
  echo "mission.sh: the review outcomes were not written: no timeout command" >&2
fi

miss="$(jq -r '.missing | join(" ")' "$d/mission.json")"
if [ -z "$miss" ]; then echo "mission $ID: complete"; else echo "mission $ID: missing $miss"; fi
