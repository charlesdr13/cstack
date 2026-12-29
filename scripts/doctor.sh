#!/usr/bin/env bash
# doctor.sh — is every lane and dependency actually reachable?
set -uo pipefail

ok=0; bad=0
say() { printf '  %-6s %s\n' "$1" "$2"; [ "$1" = "FAIL" ] && bad=$((bad+1)) || ok=$((ok+1)); }
have() { command -v "$1" >/dev/null 2>&1; }

echo "cstack doctor"
echo
echo "Lanes:"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/run-common.sh"
run_root="$(charles_run_root "$PWD")"
engine="${CHARLES_ENGINE:-}"
[ -n "$engine" ] || engine="$(cat "$run_root/.charles/engine" 2>/dev/null || true)"
[ -n "$engine" ] || engine="$(cat "${CHARLES_STATE_DIR:-$HOME/.cache/cstack}/engine" 2>/dev/null || true)"
# same built-in default as codex-run.sh: own subagents unless an engine is chosen
[ -n "$engine" ] || engine="${CHARLES_DEFAULT_ENGINE-claude}"
# engine=claude hands explore/implement/review off to a plugin subagent instead
# of running codex/luna, so their absence is not fatal here — only the three
# agent files matter, checked below.
case "$engine" in
  claude) have codex && say OK "codex CLI on PATH ($(command -v codex))" || say WARN "codex CLI not on PATH — not needed while engine=claude" ;;
  omp|omp:*) have codex && say OK "codex CLI on PATH ($(command -v codex))" || say WARN "codex CLI not on PATH — not needed while engine=omp" ;;
  *) have codex && say OK "codex CLI on PATH ($(command -v codex))" || say FAIL "codex CLI not on PATH — all three lanes are dead" ;;
esac
if [ "$engine" = "claude" ]; then
  for a in claude-explorer claude-implementer claude-reviewer; do
    [ -f "$REPO_ROOT/agents/$a.md" ] && say OK "agents/$a.md present" || say FAIL "missing agents/$a.md — claude engine lane dead"
  done
fi
if [ "$engine" = "grok" ]; then
  have grok && say OK "grok CLI on PATH ($(command -v grok))" || say FAIL "grok CLI not on PATH — explore, implement AND review dead (grok preference governs review too)"
fi
case "$engine" in
  omp|omp:*) have omp && say OK "omp CLI on PATH ($(command -v omp))" || say FAIL "omp CLI not on PATH — explore, implement AND review dead (omp preference governs review too)" ;;
  *) have omp && say OK "omp CLI on PATH ($(command -v omp))" || say WARN "omp CLI not on PATH — no omp engine available" ;;
esac
if [ -f "$HOME/.codex/luna.config.toml" ]; then
  say OK "luna profile (PRIMARY engine)"
elif [ "$engine" = "claude" ]; then
  say WARN "missing ~/.codex/luna.config.toml — not needed while engine=claude"
else
  case "$engine" in
    omp|omp:*) say WARN "missing ~/.codex/luna.config.toml — not needed while engine=omp" ;;
    *) say FAIL "missing ~/.codex/luna.config.toml — explore AND implement dead" ;;
  esac
fi
[ -f "$HOME/.codex/terra.config.toml" ] && say OK "terra profile (escalation engine)" || say WARN "missing ~/.codex/terra.config.toml — no escalation when work comes back wrong twice"
if [ "$engine" != "grok" ]; then
  have grok && say OK "grok CLI on PATH (fallback engine for luna and terra)" || say WARN "grok CLI not on PATH — no fallback if luna fails"
fi
grep -q 'model = "gpt-6.1-sol"' "$HOME/.codex/config.toml" 2>/dev/null && say OK "sol base model (review lane)" || say WARN "base model is not gpt-6.1-sol — review lane will use whatever ~/.codex/config.toml says"

echo
echo "Tools:"
have jq && say OK "jq (the hook needs it)" || say FAIL "jq missing — the hook silently allows everything without it"
have git && say OK "git (review lane diffs)" || say FAIL "git missing"
have treehouse && say OK "treehouse (parallel implementers)" || say WARN "treehouse missing — parallel implementers unavailable, serial still fine"
have python3 && say OK "python3 (selftest)" || say WARN "python3 missing — selftest cannot run"
why="$(python3 -I "$(dirname "$0")/warcamp-block.py" --records 2>&1)" && say OK "Code13 chat records readable (captain block)" \
  || say WARN "Code13 chat records unreadable, so the captain block is off: $(tail -n 1 <<<"$why")"

echo
echo "This repo:"
open_n=0
if [ -f "$PWD/.charles.toml" ]; then
  say OK "opted in (.charles.toml present)"
  g="$(grep -oE '^green[[:space:]]*=[[:space:]]*".*"' "$PWD/.charles.toml" | sed 's/.*= *"//; s/"$//')"
  [ -n "$g" ] && say OK "green command: $g" || say WARN "no green command set — the debug loop will refuse to start"
else
  say WARN "not opted in — run /cstack:init to enable the hook and flows here"
fi
have tasks-axi && say OK "tasks-axi (open items)" || say WARN "tasks-axi missing — open items stay in RUN.md instead"
. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/automerge-cfg.sh"
amc="${XDG_CONFIG_HOME:-$HOME/.config}/cstack/automerge.toml"
if [ ! -f "$amc" ]; then say OK "automerge: no config (ship.sh holds every merge)"
else
  case "$(am_bool enabled <"$amc")" in
    false) say OK "automerge: off" ;;
    bad) say WARN "automerge: bad config: enabled (ship.sh holds every merge)" ;;
    *) say OK "automerge: on, $(am_arr allow <"$amc" | wc -l) allow glob(s)" ;;
  esac
fi
if [ -d "$PWD/.charles/runs" ]; then
  open_n=0
  for d in "$PWD"/.charles/runs/*/; do
    [ -f "$d/RUN.md" ] || continue
    grep -q '^## Outcome' "$d/RUN.md" || open_n=$((open_n+1))
  done
  [ "$open_n" -eq 0 ] && say OK "no unclosed runs" || say WARN "$open_n unclosed run(s) — /cstack:resolve"
fi


echo
echo "Installed plugin:"
VER="$(jq -r '.version' "$REPO_ROOT/.claude-plugin/plugin.json" 2>/dev/null)"
CACHE="$HOME/.claude/plugins/cache/cstack/cstack/$VER"
if [ ! -d "$CACHE" ]; then
  say WARN "v$VER not installed — run: claude plugin marketplace update cstack && claude plugin uninstall cstack@cstack && claude plugin install cstack@cstack  (install alone is a no-op when a version is already installed)"
else
  drift=0
  spec_drift=0
  while IFS= read -r -d '' installed_file; do
    rel="${installed_file#"$CACHE"/}"
    case "$rel" in .charles|.charles/*) continue ;; esac
    [ -f "$REPO_ROOT/$rel" ] || continue
    if ! cmp -s "$installed_file" "$REPO_ROOT/$rel"; then
      case "$rel" in
        docs/specs/*|backlog.md) spec_drift=$((spec_drift+1)); echo "         drifted (WARN): $rel" ;;
        *) drift=$((drift+1)); echo "         drifted: $rel" ;;
      esac
    fi
  done < <(find "$CACHE" -type f -print0 2>/dev/null)
  # The installed plugin is a COPY taken at install time, not a live view. Editing
  # the repo changes nothing until you bump the version and reinstall. This check
  # exists because that surprise has now cost three separate debugging detours.
  if [ "$drift" -eq 0 ] && [ "$spec_drift" -eq 0 ]; then
    say OK "installed v$VER matches this repo"
  else
    [ "$spec_drift" -eq 0 ] || say WARN "$spec_drift docs/specs file(s) differ from installed v$VER — expected after close-time outcome updates"
    if [ "$drift" -gt 0 ] && [ "${CHARLES_RELEASING:-0}" = "1" ]; then
      # release.sh greens BEFORE bumping, so pre-release drift is the point
      say WARN "$drift non-spec file(s) differ from installed v$VER — expected: releasing"
    elif [ "$drift" -gt 0 ] && [ "$open_n" -gt 0 ]; then
      # Mid-flow edits are expected; the stale installed copy matters after the run closes.
      say WARN "$drift non-spec file(s) differ from installed v$VER — expected while a run is open"
    elif [ "$drift" -gt 0 ]; then
      say FAIL "$drift non-spec file(s) differ from installed v$VER — bump the version and reinstall, or you are running old code"
    fi
  fi

  # The codex-run symlink is only refreshed by the SessionStart hook, so a
  # reinstall leaves it pointing at the previous version until the next session.
  want="$CACHE/scripts/codex-run.sh"
  have="$(readlink -f "$(command -v codex-run 2>/dev/null)" 2>/dev/null)"
  if [ -z "$have" ]; then
    say WARN "codex-run not on PATH — starts working after one new session, or run hooks/link-dispatcher.sh"
  elif [ "$have" = "$(readlink -f "$want")" ]; then
    say OK "codex-run -> installed v$VER"
  else
    say FAIL "codex-run points at $have, not v$VER — restart the session or re-run hooks/link-dispatcher.sh"
  fi

  want="$CACHE/scripts/warcamp.sh"
  for name in shipyard warcamp; do
    have="$(command -v "$name" 2>/dev/null)"; [ -z "$have" ] || have="$(readlink -f "$have" 2>/dev/null)"
    if [ -z "$have" ]; then
      say WARN "$name not on PATH — starts working after one new session, or run hooks/link-dispatcher.sh"
    elif [ "$have" = "$(readlink -f "$want")" ]; then
      say OK "$name -> installed v$VER"
    else
      say FAIL "$name points at $have, not v$VER — restart the session or re-run hooks/link-dispatcher.sh"
    fi
  done
fi

if [ -f "$PWD/.charles/dispatches.jsonl" ]; then
  cutoff="$(date -u -d '7 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  recent="$(jq -r -nR --arg cutoff "$cutoff" '[inputs | fromjson?] |
    map(select(.event == "end")) |
    reduce .[] as $r ({};
      .[(($r.run // "") | tostring | split("/") | last)] = $r
    ) |
    .[] |
    select((.ts // "") >= $cutoff and
      ((.rc != null and .rc != 0) or has("fallback_from"))) |
    [.ts, .lane, .engine, (.rc // ""), (.fallback_from // "")] | @tsv
  ' "$PWD/.charles/dispatches.jsonl" 2>/dev/null)"
  if [ -n "$recent" ]; then
    recent_n="$(printf '%s\n' "$recent" | wc -l)"
    say WARN "$recent_n recent new-format end event(s) failed or used fallback"
  fi
fi


if [ -f "$PWD/.charles.toml" ]; then
  echo
  echo "Flow completeness:"
  fs="$(dirname "$0")/flow-status.sh"
  if [ -x "$fs" ]; then
    if out="$("$fs" "$PWD" 2>&1)"; then
      say OK "no ungraded work, no open runs"
    else
      while IFS= read -r line; do
        case "$line" in
          *ISSUE*)
            # flow-status keeps RUNNING and UNKNOWN visible as ISSUE lines;
            # doctor surfaces active or indeterminate work as WARN, not FAIL.
            if [ "$open_n" -gt 0 ] && [[ "$line" == *"implement dispatch(es) never reviewed"* ]]; then
              # A live run still has a plan and diff for the reviewer; block green until it is graded.
              say FAIL "${line#*ISSUE  }"
            else
              say WARN "${line#*ISSUE  }"
            fi
            ;;
        esac
      done <<< "$out"
    fi
  fi
fi

echo
echo "$ok ok, $bad failing"
[ "$bad" -eq 0 ]
