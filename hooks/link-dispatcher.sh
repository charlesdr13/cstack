#!/usr/bin/env bash
# link-dispatcher.sh — SessionStart. Put a stable `codex-run` on PATH.
#
# Why this exists: agents were told to run ${CLAUDE_PLUGIN_ROOT}/scripts/codex-run.sh,
# but that variable does not expand in an agent's shell. They got "not found: --",
# went hunting, and found the author's working checkout — which was being edited at
# the time, so one of them executed a half-written file and died on a syntax error.
#
# A symlink into the plugin's own cache copy fixes both halves: the path is stable,
# and it points at an installed snapshot rather than someone's live working tree.
set -euo pipefail

root="${CLAUDE_PLUGIN_ROOT:-}"
[ -n "$root" ] || exit 0
command -v git >/dev/null 2>&1 || exit 0
git_clean=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY git)

target_ok() {
  local candidate="$1" resolved home_resolved
  [ -f "$candidate" ] && [ -x "$candidate" ] || return 1
  resolved="$(readlink -f "$candidate" 2>/dev/null)" || return 1
  [ -n "$resolved" ] || return 1
  # omp's plugin cache is a git checkout by construction (omp plugin install
  # clones it) — but only THIS plugin's cache dirs are allowed; another
  # plugin's checkout under the same cache root is still a git tree to refuse.
  home_resolved="$(readlink -f "$HOME" 2>/dev/null)" || home_resolved="$HOME"
  case "$resolved" in
    "$home_resolved/.omp/plugins/cache/plugins/cstack___cstack___"*) return 0 ;;
  esac
  if "${git_clean[@]}" -C "$(dirname "$resolved")" rev-parse --show-toplevel >/dev/null 2>&1; then
    echo "cstack: refusing to link codex-run into a git working tree: $resolved" >&2
    return 1
  fi
}

ver="$(jq -r '.version' "$root/.claude-plugin/plugin.json" 2>/dev/null)" || ver=""
bin="$HOME/.local/bin"
for tool in codex-run warcamp shipyard warcamp-claude; do
  script="${tool/shipyard/warcamp}" target=""
  if [ -n "$ver" ]; then
    cache="$HOME/.claude/plugins/cache/cstack/cstack/$ver/scripts/$script.sh"
    target_ok "$cache" && target="$cache"
  fi
  if [ -z "$target" ] && target_ok "$root/scripts/$script.sh"; then
    target="$root/scripts/$script.sh"
  fi
  # an older cache has no warcamp scripts; a missing codex-run still ends the hook, as before
  [ -n "$target" ] || { [ "$tool" = codex-run ] && exit 0; continue; }

  mkdir -p "$bin" 2>/dev/null || exit 0
  link="$bin/$tool"

  # Only rewrite when it actually changed, so a reinstall is silent and idempotent.
  if [ "$(readlink "$link" 2>/dev/null)" != "$target" ]; then
    ln -sfn "$target" "$link" 2>/dev/null || exit 0
    echo "cstack: $tool -> $target"
  fi
done

# --- where you left off -------------------------------------------------------
# Runs idle past CHARLES_STALE_DAYS (default 7) are abandoned here, so the open
# list only shows work someone could still pick up. Silent when nothing is open.
repo="$PWD"
repo="$(realpath -m "$repo" 2>/dev/null || echo "$repo")"
while [ "$repo" != "/" ] && [ ! -f "$repo/.charles.toml" ]; do
  parent="$(dirname "$repo")"; [ "$parent" = "$repo" ] && break; repo="$parent"
done
[ -f "$repo/.charles.toml" ] || exit 0

stale_days="${CHARLES_STALE_DAYS:-7}"
case "$stale_days" in ''|*[!0-9]*) stale_days=7 ;; esac
stale_days=$((10#$stale_days))   # 0 disables auto-abandon
open_n=0; items=0; newest=""; stale_n=0
for d in "$repo"/.charles/runs/*/; do
  [ -f "$d/RUN.md" ] || continue
  grep -q '^## Outcome' "$d/RUN.md" 2>/dev/null && continue
  if [ "$stale_days" -gt 0 ] && [ -n "$(find "$d/RUN.md" -mmin +$((stale_days * 1440)) 2>/dev/null)" ] \
    && bash "$root/scripts/run-state.sh" abandon "$repo" --run "$(basename "${d%/}")" \
      "stale: no activity for $stale_days days" >/dev/null 2>&1; then
    stale_n=$((stale_n + 1))
    continue
  fi
  open_n=$((open_n + 1))
  n="$(grep -c '^- \[ \] ' "$d/RUN.md" 2>/dev/null)" || n=0
  items=$((items + ${n:-0}))
  newest="$(basename "${d%/}")"
done

[ "$stale_n" -gt 0 ] && echo "cstack: auto-abandoned $stale_n stale run(s)"
if [ "$open_n" -gt 0 ]; then
  echo "cstack: $open_n open run(s) here, $items unresolved item(s). Newest: $newest"
  echo "  /cstack:resolve to pick up where you stopped"
fi
exit 0
