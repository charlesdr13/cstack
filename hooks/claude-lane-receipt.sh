#!/usr/bin/env bash
# claude-lane-receipt.sh — PostToolUse on Agent|Task, and SubagentStop.
#
# codex-run.sh's engine=claude hand-off logs a "start" event and exits before
# any work happens (see spawn_claude_lane / run_review in codex-run.sh) — the
# work happens in a spawned plugin subagent instead. Reaching PostToolUse means
# that subagent returned, so this is the only place its "end" event can be
# written: append it, matching log_dispatch's schema, so verify-receipt.sh,
# flow-status.sh and lane-status.sh keep working unchanged.
#
# Matched by SUFFIX, not exact name: plugin agents spawn namespaced
# (cstack:claude-explorer).
#
# rc is always 0 here: PostToolUse firing means the tool call itself completed,
# not that the lane's own work succeeded — that judgment is the review's job.
# A spawn that never completes (killed, crashed) leaves a start with no end;
# verify-receipt.sh reports that as exit 3, which is the documented outcome.
#
# Contract: JSON on stdout, exit 0. Silence = no opinion.

set -euo pipefail

payload="$(cat)"
command -v jq >/dev/null || exit 0
. "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/../scripts/run-common.sh" || exit 0

# Two ways in. PostToolUse on a foreground Agent call means the subagent
# returned. A background call (run_in_background, or one the harness
# backgrounds on its own) returns at LAUNCH with tool_response.isAsync, which
# is too early: the end would be a lie and the reviewer's box would vanish
# before it is read. Those are skipped here and caught by SubagentStop, which
# fires on real completion and carries the prompt as the first user message
# in agent_transcript_path. The end-event dedupe below makes firing both safe.
if [ "$(jq -r '.hook_event_name // empty' <<<"$payload")" = "SubagentStop" ]; then
  sub="$(jq -r '.agent_type // empty' <<<"$payload")"
  transcript="$(jq -r '.agent_transcript_path // empty' <<<"$payload")"
  [ -f "$transcript" ] || exit 0
  # Line by line, so a torn line costs only itself; any message record but the agent's
  # own may carry the prompt, because a transcript that lost its head keeps it only in a
  # blob record. Text parts only: a tool result can quote another lane's headers.
  # First match in file order wins. -c keeps a multi-line prompt on one line.
  prompt="$(jq -cR 'fromjson? | select(type == "object" and .type != "assistant") | .message | objects
        | select(.role != "assistant") | .content
        | if type == "array" then (map(objects | select(.type == "text") | .text | strings) | join("\n")) else strings end
        | select(test("(^|\n)charles-run: "))' \
      "$transcript" 2>/dev/null | head -1 | jq -r '.' 2>/dev/null)" || true
  final="$(jq -r '.last_assistant_message // empty' <<<"$payload" 2>/dev/null)" || true
  if [ -z "$final" ]; then
    final="$(jq -cR 'fromjson? | select(.type == "assistant") | .message.content
          | if type == "string" then . else (map(select(.type == "text") | .text) | join("\n")) end
          | select(length > 0)' "$transcript" 2>/dev/null | tail -1 | jq -r '.' 2>/dev/null)" || true
  fi
else
  tool="$(jq -r '.tool_name // empty' <<<"$payload")"
  case "$tool" in Agent|Task) ;; *) exit 0 ;; esac
  sub="$(jq -r '.tool_input.subagent_type // empty' <<<"$payload")"
  prompt="$(jq -r '.tool_input.prompt // empty' <<<"$payload")"
  final="$(jq -r '.tool_response | if type == "string" then .
        elif (.content | type) == "array" then (.content | map(.text? // empty) | join("\n"))
        elif (.content | type) == "string" then .content else empty end' <<<"$payload" 2>/dev/null)" || true
fi

lane="" model=""
case "$sub" in
  *claude-explorer)    lane=explore;   model=haiku ;;
  *claude-implementer) lane=implement; model=sonnet ;;
  *claude-reviewer)    lane=review;    model=opus ;;
  *) exit 0 ;;
esac
# omp's bridge (hooks/pre/charles.ts) runs these agents on other providers and
# names the model that actually ran.
model="${CHARLES_LANE_MODEL:-$model}"

# Told to whoever spawned the reviewer, also at a background launch: the review is recorded once, so it is too late afterwards.
if [ "$lane" = "review" ] && [ "$(jq -r '.hook_event_name // empty' <<<"$payload")" != "SubagentStop" ] && grep -q '^charles-run: ' <<<"$prompt"; then
  jq -nc '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:"When you record this review with run-state.sh phase, add to the proof, above the count line, one line for each Critical and Required finding: \"finding <n>: proven\" or \"finding <n>: wrong\", <n> counted from 1 in the json list of the report."}}'
fi
[ "$(jq -r '.tool_response.isAsync // false' <<<"$payload" 2>/dev/null)" != "true" ] || exit 0

# The reviewer's box is scratch: delete it whether or not a receipt follows.
seen=""
if [ "$lane" = "review" ]; then
  # Only ever a charles-review.* dir directly under the temp root: the prompt
  # passes through the orchestrator, so its path is not trusted on its own.
  box="$(sed -n 's/^charles-box: //p' <<<"$prompt" | head -1)"
  box="$(realpath -m "$box" 2>/dev/null || true)"
  tmp="$(realpath -m "${TMPDIR:-/tmp}")"
  case "$box" in "$tmp"/charles-review.*/*|"$tmp"/charles-review.*/) box="" ;; esac
  case "$box" in "$tmp"/charles-review.*) if [ -f "$box/.charles-review-box" ]; then
    # what the reviewer was shown, read before it goes: a later round is compared with it
    seen="$(python3 -I "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/../scripts/warcamp-roster.py" seen <"$box/changes.diff" 2>/dev/null)" || seen=""
    rm -rf "$box"
  fi ;; esac
fi

run_id="$(sed -n 's/^charles-run: //p' <<<"$prompt" | head -1)"
dir="$(sed -n 's/^charles-dir: //p' <<<"$prompt" | head -1)"
[ -n "$run_id" ] && [ -n "$dir" ] || exit 0

log="$dir/.charles/dispatches.jsonl"
[ -s "$log" ] || exit 0

# Already logged? PostToolUse should fire once per call, but do not double-append.
# Every read below is -R fromjson?: one torn line must not hide the records after it.
if jq -eR --arg r "$run_id" \
     'fromjson? | select(.event == "end" and .run == $r and .engine == "claude")' \
     "$log" >/dev/null 2>&1; then
  exit 0
fi

start_record="$(jq -cR --arg r "$run_id" --arg l "$lane" \
  'fromjson? | select(.event == "start" and .run == $r and .lane == $l)' "$log" 2>/dev/null | tail -1)"
[ -n "$start_record" ] || exit 0

# omp's bridge passes rc 130 for a lane that shut down without its final yield.
rc="${CHARLES_LANE_RC:-0}"
case "$rc" in ""|*[!0-9]*) rc=0 ;; esac
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# A review lane's last fenced json block, checked against the reviewer's contract.
# The text is untrusted: it only ever goes through jq on stdin, and a bad block
# just means no `review` field, never a lost end event.
review=""
if [ "$lane" = "review" ] && [ -n "$final" ]; then
  review="$(printf '%s' "$final" | jq -Rsc '
    [scan("(?:^|\\n)```json[ \\t]*\\r?\\n([\\s\\S]*?)\\n```[ \\t]*\\r?(?:\\n|$)")] as $closed
    # a block cut off before its end must not leave an earlier one to speak for it
    | select([scan("(?:^|\\n)```json[ \\t]*\\r?(?=\\n|$)")] | length == ($closed | length))
    | $closed | last | .[0] | fromjson
    | select(type == "object" and (.verdict | IN("SATISFIES PLAN", "GAPS FOUND", "CANNOT TELL"))
        and (.findings | type == "array")
        and all(.findings[]; type == "object" and (.severity | IN("Critical", "Required", "Nit"))
          and all(.title, .file, .repro; . == null or type == "string")
          and (.line | type | IN("null", "number", "string"))))
    | {verdict, findings: [.findings[] | {severity, title, file, repro} + (if has("line") then {line} else {} end)]}' 2>/dev/null)" || review=""
fi
# On stdin, not --argjson: one argument over 128 KB would stop jq and lose the event.
end_record="$(printf '%s\n' "$start_record" "${review:-null}" "${seen:-null}" | jq -nc --arg ts "$now" --arg model "$model" --argjson rc "$rc" \
  'input as $start | input as $review | input as $seen | $start | .ts = $ts | .event = "end" | .engine = "claude" | .model = $model | .rc = $rc
   | if $seen == null then . else .seen = $seen end
   | if $review == null then . else .review = $review end' 2>/dev/null)" || exit 0
# The whole report, kept once per run; a failure is said on stderr and changes nothing else.
if [ "$lane" = "review" ]; then
  printf '%s\n' "$end_record" "${review:-null}" "$(printf '%s' "$final" | jq -Rsc .)" \
    | jq -nc 'input as $e | input as $r | input as $text
        | $e | {kind: "review", run, flow_run_id, commit: .head, lane, engine, model, rc, text: $text,
          findings: (if $r == null then null else [$r.findings[] | {severity, title, file, line, repro}] end),
          reviewer: ($e.inspector // "plain reviewer")}' \
    | charles_save_record "$dir" || true
fi
charles_append_line "$log" <<<"$end_record" 2>/dev/null || exit 0

# In a linked worktree codex-run mirrored the start to the main checkout's log
# (charles_append_receipt); mirror the end too, or close in the main checkout reports
# an orphan once the worktree is gone.
g=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$dir")
common="$("${g[@]}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || exit 0
gitdir="$("${g[@]}" rev-parse --path-format=absolute --git-dir 2>/dev/null)" || exit 0
[ "$gitdir" != "$common" ] && [ "$(basename "$common")" = ".git" ] || exit 0
main="$(dirname "$common")/.charles/dispatches.jsonl"
[ -s "$main" ] && [ "$(realpath -m "$main")" != "$(realpath -m "$log")" ] || exit 0
# Only into a log that already holds this run's start and no end yet.
seen="$(jq -rR --arg r "$run_id" 'fromjson? | select(.run == $r) | .event' "$main" 2>/dev/null || true)"
grep -qx start <<<"$seen" && ! grep -qx end <<<"$seen" || exit 0
charles_append_line "$main" <<<"$end_record" 2>/dev/null || true

exit 0
