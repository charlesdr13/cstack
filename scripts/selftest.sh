#!/usr/bin/env bash
# selftest.sh — asserts the plugin's scripts and hooks behave as specified.
# ponytail: one runnable check for the only non-trivial branch logic in the plugin.
set -uo pipefail

# Every part starts at a mark: "# --- [name] title", or "# --- [name: other] title" when it also needs part `other`.
# --list prints them. --only runs [setup], the named parts, the parts those need, and [end].
# With no argument every part runs as its own --only process, side by side; --serial runs the whole file in one.
only=
# SELFTEST_LOG=<file> keeps every part's full output of a side-by-side run there, to compare with --serial
st_log="${SELFTEST_LOG:-}"; unset SELFTEST_LOG
if [ "$*" = --serial ]; then
  set --
else
  st_parts() { # st_parts list|run [PART...]; `run` blanks the lines it leaves out, so line numbers stay true
    awk -v mode="$1" -v ask="${*:2}" -v marks="$st_marks" '
      /^# --- \[/ { h = substr($0, 8); sub(/\].*/, "", h); k = split(h, w, /[: ]+/); name[++n] = w[1]; at[n] = NR
                    for (i = 2; i <= k; i++) need[n] = need[n] " " w[i] }
      { line[NR] = $0 }
      END {
        at[n + 1] = NR + 1
        if (mode == "list") {
          for (i = 2; i < n; i++) printf "%-22s %5d-%d%s\n", name[i], at[i], at[i + 1] - 1, need[i] ? "  needs" need[i] : ""
          exit
        }
        want = " " ask " "
        for (i = n; i; i--) if (i == 1 || i == n || index(want, " " name[i] " ")) { on[i] = 1; want = want need[i] " " }
        for (i = 2; i < n; i++) if (on[i]) ran = ran " " name[i]
        if (marks != "") for (i = 2; i <= n; i++) if (on[i]) line[at[i]] = "st_mark " name[i] # where the counts of one part end
        for (l = 1; l <= NR; l++) { while (l >= at[p + 1]) p++; print on[p] ? line[l] : l == at[1] - 1 ? "only=\"" substr(ran, 2) "\"" : "" }
      }' "$0"
  }
  st_mark() { printf '\n@@part %s %s %s\n' "$1" "${pass:-0}" "${fail:-0}"; }
  st_marks="${SELFTEST_MARKS:-}"; unset SELFTEST_MARKS
  st_stop() { # every process this run started, and what those started
    trap '' INT TERM HUP
    local roots all p i
    roots="$(jobs -rp | tr '\n' ' ')"
    all="$(ps -eo pid=,ppid= | awk -v roots="$roots" '{ kid[$2] = kid[$2] " " $1 }
      END { n = split(roots, q, " "); for (i = 1; i <= n; i++) { print q[i]; m = split(kid[q[i]], c, " "); for (j = 1; j <= m; j++) q[++n] = c[j] } }')"
    for p in $roots; do all="$all -$p"; done # each job leads its own group
    [ -n "$roots" ] || return 0
    kill -TERM -- $all 2>/dev/null
    for i in $(seq 20); do kill -0 -- $all 2>/dev/null || return 0; sleep 0.1; done
    kill -KILL -- $all 2>/dev/null
  }
  st_leftovers() { # st_leftovers FILE: a finished part's job stops what the part left in its process group. The job
    # leads that group and is still alive, so neither the group id nor a member can be someone else's.
    # shortcut: a process that left the group (setsid) stays; a cgroup per part, if one ever matters
    local i q left me=$BASHPID # read here: inside $() it is the id of that subshell
    for i in $(seq 21); do
      ps -eo pid=,pgid= > "$1" & q=$!; wait "$q"
      left="$(awk -v g="$me" -v q="$q" '$2 == g && $1 != g && $1 != q { print $1 }' "$1")"
      [ -n "$left" ] || return 0
      if [ "$i" -eq 1 ]; then kill -TERM $left 2>/dev/null; elif [ "$i" -eq 21 ]; then kill -KILL $left 2>/dev/null; fi
      sleep 0.1
    done
  }
  st_side_by_side() {
    local names order slow p i=0 n rc why counts got skip skips="" bad=0 passed=0 failed=0
    names="$(awk '{ print $1 }' <<<"$st_list")"
    [ -n "$names" ] || { echo "RED: no parts found"; return 1; }
    p="$(sort <<<"$names" | uniq -d | tr '\n' ' ')" # their processes would share one log and one result
    [ -z "$p" ] || { echo "RED: more than one part is named: ${p% }"; return 1; }
    # the slowest start first, so none of them is what the run ends waiting for; a name that is gone is ignored
    slow="ship-chat sweep-files captain-remote ship-states ship-risky commander-ci push-first next-checks grill-gate mission-runs handout-failing next-github next-unreadable"
    order="$(awk -v slow="$slow" 'BEGIN { n = split(slow, s, " ") } { have[$1] = 1; all[NR] = $1 }
      END { for (i = 1; i <= n; i++) if (have[s[i]]) { print s[i]; done[s[i]] = 1 }; for (i = 1; i <= NR; i++) if (!done[all[i]]) print all[i] }' <<<"$names")"
    n="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)"
    st_dir="$(mktemp -d "${TMPDIR:-/tmp}/st.XXXXXX")" || return 1
    trap 'rm -rf "$st_dir"' EXIT
    trap 'st_stop; exit 129' HUP; trap 'st_stop; exit 130' INT; trap 'st_stop; exit 143' TERM
    set -m # a process group for each part
    for p in $order; do
      while [ "$(jobs -rp | wc -l)" -ge "$n" ]; do wait -n; done
      i=$((i+1)); mkdir "$st_dir/$i" # its own temp folder, removed with this run even if the part is killed
      ( TMPDIR="$st_dir/$i" SELFTEST_MARKS=1 bash "$0" --only "$p" > "$st_dir/$p.log" 2>&1 </dev/null; echo $? > "$st_dir/$p.rc"; st_leftovers "$st_dir/$p.ps" ) &
    done
    wait
    set +m
    [ -z "$st_log" ] || for p in $names; do cat "$st_dir/$p.log"; done > "$st_log"
    for p in $names; do
      rc="$(cat "$st_dir/$p.rc" 2>/dev/null)"; why=""
      counts="$(awk -v me="$p" '$1 == "@@part" { if (cur == me) { print $3 - a, $4 - b; exit } cur = $2; a = $3; b = $4 }' "$st_dir/$p.log" 2>/dev/null)"
      got="${counts:-0 0}"; passed=$((passed + ${got% *})); failed=$((failed + ${got#* }))
      skip="$(awk -v me="$p" '$1 == "@@part" { cur = $2 } cur == me && /^  SKIP  /' "$st_dir/$p.log" 2>/dev/null)" # its own, not a needed part's
      [ -z "$skip" ] || skips="$skips$skip"$'\n'
      if [ -z "$rc" ]; then why="it ran in no process, or its process left no exit status"
      elif [ "$rc" != 0 ]; then why="its process exited $rc"
      elif grep -q '^  FAIL  ' "$st_dir/$p.log"; then why="it printed a FAIL line"
      fi
      if [ -n "$rc" ] && ! tail -n 1 "$st_dir/$p.log" | grep -Eq '^PARTIAL, .*: [0-9]+ passed, [0-9]+ failed$'; then why="${why:+$why; }no total line"
      elif [ -n "$rc" ] && [ "$got" = "0 0" ] && [ -z "$skip" ]; then why="${why:+$why; }no result"; fi
      [ -n "$why" ] || continue
      bad=$((bad+1))
      printf 'RED %s: %s\n' "$p" "$why"
      grep '^  FAIL  ' "$st_dir/$p.log" 2>/dev/null || tail -n 15 "$st_dir/$p.log" 2>/dev/null
      printf '  run it alone: bash scripts/selftest.sh --only %s\n' "$p"
    done
    printf '%s' "$skips" # what did not run is never silent, also when the run is green
    echo "$passed passed, $failed failed$([ "$bad" -eq 0 ] || echo ", RED parts: $bad")"
    [ "$bad" -eq 0 ] && [ "$failed" -eq 0 ]
  }
  st_list="$(st_parts list)"
  if [ "$#" -eq 0 ]; then st_side_by_side; exit; fi
  if [ "$*" = --list ]; then printf '%s\n' "$st_list"; exit 0; fi
  st_bad=""; [ "$1" = --only ] && [ "$#" -gt 1 ] || st_bad="usage: bash scripts/selftest.sh [--serial | --list | --only <part> [<part> ...]]"
  shift
  for st_part in "$@"; do
    awk -v p="$st_part" '$1 == p { f = 1 } END { exit !f }' <<<"$st_list" || st_bad="${st_bad:-no such part: $st_part}"
  done
  if [ -n "$st_bad" ]; then printf '%s\nParts:\n%s\n' "$st_bad" "$st_list" >&2; exit 2; fi
  st_code="$(st_parts run "$@")"
  # a helper from a part that is not named as needed: its tests would not run, so stop
  command_not_found_handle() { echo "  FAIL  $1: command not found; name the part that has it in this part's mark" >&2; kill -TERM $$; }
  set --; eval "$(tail -n "+$LINENO" <<<"$st_code")"; exit  # eval counts on from this line
fi

# --- [setup] shared by every part; no tests here ------------------------------
# The stubs below exercise the codex/grok lanes; the claude default is tested explicitly.
export CHARLES_DEFAULT_ENGINE=
# pin the orchestrator so tests behave the same when run from Codex or Grok
export CHARLES_ORCHESTRATOR=claude
unset CHARLES_FAST_MODE CHARLES_UNATTENDED FM_TASK_ID GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
# set in a C13 chat, and passed on by warcamp-claude.sh
unset CLAUDE_CODE_ENTRYPOINT CLAUDE_AGENT_SDK_VERSION MCP_CONNECTION_NONBLOCKING CLAUDE_CODE_RESUME_INTERRUPTED_TURN CLAUDE_CODE_RESUME_REASON
unset WARCAMP_LEAN ENABLE_TOOL_SEARCH

BOX="$(mktemp -d)"; trap 'rm -rf "$BOX"' EXIT
# no test reaches the real ~/.warcamp, also not through the hand-out pass other commands start
export WARCAMP_HOME="$BOX/warcamp-home"
export WARCAMP_C13_DB="$BOX/no-c13.sqlite"
pass=0; fail=0
mkdir -p "$BOX/plain"
# Keep every test off the real grok CLI: luna/terra now fall back to it. Tests that
# need a working grok put their own fake first on PATH.
mkdir -p "$BOX/stub-bin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$BOX/stub-bin/grok"; chmod +x "$BOX/stub-bin/grok"
PATH="$BOX/stub-bin:$PATH"

# Paths and helpers more than one part uses.
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GREEN="$(cd "$(dirname "$0")/.." && pwd)/scripts/green.sh"
PARALLEL="$(cd "$(dirname "$0")/.." && pwd)/scripts/parallel-chunks.sh"
RS="$(cd "$(dirname "$0")/.." && pwd)/scripts/run-state.sh"
RUN_SH="$(cd "$(dirname "$0")/.." && pwd)/scripts/codex-run.sh"
WARN="$(cd "$(dirname "$0")/.." && pwd)/hooks/warn-open-runs.sh"
LINK="$(cd "$(dirname "$0")/.." && pwd)/hooks/link-dispatcher.sh"
VR="$(cd "$(dirname "$0")/.." && pwd)/scripts/verify-receipt.sh"
LS="$(cd "$(dirname "$0")/.." && pwd)/scripts/lane-status.sh"
FS="$(cd "$(dirname "$0")/.." && pwd)/scripts/flow-status.sh"
SWEEP="$(cd "$(dirname "$0")/.." && pwd)/scripts/runs-sweep.sh"
DOCTOR="$(cd "$(dirname "$0")/.." && pwd)/scripts/doctor.sh"
US="$(cd "$(dirname "$0")/.." && pwd)/scripts/unsourced.sh"
RECEIPT="$(cd "$(dirname "$0")/.." && pwd)/hooks/claude-lane-receipt.sh"
MS="$(cd "$(dirname "$0")/.." && pwd)/scripts/mission.sh"
WCS="$(cd "$(dirname "$0")/.." && pwd)/scripts/warcamp.sh"
WN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLOW_JSON="$REPO_ROOT/scripts/flow.json"
mr_git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -C "$@"; }
dx_git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -c user.name=t -c user.email=t@example.invalid "$@"; }
sl_git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -c user.name=t -c user.email=t@example.invalid "$@"; }
dr_run() { (cd "$S/repo" && XDG_CONFIG_HOME="$S/cfg" bash "$DOCTOR" 2>&1 | grep 'automerge:'); }
make_unsourced_repo() {
  local dir="$1"
  mkdir -p "$dir/.charles"
  ( cd "$dir" && git init -q && git config user.name tester && git config user.email tester@example.invalid &&
    printf 'base\n' > tracked && git add tracked && git commit -qm init ) >/dev/null 2>&1
}
parallel_fixture() { # parallel_fixture REPO WORKTREE GREEN-COMMAND [TRACKED-OUTSIDE]
  local repo="$1" worktree="$2" green_command="$3" tracked_outside="${4:-}" shared_file="${5:-}"
  mkdir -p "$repo" "$(dirname "$worktree")"
  (
    cd "$repo" && git init -q && git config user.name tester \
      && git config user.email tester@example.invalid \
      && printf 'green = "%s"\n' "$green_command" > .charles.toml \
      && printf 'base\n' > alpha && printf 'base\n' > beta \
      && { [ "$tracked_outside" != tracked ] || printf 'base\n' > outside; } \
      && { [ -z "$shared_file" ] || printf 'base\nbase\nbase\n' > "$shared_file"; } \
      && git add . && git commit -qm init
  )
  git -C "$repo" worktree add -q "$worktree" HEAD
}
wn_rest() { # wn_rest STATE HEAD [MERGE-SHA]: the REST reply for HEAD's commit; "merged" is closed with merged_at
  jq -nc --arg s "$1" --arg h "$2" --arg m "${3:-}" '[{number:7,state:(if $s == "open" then "open" else "closed" end),merged_at:(if $s == "merged" then "2026-01-01T00:00:00Z" else null end),merge_commit_sha:$m,head:{sha:$h}}]' > "$W/pulls"
}

# --- [symlinks] scripts reached through a PATH symlink must still find run-common.sh -----
# v2.30.0 sourced "$SCRIPT_DIR/run-common.sh" with SCRIPT_DIR taken from an
# UNRESOLVED $BASH_SOURCE, so every dispatch through the ~/.local/bin symlink
# died with "No such file or directory". A max-effort review had just passed the
# same diff. Only running it through the symlink caught it.
SYMROOT="$(cd "$(dirname "$0")/.." && pwd)"
SYMBOX="$(mktemp -d)"
ln -sfn "$SYMROOT/scripts/codex-run.sh"       "$SYMBOX/codex-run"
ln -sfn "$SYMROOT/scripts/run-state.sh"       "$SYMBOX/run-state"
ln -sfn "$SYMROOT/scripts/parallel-chunks.sh" "$SYMBOX/parallel-chunks"
sym_bad=""
for tool in codex-run run-state parallel-chunks; do
  out="$(bash "$SYMBOX/$tool" 2>&1 </dev/null || true)"
  case "$out" in *"run-common.sh: No such file"*) sym_bad="$sym_bad $tool" ;; esac
done
rm -rf "$SYMBOX"
if [ -z "$sym_bad" ]; then
  echo "  PASS  scripts source run-common.sh through a symlink"; pass=$((pass+1))
else
  echo "  FAIL  symlinked invocation cannot find run-common.sh:$sym_bad"; fail=$((fail+1))
fi

# --- [shebangs] every script must start with a real shebang ------------------------------
# codex-run.sh carried a blank line 1 for months: the kernel saw no shebang, so
# exec'ing it directly (timeout codex-run, cron, any non-bash caller) fell back
# to sh and died on `set -o pipefail`. Invoking it as `bash codex-run.sh` hid it.
shebang_bad=""
for f in "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/hooks/*.sh; do
  [ -f "$f" ] || continue
  case "$(head -c 2 "$f")" in '#!') ;; *) shebang_bad="$shebang_bad ${f#"$REPO_ROOT"/}" ;; esac
done
if [ -z "$shebang_bad" ]; then
  echo "  PASS  every script starts with a shebang"; pass=$((pass+1))
else
  echo "  FAIL  script(s) with no shebang on line 1:$shebang_bad"; fail=$((fail+1))
fi

# The Claude hook harness cannot be exercised from selftest; this matcher string
# guard is the accepted wiring limit.
HOOKS_JSON="$(cd "$(dirname "$0")/.." && pwd)/hooks/hooks.json"
if jq -e '.hooks.PreToolUse[]?.matcher | strings | select(contains("Agent") and contains("Task"))' \
  "$HOOKS_JSON" >/dev/null 2>&1; then
  echo "  PASS  hooks matcher wires both Agent and Task"; pass=$((pass+1))
else
  echo "  FAIL  hooks matcher must contain both Agent and Task"; fail=$((fail+1))
fi

# --- [hardening] script hardening ---------------------------------------------------------
GD="$BOX/green"; mkdir -p "$GD"
printf 'green = "exit 124"\ngreen_timeout = 7\n' > "$GD/.charles.toml"
green_out="$(bash "$GREEN" "$GD" 2>&1)"; green_rc=$?
if [ "$green_rc" -eq 124 ] \
  && grep -qF 'RED (rc 124 — timed out at 7s, or the command itself returned 124)' <<<"$green_out"; then
  echo "  PASS  green reports the configured rc-124 ambiguity"; pass=$((pass+1))
else
  echo "  FAIL  green must report configured rc-124 ambiguity (rc=$green_rc)"; fail=$((fail+1))
fi

printf 'green = "exit 124"\n' > "$GD/.charles.toml"
green_out="$(bash "$GREEN" "$GD" 2>&1)"; green_rc=$?
if [ "$green_rc" -eq 124 ] \
  && grep -qF 'RED (rc 124 — timed out at 480s, or the command itself returned 124)' <<<"$green_out"; then
  echo "  PASS  green uses the 480s default"; pass=$((pass+1))
else
  echo "  FAIL  green must use the 480s default (rc=$green_rc)"; fail=$((fail+1))
fi

printf 'green = "exit 124"\ngreen_timeout = 12junk\n' > "$GD/.charles.toml"
green_out="$(bash "$GREEN" "$GD" 2>&1)"; green_rc=$?
if [ "$green_rc" -eq 124 ] \
  && grep -qF 'WARN: invalid green_timeout; using default 480' <<<"$green_out" \
  && grep -qF 'timed out at 480s' <<<"$green_out"; then
  echo "  PASS  green rejects a non-integer timeout and warns"; pass=$((pass+1))
else
  echo "  FAIL  green must reject a non-integer timeout with a warning (rc=$green_rc)"; fail=$((fail+1))
fi

PD="$BOX/parallel"; mkdir -p "$PD/bin"

parallel_swap_fixture() { # parallel_swap_fixture REPO WORKTREE
  local repo="$1" worktree="$2"
  mkdir -p "$repo" "$(dirname "$worktree")"
  (
    cd "$repo" && git init -q && git config user.name tester \
      && git config user.email tester@example.invalid \
      && printf 'green = "true"\n' > .charles.toml \
      && printf 'alpha base\n' > alpha && printf 'beta base\n' > beta \
      && printf 'base\n' > gamma && git add . && git commit -qm init
  )
  git -C "$repo" worktree add -q "$worktree" HEAD
}

parallel_fixture "$PD/good-repo" "$PD/good-alpha" true
parallel_fixture "$PD/oob-repo" "$PD/oob-alpha" true
parallel_fixture "$PD/failed-repo" "$PD/failed-alpha" true
parallel_fixture "$PD/red-repo" "$PD/red-alpha" false
parallel_fixture "$PD/missing-repo" "$PD/missing-alpha" true
parallel_fixture "$PD/ignored-repo" "$PD/ignored-alpha" true
parallel_fixture "$PD/ignored-link-repo" "$PD/ignored-link-alpha" true
parallel_fixture "$PD/tracked-oob-repo" "$PD/tracked-oob-alpha" true tracked
parallel_fixture "$PD/delete-repo" "$PD/delete-alpha" true
parallel_fixture "$PD/rename-repo" "$PD/rename-alpha" true
parallel_fixture "$PD/bad-receipt-repo" "$PD/bad-receipt-alpha" true
parallel_fixture "$PD/space-repo" "$PD/space-alpha" false '' 'space file'
parallel_fixture "$PD/r10-repo" "$PD/r10-alpha" true
parallel_fixture "$PD/claude-repo" "$PD/claude-alpha" true
parallel_swap_fixture "$PD/swap-repo" "$PD/swap-alpha"
parallel_fixture "$PD/shared-clean-repo" "$PD/shared-clean-alpha" true '' shared
parallel_fixture "$PD/shared-conflict-repo" "$PD/shared-conflict-alpha" true '' shared
parallel_fixture "$PD/shared-exec-repo" "$PD/shared-exec-alpha" true '' shared
parallel_fixture "$PD/stale-repo" "$PD/stale-alpha" true
parallel_fixture "$PD/head-moved-repo" "$PD/head-moved-alpha" true
git -C "$PD/good-repo" worktree add -q "$PD/good-beta" HEAD
git -C "$PD/oob-repo" worktree add -q "$PD/oob-beta" HEAD
git -C "$PD/failed-repo" worktree add -q "$PD/failed-beta" HEAD
git -C "$PD/red-repo" worktree add -q "$PD/red-beta" HEAD
git -C "$PD/missing-repo" worktree add -q "$PD/missing-beta" HEAD
git -C "$PD/ignored-repo" worktree add -q "$PD/ignored-beta" HEAD
git -C "$PD/ignored-link-repo" worktree add -q "$PD/ignored-link-beta" HEAD
git -C "$PD/tracked-oob-repo" worktree add -q "$PD/tracked-oob-beta" HEAD
git -C "$PD/delete-repo" worktree add -q "$PD/delete-beta" HEAD
git -C "$PD/rename-repo" worktree add -q "$PD/rename-beta" HEAD
git -C "$PD/bad-receipt-repo" worktree add -q "$PD/bad-receipt-beta" HEAD
git -C "$PD/r10-repo" worktree add -q "$PD/r10-beta" HEAD
git -C "$PD/claude-repo" worktree add -q "$PD/claude-beta" HEAD
git -C "$PD/shared-clean-repo" worktree add -q "$PD/shared-clean-beta" HEAD
git -C "$PD/shared-conflict-repo" worktree add -q "$PD/shared-conflict-beta" HEAD
git -C "$PD/shared-exec-repo" worktree add -q "$PD/shared-exec-beta" HEAD
(
  cd "$PD/stale-repo" && printf 'current\n' > current && git add current && git commit -qm advance
)
git -C "$PD/stale-repo" worktree add -q "$PD/stale-beta" HEAD
git -C "$PD/head-moved-repo" worktree add -q "$PD/head-moved-beta" HEAD
git -C "$PD/space-repo" worktree add -q "$PD/space-beta" HEAD
git -C "$PD/swap-repo" worktree add -q "$PD/swap-gamma" HEAD
printf 'ignored-dir/\nignored-*\n' >> "$PD/ignored-repo/.git/info/exclude"
printf 'ignored-link\n' >> "$PD/ignored-link-repo/.git/info/exclude"
printf 'outside\n' > "$PD/ignored-link-target"

printf '[{"name":"alpha","files":["alpha"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]\n' > "$PD/spec.json"
printf '[{"name":"swap","files":["alpha","beta"],"task":"x"},{"name":"gamma","files":["gamma"],"task":"x"}]\n' > "$PD/swap-spec.json"
printf '[{"name":"delete","files":["alpha"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]\n' > "$PD/delete-spec.json"
printf '[{"name":"rename","files":["renamed"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]\n' > "$PD/rename-spec.json"
printf '[{"name":"bad","files":["alpha"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]\n' > "$PD/bad-receipt-spec.json"
printf '[{"name":"space","files":["space file"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]\n' > "$PD/space-spec.json"
printf '[{"name":"alpha","files":["shared"],"shared":["shared"],"task":"x"},{"name":"beta","files":["shared"],"shared":["shared"],"task":"x"}]\n' > "$PD/shared-spec.json"
printf '#!/usr/bin/env bash\nexit 1\n' > "$PD/bin/treehouse"; chmod +x "$PD/bin/treehouse"
mkdir -p "$PD/lease-repo"; ( cd "$PD/lease-repo" && git init -q && git config user.name tester \
  && git config user.email tester@example.invalid && printf 'seed\n' > seed && git add seed && git commit -qm init ) >/dev/null 2>&1
parallel_out="$(PATH="$PD/bin:$PATH" bash "$PARALLEL" "$PD/lease-repo" "$PD/spec.json" 2>&1)"; parallel_rc=$?
if [ "$parallel_rc" -eq 3 ] && grep -qF 'refusing the whole batch' <<<"$parallel_out" \
  && ! grep -qF 'dispatching 2 chunks' <<<"$parallel_out"; then
  echo "  PASS  failed chunk lease dispatches nothing and exits 3"; pass=$((pass+1))
else
  echo "  FAIL  failed chunk lease must refuse the batch (rc=$parallel_rc)"; fail=$((fail+1))
fi

RECOVERY_REPO="$PD/recovery-repo"; RECOVERY_WT="$PD/recovery-first"
mkdir -p "$RECOVERY_REPO"; ( cd "$RECOVERY_REPO" && git init -q && git config user.name tester \
  && git config user.email tester@example.invalid && printf 'seed\n' > seed && git add seed && git commit -qm init ) >/dev/null 2>&1
git -C "$RECOVERY_REPO" worktree add -q "$RECOVERY_WT" HEAD
printf '0\n' > "$PD/recovery-get-count"; : > "$PD/recovery-returns"
cat > "$PD/bin/treehouse" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  get)
    count=0
    [ -f "$PD/recovery-get-count" ] && read -r count < "$PD/recovery-get-count"
    count=\$((count + 1))
    printf '%s\n' "\$count" > "$PD/recovery-get-count"
    if [ "\$count" -eq 1 ]; then printf '%s\n' "$RECOVERY_WT"; else exit 1; fi
    ;;
  return)
    printf '%s\n' "\${2:-}" >> "$PD/recovery-returns"
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$PD/bin/treehouse"
recovery_out="$(PATH="$PD/bin:$PATH" bash "$PARALLEL" "$RECOVERY_REPO" "$PD/spec.json" 2>&1)"; recovery_rc=$?
if [ "$recovery_rc" -eq 3 ] && ! grep -qF 'dispatching 2 chunks' <<<"$recovery_out" \
  && grep -qF "$RECOVERY_WT" "$PD/recovery-returns"; then
  echo "  PASS  partial lease failure returns the first worktree without dispatching"; pass=$((pass+1))
else
  echo "  FAIL  partial lease failure must return the first worktree (rc=$recovery_rc)"; fail=$((fail+1))
fi

cat > "$PD/bin/treehouse" <<EOF
#!/usr/bin/env bash
if [ -n "\${CHARLES_TREEHOUSE_CALLS:-}" ]; then printf '%s\n' "\${1:-}" >> "\$CHARLES_TREEHOUSE_CALLS"; fi
case "\${1:-}" in
  get)
    holder="\${4:-}"
    case "\${PWD##*/}:\$holder" in
      good-repo:chunk-alpha) printf '%s\n' "$PD/good-alpha" ;;
      good-repo:chunk-beta) printf '%s\n' "$PD/good-beta" ;;
      oob-repo:chunk-alpha) printf '%s\n' "$PD/oob-alpha" ;;
      oob-repo:chunk-beta) printf '%s\n' "$PD/oob-beta" ;;
      failed-repo:chunk-alpha) printf '%s\n' "$PD/failed-alpha" ;;
      failed-repo:chunk-beta) printf '%s\n' "$PD/failed-beta" ;;
      red-repo:chunk-alpha) printf '%s\n' "$PD/red-alpha" ;;
      red-repo:chunk-beta) printf '%s\n' "$PD/red-beta" ;;
      missing-repo:chunk-alpha) printf '%s\n' "$PD/missing-alpha" ;;
      missing-repo:chunk-beta) printf '%s\n' "$PD/missing-beta" ;;
      ignored-repo:chunk-alpha) printf '%s\n' "$PD/ignored-alpha" ;;
      ignored-repo:chunk-beta) printf '%s\n' "$PD/ignored-beta" ;;
      ignored-link-repo:chunk-alpha) printf '%s\n' "$PD/ignored-link-alpha" ;;
      ignored-link-repo:chunk-beta) printf '%s\n' "$PD/ignored-link-beta" ;;
      tracked-oob-repo:chunk-alpha) printf '%s\n' "$PD/tracked-oob-alpha" ;;
      tracked-oob-repo:chunk-beta) printf '%s\n' "$PD/tracked-oob-beta" ;;
      delete-repo:chunk-delete) printf '%s\n' "$PD/delete-alpha" ;;
      delete-repo:chunk-beta) printf '%s\n' "$PD/delete-beta" ;;
      rename-repo:chunk-rename) printf '%s\n' "$PD/rename-alpha" ;;
      rename-repo:chunk-beta) printf '%s\n' "$PD/rename-beta" ;;
      r10-repo:chunk-alpha) printf '%s\n' "$PD/r10-alpha" ;;
      r10-repo:chunk-beta) printf '%s\n' "$PD/r10-beta" ;;
      claude-repo:chunk-alpha) printf '%s\n' "$PD/claude-alpha" ;;
      claude-repo:chunk-beta) printf '%s\n' "$PD/claude-beta" ;;
      shared-clean-repo:chunk-alpha) printf '%s\n' "$PD/shared-clean-alpha" ;;
      shared-clean-repo:chunk-beta) printf '%s\n' "$PD/shared-clean-beta" ;;
      shared-conflict-repo:chunk-alpha) printf '%s\n' "$PD/shared-conflict-alpha" ;;
      shared-conflict-repo:chunk-beta) printf '%s\n' "$PD/shared-conflict-beta" ;;
      shared-exec-repo:chunk-alpha) printf '%s\n' "$PD/shared-exec-alpha" ;;
      shared-exec-repo:chunk-beta) printf '%s\n' "$PD/shared-exec-beta" ;;
      stale-repo:chunk-alpha) printf '%s\n' "$PD/stale-alpha" ;;
      stale-repo:chunk-beta) printf '%s\n' "$PD/stale-beta" ;;
      head-moved-repo:chunk-alpha) printf '%s\n' "$PD/head-moved-alpha" ;;
      head-moved-repo:chunk-beta) printf '%s\n' "$PD/head-moved-beta" ;;
      bad-receipt-repo:chunk-bad) printf '%s\n' "$PD/bad-receipt-alpha" ;;
      bad-receipt-repo:chunk-beta) printf '%s\n' "$PD/bad-receipt-beta" ;;
      space-repo:chunk-space) printf '%s\n' "$PD/space-alpha" ;;
      space-repo:chunk-beta) printf '%s\n' "$PD/space-beta" ;;
      swap-repo:chunk-swap) printf '%s\n' "$PD/swap-alpha" ;;
      swap-repo:chunk-gamma) printf '%s\n' "$PD/swap-gamma" ;;
      *) exit 1 ;;
    esac
    ;;
  return) [ "\${3:-}" = --force ] || exit 1; printf '%s\n' "\${2:-}" >> "\${CHARLES_RETURN_RECORD:?}" ;;  # real treehouse refuses dirty trees without a tty
  *) exit 1 ;;
esac
EOF
chmod +x "$PD/bin/treehouse"

manifest_check() { # manifest_check NAME JSON
  local name="$1" manifest="$2" out rc
  printf '%s\n' "$manifest" > "$PD/manifest-$name.json"
  out="$(bash "$PARALLEL" "$PD/lease-repo" "$PD/manifest-$name.json" 2>&1)"; rc=$?
  if [ "$rc" -eq 1 ] && grep -qF 'invalid manifest' <<<"$out"; then
    echo "  PASS  invalid manifest is refused: $name"; pass=$((pass+1))
  else
    echo "  FAIL  invalid manifest must be refused: $name (rc=$rc)"; fail=$((fail+1))
  fi
}

manifest_check "not-array" '{"name":"alpha"}'
manifest_check "missing-field" '[{"name":"alpha","files":["alpha"]}]'
manifest_check "duplicate-names" '[{"name":"alpha","files":["alpha"],"task":"x"},{"name":"alpha","files":["beta"],"task":"x"}]'
manifest_check "absolute-path" '[{"name":"alpha","files":["/alpha"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]'
manifest_check "dot-dot-path" '[{"name":"alpha","files":["../alpha"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]'
manifest_check "bad-req-shape" '[{"name":"alpha","files":["alpha"],"task":"x","req":"R1"},{"name":"beta","files":["beta"],"task":"x"}]'
manifest_check "malformed-req-id" '[{"name":"alpha","files":["alpha"],"task":"x","req":["R1.bad"]},{"name":"beta","files":["beta"],"task":"x"}]'

manifest_refusal() { # manifest_refusal NAME JSON REASON
  local name="$1" manifest="$2" reason="$3" out rc
  printf '%s\n' "$manifest" > "$PD/manifest-$name.json"
  out="$(bash "$PARALLEL" "$PD/lease-repo" "$PD/manifest-$name.json" 2>&1)"; rc=$?
  if [ "$rc" -eq 1 ] && grep -qF "$reason" <<<"$out"; then
    echo "  PASS  manifest refusal names the reason: $name"; pass=$((pass+1))
  else
    echo "  FAIL  manifest refusal must name the reason: $name (rc=$rc)"; fail=$((fail+1))
  fi
}

manifest_refusal "undeclared-overlap" \
  '[{"name":"alpha","files":["shared"],"task":"x"},{"name":"beta","files":["shared"],"task":"x"}]' \
  'chunks declare overlapping files'
manifest_refusal "one-sided-shared" \
  '[{"name":"alpha","files":["shared"],"shared":["shared"],"task":"x"},{"name":"beta","files":["shared"],"task":"x"}]' \
  "shared path 'shared' is not declared shared by every overlapping chunk"
manifest_refusal "shared-outside-files" \
  '[{"name":"alpha","files":["alpha"],"shared":["shared"],"task":"x"},{"name":"beta","files":["beta"],"task":"x"}]' \
  "shared path 'shared' is not in files for chunk alpha"
manifest_refusal "three-shared" \
  '[{"name":"alpha","files":["shared"],"shared":["shared"],"task":"x"},{"name":"beta","files":["shared"],"shared":["shared"],"task":"x"},{"name":"gamma","files":["shared"],"shared":["shared"],"task":"x"}]' \
  "shared path 'shared' is declared by 3 chunks"

cat > "$PD/bin/codex" <<'EOF'
#!/usr/bin/env bash
[ -z "${CHARLES_LANE_MARKER:-}" ] || : > "$CHARLES_LANE_MARKER"
case "$PWD" in
  */good-alpha) printf 'alpha merged\n' > alpha; exit 0 ;;
  */good-beta) printf 'beta merged\n' > beta; exit 0 ;;
  */oob-alpha) printf 'alpha changed\n' > alpha; printf 'not allowed\n' > outside; exit 0 ;;
  */oob-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */tracked-oob-alpha) printf 'alpha changed\n' > alpha; printf 'not allowed\n' > outside; exit 0 ;;
  */tracked-oob-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */failed-alpha) printf 'alpha changed\n' > alpha; exit 7 ;;
  */failed-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */red-alpha) printf 'alpha merged\n' > alpha; exit 0 ;;
  */red-beta) printf 'beta merged\n' > beta; exit 0 ;;
  */ignored-alpha) printf 'alpha changed\n' > alpha; mkdir -p ignored-dir; printf 'not allowed\n' > ignored-dir/outside; printf 'not allowed\n' > $'ignored-\033[31mline\nbreak'; exit 0 ;;
  */ignored-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */ignored-link-alpha) printf 'alpha changed\n' > alpha; ln -s "${IGNORED_LINK_TARGET:?}" ignored-link; exit 0 ;;
  */ignored-link-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */delete-alpha) rm -f alpha; exit 0 ;;
  */delete-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */rename-alpha) mv alpha renamed; exit 0 ;;
  */rename-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */r10-alpha) printf 'alpha merged\n' > alpha; exit 0 ;;
  */r10-beta) printf 'beta merged\n' > beta; exit 0 ;;
  */shared-clean-alpha) printf 'alpha\nbase\nbase\n' > shared; exit 0 ;;
  */shared-clean-beta) printf 'base\nbase\nbeta\n' > shared; exit 0 ;;
  */shared-conflict-alpha) printf 'base\nalpha\nbase\n' > shared; exit 0 ;;
  */shared-conflict-beta) printf 'base\nbeta\nbase\n' > shared; exit 0 ;;
  */shared-exec-alpha) printf 'exec alpha\nbase\nbase\n' > shared; chmod +x shared; exit 0 ;;
  */shared-exec-beta) printf 'base\nbase\nexec beta\n' > shared; exit 0 ;;
  */stale-alpha) printf 'stale alpha\n' > alpha; exit 0 ;;
  */stale-beta) printf 'stale beta\n' > beta; exit 0 ;;
  */head-moved-alpha)
    printf 'moved alpha\n' > alpha
    printf 'head moved\n' > "$CHARLES_TARGET_ROOT/moved"
    git -C "$CHARLES_TARGET_ROOT" add -- moved && git -C "$CHARLES_TARGET_ROOT" commit -qm 'move head'
    exit $?
    ;;
  */head-moved-beta) printf 'moved beta\n' > beta; exit 0 ;;
  */bad-receipt-alpha) printf 'alpha changed\n' > alpha; printf '{malformed\n' > .charles/dispatches.jsonl; exit 0 ;;
  */bad-receipt-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */missing-alpha)
    printf 'alpha changed\n' > alpha
    rm -f .charles/dispatches.jsonl
    mkdir -p .charles/dispatches.jsonl
    exit 0 ;;
  */missing-beta) printf 'beta changed\n' > beta; exit 0 ;;
  */space-alpha) printf 'space merged\n' > 'space file'; exit 0 ;;
  */space-beta) printf 'beta merged\n' > beta; exit 0 ;;
  */swap-alpha)
    mv alpha .swap-alpha
    mv beta alpha
    mv .swap-alpha beta
    exit 0 ;;
  */swap-gamma) printf 'gamma merged\n' > gamma; exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$PD/bin/codex"

# Git status cannot infer a two-way swap while both original paths remain
# present, so feed the merger the exact rename records for this fixture.
REAL_GIT="$(command -v git)"
cat > "$PD/bin/git" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-C" ] && [ "\${2:-}" = "$PD/swap-alpha" ] && [ "\${3:-}" = "status" ]; then
  printf 'R  beta\\0alpha\\0R  alpha\\0beta\\0'
else
  exec "$REAL_GIT" "\$@"
fi
EOF
chmod +x "$PD/bin/git"

mkdir -p "$PD/r10-repo/docs/specs"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1.2. alpha work**\n- [ ] **R2.3b. beta work**\n' \
  > "$PD/r10-repo/docs/specs/plan.md"
printf '[{"name":"alpha","files":["alpha"],"task":"x","req":["R1.2"]},{"name":"beta","files":["beta"],"task":"x","req":["R2.3b"]}]\n' \
  > "$PD/r10-repo/docs/specs/plan.chunks.json"
mkdir -p "$PD/r10-repo/.charles/runs/open-run" "$PD/r10-repo/.charles/runs/other-run"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$PD/r10-repo/.charles/runs/open-run/RUN.md"
printf '# Run other-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$PD/r10-repo/.charles/runs/other-run/RUN.md"
: > "$PD/r10-returns"
r10_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/r10-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/r10-repo" "$PD/r10-repo/docs/specs/plan.chunks.json" --run open-run --no-green 2>&1)"; r10_rc=$?
if [ "$r10_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .lane == "implement" and .req == ["R1.2"])' "$PD/r10-alpha/.charles/dispatches.jsonl" >/dev/null 2>&1 \
  && jq -e 'select(.event == "start" and .lane == "implement" and .req == ["R2.3b"])' "$PD/r10-beta/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  parallel children receive their req on their own receipts"; pass=$((pass+1))
else
  echo "  FAIL  parallel children must receive req on their own receipts (rc=$r10_rc)"; fail=$((fail+1))
fi

printf '[{"name":"alpha","files":["gamma"],"task":"x","req":["R1.2"]},{"name":"beta","files":["delta"],"task":"x","req":["R999"]}]\n' \
  > "$PD/r10-repo/docs/specs/bad-req.chunks.json"
cp "$PD/r10-repo/docs/specs/plan.md" "$PD/r10-repo/docs/specs/bad-req.md"
: > "$PD/r10-treehouse-calls"
rm -f "$PD/r10-lane-ran"
r10_bad_out="$(PATH="$PD/bin:$PATH" CHARLES_TREEHOUSE_CALLS="$PD/r10-treehouse-calls" \
  CHARLES_LANE_MARKER="$PD/r10-lane-ran" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/r10-repo" "$PD/r10-repo/docs/specs/bad-req.chunks.json" --run open-run --no-green 2>&1)"; r10_bad_rc=$?
if [ "$r10_bad_rc" -eq 1 ] \
  && grep -qF 'requirement R999 is not in' <<<"$r10_bad_out" \
  && [ ! -s "$PD/r10-treehouse-calls" ] && [ ! -e "$PD/r10-lane-ran" ]; then
  echo "  PASS  unknown manifest requirement is refused before leasing"; pass=$((pass+1))
else
  echo "  FAIL  unknown manifest requirement must be refused before leasing (rc=$r10_bad_rc)"; fail=$((fail+1))
fi

printf 'parallel_min_chunks = 3\n' >> "$PD/good-repo/.charles.toml"
threshold_out="$(PATH="$PD/bin:$PATH" bash "$PARALLEL" "$PD/good-repo" "$PD/spec.json" 2>&1)"; threshold_rc=$?
if [ "$threshold_rc" -eq 1 ] && grep -qF 'fewer than two chunks' <<<"$threshold_out" \
  && ! grep -qF 'leasing 2 chunks' <<<"$threshold_out"; then
  echo "  PASS  parallel_min_chunks refuses below the configured threshold"; pass=$((pass+1))
else
  echo "  FAIL  parallel_min_chunks must refuse below the configured threshold (rc=$threshold_rc)"; fail=$((fail+1))
fi

: > "$PD/good-returns"
# Issue #16: engine=claude runs no process in codex-run, so chunks used to be
# REJECTED. A stub `claude -p` stands in for the headless implementer.
cat > "$PD/bin/claude" <<'EOF2'
#!/usr/bin/env bash
case "$PWD" in
  */claude-alpha) printf 'alpha merged\n' > alpha ;;
  */claude-beta) printf 'beta merged\n' > beta ;;
  *) exit 1 ;;
esac
printf '%s\n' "captain=${T3CODE_THREAD_ID+yes}" "$*" > "${CLAUDE_ARGV_DIR:?}/${PWD##*/}"
EOF2
chmod +x "$PD/bin/claude"
: > "$PD/claude-returns"
mkdir -p "$PD/claude-argv"
claude_out="$(T3CODE_THREAD_ID=cap-1 PATH="$PD/bin:$PATH" CLAUDE_ARGV_DIR="$PD/claude-argv" CHARLES_PARALLEL_MIN_CHUNKS=2 CHARLES_DEFAULT_ENGINE=claude CHARLES_RETURN_RECORD="$PD/claude-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/claude-repo" "$PD/spec.json" 2>&1)"; claude_rc=$?
claude_log="$PD/claude-repo/.charles/dispatches.jsonl"
if [ "$claude_rc" -eq 0 ] && [ "$(cat "$PD/claude-repo/alpha")" = "alpha merged" ] \
  && [ "$(cat "$PD/claude-repo/beta")" = "beta merged" ] \
  && [ "$(jq -r 'select(.event == "start" and .engine == "claude") | .run' "$claude_log" | sort -u | wc -l)" -eq 2 ] \
  && [ "$(jq -sc '[.[] | select(.event == "end" and .engine == "claude" and .rc == 0) | .run] | group_by(.) | map(length)' "$claude_log")" = "[1,1]" ] \
  && grep -q -- '--agent cstack:claude-implementer' "$PD/claude-argv/claude-alpha" \
  && grep -q "charles-dir: $PD/claude-alpha" "$PD/claude-argv/claude-alpha" \
  && grep -qx 'captain=' "$PD/claude-argv/claude-alpha"; then # or the captain's block judges the builder
  echo "  PASS  engine=claude: two chunks run headless, land, merge and close their receipts"; pass=$((pass+1))
else
  echo "  FAIL  engine=claude must land two chunks with start+end receipts (rc=$claude_rc): $claude_out"; fail=$((fail+1))
fi

# R2: --headless without a claude CLI refuses before any start event.
mkdir -p "$PD/noclaude-repo" && ( cd "$PD/noclaude-repo" && git init -q ) >/dev/null 2>&1
nc_out="$(PATH="/usr/bin:/bin" CHARLES_STATE_DIR="$PD/nc-state" bash "${PARALLEL%/*}/codex-run.sh" --lane implement --engine claude --headless --dir "$PD/noclaude-repo" --allow-main-tree "t" 2>&1)"; nc_rc=$?
if [ "$nc_rc" -eq 127 ] && grep -qF 'claude CLI not on PATH' <<<"$nc_out" && [ ! -s "$PD/noclaude-repo/.charles/dispatches.jsonl" ]; then
  echo "  PASS  --headless without claude refuses with 127 before any start event"; pass=$((pass+1))
else
  echo "  FAIL  --headless without claude must exit 127 with no start (rc=$nc_rc): $nc_out"; fail=$((fail+1))
fi

good_out="$(PATH="$PD/bin:$PATH" CHARLES_PARALLEL_MIN_CHUNKS=2 CHARLES_RETURN_RECORD="$PD/good-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/good-repo" "$PD/spec.json" 2>&1)"; good_rc=$?
good_runs="$(jq -r '.run // empty' "$PD/good-repo/.charles/dispatches.jsonl" 2>/dev/null | sort -u)"
good_run_output=1
while IFS= read -r run_id; do
  [ -n "$run_id" ] || continue
  grep -qF "run $run_id" <<<"$good_out" || good_run_output=0
done <<<"$good_runs"
if [ "$good_rc" -eq 0 ] && [ "$(cat "$PD/good-repo/alpha")" = "alpha merged" ] \
  && [ "$(cat "$PD/good-repo/beta")" = "beta merged" ] \
  && [ "$(printf '%s\n' "$good_runs" | sed '/^$/d' | wc -l)" -eq 2 ] \
  && [ "$good_run_output" -eq 1 ] \
  && grep -Fxq "$PD/good-alpha" "$PD/good-returns" \
  && grep -Fxq "$PD/good-beta" "$PD/good-returns"; then
  echo "  PASS  successful two-chunk merge aggregates and prints receipts"; pass=$((pass+1))
else
  echo "  FAIL  successful two-chunk merge must land files and receipts (rc=$good_rc)"; fail=$((fail+1))
fi

cp "$PD/oob-repo/beta" "$PD/oob-beta.before"
: > "$PD/oob-returns"
oob_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/oob-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/oob-repo" "$PD/spec.json" 2>&1)"; oob_rc=$?
if [ "$oob_rc" -eq 3 ] && [ "$(cat "$PD/oob-repo/alpha")" = "base" ] \
  && cmp -s "$PD/oob-repo/beta" "$PD/oob-beta.before" \
  && [ ! -e "$PD/oob-repo/outside" ] && grep -qF 'wrote outside' <<<"$oob_out" \
  && grep -qF "$PD/oob-alpha" <<<"$oob_out" \
  && ! grep -Fxq "$PD/oob-alpha" "$PD/oob-returns" \
  && grep -Fxq "$PD/oob-beta" "$PD/oob-returns"; then
  echo "  PASS  non-ignored untracked undeclared file is rejected and kept"; pass=$((pass+1))
else
  echo "  FAIL  untracked undeclared file must not merge (rc=$oob_rc)"; fail=$((fail+1))
fi

cp "$PD/tracked-oob-repo/beta" "$PD/tracked-oob-beta.before"
: > "$PD/tracked-oob-returns"
tracked_oob_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/tracked-oob-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/tracked-oob-repo" "$PD/spec.json" 2>&1)"; tracked_oob_rc=$?
if [ "$tracked_oob_rc" -eq 3 ] && [ "$(cat "$PD/tracked-oob-repo/alpha")" = "base" ] \
  && cmp -s "$PD/tracked-oob-repo/beta" "$PD/tracked-oob-beta.before" \
  && [ "$(cat "$PD/tracked-oob-repo/outside")" = "base" ] \
  && grep -qF 'wrote outside' <<<"$tracked_oob_out" \
  && grep -qF "$PD/tracked-oob-alpha" <<<"$tracked_oob_out" \
  && ! grep -Fxq "$PD/tracked-oob-alpha" "$PD/tracked-oob-returns" \
  && grep -Fxq "$PD/tracked-oob-beta" "$PD/tracked-oob-returns"; then
  echo "  PASS  non-ignored tracked undeclared file is rejected and kept"; pass=$((pass+1))
else
  echo "  FAIL  tracked undeclared file must not merge (rc=$tracked_oob_rc)"; fail=$((fail+1))
fi

: > "$PD/ignored-returns"
ignored_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/ignored-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/ignored-repo" "$PD/spec.json" 2>&1)"; ignored_rc=$?
if [ "$ignored_rc" -eq 0 ] && [ "$(cat "$PD/ignored-repo/alpha")" = "alpha changed" ] \
  && [ "$(cat "$PD/ignored-repo/beta")" = "beta changed" ] \
  && [ ! -e "$PD/ignored-repo/ignored-dir" ] \
  && grep -qF 'ignored 2 path(s):' <<<"$ignored_out" \
  && grep -qF 'ignored-[31mlinebreak' <<<"$ignored_out" \
  && ! grep -q $'\033' <<<"$ignored_out"; then
  echo "  PASS  ignored write is reported without rejection and sanitized"; pass=$((pass+1))
else
  echo "  FAIL  ignored write must be reported without rejection and sanitized (rc=$ignored_rc)"; fail=$((fail+1))
fi

: > "$PD/ignored-link-returns"
ignored_link_out="$(PATH="$PD/bin:$PATH" IGNORED_LINK_TARGET="$PD/ignored-link-target" CHARLES_RETURN_RECORD="$PD/ignored-link-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/ignored-link-repo" "$PD/spec.json" 2>&1)"; ignored_link_rc=$?
if [ "$ignored_link_rc" -eq 3 ] && [ "$(cat "$PD/ignored-link-repo/alpha")" = "base" ] \
  && [ "$(cat "$PD/ignored-link-repo/beta")" = "base" ] \
  && [ ! -e "$PD/ignored-link-repo/ignored-link" ] \
  && grep -qF 'wrote outside its declared files' <<<"$ignored_link_out" \
  && grep -qF 'ignored-link' <<<"$ignored_link_out"; then
  echo "  PASS  ignored symlink escaping the worktree is rejected"; pass=$((pass+1))
else
  echo "  FAIL  ignored symlink escape must reject the chunk (rc=$ignored_link_rc)"; fail=$((fail+1))
fi

: > "$PD/missing-returns"
cp "$PD/missing-repo/alpha" "$PD/missing-alpha.before"
cp "$PD/missing-repo/beta" "$PD/missing-beta.before"
missing_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/missing-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/missing-repo" "$PD/spec.json" 2>&1)"; missing_rc=$?
if [ "$missing_rc" -eq 3 ] && grep -qF 'missing receipt' <<<"$missing_out" \
  && grep -qF "$PD/missing-alpha" <<<"$missing_out" \
  && cmp -s "$PD/missing-repo/alpha" "$PD/missing-alpha.before" \
  && cmp -s "$PD/missing-repo/beta" "$PD/missing-beta.before" \
  && ! grep -Fxq "$PD/missing-alpha" "$PD/missing-returns" \
  && grep -Fxq "$PD/missing-beta" "$PD/missing-returns"; then
  echo "  PASS  missing receipt fails before changing the root"; pass=$((pass+1))
else
  echo "  FAIL  missing receipt must fail before changing the root (rc=$missing_rc)"; fail=$((fail+1))
fi

: > "$PD/bad-receipt-returns"
bad_receipt_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/bad-receipt-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/bad-receipt-repo" "$PD/bad-receipt-spec.json" 2>&1)"; bad_receipt_rc=$?
if [ "$bad_receipt_rc" -eq 3 ] && grep -qF 'invalid receipt' <<<"$bad_receipt_out" \
  && [ "$(cat "$PD/bad-receipt-repo/alpha")" = "base" ] \
  && ! grep -Fxq "$PD/bad-receipt-alpha" "$PD/bad-receipt-returns"; then
  echo "  PASS  malformed receipt fails before merge"; pass=$((pass+1))
else
  echo "  FAIL  malformed receipt must fail before merge (rc=$bad_receipt_rc)"; fail=$((fail+1))
fi

: > "$PD/swap-returns"
swap_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/swap-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/swap-repo" "$PD/swap-spec.json" 2>&1)"; swap_rc=$?
if [ "$swap_rc" -eq 0 ] && [ "$(cat "$PD/swap-repo/alpha")" = "beta base" ] \
  && [ "$(cat "$PD/swap-repo/beta")" = "alpha base" ] \
  && [ "$(cat "$PD/swap-repo/gamma")" = "gamma merged" ] \
  && grep -qF 'merged rename' <<<"$swap_out"; then
  echo "  PASS  rename swap preserves both destinations"; pass=$((pass+1))
else
  echo "  FAIL  rename swap must preserve both destinations (rc=$swap_rc)"; fail=$((fail+1))
fi

: > "$PD/failed-returns"
failed_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/failed-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/failed-repo" "$PD/spec.json" 2>&1)"; failed_rc=$?
if [ "$failed_rc" -eq 3 ] && [ "$(cat "$PD/failed-repo/alpha")" = "base" ] \
  && [ "$(cat "$PD/failed-repo/beta")" = "base" ] \
  && grep -qF 'child exited' <<<"$failed_out" && grep -qF "$PD/failed-alpha" <<<"$failed_out" \
  && ! grep -Fxq "$PD/failed-alpha" "$PD/failed-returns"; then
  echo "  PASS  failed sibling blocks every merge"; pass=$((pass+1))
else
  echo "  FAIL  failed sibling must block every merge (rc=$failed_rc)"; fail=$((fail+1))
fi

: > "$PD/rename-returns"
rename_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/rename-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/rename-repo" "$PD/rename-spec.json" 2>&1)"; rename_rc=$?
if [ "$rename_rc" -eq 3 ] && [ "$(cat "$PD/rename-repo/alpha")" = "base" ] \
  && [ ! -e "$PD/rename-repo/renamed" ] && grep -qF 'wrote outside' <<<"$rename_out"; then
  echo "  PASS  one-sided rename is rejected"; pass=$((pass+1))
else
  echo "  FAIL  one-sided rename must be rejected (rc=$rename_rc)"; fail=$((fail+1))
fi

: > "$PD/delete-returns"
delete_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/delete-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/delete-repo" "$PD/delete-spec.json" 2>&1)"; delete_rc=$?
if [ "$delete_rc" -eq 0 ] && [ ! -e "$PD/delete-repo/alpha" ] \
  && [ "$(cat "$PD/delete-repo/beta")" = "beta changed" ] \
  && grep -qF 'merged deletion alpha' <<<"$delete_out"; then
  echo "  PASS  declared deletion is removed from the root"; pass=$((pass+1))
else
  echo "  FAIL  declared deletion must be merged (rc=$delete_rc)"; fail=$((fail+1))
fi

: > "$PD/space-returns"
space_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/space-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/space-repo" "$PD/space-spec.json" --no-green 2>&1)"; space_rc=$?
if [ "$space_rc" -eq 0 ] && [ "$(cat "$PD/space-repo/space file")" = "space merged" ] \
  && [ "$(cat "$PD/space-repo/beta")" = "beta merged" ] \
  && grep -qF 'combined green check skipped (--no-green)' <<<"$space_out" \
  && ! grep -qF 'running combined green check' <<<"$space_out"; then
  echo "  PASS  spaced declaration merges and --no-green skips green"; pass=$((pass+1))
else
  echo "  FAIL  spaced declaration and --no-green must work (rc=$space_rc)"; fail=$((fail+1))
fi

: > "$PD/red-returns"
red_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/red-returns" CHARLES_STATE_DIR="$PD/state" bash "$PARALLEL" "$PD/red-repo" "$PD/spec.json" 2>&1)"; red_rc=$?
if [ "$red_rc" -ne 0 ] && [ "$(cat "$PD/red-repo/alpha")" = "alpha merged" ] \
  && [ "$(cat "$PD/red-repo/beta")" = "beta merged" ] \
  && grep -qF 'running combined green check' <<<"$red_out"; then
  echo "  PASS  combined-green failure fails the batch after merge"; pass=$((pass+1))
else
  echo "  FAIL  combined-green failure must fail the batch (rc=$red_rc)"; fail=$((fail+1))
fi

: > "$PD/shared-no-green-returns"
shared_no_green_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/shared-no-green-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/shared-clean-repo" "$PD/shared-spec.json" --no-green 2>&1)"; shared_no_green_rc=$?
if [ "$shared_no_green_rc" -eq 1 ] \
  && grep -qF 'shared files require the combined green check' <<<"$shared_no_green_out" \
  && [ ! -s "$PD/shared-no-green-returns" ]; then
  echo "  PASS  shared manifest refuses --no-green before leasing"; pass=$((pass+1))
else
  echo "  FAIL  shared manifest must refuse --no-green before leasing (rc=$shared_no_green_rc)"; fail=$((fail+1))
fi

# Group-write is untracked by git: a umask-0002 checkout must not read as a mode change.
chmod g+w "$PD"/shared-{clean,conflict}-{alpha,beta}/shared
: > "$PD/shared-clean-returns"
shared_clean_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/shared-clean-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/shared-clean-repo" "$PD/shared-spec.json" 2>&1)"; shared_clean_rc=$?
if [ "$shared_clean_rc" -eq 0 ] \
  && [ "$(cat "$PD/shared-clean-repo/shared")" = $'alpha\nbase\nbeta' ] \
  && grep -qF 'merged shared shared' <<<"$shared_clean_out" \
  && grep -qF 'running combined green check' <<<"$shared_clean_out"; then
  echo "  PASS  clean shared three-way merge is accepted"; pass=$((pass+1))
else
  echo "  FAIL  clean shared three-way merge must be accepted (rc=$shared_clean_rc)"; fail=$((fail+1))
fi

shared_conflict_before="$PD/shared-conflict-before"
cp "$PD/shared-conflict-repo/shared" "$shared_conflict_before"
: > "$PD/shared-conflict-returns"
shared_conflict_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/shared-conflict-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/shared-conflict-repo" "$PD/shared-spec.json" 2>&1)"; shared_conflict_rc=$?
if [ "$shared_conflict_rc" -eq 3 ] \
  && grep -qF "shared path 'shared' has a conflicting merge" <<<"$shared_conflict_out" \
  && cmp -s "$PD/shared-conflict-repo/shared" "$shared_conflict_before" \
  && ! grep -qF 'merged shared shared' <<<"$shared_conflict_out"; then
  echo "  PASS  conflicting shared merge rejects before changing the root"; pass=$((pass+1))
else
  echo "  FAIL  conflicting shared merge must reject before root mutation (rc=$shared_conflict_rc)"; fail=$((fail+1))
fi

shared_exec_before="$PD/shared-exec-before"
cp "$PD/shared-exec-repo/shared" "$shared_exec_before"
: > "$PD/shared-exec-returns"
shared_exec_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/shared-exec-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/shared-exec-repo" "$PD/shared-spec.json" 2>&1)"; shared_exec_rc=$?
if [ "$shared_exec_rc" -eq 3 ] \
  && grep -qF "shared path 'shared' changed mode" <<<"$shared_exec_out" \
  && cmp -s "$PD/shared-exec-repo/shared" "$shared_exec_before" \
  && ! grep -qF 'merged shared shared' <<<"$shared_exec_out"; then
  echo "  PASS  exec-bit flip on shared path is still rejected"; pass=$((pass+1))
else
  echo "  FAIL  exec-bit flip on shared path must be rejected (rc=$shared_exec_rc)"; fail=$((fail+1))
fi

: > "$PD/stale-returns"
rm -f "$PD/stale-lane-ran"
stale_batch_head="$(git -C "$PD/stale-repo" rev-parse HEAD)"
stale_lease_head="$(git -C "$PD/stale-alpha" rev-parse HEAD)"
stale_out="$(PATH="$PD/bin:$PATH" CHARLES_RETURN_RECORD="$PD/stale-returns" CHARLES_LANE_MARKER="$PD/stale-lane-ran" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/stale-repo" "$PD/spec.json" 2>&1)"; stale_rc=$?
if [ "$stale_rc" -eq 3 ] && grep -qF 'lease HEAD' <<<"$stale_out" \
  && grep -qF "$stale_batch_head" <<<"$stale_out" && grep -qF "$stale_lease_head" <<<"$stale_out" \
  && ! grep -qF 'dispatching 2 chunks' <<<"$stale_out" && [ ! -e "$PD/stale-lane-ran" ] \
  && grep -Fxq "$PD/stale-alpha" "$PD/stale-returns"; then
  echo "  PASS  stale lease refuses before dispatch"; pass=$((pass+1))
else
  echo "  FAIL  stale lease must refuse before dispatch (rc=$stale_rc)"; fail=$((fail+1))
fi

head_moved_before="$(git -C "$PD/head-moved-repo" rev-parse HEAD)"
head_moved_alpha_before="$(cat "$PD/head-moved-repo/alpha")"
head_moved_beta_before="$(cat "$PD/head-moved-repo/beta")"
head_moved_out="$(PATH="$PD/bin:$PATH" CHARLES_TARGET_ROOT="$PD/head-moved-repo" CHARLES_RETURN_RECORD="$PD/head-moved-returns" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/head-moved-repo" "$PD/spec.json" 2>&1)"; head_moved_rc=$?
head_moved_after="$(git -C "$PD/head-moved-repo" rev-parse HEAD)"
if [ "$head_moved_rc" -eq 3 ] && [ "$head_moved_after" != "$head_moved_before" ] \
  && grep -qF 'target HEAD changed during batch' <<<"$head_moved_out" \
  && grep -qF "$head_moved_before" <<<"$head_moved_out" && grep -qF "$head_moved_after" <<<"$head_moved_out" \
  && [ "$(cat "$PD/head-moved-repo/alpha")" = "$head_moved_alpha_before" ] \
  && [ "$(cat "$PD/head-moved-repo/beta")" = "$head_moved_beta_before" ] \
  && [ -e "$PD/head-moved-repo/moved" ]; then
  echo "  PASS  target HEAD move refuses before merge"; pass=$((pass+1))
else
  echo "  FAIL  target HEAD move must refuse before merge (rc=$head_moved_rc)"; fail=$((fail+1))
fi

# --- [main-tree-guard] main-tree guard ----------------------------------------------------------
GUARD_ROOT="$BOX/main-tree-guard"
mkdir -p "$GUARD_ROOT/bin" "$GUARD_ROOT/primary" "$GUARD_ROOT/not-git"
(
  cd "$GUARD_ROOT/primary" && git init -q && git config user.name tester \
    && git config user.email tester@example.invalid \
    && printf 'base\n' > tracked && git add tracked && git commit -qm init
)
git -C "$GUARD_ROOT/primary" worktree add -q "$GUARD_ROOT/linked" HEAD
mkdir -p "$GUARD_ROOT/primary/inside"
ln -s "$GUARD_ROOT/primary/inside" "$GUARD_ROOT/primary-link"
printf '#!/usr/bin/env bash\nexit 0\n' > "$GUARD_ROOT/bin/codex"
chmod +x "$GUARD_ROOT/bin/codex"
printf '# Guard plan\n' > "$GUARD_ROOT/plan.md"

GUARD_ENV="$GUARD_ROOT/env"
mkdir -p "$GUARD_ENV"
(
  cd "$GUARD_ENV" && git init -q && git config user.name tester \
    && git config user.email tester@example.invalid \
    && printf 'base\n' > tracked && git add tracked && git commit -qm init
)

guard_run() {
  local state="$1"
  shift
  PATH="$GUARD_ROOT/bin:$PATH" CHARLES_STATE_DIR="$GUARD_ROOT/state-$state" \
    bash "$RUN_SH" "$@"
}

guard_primary_out="$(guard_run primary --lane implement --dir "$GUARD_ROOT/primary" --no-fallback "guard primary" 2>&1)"; guard_primary_rc=$?
if [ "$guard_primary_rc" -eq 4 ] \
  && grep -qF "primary working tree: $GUARD_ROOT/primary" <<<"$guard_primary_out" \
  && grep -qF 'treehouse get' <<<"$guard_primary_out" \
  && grep -qF -- '--dir <that worktree>' <<<"$guard_primary_out" \
  && [ ! -e "$GUARD_ROOT/primary/.charles/dispatches.jsonl" ]; then
  echo "  PASS  implement primary checkout is refused before start"; pass=$((pass+1))
else
  echo "  FAIL  implement primary checkout must be refused before start (rc=$guard_primary_rc)"; fail=$((fail+1))
fi

guard_symlink_out="$(guard_run primary-link --lane implement --dir "$GUARD_ROOT/primary-link" --no-fallback "guard symlink" 2>&1)"; guard_symlink_rc=$?
if [ "$guard_symlink_rc" -eq 4 ] \
  && grep -qF "primary working tree: $GUARD_ROOT/primary-link" <<<"$guard_symlink_out" \
  && [ ! -e "$GUARD_ROOT/primary-link/.charles/dispatches.jsonl" ]; then
  echo "  PASS  symlinked --dir into a primary checkout is refused"; pass=$((pass+1))
else
  echo "  FAIL  symlinked --dir into a primary checkout must be refused (rc=$guard_symlink_rc)"; fail=$((fail+1))
fi

# An inherited GIT_DIR/GIT_WORK_TREE makes rev-parse describe a DIFFERENT repo,
# so an unsanitized guard reads the primary tree as a linked worktree and allows it.
guard_env_out="$(GIT_DIR="$GUARD_ROOT/linked/.git" GIT_WORK_TREE="$GUARD_ROOT/linked" \
  guard_run primary-gitenv --lane implement --dir "$GUARD_ROOT/primary" --no-fallback "guard gitenv" 2>&1)"; guard_env_rc=$?
if [ "$guard_env_rc" -eq 4 ] \
  && grep -qF "primary working tree: $GUARD_ROOT/primary" <<<"$guard_env_out" \
  && [ ! -e "$GUARD_ROOT/primary/.charles/dispatches.jsonl" ]; then
  echo "  PASS  inherited GIT_DIR cannot disguise a primary checkout"; pass=$((pass+1))
else
  echo "  FAIL  inherited GIT_DIR must not bypass the guard (rc=$guard_env_rc)"; fail=$((fail+1))
fi

GUARD_FAIL="$BOX/main-tree-guard-revparse"
mkdir -p "$GUARD_FAIL/bin" "$GUARD_FAIL/repo"
(
  cd "$GUARD_FAIL/repo" && git init -q && git config user.name tester \
    && git config user.email tester@example.invalid \
    && printf 'base\n' > tracked && git add tracked && git commit -qm init
)
printf '#!/usr/bin/env bash\nexit 1\n' > "$GUARD_FAIL/bin/git"
printf '#!/usr/bin/env bash\nexit 0\n' > "$GUARD_FAIL/bin/codex"
chmod +x "$GUARD_FAIL/bin/git" "$GUARD_FAIL/bin/codex"
guard_revparse_out="$(PATH="$GUARD_FAIL/bin:$PATH" CHARLES_STATE_DIR="$GUARD_FAIL/state" \
  bash "$RUN_SH" --lane implement --dir "$GUARD_FAIL/repo" --no-fallback \
  "guard rev-parse failure" 2>&1)"; guard_revparse_rc=$?
if [ "$guard_revparse_rc" -eq 4 ] \
  && grep -qF 'repository state could not be determined' <<<"$guard_revparse_out" \
  && [ ! -e "$GUARD_FAIL/repo/.charles/dispatches.jsonl" ]; then
  echo "  PASS  rev-parse failure refuses with exit 4"; pass=$((pass+1))
else
  echo "  FAIL  rev-parse failure must refuse before start (rc=$guard_revparse_rc)"; fail=$((fail+1))
fi

guard_link_out="$(guard_run linked --lane implement --dir "$GUARD_ROOT/linked" --no-fallback "guard linked" 2>&1)"; guard_link_rc=$?
if [ "$guard_link_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .lane == "implement" and .allow_main_tree == false)' \
    "$GUARD_ROOT/linked/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  linked worktree implement dispatch is allowed"; pass=$((pass+1))
else
  echo "  FAIL  linked worktree implement dispatch must be allowed (rc=$guard_link_rc)"; fail=$((fail+1))
fi

guard_flag_out="$(guard_run flag --lane implement --allow-main-tree --dir "$GUARD_ROOT/primary" --no-fallback "guard flag" 2>&1)"; guard_flag_rc=$?
if [ "$guard_flag_rc" -eq 0 ] \
  && jq -e -s 'any(.[]; .event == "start" and .lane == "implement" and .allow_main_tree == true)
              and any(.[]; .event == "end" and .lane == "implement" and .allow_main_tree == true)' \
    "$GUARD_ROOT/primary/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --allow-main-tree records the waiver"; pass=$((pass+1))
else
  echo "  FAIL  --allow-main-tree must record the waiver (rc=$guard_flag_rc)"; fail=$((fail+1))
fi

guard_env_out="$(CHARLES_ALLOW_MAIN_TREE=1 guard_run env --lane implement --dir "$GUARD_ENV" --no-fallback "guard env" 2>&1)"; guard_env_rc=$?
if [ "$guard_env_rc" -eq 0 ] \
  && jq -e -s 'any(.[]; .event == "start" and .lane == "implement" and .allow_main_tree == true)
              and any(.[]; .event == "end" and .lane == "implement" and .allow_main_tree == true)' \
    "$GUARD_ENV/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  CHARLES_ALLOW_MAIN_TREE records the waiver"; pass=$((pass+1))
else
  echo "  FAIL  CHARLES_ALLOW_MAIN_TREE must record the waiver (rc=$guard_env_rc)"; fail=$((fail+1))
fi

guard_explore_out="$(guard_run explore --lane explore --dir "$GUARD_ROOT/primary" --no-fallback "guard explore" 2>&1)"; guard_explore_rc=$?
if [ "$guard_explore_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .lane == "explore")' \
    "$GUARD_ROOT/primary/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  explore primary checkout is unaffected"; pass=$((pass+1))
else
  echo "  FAIL  explore primary checkout must be unaffected (rc=$guard_explore_rc)"; fail=$((fail+1))
fi

printf 'changed\n' > "$GUARD_ROOT/primary/changed"
guard_review_out="$(guard_run review --lane review --dir "$GUARD_ROOT/primary" --plan "$GUARD_ROOT/plan.md" --no-fallback "guard review" 2>&1)"; guard_review_rc=$?
if [ "$guard_review_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .lane == "review")' \
    "$GUARD_ROOT/primary/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  review primary checkout is unaffected"; pass=$((pass+1))
else
  echo "  FAIL  review primary checkout must be unaffected (rc=$guard_review_rc)"; fail=$((fail+1))
fi

printf 'base\n' > "$GUARD_ROOT/not-git/file"
guard_nongit_out="$(guard_run non-git --lane implement --dir "$GUARD_ROOT/not-git" --no-fallback "guard non-git" 2>&1)"; guard_nongit_rc=$?
if [ "$guard_nongit_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .lane == "implement" and .allow_main_tree == false)' \
    "$GUARD_ROOT/not-git/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  non-git implement dispatch is unaffected"; pass=$((pass+1))
else
  echo "  FAIL  non-git implement dispatch must be unaffected (rc=$guard_nongit_rc)"; fail=$((fail+1))
fi

GUARD_BARE="$BOX/main-tree-guard-bare"
git init --bare -q "$GUARD_BARE"
sed -i 's/^bare = true$/bare = 1/' "$GUARD_BARE/config"
guard_bare_out="$(guard_run bare --lane implement --dir "$GUARD_BARE" --no-fallback "guard bare" 2>&1)"; guard_bare_rc=$?
if [ "$guard_bare_rc" -eq 4 ] && grep -qF 'bare repository' <<<"$guard_bare_out"; then
  echo "  PASS  bare repository implement dispatch remains refused"; pass=$((pass+1))
else
  echo "  FAIL  bare repository implement dispatch must remain refused (rc=$guard_bare_rc)"; fail=$((fail+1))
fi

RT="$BOX/runrepo"; mkdir -p "$RT/docs/specs"
( cd "$RT" && git init -q && git config user.name tester && git config user.email tester@example.invalid )
printf 'green = "true"\n' > "$RT/.charles.toml"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n\n- [x] existing lifecycle fixture — selftest output\n' > "$RT/docs/specs/p.md"

rcheck() { # rcheck NAME EXPECT-SUBSTRING COMMAND...
  local name="$1" want="$2"; shift 2
  local out; out="$("$@" 2>&1 || true)"
  if grep -qF "$want" <<<"$out"; then echo "  PASS  $name"; pass=$((pass+1))
  else echo "  FAIL  $name — expected to contain: $want"; fail=$((fail+1)); fi
}

echo
bash "$RS" init "$RT" debug "test goal" >/dev/null
rcheck "run state records a phase"  "Phase 1"  bash "$RS" phase "$RT" "Phase 1" "3 passed"
rcheck "run state records an item"  "FAILED"   bash "$RS" item  "$RT" FAILED "lane timed out"
rcheck "bad item type is rejected"  "bad type" bash "$RS" item  "$RT" NONSENSE "x"
rcheck "show surfaces the open run" "test goal" bash "$RS" show "$RT"

warn_out="$( cd "$RT" && bash "$WARN" 2>&1 || true )"
if grep -q 'FAILED item' <<<"$warn_out"; then
  echo "  PASS  stop hook warns on FAILED"; pass=$((pass+1))
else
  echo "  FAIL  stop hook warns on FAILED"; fail=$((fail+1))
fi

# An OPEN run with zero FAILED items must be silent. This branch was uncovered
# and shipped broken: grep -c prints 0 and exits 1, so `|| echo 0` yielded "0\n0".
RT2="$BOX/runrepo2"; mkdir -p "$RT2"
printf 'green = "true"\n' > "$RT2/.charles.toml"
bash "$RS" init "$RT2" feature "open, nothing failed" >/dev/null
bash "$RS" item "$RT2" PENDING-DECISION "awaiting a yes" >/dev/null
warn_out="$( cd "$RT2" && bash "$WARN" 2>&1 || true )"
if [ -z "$warn_out" ]; then
  echo "  PASS  stop hook silent on open run with no FAILED"; pass=$((pass+1))
else
  echo "  FAIL  stop hook silent on open run with no FAILED — got: $warn_out"; fail=$((fail+1))
fi

# the run recorded a FAILED item earlier; a real flow resolves it before closing
sed -i 's/^- \[ \] /- [x] /' "$RT"/.charles/runs/*/RUN.md 2>/dev/null
bash "$RS" close "$RT" "done" --spec docs/specs/p.md >/dev/null
warn_out="$( cd "$RT" && bash "$WARN" 2>&1 || true )"
if [ -z "$warn_out" ]; then
  echo "  PASS  stop hook silent after close"; pass=$((pass+1))
else
  echo "  FAIL  stop hook silent after close"; fail=$((fail+1))
fi

rcheck "outcome promoted to committed plan" "Run outcome" cat "$RT/docs/specs/p.md"

# --- [run-selection] R11 run selection and spec agreement ------------------------------------
R11="$BOX/r11-runstate"; mkdir -p "$R11/docs/specs"
for plan in alpha beta third legacy first second; do
  printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n## Sign-off\n\n- [x] %s\n' "$plan" \
    > "$R11/docs/specs/$plan.md"
done
r11_a="$(bash "$RS" init "$R11" feature "run alpha" --spec docs/specs/alpha.md 2>/dev/null)"
r11_b="$(bash "$RS" init "$R11" feature "run beta" --spec docs/specs/beta.md 2>/dev/null)"

r11_phase_out="$(bash "$RS" phase "$R11" "ambiguous phase" 2>&1)"; r11_phase_rc=$?
if [ "$r11_phase_rc" -eq 2 ] && grep -qF "$r11_a" <<<"$r11_phase_out" \
  && grep -qF "$r11_b" <<<"$r11_phase_out" && grep -qF -- '--run <id>' <<<"$r11_phase_out"; then
  echo "  PASS  phase refuses two open runs without a selector"; pass=$((pass+1))
else
  echo "  FAIL  phase must refuse two open runs without a selector (rc=$r11_phase_rc)"; fail=$((fail+1))
fi
r11_item_out="$(bash "$RS" item "$R11" PENDING-DECISION "ambiguous item" 2>&1)"; r11_item_rc=$?
if [ "$r11_item_rc" -eq 2 ] && grep -qF "$r11_a" <<<"$r11_item_out" \
  && grep -qF "$r11_b" <<<"$r11_item_out"; then
  echo "  PASS  item refuses two open runs without a selector"; pass=$((pass+1))
else
  echo "  FAIL  item must refuse two open runs without a selector (rc=$r11_item_rc)"; fail=$((fail+1))
fi

r11_prefix="$r11_a"
for ((r11_n=1; r11_n<${#r11_a}; r11_n++)); do
  r11_candidate="${r11_a:0:r11_n}"
  if [[ "$r11_b" != "$r11_candidate"* ]]; then r11_prefix="$r11_candidate"; break; fi
done
cp "$R11/.charles/runs/$r11_b/RUN.md" "$R11/r11-beta.before"
r11_phase_out="$(bash "$RS" phase "$R11" "plan selected phase" --run "$r11_prefix" 2>&1)"; r11_phase_rc=$?
if [ "$r11_phase_rc" -eq 0 ] && grep -qF 'plan selected phase' "$R11/.charles/runs/$r11_a/RUN.md" \
  && cmp -s "$R11/.charles/runs/$r11_b/RUN.md" "$R11/r11-beta.before"; then
  echo "  PASS  phase prefix writes only to the selected run"; pass=$((pass+1))
else
  echo "  FAIL  phase prefix must write only to the selected run (rc=$r11_phase_rc)"; fail=$((fail+1))
fi

r11_close_out="$(bash "$RS" close "$R11" "selected outcome" --run "$r11_a" --spec docs/specs/alpha.md --force 2>&1)"; r11_close_rc=$?
if [ "$r11_close_rc" -eq 0 ] && grep -q '^## Outcome$' "$R11/.charles/runs/$r11_a/RUN.md" \
  && ! grep -q '^## Outcome$' "$R11/.charles/runs/$r11_b/RUN.md"; then
  echo "  PASS  close --run closes the selected run, not the newest"; pass=$((pass+1))
else
  echo "  FAIL  close --run must close only the selected run (rc=$r11_close_rc)"; fail=$((fail+1))
fi
r11_show_out="$(bash "$RS" show "$R11" 2>&1)"; r11_show_rc=$?
if [ "$r11_show_rc" -eq 0 ] && grep -qF "showing run: $r11_b" <<<"$r11_show_out"; then
  echo "  PASS  show names the run it defaults to"; pass=$((pass+1))
else
  echo "  FAIL  show must name its defaulted run (rc=$r11_show_rc)"; fail=$((fail+1))
fi

R11D="$BOX/r11-defer"; mkdir -p "$R11D"
r11d_a="$(bash "$RS" init "$R11D" feature "defer alpha" 2>/dev/null)"
r11d_b="$(bash "$RS" init "$R11D" feature "defer beta" 2>/dev/null)"
cp "$R11D/.charles/runs/$r11d_b/RUN.md" "$R11D/defer-beta.before"
r11_defer_out="$(bash "$RS" defer "$R11D" "selected deferred item" --run "$r11d_a" 2>&1)"; r11_defer_rc=$?
if [ "$r11_defer_rc" -eq 0 ] && grep -qF 'selected deferred item' "$R11D/.charles/runs/$r11d_a/RUN.md" \
  && cmp -s "$R11D/.charles/runs/$r11d_b/RUN.md" "$R11D/defer-beta.before"; then
  echo "  PASS  defer --run targets the selected open run"; pass=$((pass+1))
else
  echo "  FAIL  defer --run must target only the selected open run (rc=$r11_defer_rc)"; fail=$((fail+1))
fi

# init --spec must reject the same unusable paths as the later spec verb.
INITSPEC="$BOX/init-spec"; mkdir -p "$INITSPEC/docs/specs"
printf '# Valid plan\n' > "$INITSPEC/docs/specs/valid.md"
printf '# Outside plan\n' > "$BOX/init-outside.md"
init_missing_out="$(bash "$RS" init "$INITSPEC" feature "missing init spec" --spec docs/specs/missing.md 2>&1)"; init_missing_rc=$?
if [ "$init_missing_rc" -eq 2 ] && grep -qF 'does not exist or is unreadable' <<<"$init_missing_out" \
  && [ ! -d "$INITSPEC/.charles/runs" ]; then
  echo "  PASS  init --spec refuses a missing path before creating a run"; pass=$((pass+1))
else
  echo "  FAIL  init --spec must refuse a missing path before creating a run (rc=$init_missing_rc)"; fail=$((fail+1))
fi
init_outside_out="$(bash "$RS" init "$INITSPEC" feature "outside init spec" --spec ../init-outside.md 2>&1)"; init_outside_rc=$?
if [ "$init_outside_rc" -eq 2 ] && grep -qF 'resolves outside the repository' <<<"$init_outside_out" \
  && [ ! -d "$INITSPEC/.charles/runs" ]; then
  echo "  PASS  init --spec refuses an outside path before creating a run"; pass=$((pass+1))
else
  echo "  FAIL  init --spec must refuse an outside path before creating a run (rc=$init_outside_rc)"; fail=$((fail+1))
fi
init_valid_run="$(bash "$RS" init "$INITSPEC" feature "valid init spec" --spec docs/specs/valid.md 2>/dev/null)"; init_valid_rc=$?
if [ "$init_valid_rc" -eq 0 ] && grep -qF -- '- spec: docs/specs/valid.md' "$INITSPEC/.charles/runs/$init_valid_run/RUN.md"; then
  echo "  PASS  init --spec records a validated in-repo path"; pass=$((pass+1))
else
  echo "  FAIL  init --spec must record a valid in-repo path (rc=$init_valid_rc)"; fail=$((fail+1))
fi

# A run created before init learned --spec can be repaired in place, then gated
# against the attached plan like any other run.
SPECBIND="$BOX/spec-bind"; mkdir -p "$SPECBIND/bin" "$SPECBIND/docs/specs" \
  "$SPECBIND/.charles/runs/legacy-run"
printf '#!/usr/bin/env bash\nexit 0\n' > "$SPECBIND/bin/codex"; chmod +x "$SPECBIND/bin/codex"
printf '# Old plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. old requirement**\n' > "$SPECBIND/docs/specs/old.md"
printf '# New plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. replacement requirement**\n' > "$SPECBIND/docs/specs/new.md"
printf '# Run legacy-run\n\n- flow: feature\n- started: now\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$SPECBIND/.charles/runs/legacy-run/RUN.md"
printf '# Outside plan\n\n- [ ] **R1. outside requirement**\n' > "$BOX/outside-plan.md"
bind_before="$(cat "$SPECBIND/.charles/runs/legacy-run/RUN.md")"
outside_bind_out="$(bash "$RS" spec "$SPECBIND" "$BOX/outside-plan.md" --run legacy-run 2>&1)"; outside_bind_rc=$?
if [ "$outside_bind_rc" -eq 2 ] && grep -qF 'resolves outside the repository' <<<"$outside_bind_out" \
  && [ "$(cat "$SPECBIND/.charles/runs/legacy-run/RUN.md")" = "$bind_before" ]; then
  echo "  PASS  run-state spec refuses a path outside the repository"; pass=$((pass+1))
else
  echo "  FAIL  run-state spec must apply the repository containment rule (rc=$outside_bind_rc)"; fail=$((fail+1))
fi
bind_out="$(bash "$RS" spec "$SPECBIND" docs/specs/old.md --run legacy-run 2>&1)"; bind_rc=$?
if [ "$bind_rc" -eq 0 ] && grep -qF 'bound spec: docs/specs/old.md to run: legacy-run' <<<"$bind_out" \
  && grep -q '^\- spec: docs/specs/old.md$' "$SPECBIND/.charles/runs/legacy-run/RUN.md"; then
  echo "  PASS  run-state spec binds a plan to the selected legacy run"; pass=$((pass+1))
else
  echo "  FAIL  run-state spec must bind the selected legacy run (rc=$bind_rc)"; fail=$((fail+1))
fi
mkdir -p "$SPECBIND/fail-bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$SPECBIND/fail-bin/mv"; chmod +x "$SPECBIND/fail-bin/mv"
bind_before="$(cat "$SPECBIND/.charles/runs/legacy-run/RUN.md")"
failed_bind_out="$(PATH="$SPECBIND/fail-bin:$PATH" bash "$RS" spec "$SPECBIND" docs/specs/new.md --run legacy-run 2>&1)"; failed_bind_rc=$?
if [ "$failed_bind_rc" -ne 0 ] && ! grep -qF 'bound spec:' <<<"$failed_bind_out" \
  && [ "$(cat "$SPECBIND/.charles/runs/legacy-run/RUN.md")" = "$bind_before" ]; then
  echo "  PASS  failed spec bind exits non-zero without success output"; pass=$((pass+1))
else
  echo "  FAIL  failed spec bind must fail without printing success (rc=$failed_bind_rc)"; fail=$((fail+1))
fi
bind_dispatch_out="$(PATH="$SPECBIND/bin:$PATH" CHARLES_STATE_DIR="$SPECBIND/state" \
  bash "$RUN_SH" --lane implement --dir "$SPECBIND" --run legacy-run --req R1 \
  --no-fallback --timeout 2 "bound spec" 2>&1)"; bind_dispatch_rc=$?
if [ "$bind_dispatch_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' "$SPECBIND/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  attached spec permits a requirement-scoped implement dispatch"; pass=$((pass+1))
else
  echo "  FAIL  attached spec must permit --req dispatch (rc=$bind_dispatch_rc)"; fail=$((fail+1))
fi
bash "$RS" spec "$SPECBIND" docs/specs/new.md --run legacy-run >/dev/null 2>&1
if [ "$(grep -c '^\- spec: ' "$SPECBIND/.charles/runs/legacy-run/RUN.md")" -eq 1 ] \
  && grep -q '^\- spec: docs/specs/new.md$' "$SPECBIND/.charles/runs/legacy-run/RUN.md" \
  && ! grep -q '^\- spec: docs/specs/old.md$' "$SPECBIND/.charles/runs/legacy-run/RUN.md"; then
  echo "  PASS  run-state spec replaces the existing spec field"; pass=$((pass+1))
else
  echo "  FAIL  run-state spec must replace, not append, the spec field"; fail=$((fail+1))
fi
missing_bind_out="$(bash "$RS" spec "$SPECBIND" docs/specs/missing.md --run legacy-run 2>&1)"; missing_bind_rc=$?
if [ "$missing_bind_rc" -eq 2 ] && grep -qF 'docs/specs/missing.md' <<<"$missing_bind_out"; then
  echo "  PASS  run-state spec refuses a nonexistent path"; pass=$((pass+1))
else
  echo "  FAIL  run-state spec must refuse a nonexistent path (rc=$missing_bind_rc)"; fail=$((fail+1))
fi
mkdir -p "$SPECBIND/.charles/runs/second-run"
printf '# Run second-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$SPECBIND/.charles/runs/second-run/RUN.md"
multi_bind_out="$(bash "$RS" spec "$SPECBIND" docs/specs/old.md 2>&1)"; multi_bind_rc=$?
if [ "$multi_bind_rc" -eq 2 ] && grep -qF 'legacy-run' <<<"$multi_bind_out" \
  && grep -qF 'second-run' <<<"$multi_bind_out" && grep -qF -- '--run <id>' <<<"$multi_bind_out"; then
  echo "  PASS  run-state spec refuses two open runs without a selector"; pass=$((pass+1))
else
  echo "  FAIL  run-state spec must refuse two open runs without a selector (rc=$multi_bind_rc)"; fail=$((fail+1))
fi

# A spec bind must share the writer lock with phase updates, or its mv can erase
# a phase written from the same open run.
RACESTATE="$BOX/spec-race"; mkdir -p "$RACESTATE/docs/specs"
printf '# Race plan\n' > "$RACESTATE/docs/specs/race.md"
race_run="$(bash "$RS" init "$RACESTATE" feature "spec race" --spec docs/specs/race.md 2>/dev/null)"
mkdir -p "$RACESTATE/.charles"
(
  flock 9
  : > "$RACESTATE/lock-ready"
  while [ ! -e "$RACESTATE/release-lock" ]; do sleep 0.02; done
) 9>"$RACESTATE/.charles/run-state.lock" &
race_holder=$!
race_ready=0
for _ in $(seq 1 100); do
  if [ -e "$RACESTATE/lock-ready" ]; then race_ready=1; break; fi
  sleep 0.02
done
(
  bash "$RS" spec "$RACESTATE" docs/specs/race.md --run "$race_run" > "$RACESTATE/spec.out" 2>&1
  printf '%s\n' "$?" > "$RACESTATE/spec.rc"
  : > "$RACESTATE/spec.done"
) &
race_spec_pid=$!
(
  bash "$RS" phase "$RACESTATE" "plan serialized phase" --run "$race_run" > "$RACESTATE/phase.out" 2>&1
  printf '%s\n' "$?" > "$RACESTATE/phase.rc"
  : > "$RACESTATE/phase.done"
) &
race_phase_pid=$!
sleep 0.1
race_waiting=1
[ ! -e "$RACESTATE/spec.done" ] || race_waiting=0
[ ! -e "$RACESTATE/phase.done" ] || race_waiting=0
touch "$RACESTATE/release-lock"
wait "$race_holder" 2>/dev/null
wait "$race_spec_pid" 2>/dev/null
wait "$race_phase_pid" 2>/dev/null
if [ "$race_ready" -eq 1 ] && [ "$race_waiting" -eq 1 ] \
  && [ "$(cat "$RACESTATE/spec.rc" 2>/dev/null)" = 0 ] \
  && [ "$(cat "$RACESTATE/phase.rc" 2>/dev/null)" = 0 ] \
  && grep -qF 'plan serialized phase' "$RACESTATE/.charles/runs/$race_run/RUN.md" \
  && grep -qF -- '- spec: docs/specs/race.md' "$RACESTATE/.charles/runs/$race_run/RUN.md"; then
  echo "  PASS  spec binding serializes with concurrent phase writes"; pass=$((pass+1))
else
  echo "  FAIL  spec binding must preserve a concurrent phase write"; fail=$((fail+1))
fi

R11M="$BOX/r11-mismatch"; mkdir -p "$R11M/docs/specs"
for plan in first second third; do
  printf '# Plan\n\n## Sign-off\n\n- [x] %s\n' "$plan" > "$R11M/docs/specs/$plan.md"
done
bash "$RS" init "$R11M" feature "first run" --spec docs/specs/first.md >/dev/null
bash "$RS" init "$R11M" feature "second run" --spec docs/specs/second.md >/dev/null
r11_newest_path="$(find "$R11M/.charles/runs" -mindepth 1 -maxdepth 1 -type d -print | sort -r | head -1)"
r11_newest="${r11_newest_path##*/}"
r11_recorded="$(sed -n 's/^- spec: //p' "$r11_newest_path/RUN.md" | head -1)"
r11_mismatch_out="$(bash "$RS" close "$R11M" "wrong plan" --run "$r11_newest" --spec docs/specs/third.md --force 2>&1)"; r11_mismatch_rc=$?
if [ "$r11_mismatch_rc" -eq 2 ] \
  && grep -qF "recorded spec: $r11_recorded" <<<"$r11_mismatch_out" \
  && grep -qF -- '--spec given:  docs/specs/third.md' <<<"$r11_mismatch_out" \
  && ! grep -q '^## Outcome$' "$r11_newest_path/RUN.md"; then
  echo "  PASS  close refuses a spec that disagrees with the selected run"; pass=$((pass+1))
else
  echo "  FAIL  close must name both sides of a spec mismatch (rc=$r11_mismatch_rc)"; fail=$((fail+1))
fi

R11L="$BOX/r11-legacy"; mkdir -p "$R11L/docs/specs"
printf '# Plan\n\n## Sign-off\n\n- [x] legacy close\n' > "$R11L/docs/specs/legacy.md"
r11_legacy="$(bash "$RS" init "$R11L" feature "legacy run" 2>/dev/null)"
r11_legacy_out="$(bash "$RS" close "$R11L" "legacy outcome" --run "$r11_legacy" --spec docs/specs/legacy.md --force 2>&1)"; r11_legacy_rc=$?
if [ "$r11_legacy_rc" -eq 0 ] && grep -q '^## Outcome$' "$R11L/.charles/runs/$r11_legacy/RUN.md"; then
  echo "  PASS  close accepts --spec for a run with no recorded spec"; pass=$((pass+1))
else
  echo "  FAIL  close must accept --spec for an older run without recorded spec (rc=$r11_legacy_rc)"; fail=$((fail+1))
fi

DEFER="$BOX/defer"; mkdir -p "$DEFER/docs/specs"
printf 'green = "true"\n' > "$DEFER/.charles.toml"
printf '# Plan\n\n## Sign-off\n\n- [x] shipped one\n- [x] shipped two\n' > "$DEFER/docs/specs/p.md"
defer_run="$(bash "$RS" init "$DEFER" feature "defer test" --spec docs/specs/p.md 2>/dev/null)"
defer_item_out="$(bash "$RS" defer "$DEFER" "new discovery" 2>&1)"
if grep -qF 'recorded item: DEFERRED — new discovery' <<<"$defer_item_out" \
  && grep -qF 'DEFERRED' "$DEFER/.charles/runs/$defer_run/RUN.md"; then
  echo "  PASS  defer records a DEFERRED run item in one command"; pass=$((pass+1))
else
  echo "  FAIL  defer must record a DEFERRED run item"; fail=$((fail+1))
fi
defer_close_out="$(bash "$RS" close "$DEFER" done --spec docs/specs/p.md --force 2>&1)"; defer_close_rc=$?
if [ "$defer_close_rc" -eq 0 ] && grep -qF '2 requirements shipped, 1 items deferred' <<<"$defer_close_out"; then
  echo "  PASS  close reports shipped requirements and deferred items"; pass=$((pass+1))
else
  echo "  FAIL  close must report shipped requirements and deferred items (rc=$defer_close_rc)"; fail=$((fail+1))
fi

# --- [writer-lock] concurrent-writer lock ---------------------------------------------------
# A fake `codex` on PATH lets us produce a process whose cmdline matches what the
# lock greps for, without dispatching anything real.
if grep -qE '^TIMEOUT=2700([[:space:]]|$)' "$RUN_SH"; then
  echo "  PASS  codex-run uses the 2700s default"; pass=$((pass+1))
else
  echo "  FAIL  codex-run must use the 2700s default"; fail=$((fail+1))
fi
LOCKDIR="$BOX/locktest"; mkdir -p "$LOCKDIR/bin"
printf '#!/usr/bin/env bash\nsleep 25\n' > "$LOCKDIR/bin/codex"; chmod +x "$LOCKDIR/bin/codex"

mkdir -p "$LOCKDIR/.charles"
# hold the real lock the way a live writer would, then try to start a second
( flock 9 && touch "$LOCKDIR/lock-ready" && while [ ! -f "$LOCKDIR/release-lock" ]; do sleep 0.05; done ) 9>"$LOCKDIR/.charles/implement.lock" &
decoy=$!
lock_ready=0
for _ in $(seq 1 100); do
  if [ -f "$LOCKDIR/lock-ready" ]; then lock_ready=1; break; fi
  kill -0 "$decoy" 2>/dev/null || break
  sleep 0.05
done

if [ "$lock_ready" -eq 1 ]; then
  out="$(CHARLES_STATE_DIR="$LOCKDIR/state" PATH="$LOCKDIR/bin:$PATH" bash "$RUN_SH" --lane implement --dir "$LOCKDIR" "second writer" 2>&1)"; rc=$?
  if [ "$rc" -eq 4 ] && grep -q 'REFUSING' <<<"$out"; then
    echo "  PASS  second writer on the same tree is refused"; pass=$((pass+1))
  else
    echo "  FAIL  second writer should have been refused (rc=$rc)"; fail=$((fail+1))
  fi
  if [ ! -s "$LOCKDIR/.charles/dispatches.jsonl" ]; then
    echo "  PASS  refused second writer writes no dispatch event"; pass=$((pass+1))
  else
    echo "  FAIL  refused second writer must not write a dispatch event"; fail=$((fail+1))
  fi
else
  echo "  FAIL  lock holder did not report readiness after flock"; fail=$((fail+1))
fi

# A read-only explore alongside the held writer is fine and must NOT be refused.
out="$(CHARLES_STATE_DIR="$LOCKDIR/state" PATH="$LOCKDIR/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$LOCKDIR" --no-fallback --timeout 2 "reader" 2>&1)"
if grep -q 'REFUSING' <<<"$out"; then
  echo "  FAIL  explore was refused; the lock must only guard writers"; fail=$((fail+1))
else
  echo "  PASS  explore alongside a writer is allowed"; pass=$((pass+1))
fi

rm -f "$LOCKDIR/.charles/dispatches.jsonl"
touch "$LOCKDIR/release-lock"
wait "$decoy" 2>/dev/null
out="$(CHARLES_STATE_DIR="$LOCKDIR/state" PATH="$LOCKDIR/bin:$PATH" bash "$RUN_SH" --lane implement --dir "$LOCKDIR" --no-fallback --timeout 2 "accepted" 2>&1)"; accepted_rc=$?
start_count="$(jq -r 'select(.event == "start") | .run' "$LOCKDIR/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
if [ "$accepted_rc" -ne 4 ] && [ "$start_count" -eq 1 ]; then
  echo "  PASS  accepted writer records one start after the lock"; pass=$((pass+1))
else
  echo "  FAIL  accepted writer should record one start after the lock (rc=$accepted_rc, got $start_count)"; fail=$((fail+1))
fi
lock_run="$(jq -r 'select(.event == "start") | .run' "$LOCKDIR/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
if jq -e --arg d "$LOCKDIR" --arg r "$lock_run" \
  'select(.event == "start" and .run == $r and .dir == $d) | select((.run | contains("/")) | not)' \
  "$LOCKDIR/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  new start carries resolved dir and basename run"; pass=$((pass+1))
else
  echo "  FAIL  new start identity fields are incomplete"; fail=$((fail+1))
fi
if jq -e --arg d "$LOCKDIR" --arg r "$lock_run" \
  'select(.event == "end" and .run == $r and .dir == $d)' \
  "$LOCKDIR/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  new end carries resolved dir and basename run"; pass=$((pass+1))
else
  echo "  FAIL  new end identity fields are incomplete"; fail=$((fail+1))
fi

# --- [req-scope] requirement-scoped implement dispatches ----------------------------------
REQDIR="$BOX/req-scope"; mkdir -p "$REQDIR/bin" "$REQDIR/docs/specs" "$REQDIR/.charles/runs/open-run"
printf '#!/usr/bin/env bash\n[ -z "${CHARLES_LANE_MARKER:-}" ] || : > "$CHARLES_LANE_MARKER"\nexit 0\n' \
  > "$REQDIR/bin/codex"; chmod +x "$REQDIR/bin/codex"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. first requirement**\n- [ ] **A3. second requirement**\n' \
  > "$REQDIR/docs/specs/plan.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQDIR/.charles/runs/open-run/RUN.md"
req_out="$(PATH="$REQDIR/bin:$PATH" CHARLES_STATE_DIR="$REQDIR/state" \
  bash "$RUN_SH" --lane implement --dir "$REQDIR" --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 2 ] && grep -qF 'docs/specs/plan.md' <<<"$req_out" \
  && [ ! -s "$REQDIR/.charles/dispatches.jsonl" ]; then
  echo "  PASS  open-run implement without --req is refused with its spec"; pass=$((pass+1))
else
  echo "  FAIL  open-run implement without --req must be refused (rc=$req_rc)"; fail=$((fail+1))
fi
req_out="$(PATH="$REQDIR/bin:$PATH" CHARLES_STATE_DIR="$REQDIR/state" \
  bash "$RUN_SH" --lane implement --dir "$REQDIR" --req R1,A3 --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1","A3"])' "$REQDIR/.charles/dispatches.jsonl" >/dev/null 2>&1 \
  && jq -e 'select(.event == "end" and .req == ["R1","A3"])' "$REQDIR/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  implement records validated req identifiers on both events"; pass=$((pass+1))
else
  echo "  FAIL  implement must record validated req identifiers (rc=$req_rc)"; fail=$((fail+1))
fi
: > "$REQDIR/.charles/dispatches.jsonl"
rm -f "$REQDIR/lane-ran"
req_out="$(PATH="$REQDIR/bin:$PATH" CHARLES_STATE_DIR="$REQDIR/state" \
  CHARLES_LANE_MARKER="$REQDIR/lane-ran" bash "$RUN_SH" --lane implement --dir "$REQDIR" \
  --req $'R1\nR9' --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 2 ] && grep -qF 'requirement R9 is not in' <<<"$req_out" \
  && [ ! -s "$REQDIR/.charles/dispatches.jsonl" ] && [ ! -e "$REQDIR/lane-ran" ]; then
  echo "  PASS  invalid whitespace-separated req is refused before dispatch"; pass=$((pass+1))
else
  echo "  FAIL  invalid whitespace-separated req must refuse without a lane (rc=$req_rc)"; fail=$((fail+1))
fi

REQMATCH="$BOX/req-matcher"; mkdir -p "$REQMATCH/bin" "$REQMATCH/docs/specs" "$REQMATCH/.charles/runs/open-run"
cp "$REQDIR/bin/codex" "$REQMATCH/bin/codex"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. own convention**\n- **A1** alternate convention\n- [X] **R1.1. dotted identifier**\n- **R2.3b** suffixed identifier\n- [x] **X2c. suffixed identifier**\n\n## Sign-off\n\n- [x] **R9. sign-off only**\n- [x] **R1.1-R1.3** ranged sign-off\n' \
  > "$REQMATCH/docs/specs/matcher.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/matcher.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQMATCH/.charles/runs/open-run/RUN.md"
matcher_out="$(PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
  bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req A1 --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; matcher_rc=$?
if [ "$matcher_rc" -eq 0 ]; then
  echo "  PASS  alternate requirement bullet convention validates"; pass=$((pass+1))
else
  echo "  FAIL  alternate requirement bullet convention must validate (rc=$matcher_rc): $matcher_out"; fail=$((fail+1))
fi
matcher_out="$(PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
  bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req R1.1,R2.3b,X2c --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; matcher_rc=$?
if [ "$matcher_rc" -eq 0 ]; then
  echo "  PASS  dotted and suffixed requirement identifiers validate"; pass=$((pass+1))
else
  echo "  FAIL  dotted and suffixed requirement identifiers must validate (rc=$matcher_rc): $matcher_out"; fail=$((fail+1))
fi
matcher_bad=1
for matcher_req in R9 R1.2; do
  matcher_out="$(PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
    bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req "$matcher_req" --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; matcher_rc=$?
  if [ "$matcher_rc" -ne 2 ] || ! grep -qF "requirement $matcher_req is not in docs/specs/matcher.md" <<<"$matcher_out"; then
    matcher_bad=0
  fi
done
if [ "$matcher_bad" -eq 1 ]; then
  echo "  PASS  Sign-off-only and ranged requirements are refused"; pass=$((pass+1))
else
  echo "  FAIL  Sign-off-only and ranged requirements must be refused"; fail=$((fail+1))
fi
matcher_out="$(PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
  bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req A9 --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; matcher_rc=$?
if [ "$matcher_rc" -eq 2 ] && grep -qF 'requirement A9 is not in docs/specs/matcher.md' <<<"$matcher_out"; then
  echo "  PASS  absent requirement names its id and plan"; pass=$((pass+1))
else
  echo "  FAIL  absent requirement must name its id and plan (rc=$matcher_rc)"; fail=$((fail+1))
fi
# Validation reads run and spec state, so it must wait on the run-state lock a
# concurrent close or spec bind holds; otherwise it can validate a stale spec.
mkdir -p "$REQMATCH/.charles"
rm -f "$REQMATCH/scope-ready" "$REQMATCH/scope-release" "$REQMATCH/scope.done"
(
  flock 9
  : > "$REQMATCH/scope-ready"
  while [ ! -e "$REQMATCH/scope-release" ]; do sleep 0.02; done
) 9>"$REQMATCH/.charles/run-state.lock" &
scope_holder=$!
for _ in $(seq 1 250); do [ -e "$REQMATCH/scope-ready" ] && break; sleep 0.02; done
[ -e "$REQMATCH/scope-ready" ] || { echo "  FAIL  run-state lock holder never became ready"; fail=$((fail+1)); }
(
  PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
    bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req R1 --validate-only --no-fallback --timeout 2 "scope" \
    > "$REQMATCH/scope.out" 2>&1
  printf '%s\n' "$?" > "$REQMATCH/scope.rc"
  : > "$REQMATCH/scope.done"
) &
scope_pid=$!
scope_waited=1
for _ in $(seq 1 100); do # 2s of holding the lock; unlocked validation finishes well inside it
  [ ! -e "$REQMATCH/scope.done" ] || { scope_waited=0; break; }
  sleep 0.02
done
touch "$REQMATCH/scope-release"
wait "$scope_holder" 2>/dev/null
wait "$scope_pid" 2>/dev/null
if [ "$scope_waited" -eq 1 ] && [ "$(cat "$REQMATCH/scope.rc" 2>/dev/null)" = 0 ]; then
  echo "  PASS  requirement validation waits on the run-state lock"; pass=$((pass+1))
else
  echo "  FAIL  requirement validation must wait on the run-state lock (waited=$scope_waited rc=$(cat "$REQMATCH/scope.rc" 2>/dev/null))"; fail=$((fail+1))
fi
# A full dispatch takes and releases the same lock around the start event, and
# the engine must not inherit it: the stub probes the lock by path.
mkdir -p "$REQMATCH/bin-inh"
printf '#!/usr/bin/env bash\nif flock -n "$LOCKPROBE" true; then echo free > "$LOCKPROBE.result"; else echo held > "$LOCKPROBE.result"; fi\nexit 0\n' \
  > "$REQMATCH/bin-inh/codex"; chmod +x "$REQMATCH/bin-inh/codex"
rm -f "$REQMATCH/.charles/run-state.lock.result"
inh_out="$(LOCKPROBE="$REQMATCH/.charles/run-state.lock" PATH="$REQMATCH/bin-inh:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
  bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req R1 --no-fallback --timeout 5 "scope" 2>&1)"; inh_rc=$?
if [ "$inh_rc" -eq 0 ] && [ "$(cat "$REQMATCH/.charles/run-state.lock.result" 2>/dev/null)" = free ] \
  && jq -e 'select(.event == "start")' "$REQMATCH/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  full dispatch releases the run-state lock before the engine runs"; pass=$((pass+1))
else
  echo "  FAIL  engine must not inherit the run-state lock (rc=$inh_rc result=$(cat "$REQMATCH/.charles/run-state.lock.result" 2>/dev/null)): $inh_out"; fail=$((fail+1))
fi
# Run-state lock span: fail closed, held across log_start, correct path from a
# subdirectory and a linked worktree, and not inherited by any child.
SPANBIN="$REQMATCH/bin-span"; mkdir -p "$SPANBIN"
real_jq="$(command -v jq)"
# Wrapper probes the lock at the moment log_start builds the start event.
cat > "$SPANBIN/jq" <<EOS
#!/usr/bin/env bash
case " \$* " in *" --arg lane "*) [ -e "\$LOCKPROBE.logstart" ] || if flock -n "\$LOCKPROBE" true; then printf free; else printf held; fi > "\$LOCKPROBE.logstart" ;; esac
exec "$real_jq" "\$@"
EOS
cat > "$SPANBIN/codex" <<'EOS'
#!/usr/bin/env bash
# Any process still holding the run-state lock open after release is an inherited fd.
n="$(ls -l /proc/[0-9]*/fd/* 2>/dev/null | grep -cF -- "-> $LOCKPROBE")"
printf '%s' "$n" > "$LOCKPROBE.holders"
exit 0
EOS
chmod +x "$SPANBIN/jq" "$SPANBIN/codex"
rm -f "$REQMATCH/.charles/run-state.lock".logstart "$REQMATCH/.charles/run-state.lock".holders
: > "$REQMATCH/.charles/dispatches.jsonl"
span_out="$(LOCKPROBE="$REQMATCH/.charles/run-state.lock" PATH="$SPANBIN:$PATH" CHARLES_STATE_DIR="$REQMATCH/state" \
  timeout 60 bash "$RUN_SH" --lane implement --dir "$REQMATCH" --req R1 --no-fallback --timeout 30 "scope" 2>&1)"; span_rc=$?
span_logstart="$(cat "$REQMATCH/.charles/run-state.lock.logstart" 2>/dev/null)"
span_holders="$(cat "$REQMATCH/.charles/run-state.lock.holders" 2>/dev/null)"
if [ "$span_rc" -eq 0 ] && [ "$span_logstart" = held ] && [ "$span_holders" = 0 ]; then
  echo "  PASS  lock is held at log_start and no process holds it once the engine runs"; pass=$((pass+1))
else
  echo "  FAIL  lock must be held at log_start and not inherited (rc=$span_rc logstart=$span_logstart holders=$span_holders): $span_out"; fail=$((fail+1))
fi
# No run-state.sh call may sit inside the locked span (it would wait on our own lock).
if [ "$(grep -v '^[[:space:]]*#' "$RUN_SH" | grep -c 'run-state\.sh')" = 0 ]; then
  echo "  PASS  codex-run never calls run-state.sh inside the locked span"; pass=$((pass+1))
else
  echo "  FAIL  codex-run.sh must not call run-state.sh while holding the run-state lock"; fail=$((fail+1))
fi

# Unopenable lock file: refuse, do not validate unserialised.
LOCKFAIL="$BOX/lock-fail"; mkdir -p "$LOCKFAIL/.charles/run-state.lock"
lockfail_out="$(PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$LOCKFAIL/state" \
  bash "$RUN_SH" --lane implement --dir "$LOCKFAIL" --req R1 --validate-only --no-fallback "scope" 2>&1)"; lockfail_rc=$?
if [ "$lockfail_rc" -eq 6 ] && grep -qF 'cannot open the run-state lock' <<<"$lockfail_out"; then
  echo "  PASS  unopenable run-state lock refuses the dispatch"; pass=$((pass+1))
else
  echo "  FAIL  unopenable run-state lock must refuse (rc=$lockfail_rc): $lockfail_out"; fail=$((fail+1))
fi

# The lock file is the repo-root one from a subdirectory and from a linked worktree.
LOCKGIT="$BOX/lock-git"; mkdir -p "$LOCKGIT/docs/specs" "$LOCKGIT/sub" "$LOCKGIT/.charles/runs/open-run"
cp "$REQMATCH/docs/specs/matcher.md" "$LOCKGIT/docs/specs/matcher.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/matcher.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$LOCKGIT/.charles/runs/open-run/RUN.md"
printf '.charles/\n' > "$LOCKGIT/.gitignore"; : > "$LOCKGIT/sub/keep"
( cd "$LOCKGIT" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init \
  && git worktree add -q "$BOX/lock-git-wt" -b lockwt ) >/dev/null 2>&1
for lock_dir in "$LOCKGIT/sub" "$BOX/lock-git-wt"; do
  rm -f "$LOCKGIT/scope-ready" "$LOCKGIT/scope-release" "$LOCKGIT/scope.done" "$LOCKGIT/scope.rc"
  (
    flock 9
    : > "$LOCKGIT/scope-ready"
    while [ ! -e "$LOCKGIT/scope-release" ]; do sleep 0.02; done
  ) 9>"$LOCKGIT/.charles/run-state.lock" &
  lock_holder=$!
  for _ in $(seq 1 250); do [ -e "$LOCKGIT/scope-ready" ] && break; sleep 0.02; done
  (
    PATH="$REQMATCH/bin:$PATH" CHARLES_STATE_DIR="$LOCKGIT/state" \
      timeout 60 bash "$RUN_SH" --lane implement --dir "$lock_dir" --req R1 --validate-only --no-fallback "scope" >/dev/null 2>&1
    printf '%s\n' "$?" > "$LOCKGIT/scope.rc"
    : > "$LOCKGIT/scope.done"
  ) &
  lock_pid=$!
  lock_waited=1
  for _ in $(seq 1 100); do
    [ ! -e "$LOCKGIT/scope.done" ] || { lock_waited=0; break; }
    sleep 0.02
  done
  touch "$LOCKGIT/scope-release"
  wait "$lock_holder" 2>/dev/null; wait "$lock_pid" 2>/dev/null
  lock_rc="$(cat "$LOCKGIT/scope.rc" 2>/dev/null)"
  if [ "$lock_waited" -eq 1 ] && [ "$lock_rc" = 0 ]; then
    echo "  PASS  validation from ${lock_dir#$BOX/} waits on the repo-root run-state lock"; pass=$((pass+1))
  else
    echo "  FAIL  validation from ${lock_dir#$BOX/} must wait on the repo-root lock (waited=$lock_waited rc=$lock_rc)"; fail=$((fail+1))
  fi
done

malformed_ok=1
REQMAL="$BOX/req-malformed"; mkdir -p "$REQMAL"
for bad_id in lowercase1 1A R; do
  malformed_out="$(CHARLES_STATE_DIR="$REQMAL/state" \
    bash "$RUN_SH" --lane implement --dir "$REQMAL" --plan "$REQMAL/missing.md" --req "$bad_id" --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; malformed_rc=$?
  if [ "$malformed_rc" -ne 2 ] || ! grep -qF "invalid requirement identifier '$bad_id'" <<<"$malformed_out" \
    || grep -qF 'no readable plan file' <<<"$malformed_out"; then
    malformed_ok=0
  fi
done
for empty_req in "" " "; do
  empty_out="$(CHARLES_STATE_DIR="$REQMAL/state" \
    bash "$RUN_SH" --lane implement --dir "$REQMAL" --plan "$REQMAL/missing.md" --req "$empty_req" --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; empty_rc=$?
  if [ "$empty_rc" -ne 2 ] || ! grep -qF -- '--req needs at least one requirement identifier' <<<"$empty_out"; then
    malformed_ok=0
  fi
done
comma_out="$(PATH="$REQDIR/bin:$PATH" CHARLES_STATE_DIR="$REQDIR/state" \
  bash "$RUN_SH" --lane implement --dir "$REQDIR" --req 'R1,' --validate-only --no-fallback --timeout 2 "scope" 2>&1)"; comma_rc=$?
if [ "$comma_rc" -eq 2 ] && grep -qF "invalid requirement identifier ''" <<<"$comma_out"; then
  echo "  PASS  trailing requirement separator is refused"; pass=$((pass+1))
else
  echo "  FAIL  trailing requirement separator must refuse an empty identifier (rc=$comma_rc)"; fail=$((fail+1))
fi
if [ "$malformed_ok" -eq 1 ]; then
  echo "  PASS  malformed and empty requirement identifiers refuse before plan read"; pass=$((pass+1))
else
  echo "  FAIL  malformed and empty requirement identifiers must refuse before plan read"; fail=$((fail+1))
fi

REQWT="$BOX/req-worktree"; mkdir -p "$REQWT/bin" "$REQWT/main/docs/specs"
(
  cd "$REQWT/main" && git init -q && git config user.name tester \
    && git config user.email tester@example.invalid \
    && printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. worktree requirement**\n' > docs/specs/plan.md \
    && git add . && git commit -qm init
)
git -C "$REQWT/main" worktree add -q "$REQWT/worktree" HEAD
mkdir -p "$REQWT/main/.charles/runs/open-run"
cp "$REQDIR/bin/codex" "$REQWT/bin/codex"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQWT/main/.charles/runs/open-run/RUN.md"
rm -f "$REQWT/lane-ran"
req_wt_out="$(PATH="$REQWT/bin:$PATH" CHARLES_STATE_DIR="$REQWT/state" \
  CHARLES_LANE_MARKER="$REQWT/lane-ran" bash "$RUN_SH" --lane implement --dir "$REQWT/worktree" \
  --run open-run --no-fallback --timeout 2 "scope" 2>&1)"; req_wt_rc=$?
wt_state_out="$(bash "$RS" phase "$REQWT/worktree" "plan worktree state phase" --run open-run 2>&1)"; wt_state_rc=$?
if [ "$req_wt_rc" -eq 2 ] && grep -qF 'docs/specs/plan.md' <<<"$req_wt_out" \
  && [ ! -s "$REQWT/worktree/.charles/dispatches.jsonl" ] && [ ! -e "$REQWT/lane-ran" ] \
  && [ "$wt_state_rc" -eq 0 ] && grep -qF 'plan worktree state phase' "$REQWT/main/.charles/runs/open-run/RUN.md" \
  && ! grep -qF 'plan worktree state phase' "$REQWT/worktree/.charles/runs/open-run/RUN.md" 2>/dev/null; then
  echo "  PASS  worktree run-state and codex-run select the main repo run"; pass=$((pass+1))
else
  echo "  FAIL  worktree selectors must honor the main repo open run (codex=$req_wt_rc state=$wt_state_rc)"; fail=$((fail+1))
fi
# A run whose spec was written in a linked worktree (recorded absolute) passes
# codex-run's boundary check; a spec outside every worktree does not.
mkdir -p "$REQWT/outside"; cp "$REQWT/worktree/docs/specs/plan.md" "$REQWT/outside/plan.md"
sed -i "s|^- spec: .*|- spec: $(realpath "$REQWT/worktree/docs/specs/plan.md")|" "$REQWT/main/.charles/runs/open-run/RUN.md"
wt_spec_out="$(PATH="$REQWT/bin:$PATH" CHARLES_STATE_DIR="$REQWT/state" CHARLES_LANE_MARKER="$REQWT/lane-ran" \
  bash "$RUN_SH" --lane implement --dir "$REQWT/worktree" --run open-run --no-fallback --timeout 2 "scope" 2>&1)"
sed -i "s|^- spec: .*|- spec: $(realpath "$REQWT/outside/plan.md")|" "$REQWT/main/.charles/runs/open-run/RUN.md"
out_spec_out="$(PATH="$REQWT/bin:$PATH" CHARLES_STATE_DIR="$REQWT/state" CHARLES_LANE_MARKER="$REQWT/lane-ran" \
  bash "$RUN_SH" --lane implement --dir "$REQWT/worktree" --run open-run --no-fallback --timeout 2 "scope" 2>&1)"
if grep -q 'must name requirements' <<<"$wt_spec_out" && ! grep -q 'outside the repository' <<<"$wt_spec_out" \
  && grep -q 'outside the repository' <<<"$out_spec_out" && [ ! -e "$REQWT/lane-ran" ]; then
  echo "  PASS  codex-run accepts a run spec in a linked worktree and refuses one outside the repo"; pass=$((pass+1))
else
  echo "  FAIL  codex-run must accept a worktree spec and refuse an outside one"; fail=$((fail+1))
fi

REQAMB="$BOX/req-ambiguous"; mkdir -p "$REQAMB/bin" "$REQAMB/docs/specs" \
  "$REQAMB/.charles/runs/run-alpha-20260821" "$REQAMB/.charles/runs/run-beta-20260821"
cp "$REQDIR/bin/codex" "$REQAMB/bin/codex"
printf '# Plan alpha\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. alpha requirement**\n' > "$REQAMB/docs/specs/plan-alpha.md"
printf '# Plan beta\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **A3. beta requirement**\n' > "$REQAMB/docs/specs/plan-beta.md"
printf '# Run run-alpha-20260821\n\n- flow: feature\n- spec: docs/specs/plan-alpha.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQAMB/.charles/runs/run-alpha-20260821/RUN.md"
printf '# Run run-beta-20260821\n\n- flow: feature\n- spec: docs/specs/plan-beta.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"
req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 2 ] && grep -qF 'run-alpha-20260821' <<<"$req_out" \
  && grep -qF 'run-beta-20260821' <<<"$req_out" \
  && grep -qF -- '--run <id>' <<<"$req_out" && grep -qF 'CHARLES_RUN' <<<"$req_out"; then
  echo "  PASS  two open runs without a selector name both runs and the selector"; pass=$((pass+1))
else
  echo "  FAIL  two open runs without a selector must name both runs and the selector (rc=$req_rc)"; fail=$((fail+1))
fi

: > "$REQAMB/.charles/dispatches.jsonl"
req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run run-alpha-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
wrong_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run run-alpha-20260821 --req A3 \
  --no-fallback --timeout 2 "scope" 2>&1)"; wrong_rc=$?
if [ "$req_rc" -eq 0 ] && [ "$wrong_rc" -eq 2 ] \
  && grep -qF 'requirement A3 is not in docs/specs/plan-alpha.md' <<<"$wrong_out" \
  && jq -e 'select(.event == "start" and .req == ["R1"])' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --run full id selects its run and validates its spec"; pass=$((pass+1))
else
  echo "  FAIL  --run full id must validate --req against its spec (rc=$req_rc wrong=$wrong_rc)"; fail=$((fail+1))
fi

: > "$REQAMB/.charles/dispatches.jsonl"
req_out="$(CHARLES_RUN=run-beta-20260821 PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --req A3 --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["A3"])' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  CHARLES_RUN selects the right run and validates its spec"; pass=$((pass+1))
else
  echo "  FAIL  CHARLES_RUN must select and validate its run (rc=$req_rc)"; fail=$((fail+1))
fi

: > "$REQAMB/.charles/dispatches.jsonl"
req_out="$(CHARLES_RUN=run-beta-20260821 PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run run-alpha-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --run takes precedence over CHARLES_RUN"; pass=$((pass+1))
else
  echo "  FAIL  --run must take precedence over CHARLES_RUN (rc=$req_rc)"; fail=$((fail+1))
fi

# R4 edges: every run stale and no plan -> still ambiguous; --plan beats staleness.
touch -d '3 days ago' "$REQAMB/.charles/runs/run-alpha-20260821/RUN.md" "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"
r4_all_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; r4_all_rc=$?
: > "$REQAMB/.charles/dispatches.jsonl"
r4_sp_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --plan docs/specs/plan-beta.md --req A3 --no-fallback --timeout 2 "scope" 2>&1)"; r4_sp_rc=$?
if [ "$r4_all_rc" -eq 2 ] && grep -qF 'multiple open runs' <<<"$r4_all_out" && [ "$r4_sp_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .flow_run_id == "run-beta-20260821")' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  all-stale runs stay ambiguous; --plan wins even against a stale run"; pass=$((pass+1))
else
  echo "  FAIL  all-stale / stale-plan selection is wrong (rc=$r4_all_rc/$r4_sp_rc): $r4_all_out $r4_sp_out"; fail=$((fail+1))
fi
touch "$REQAMB/.charles/runs/run-alpha-20260821/RUN.md" "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"

# R4: runs idle over a day are ignored without a selector; --plan picks its run.
touch -d '3 days ago' "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"
: > "$REQAMB/.charles/dispatches.jsonl"
r4_stale_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; r4_stale_rc=$?
if [ "$r4_stale_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .flow_run_id == "run-alpha-20260821")' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  a stale open run is ignored when choosing the run"; pass=$((pass+1))
else
  echo "  FAIL  a stale open run must be ignored (rc=$r4_stale_rc): $r4_stale_out"; fail=$((fail+1))
fi
touch "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"
: > "$REQAMB/.charles/dispatches.jsonl"
r4_plan_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --plan docs/specs/plan-beta.md --req A3 --no-fallback --timeout 2 "scope" 2>&1)"; r4_plan_rc=$?
if [ "$r4_plan_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .flow_run_id == "run-beta-20260821")' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --plan selects the open run whose spec matches"; pass=$((pass+1))
else
  echo "  FAIL  --plan must select the run with that spec (rc=$r4_plan_rc): $r4_plan_out"; fail=$((fail+1))
fi

: > "$REQAMB/.charles/dispatches.jsonl"
req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run run-al --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  unambiguous run prefix selects its run"; pass=$((pass+1))
else
  echo "  FAIL  unambiguous run prefix must select its run (rc=$req_rc)"; fail=$((fail+1))
fi

: > "$REQAMB/.charles/dispatches.jsonl"
req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run alpha-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' "$REQAMB/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  mid-id substring selects a unique run in codex-run"; pass=$((pass+1))
else
  echo "  FAIL  codex-run must accept a unique mid-id substring (rc=$req_rc)"; fail=$((fail+1))
fi
state_sub_out="$(CHARLES_RUN= bash "$RS" phase "$REQAMB" "plan mid-id phase" --run alpha-20260821 2>&1)"; state_sub_rc=$?
if [ "$state_sub_rc" -eq 0 ] && grep -qF 'plan mid-id phase' "$REQAMB/.charles/runs/run-alpha-20260821/RUN.md" \
  && ! grep -qF 'plan mid-id phase' "$REQAMB/.charles/runs/run-beta-20260821/RUN.md"; then
  echo "  PASS  mid-id substring selects a unique run in run-state"; pass=$((pass+1))
else
  echo "  FAIL  run-state must accept a unique mid-id substring (rc=$state_sub_rc)"; fail=$((fail+1))
fi

req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run 20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
state_sub_out="$(CHARLES_RUN= bash "$RS" phase "$REQAMB" "ambiguous substring" --run 20260821 2>&1)"; state_sub_rc=$?
if [ "$req_rc" -eq 2 ] && [ "$state_sub_rc" -eq 2 ] \
  && grep -qF 'run-alpha-20260821' <<<"$req_out" && grep -qF 'run-beta-20260821' <<<"$req_out" \
  && grep -qF 'run-alpha-20260821' <<<"$state_sub_out" && grep -qF 'run-beta-20260821' <<<"$state_sub_out"; then
  echo "  PASS  ambiguous substring names both candidates in both selectors"; pass=$((pass+1))
else
  echo "  FAIL  ambiguous substring must name both candidates (codex=$req_rc run-state=$state_sub_rc)"; fail=$((fail+1))
fi

REQEXACT="$BOX/req-exact"; mkdir -p "$REQEXACT/bin" "$REQEXACT/docs/specs" \
  "$REQEXACT/.charles/runs/run-target" "$REQEXACT/.charles/runs/prefix-run-target-suffix"
cp "$REQDIR/bin/codex" "$REQEXACT/bin/codex"
printf '# Target plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. target requirement**\n' > "$REQEXACT/docs/specs/target.md"
printf '# Other plan\n\n- [ ] **A3. other requirement**\n' > "$REQEXACT/docs/specs/other.md"
printf '# Run run-target\n\n- flow: feature\n- spec: docs/specs/target.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQEXACT/.charles/runs/run-target/RUN.md"
printf '# Run prefix-run-target-suffix\n\n- flow: feature\n- spec: docs/specs/other.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQEXACT/.charles/runs/prefix-run-target-suffix/RUN.md"
exact_state_out="$(CHARLES_RUN= bash "$RS" phase "$REQEXACT" "plan exact target" --run run-target 2>&1)"; exact_state_rc=$?
exact_codex_out="$(CHARLES_RUN= PATH="$REQEXACT/bin:$PATH" CHARLES_STATE_DIR="$REQEXACT/state" \
  bash "$RUN_SH" --lane implement --dir "$REQEXACT" --run run-target --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; exact_codex_rc=$?
if [ "$exact_state_rc" -eq 0 ] && [ "$exact_codex_rc" -eq 0 ] \
  && grep -qF 'plan exact target' "$REQEXACT/.charles/runs/run-target/RUN.md" \
  && ! grep -qF 'plan exact target' "$REQEXACT/.charles/runs/prefix-run-target-suffix/RUN.md"; then
  echo "  PASS  exact full id wins over a longer matching substring in both selectors"; pass=$((pass+1))
else
  echo "  FAIL  exact full id must win over a longer matching substring (run-state=$exact_state_rc codex=$exact_codex_rc)"; fail=$((fail+1))
fi

req_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run run- --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 2 ] && grep -qF "run selector 'run-' is ambiguous" <<<"$req_out" \
  && grep -qF 'run-alpha-20260821' <<<"$req_out" && grep -qF 'run-beta-20260821' <<<"$req_out"; then
  echo "  PASS  ambiguous run prefix names its candidates"; pass=$((pass+1))
else
  echo "  FAIL  ambiguous run prefix must name its candidates (rc=$req_rc)"; fail=$((fail+1))
fi

mkdir -p "$REQAMB/.charles/runs/closed-run-20260821"
printf '# Run closed-run-20260821\n\n- flow: feature\n- spec: docs/specs/plan-alpha.md\n\n## Outcome\n\nclosed\n' \
  > "$REQAMB/.charles/runs/closed-run-20260821/RUN.md"
closed_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run closed-run-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; closed_rc=$?
unknown_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run missing-run-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; unknown_rc=$?
if [ "$closed_rc" -eq 2 ] && [ "$unknown_rc" -eq 2 ] \
  && grep -qF "run selector 'closed-run-20260821'" <<<"$closed_out" \
  && grep -qF "run selector 'missing-run-20260821'" <<<"$unknown_out"; then
  echo "  PASS  closed and unknown run selectors are refused"; pass=$((pass+1))
else
  echo "  FAIL  closed and unknown run selectors must be refused (closed=$closed_rc unknown=$unknown_rc)"; fail=$((fail+1))
fi

mkdir -p "$REQAMB/.charles/runs/open-closed-run-20260821"
printf '# Run open-closed-run-20260821\n\n- flow: feature\n- spec: docs/specs/plan-alpha.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQAMB/.charles/runs/open-closed-run-20260821/RUN.md"
cp "$REQAMB/.charles/runs/open-closed-run-20260821/RUN.md" "$REQAMB/open-closed.before"
closed_collision_state_out="$(bash "$RS" phase "$REQAMB" "closed collision" --run closed-run-20260821 2>&1)"; closed_collision_state_rc=$?
closed_collision_codex_out="$(CHARLES_RUN= PATH="$REQAMB/bin:$PATH" CHARLES_STATE_DIR="$REQAMB/state" \
  bash "$RUN_SH" --lane implement --dir "$REQAMB" --run closed-run-20260821 --req R1 \
  --no-fallback --timeout 2 "scope" 2>&1)"; closed_collision_codex_rc=$?
if [ "$closed_collision_state_rc" -eq 2 ] && [ "$closed_collision_codex_rc" -eq 2 ] \
  && grep -qF "names a closed run" <<<"$closed_collision_state_out" \
  && grep -qF "names a closed run" <<<"$closed_collision_codex_out" \
  && cmp -s "$REQAMB/.charles/runs/open-closed-run-20260821/RUN.md" "$REQAMB/open-closed.before"; then
  echo "  PASS  exact closed id is refused before an open substring match in both selectors"; pass=$((pass+1))
else
  echo "  FAIL  exact closed id must not select an open substring (state=$closed_collision_state_rc codex=$closed_collision_codex_rc)"; fail=$((fail+1))
fi

REQNOSPEC="$BOX/req-no-spec"; mkdir -p "$REQNOSPEC/bin" "$REQNOSPEC/.charles/runs/open-run"
cp "$REQDIR/bin/codex" "$REQNOSPEC/bin/codex"
printf '# Run open-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$REQNOSPEC/.charles/runs/open-run/RUN.md"
req_out="$(PATH="$REQNOSPEC/bin:$PATH" CHARLES_STATE_DIR="$REQNOSPEC/state" \
  bash "$RUN_SH" --lane implement --dir "$REQNOSPEC" --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; req_rc=$?
if [ "$req_rc" -eq 2 ] && grep -qF 'has no associated spec' <<<"$req_out"; then
  echo "  PASS  requirement dispatch refuses an open run with no associated spec"; pass=$((pass+1))
else
  echo "  FAIL  missing open-run spec must refuse without guessing (rc=$req_rc)"; fail=$((fail+1))
fi

REQUNREAD="$BOX/req-unreadable"; mkdir -p "$REQUNREAD/bin" "$REQUNREAD/.charles/runs"
cp "$REQDIR/bin/codex" "$REQUNREAD/bin/codex"
chmod 000 "$REQUNREAD/.charles/runs"
req_unread_out="$(PATH="$REQUNREAD/bin:$PATH" CHARLES_STATE_DIR="$REQUNREAD/state" \
  bash "$RUN_SH" --lane implement --dir "$REQUNREAD" --no-fallback --timeout 2 "scope" 2>&1)"; req_unread_rc=$?
chmod 755 "$REQUNREAD/.charles/runs"
if [ "$req_unread_rc" -eq 2 ] && grep -qF 'cannot read run directory' <<<"$req_unread_out"; then
  echo "  PASS  unreadable run state refuses implement dispatch"; pass=$((pass+1))
else
  echo "  FAIL  unreadable run state must refuse dispatch (rc=$req_unread_rc)"; fail=$((fail+1))
fi

# --- [link-dispatcher] dispatcher symlink hook --------------------------------------------------
# Agents cannot rely on ${CLAUDE_PLUGIN_ROOT} expanding in their shell; when it
# did not, they hunted the filesystem and executed a live working copy. The hook
# gives them a stable `codex-run` instead.
DISPATCH_ROOT="$BOX/dispatcher-worktree"; mkdir -p "$DISPATCH_ROOT/scripts" "$DISPATCH_ROOT/.claude-plugin"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git init -q "$DISPATCH_ROOT"
printf '{"version":"2.34.0"}\n' > "$DISPATCH_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho dispatched\n' > "$DISPATCH_ROOT/scripts/codex-run.sh"
chmod +x "$DISPATCH_ROOT/scripts/codex-run.sh"

HOME_ORIG="$HOME"
export HOME="$BOX/fakehome"; mkdir -p "$HOME"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$DISPATCH_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK" \
    >"$BOX/dispatcher-refuse.out" 2>"$BOX/dispatcher-refuse.err"
); refuse_rc=$?
if [ "$refuse_rc" -eq 0 ] \
  && [ ! -e "$HOME/.local/bin/codex-run" ] && [ ! -L "$HOME/.local/bin/codex-run" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-refuse.err"; then
  echo "  PASS  session hook refuses a working-tree target without creating the link"; pass=$((pass+1))
else
  echo "  FAIL  session hook must refuse a working-tree target without creating the link"; fail=$((fail+1))
fi

cache_target="$HOME/.claude/plugins/cache/cstack/cstack/2.34.0/scripts/codex-run.sh"
mkdir -p "$(dirname "$cache_target")"
printf '#!/usr/bin/env bash\necho cached\n' > "$cache_target"
chmod +x "$cache_target"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$DISPATCH_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>&1
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$cache_target" ]; then
  echo "  PASS  session hook falls back to the installed cache copy"; pass=$((pass+1))
else
  echo "  FAIL  session hook did not use the installed cache copy"; fail=$((fail+1))
fi

if [ ! -L "$HOME/.local/bin/shipyard" ] && [ ! -L "$HOME/.local/bin/warcamp" ]; then
  echo "  PASS  an install without warcamp.sh gets neither name"; pass=$((pass+1))
else
  echo "  FAIL  an install without warcamp.sh must get neither name"; fail=$((fail+1))
fi

second="$(cd "$BOX" && CLAUDE_PLUGIN_ROOT="$DISPATCH_ROOT" bash "$LINK" 2>&1)"
if [ -z "$second" ]; then
  echo "  PASS  hook is idempotent on reinstall"; pass=$((pass+1))
else
  echo "  FAIL  hook should be silent when the link is already correct"; fail=$((fail+1))
fi

ln -sfn "$DISPATCH_ROOT/scripts/codex-run.sh" "$cache_target"
cache_bad_before="$(readlink "$HOME/.local/bin/codex-run")"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$DISPATCH_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-cache-refuse.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$cache_bad_before" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-cache-refuse.err"; then
  echo "  PASS  hook rejects a cache target whose resolved path is a checkout"; pass=$((pass+1))
else
  echo "  FAIL  hook accepted a cache target whose resolved path is a checkout"; fail=$((fail+1))
fi

rm -f "$cache_target"
good_target="$BOX/good-codex-run.sh"
printf '#!/usr/bin/env bash\necho good\n' > "$good_target"
chmod +x "$good_target"
ln -sfn "$good_target" "$HOME/.local/bin/codex-run"
good_before="$(readlink "$HOME/.local/bin/codex-run")"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$DISPATCH_ROOT" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-existing.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$good_before" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-existing.err"; then
  echo "  PASS  hook leaves an existing link alone without an installed copy"; pass=$((pass+1))
else
  echo "  FAIL  hook repointed an existing link without an installed copy"; fail=$((fail+1))
fi

# with no plugin root it must exit quietly rather than erroring
if ( cd "$BOX" && CLAUDE_PLUGIN_ROOT="" bash "$LINK" ) >/dev/null 2>&1; then
  echo "  PASS  hook is a no-op without a plugin root"; pass=$((pass+1))
else
  echo "  FAIL  hook errored when CLAUDE_PLUGIN_ROOT was empty"; fail=$((fail+1))
fi

# omp's plugin cache is a git checkout by construction (R4): the hook must
# still link into it, but keep refusing every other git working tree.
OMP_CACHE_ROOT="$HOME/.omp/plugins/cache/plugins/cstack___cstack___9.9.9"
mkdir -p "$OMP_CACHE_ROOT/scripts" "$OMP_CACHE_ROOT/.claude-plugin"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git init -q "$OMP_CACHE_ROOT"
printf '{"version":"9.9.9"}\n' > "$OMP_CACHE_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho omp-cached\n' > "$OMP_CACHE_ROOT/scripts/codex-run.sh"
chmod +x "$OMP_CACHE_ROOT/scripts/codex-run.sh"
rm -f "$HOME/.local/bin/codex-run"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$OMP_CACHE_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-omp.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$OMP_CACHE_ROOT/scripts/codex-run.sh" ] \
  && [ ! -s "$BOX/dispatcher-omp.err" ]; then
  echo "  PASS  hook links a git checkout under the omp plugin cache"; pass=$((pass+1))
else
  echo "  FAIL  hook must allow the omp plugin cache despite being a git checkout"; fail=$((fail+1))
fi

OMP_OTHER_ROOT="$HOME/.omp/plugins/live-checkout"
mkdir -p "$OMP_OTHER_ROOT/scripts" "$OMP_OTHER_ROOT/.claude-plugin"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git init -q "$OMP_OTHER_ROOT"
printf '{"version":"9.9.8"}\n' > "$OMP_OTHER_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho omp-other\n' > "$OMP_OTHER_ROOT/scripts/codex-run.sh"
chmod +x "$OMP_OTHER_ROOT/scripts/codex-run.sh"
omp_other_before="$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$OMP_OTHER_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-omp-other.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$omp_other_before" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-omp-other.err"; then
  echo "  PASS  hook still refuses a git checkout outside the omp cache/plugins path"; pass=$((pass+1))
else
  echo "  FAIL  hook must still refuse a non-cache omp git checkout"; fail=$((fail+1))
fi

# another plugin's checkout under the SAME omp cache/plugins root is still a
# git tree, not this plugin's, so it must still be refused.
OMP_OTHERPLUGIN_ROOT="$HOME/.omp/plugins/cache/plugins/otherplugin___x"
mkdir -p "$OMP_OTHERPLUGIN_ROOT/scripts" "$OMP_OTHERPLUGIN_ROOT/.claude-plugin"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git init -q "$OMP_OTHERPLUGIN_ROOT"
printf '{"version":"9.9.7"}\n' > "$OMP_OTHERPLUGIN_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho other-plugin\n' > "$OMP_OTHERPLUGIN_ROOT/scripts/codex-run.sh"
chmod +x "$OMP_OTHERPLUGIN_ROOT/scripts/codex-run.sh"
omp_otherplugin_before="$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$OMP_OTHERPLUGIN_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-omp-otherplugin.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$omp_otherplugin_before" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-omp-otherplugin.err"; then
  echo "  PASS  hook refuses another plugin's checkout inside the omp cache/plugins root"; pass=$((pass+1))
else
  echo "  FAIL  hook must refuse another plugin's checkout inside the omp cache/plugins root"; fail=$((fail+1))
fi
# a checkout with this plugin's name but a different marketplace name is still
# not the omp cache dir this hook trusts (`plugin___marketplace___version`),
# so it must still be refused.
OMP_OTHERMARKET_ROOT="$HOME/.omp/plugins/cache/plugins/cstack___othermarket___1.0"
mkdir -p "$OMP_OTHERMARKET_ROOT/scripts" "$OMP_OTHERMARKET_ROOT/.claude-plugin"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git init -q "$OMP_OTHERMARKET_ROOT"
printf '{"version":"1.0"}\n' > "$OMP_OTHERMARKET_ROOT/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho other-market\n' > "$OMP_OTHERMARKET_ROOT/scripts/codex-run.sh"
chmod +x "$OMP_OTHERMARKET_ROOT/scripts/codex-run.sh"
omp_othermarket_before="$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)"
(
  cd "$BOX" && CLAUDE_PLUGIN_ROOT="$OMP_OTHERMARKET_ROOT" \
    GIT_DIR="$BOX/not-a-git-dir" GIT_WORK_TREE="$BOX" bash "$LINK"
) >/dev/null 2>"$BOX/dispatcher-omp-othermarket.err"
if [ "$(readlink "$HOME/.local/bin/codex-run" 2>/dev/null)" = "$omp_othermarket_before" ] \
  && grep -qF 'git working tree' "$BOX/dispatcher-omp-othermarket.err"; then
  echo "  PASS  hook refuses a same-plugin, different-marketplace checkout in the omp cache"; pass=$((pass+1))
else
  echo "  FAIL  hook must refuse a same-plugin, different-marketplace checkout in the omp cache"; fail=$((fail+1))
fi
export HOME="$HOME_ORIG"

# --- [receipts] receipt verification -----------------------------------------------------
# "A report without a receipt is discarded" was documented and enforced by
# nothing. This checks the dispatch log an agent cannot forge.
VD="$BOX/receipts"; mkdir -p "$VD/.charles"

bash "$VR" "$VD" >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  no dispatch log -> report rejected"; pass=$((pass+1)); } \
             || { echo "  FAIL  empty dispatch log should reject"; fail=$((fail+1)); }

VNOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":143,"run":"/x","task":"t"}\n' "$VNOW" > "$VD/.charles/dispatches.jsonl"
bash "$VR" "$VD" --since 99999 >/dev/null 2>&1
[ $? -eq 2 ] && { echo "  PASS  killed dispatch (rc=143) is not a valid receipt"; pass=$((pass+1)); } \
             || { echo "  FAIL  rc=143 should not count as success"; fail=$((fail+1)); }

printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/y","task":"t"}\n' "$VNOW" >> "$VD/.charles/dispatches.jsonl"
bash "$VR" "$VD" --since 99999 >/dev/null 2>&1
[ $? -eq 0 ] && { echo "  PASS  successful dispatch accepted"; pass=$((pass+1)); } \
             || { echo "  FAIL  successful dispatch should be accepted"; fail=$((fail+1)); }

bash "$VR" "$VD" --lane review --since 99999 >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  a different lane's receipt does not count"; pass=$((pass+1)); } \
             || { echo "  FAIL  lane filter should reject"; fail=$((fail+1)); }

# an hour-old receipt must fall outside a 5-second window. Relative, not
# hardcoded: a fixed date silently ages out and the test starts failing a day later.
printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/z","task":"t"}\n' \
  "$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)" > "$VD/.charles/dispatches.jsonl"
bash "$VR" "$VD" --since 5 >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  a stale receipt does not count"; pass=$((pass+1)); } \
             || { echo "  FAIL  time window should reject"; fail=$((fail+1)); }

# identity-bound receipt selection and last-end-wins pairing
VID="$BOX/identity-receipts"; mkdir -p "$VID/.charles"
VSTART="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"one","dir":"%s","task":"one"}\n' "$VSTART" "$VID" > "$VID/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"one","dir":"%s","task":"one"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"two","dir":"%s","task":"two"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"two","dir":"%s","task":"two"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
identity_out="$(bash "$VR" "$VID" --run "$VID/one" 2>&1)"; identity_rc=$?
if [ "$identity_rc" -eq 0 ] && grep -q '"run":"one"' <<<"$identity_out" && ! grep -q '"run":"two"' <<<"$identity_out"; then
  echo "  PASS  --run verifies only the requested dispatch and prints its end"; pass=$((pass+1))
else
  echo "  FAIL  --run must isolate one dispatch (rc=$identity_rc)"; fail=$((fail+1))
fi

printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"last","dir":"%s","task":"last"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"last","dir":"%s","task":"last"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":7,"run":"last","dir":"%s","task":"last"}\n' "$VSTART" "$VID" >> "$VID/.charles/dispatches.jsonl"
identity_out="$(bash "$VR" "$VID" --run last --since 99999 2>&1)"; identity_rc=$?
if [ "$identity_rc" -eq 2 ] && grep -q '"rc":7' <<<"$identity_out" && ! grep -q '"rc":0' <<<"$identity_out"; then
  echo "  PASS  last end wins when a run has multiple ends"; pass=$((pass+1))
else
  echo "  FAIL  last end should be authoritative (rc=$identity_rc)"; fail=$((fail+1))
fi

printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"missing-start","dir":"%s","task":"missing"}\n' "$VSTART" "$VID" > "$VID/.charles/dispatches.jsonl"
identity_out="$(bash "$VR" "$VID" --run missing-start 2>&1)"; identity_rc=$?
if [ "$identity_rc" -eq 1 ] && grep -q 'start record is missing' <<<"$identity_out"; then
  echo "  PASS  unmatched new-format end is rejected as missing its start"; pass=$((pass+1))
else
  echo "  FAIL  unmatched new-format end should name the missing start (rc=$identity_rc)"; fail=$((fail+1))
fi

printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"legacy","task":"legacy"}\n' "$VSTART" > "$VID/.charles/dispatches.jsonl"
bash "$VR" "$VID" --run legacy >/dev/null 2>&1; identity_rc=$?
if [ "$identity_rc" -eq 0 ]; then
  echo "  PASS  legacy no-event receipt remains valid"; pass=$((pass+1))
else
  echo "  FAIL  legacy no-event receipt should remain valid (rc=$identity_rc)"; fail=$((fail+1))
fi

# --- [lane-status] lane liveness ------------------------------------------------------------
# Waiting on .last cannot distinguish "not finished yet" from "killed"; agents
# sat stuck 27 minutes on dead engines. lane-status asks the watchdog artifacts.
LD="$BOX/lanes"; mkdir -p "$LD"

missing_dir_out="$(timeout 2 bash "$LS" --dir 2>&1)"; missing_dir_rc=$?
if [ "$missing_dir_rc" -eq 2 ] && grep -q 'usage:' <<<"$missing_dir_out"; then
  echo "  PASS  --dir without an operand exits 2 with usage"; pass=$((pass+1))
else
  echo "  FAIL  --dir without an operand should exit 2 with usage (rc=$missing_dir_rc)"; fail=$((fail+1))
fi

touch "$LD/20260101-000000-111111-explore.jsonl"
printf '124\n' > "$LD/20260101-000000-111111-explore.done"
CHARLES_STATE_DIR="$LD" bash "$LS" 20260101-000000-111111-explore >/dev/null 2>&1
[ $? -eq 2 ] && { echo "  PASS  timed-out dispatch reports DEAD"; pass=$((pass+1)); } \
             || { echo "  FAIL  timed-out dispatch should be DEAD"; fail=$((fail+1)); }

touch "$LD/20260101-000000-222222-explore.jsonl"
unknown_lane_out="$(CHARLES_STATE_DIR="$LD" bash "$LS" 20260101-000000-222222-explore 2>&1)"; unknown_lane_rc=$?
if [ "$unknown_lane_rc" -eq 3 ] && grep -q 'UNKNOWN: 20260101-000000-222222-explore' <<<"$unknown_lane_out" \
  && ! grep -q 'DEAD:' <<<"$unknown_lane_out"; then
  echo "  PASS  dispatch with no liveness artifacts reports UNKNOWN, not DEAD"; pass=$((pass+1))
else
  echo "  FAIL  dispatch with no liveness artifacts should report UNKNOWN (rc=$unknown_lane_rc)"; fail=$((fail+1))
fi

touch "$LD/20260101-000000-333333-explore.jsonl"
printf 'result\n' > "$LD/20260101-000000-333333-explore.last"
CHARLES_STATE_DIR="$LD" bash "$LS" 20260101-000000-333333-explore >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  finished dispatch reports DONE"; pass=$((pass+1)); } \
             || { echo "  FAIL  dispatch with a result should be DONE"; fail=$((fail+1)); }

# --dir scopes newest selection to the repo's dispatch log, even when another
# fixture repo has a newer state file.
SCOPE_STATE="$BOX/scoped-state"; SCOPE_A="$BOX/scoped-a"; SCOPE_B="$BOX/scoped-b"
mkdir -p "$SCOPE_STATE" "$SCOPE_A/.charles" "$SCOPE_B/.charles"
SCOPE_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"start","lane":"explore","engine":"luna","run":"scope-a","dir":"%s","task":"a"}\n{"ts":"%s","event":"end","lane":"explore","engine":"luna","rc":0,"run":"scope-a","dir":"%s","task":"a"}\n' "$SCOPE_NOW" "$SCOPE_A" "$SCOPE_NOW" "$SCOPE_A" > "$SCOPE_A/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"start","lane":"explore","engine":"luna","run":"scope-b","dir":"%s","task":"b"}\n{"ts":"%s","event":"end","lane":"explore","engine":"luna","rc":0,"run":"scope-b","dir":"%s","task":"b"}\n' "$SCOPE_NOW" "$SCOPE_B" "$SCOPE_NOW" "$SCOPE_B" > "$SCOPE_B/.charles/dispatches.jsonl"
touch "$SCOPE_STATE/scope-a.jsonl" "$SCOPE_STATE/scope-b.jsonl"
printf 'result\n' > "$SCOPE_STATE/scope-a.last"
printf 'result\n' > "$SCOPE_STATE/scope-b.last"
touch -d '+1 minute' "$SCOPE_STATE/scope-b.jsonl" 2>/dev/null || true
scope_out="$(CHARLES_STATE_DIR="$SCOPE_STATE" bash "$LS" --dir "$SCOPE_A" 2>&1)"; scope_rc=$?
if [ "$scope_rc" -eq 1 ] && grep -q 'scope-a' <<<"$scope_out" && ! grep -q 'scope-b' <<<"$scope_out"; then
  echo "  PASS  --dir lane status ignores another repo's newer state"; pass=$((pass+1))
else
  echo "  FAIL  --dir must select the state named by this repo (rc=$scope_rc)"; fail=$((fail+1))
fi

# A start is recorded before Codex creates a transcript. The empty state file
# must remain alive-pending while the process is being checked.
PENDING="$BOX/pending"; mkdir -p "$PENDING/bin"
printf '#!/usr/bin/env bash\nwhile [ ! -f "$CHARLES_TEST_RELEASE" ]; do sleep 0.05; done\n' > "$PENDING/bin/codex"
chmod +x "$PENDING/bin/codex"
( CHARLES_STATE_DIR="$PENDING/state" CHARLES_TEST_RELEASE="$PENDING/release" PATH="$PENDING/bin:$PATH" \
  bash "$RUN_SH" --lane explore --dir "$PENDING" --no-fallback --timeout 5 "pending" ) \
  >"$PENDING/run.out" 2>&1 &
pending_pid=$!
pending_run=""
for _ in $(seq 1 40); do
  pending_run="$(jq -r 'select(.event == "start") | .run' "$PENDING/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
  [ -n "$pending_run" ] && break
  sleep 0.05
done
pending_out=""; pending_rc=3
for _ in $(seq 1 40); do
  pending_out="$(CHARLES_STATE_DIR="$PENDING/state" bash "$LS" --dir "$PENDING" "$pending_run" 2>&1)"; pending_rc=$?
  [ "$pending_rc" -eq 0 ] && break
  sleep 0.05
done
if [ "$pending_rc" -eq 0 ] && grep -q 'RUNNING: ' <<<"$pending_out" \
  && grep -q 'state pending' <<<"$pending_out" \
  && [ -f "$PENDING/state/$pending_run.jsonl" ] && [ ! -s "$PENDING/state/$pending_run.jsonl" ]; then
  echo "  PASS  start with empty state is alive-pending"; pass=$((pass+1))
else
  echo "  FAIL  start with empty state should remain alive-pending (rc=$pending_rc)"; fail=$((fail+1))
fi
touch "$PENDING/release"
wait "$pending_pid" 2>/dev/null

# --- [flow-status] flow completeness --------------------------------------------------------
# A dispatch succeeding is not a flow finishing. The audit that motivated this
# found 19% review coverage and 1 grill verdict across 13 plans.

# R4: a live start with no end is RUNNING, not an orphan. The PID is this
# selftest process; no Codex lane is launched for this synthetic artifact check.
R4="$BOX/r4-liveness"; R4_STATE="$R4/state"; R4_RUN="live-r4"
mkdir -p "$R4/.charles" "$R4_STATE"
R4_PID_FILE="$R4_STATE/$R4_RUN.child.1"
printf '{"ts":"%s","event":"start","lane":"explore","engine":"luna","run":"%s","dir":"%s","task":"live"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$R4_RUN" "$R4" > "$R4/.charles/dispatches.jsonl"
printf '1|luna|m|||%s\n' "$R4_PID_FILE" > "$R4_STATE/$R4_RUN.watchdog.state"
printf '%s\n' "$$" > "$R4_PID_FILE"
r4_flow_out="$(CHARLES_STATE_DIR="$R4_STATE" bash "$FS" "$R4" 2>&1)"; r4_flow_rc=$?
if [ "$r4_flow_rc" -eq 1 ] && grep -q 'ISSUE.*RUNNING dispatch live-r4' <<<"$r4_flow_out" \
  && ! grep -q 'orphan dispatch live-r4' <<<"$r4_flow_out"; then
  echo "  PASS  live dispatch is RUNNING and not counted as an orphan"; pass=$((pass+1))
else
  echo "  FAIL  live dispatch must be RUNNING, not orphan (rc=$r4_flow_rc)"; fail=$((fail+1))
fi

R4_DONE="$BOX/r4-done"; R4_DONE_STATE="$R4_DONE/state"; R4_DONE_RUN="done-r4"
mkdir -p "$R4_DONE/.charles" "$R4_DONE_STATE"
printf '{"ts":"%s","event":"start","lane":"explore","engine":"luna","run":"%s","dir":"%s","task":"done"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$R4_DONE_RUN" "$R4_DONE" > "$R4_DONE/.charles/dispatches.jsonl"
printf 'result\n' > "$R4_DONE_STATE/$R4_DONE_RUN.last"
r4_done_flow_out="$(CHARLES_STATE_DIR="$R4_DONE_STATE" bash "$FS" "$R4_DONE" 2>&1)"; r4_done_flow_rc=$?
if [ "$r4_done_flow_rc" -eq 1 ] \
  && grep -q 'lane completed but its terminal dispatch record is missing' <<<"$r4_done_flow_out" \
  && ! grep -q 'killed mid-write' <<<"$r4_done_flow_out"; then
  echo "  PASS  completed dispatch without terminal record is not called killed"; pass=$((pass+1))
else
  echo "  FAIL  completed dispatch without terminal record must not be called killed (rc=$r4_done_flow_rc)"; fail=$((fail+1))
fi

FD="$BOX/flowrepo"; mkdir -p "$FD/.charles" "$FD/docs/specs"
printf 'green = "true"\n' > "$FD/.charles.toml"
FNOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/x","task":"t"}\n' "$FNOW" > "$FD/.charles/dispatches.jsonl"

bash "$FS" "$FD" >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  implement with no review is flagged"; pass=$((pass+1)); } \
             || { echo "  FAIL  ungraded implement should be flagged"; fail=$((fail+1)); }

bash "$RS" init "$FD" feature "g" >/dev/null 2>&1
bash "$RS" close "$FD" "done" >/dev/null 2>&1
[ $? -eq 5 ] && { echo "  PASS  close refuses while work is ungraded"; pass=$((pass+1)); } \
             || { echo "  FAIL  close should refuse with exit 5"; fail=$((fail+1)); }

bash "$RS" close "$FD" "done" --force >/dev/null 2>&1
[ $? -eq 0 ] && { echo "  PASS  --force closes deliberately"; pass=$((pass+1)); } \
             || { echo "  FAIL  --force should close"; fail=$((fail+1)); }

printf '{"ts":"%s","lane":"review","engine":"review","model":"m","rc":0,"run":"/y","task":"t"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$FD/.charles/dispatches.jsonl"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n' > "$FD/docs/specs/p.md"
bash "$FS" "$FD" >/dev/null 2>&1
[ $? -eq 0 ] && { echo "  PASS  reviewed, grilled and closed reports clean"; pass=$((pass+1)); } \
             || { echo "  FAIL  a complete flow should report clean"; fail=$((fail+1)); }

# A C13 soldier turn (R1): never tied to a run by the name on its line, which old lines guessed; graded by its folder.
ST="$BOX/soldier-turn"; mkdir -p "$ST/.charles/runs/other" "$ST/docs/specs"
printf '# p\n\n## Grill verdict\n' > "$ST/docs/specs/p.md"
printf '# Run other\n\n- flow: feature\n- spec: docs/specs/p.md\n- started: 2026-01-01T00:00:00Z\n' > "$ST/.charles/runs/other/RUN.md"
st_rev() { printf '{"ts":"2026-01-01T00:0%s:00Z","event":"end","lane":"review","run":"rv%s","dir":"%s","flow_run_id":"%s","rc":0}\n' "$1" "$1" "$2" "$3" >> "$ST/.charles/dispatches.jsonl"; }
st_bad=""
for st_id in soldier:rex other; do
  printf '{"ts":"2026-01-01T00:01:00Z","event":"%s","lane":"implement","run":"c13","dir":"/seat","task":"C13 thread","soldier":"rex","flow_run_id":"%s","rc":0}\n' \
    start "$st_id" end "$st_id" > "$ST/.charles/dispatches.jsonl"
  st_out="$(bash "$FS" "$ST" --closing "$ST/.charles/runs/other" 2>&1)" && grep -q 'repo backlog.*never reviewed' <<<"$st_out" || st_bad="$st_bad [close $st_id: $st_out]"
  st_rev 2 /elsewhere other
  grep -q '1 implement dispatch(es) never reviewed' <<<"$(bash "$FS" "$ST" 2>&1)" || st_bad="$st_bad [$st_id cleared by another folder's review]"
  st_rev 3 /seat third
  ! grep -q 'never reviewed' <<<"$(bash "$FS" "$ST" 2>&1)" || st_bad="$st_bad [$st_id not cleared by its folder's review]"
  # a turn after that review is ungraded work of the run that graded the folder, and only of that run
  sed -n 2p "$ST/.charles/dispatches.jsonl" | sed 's/00:01:00Z/00:04:00Z/' >> "$ST/.charles/dispatches.jsonl"
  mkdir -p "$ST/.charles/runs/third"; sed 's/Run other/Run third/' "$ST/.charles/runs/other/RUN.md" > "$ST/.charles/runs/third/RUN.md"
  st_rev 2 /seat other
  st_out="$(bash "$FS" "$ST" --closing "$ST/.charles/runs/third" 2>&1)"; grep -q '1 implement dispatch(es) never reviewed' <<<"$st_out" || st_bad="$st_bad [$st_id: a turn after the review did not block its run: $st_out]"
  rm -r "$ST/.charles/runs/third"
  bash "$FS" "$ST" --closing "$ST/.charles/runs/other" >/dev/null 2>&1 || st_bad="$st_bad [$st_id: a turn after another run's review blocked this one]"
done
if [ -z "$st_bad" ]; then
  echo "  PASS  a soldier turn blocks only the close of the run that graded its folder, until a later review grades it"; pass=$((pass+1))
else
  echo "  FAIL  soldier turn grading:$st_bad"; fail=$((fail+1))
fi

# --- [close-scope] close-time flow scoping -------------------------------------------------
CS="$BOX/close-scope"; CS_STATE="$CS/state"
mkdir -p "$CS/.charles/runs/close-run" "$CS/.charles/runs/stale-run" "$CS/docs/specs" "$CS_STATE"
printf 'green = "true"\n' > "$CS/.charles.toml"
( cd "$CS" && git init -q && git config user.name tester && git config user.email tester@example.invalid && \
  printf 'base\n' > tracked && git add tracked && git commit -qm init ) >/dev/null 2>&1
CS_OLD="$(date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ)"
CS_CLOSE="$(date -u -d '10 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
CS_IMPL="$(date -u -d '5 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
CS_PLAN="$(date -u -d '4 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
CS_MID="$(date -u -d '3 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
CS_UNSOURCED="$(date -u -d '2 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
printf '# Close plan\n\n## Grill verdict\n\n- Rounds: 1\n\n## Sign-off\n\n- [x] close-scope fixture\n' > "$CS/docs/specs/close-plan.md"
printf '# Own ungrilled plan\n\n## Sign-off\n\n- [x] close-scope fixture\n' > "$CS/docs/specs/own-ungrilled.md"
printf '# Run close-run\n\n- flow: feature\n- spec: docs/specs/close-plan.md\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_CLOSE" "$CS" > "$CS/.charles/runs/close-run/RUN.md"
printf '# Run stale-run\n\n- flow: feature\n- started: %s\n- repo: %s\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_OLD" "$CS" > "$CS/.charles/runs/stale-run/RUN.md"
printf '{"ts":"%s","event":"start","lane":"explore","run":"old-orphan","dir":"%s","task":"old"}\n' \
  "$CS_OLD" "$CS" > "$CS/.charles/dispatches.jsonl"

scope_status="$(CHARLES_STATE_DIR="$CS_STATE" bash "$FS" "$CS" --closing "$CS/.charles/runs/close-run" 2>&1)"; scope_status_rc=$?
if [ "$scope_status_rc" -eq 0 ] && grep -q 'repo backlog' <<<"$scope_status" \
  && grep -q 'old-orphan' <<<"$scope_status" && grep -q 'run stale-run' <<<"$scope_status" \
  && grep -q '/cstack:resolve' <<<"$scope_status" && grep -q 'runs-sweep.sh' <<<"$scope_status"; then
  echo "  PASS  closing audit reports stale findings as repo backlog"; pass=$((pass+1))
else
  echo "  FAIL  closing audit should report stale findings without blocking (rc=$scope_status_rc)"; fail=$((fail+1))
fi
scope_close="$(CHARLES_STATE_DIR="$CS_STATE" bash "$RS" close "$CS" done --run close-run 2>&1)"; scope_close_rc=$?
if [ "$scope_close_rc" -eq 0 ]; then
  echo "  PASS  close ignores stale open runs and pre-dating orphan"; pass=$((pass+1))
else
  echo "  FAIL  complete run should close despite stale repo findings (rc=$scope_close_rc)"; fail=$((fail+1))
fi

mkdir -p "$CS/.charles/runs/own-impl"
printf '# Run own-impl\n\n- flow: feature\n- spec: docs/specs/close-plan.md\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_IMPL" "$CS" > "$CS/.charles/runs/own-impl/RUN.md"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"own-impl","dir":"%s","task":"own"}\n' \
  "$CS_IMPL" "$CS" >> "$CS/.charles/dispatches.jsonl"
impl_status="$(CHARLES_STATE_DIR="$CS_STATE" bash "$FS" "$CS" --closing "$CS/.charles/runs/own-impl" 2>&1)"; impl_status_rc=$?
if [ "$impl_status_rc" -eq 1 ] && grep -q 'ISSUE.*never reviewed' <<<"$impl_status" \
  && grep -q 'NOTE.*run(s) still open' <<<"$impl_status"; then
  echo "  PASS  own ungraded implement stays blocking"; pass=$((pass+1))
else
  echo "  FAIL  own ungraded implement must be the blocking finding (rc=$impl_status_rc)"; fail=$((fail+1))
fi
impl_close="$(CHARLES_STATE_DIR="$CS_STATE" bash "$RS" close "$CS" done --run own-impl 2>&1)"; impl_close_rc=$?
if [ "$impl_close_rc" -eq 5 ] && grep -q 'never reviewed' <<<"$impl_close"; then
  echo "  PASS  close refuses on own ungraded implement"; pass=$((pass+1))
else
  echo "  FAIL  close should refuse on own ungraded implement (rc=$impl_close_rc)"; fail=$((fail+1))
fi

mkdir -p "$CS/.charles/runs/own-plan"
printf '# Run own-plan\n\n- flow: feature\n- spec: docs/specs/own-ungrilled.md\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_PLAN" "$CS" > "$CS/.charles/runs/own-plan/RUN.md"
plan_status="$(CHARLES_STATE_DIR="$CS_STATE" bash "$FS" "$CS" --closing "$CS/.charles/runs/own-plan" 2>&1)"; plan_status_rc=$?
if [ "$plan_status_rc" -eq 0 ] && grep -q 'NOTE.*grill verdict' <<<"$plan_status" \
  && grep -q 'NOTE.*never reviewed' <<<"$plan_status" \
  && grep -q 'NOTE.*run(s) still open' <<<"$plan_status"; then
  echo "  PASS  own ungrilled plan is only a NOTE"; pass=$((pass+1))
else
  echo "  FAIL  an ungrilled plan must be a NOTE, not an ISSUE (rc=$plan_status_rc)"; fail=$((fail+1))
fi
plan_close="$(CHARLES_STATE_DIR="$CS_STATE" bash "$RS" close "$CS" done --run own-plan 2>&1)"; plan_close_rc=$?
if [ "$plan_close_rc" -eq 0 ]; then
  echo "  PASS  close does not refuse on an ungrilled spec"; pass=$((pass+1))
else
  echo "  FAIL  close must not refuse on an ungrilled spec (rc=$plan_close_rc)"; fail=$((fail+1))
fi

mkdir -p "$CS/.charles/runs/own-midflow"
printf '# Run own-midflow\n\n- flow: feature\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] implement-chunk-A\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_MID" "$CS" > "$CS/.charles/runs/own-midflow/RUN.md"
mid_status="$(CHARLES_STATE_DIR="$CS_STATE" bash "$FS" "$CS" --closing "$CS/.charles/runs/own-midflow" 2>&1)"; mid_status_rc=$?
if [ "$mid_status_rc" -eq 1 ] && grep -q 'ISSUE.*died mid-flow' <<<"$mid_status" \
  && grep -q 'NOTE.*never reviewed' <<<"$mid_status" \
  && grep -q 'NOTE.*run(s) still open' <<<"$mid_status"; then
  echo "  PASS  own mid-flow death stays blocking"; pass=$((pass+1))
else
  echo "  FAIL  only the closing run's mid-flow death should block (rc=$mid_status_rc)"; fail=$((fail+1))
fi
mid_close="$(CHARLES_STATE_DIR="$CS_STATE" bash "$RS" close "$CS" done --run own-midflow 2>&1)"; mid_close_rc=$?
if [ "$mid_close_rc" -eq 5 ] && grep -q 'died mid-flow' <<<"$mid_close"; then
  echo "  PASS  close refuses on own mid-flow death"; pass=$((pass+1))
else
  echo "  FAIL  close should refuse on own mid-flow death (rc=$mid_close_rc)"; fail=$((fail+1))
fi

all_status="$(CHARLES_STATE_DIR="$CS_STATE" bash "$FS" "$CS" 2>&1)"; all_status_rc=$?
if [ "$all_status_rc" -eq 1 ] && grep -q 'ISSUE.*orphan' <<<"$all_status" \
  && grep -q 'ISSUE.*never reviewed' <<<"$all_status" \
  && grep -q 'NOTE.*grill verdict' <<<"$all_status" \
  && grep -q 'ISSUE.*run(s) still open' <<<"$all_status"; then
  echo "  PASS  repo-wide flow status still reports every finding"; pass=$((pass+1))
else
  echo "  FAIL  repo-wide flow status must keep every finding (rc=$all_status_rc)"; fail=$((fail+1))
fi

EMPTY_ID="$BOX/close-empty-flow-id"; mkdir -p "$EMPTY_ID/.charles/runs/closing"
printf '# Run closing\n\n- flow: feature\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_CLOSE" "$EMPTY_ID" > "$EMPTY_ID/.charles/runs/closing/RUN.md"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"worker","dir":"%s","spec_path":"docs/specs/missing.md","task":"worker"}\n' \
  "$CS_IMPL" "$EMPTY_ID" > "$EMPTY_ID/.charles/dispatches.jsonl"
empty_id_status="$(bash "$FS" "$EMPTY_ID" --closing "$EMPTY_ID/.charles/runs/closing" 2>&1)"; empty_id_rc=$?
if [ "$empty_id_rc" -eq 1 ] && grep -q 'ISSUE.*never reviewed' <<<"$empty_id_status"; then
  echo "  PASS  spec-only dispatch is attributed to the closing run"; pass=$((pass+1))
else
  echo "  FAIL  spec-only dispatch must block as the closing run's issue (rc=$empty_id_rc)"; fail=$((fail+1))
fi

UC="$BOX/unsourced-close"; mkdir -p "$UC/.charles/runs/unsourced-run"
printf 'green = "true"\n' > "$UC/.charles.toml"
( cd "$UC" && git init -q && git config user.name tester && git config user.email tester@example.invalid && \
  printf 'base\n' > tracked && git add tracked && git commit -qm init ) >/dev/null 2>&1
printf '# Run unsourced-run\n\n- flow: feature\n- started: %s\n- repo: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_UNSOURCED" "$UC" > "$UC/.charles/runs/unsourced-run/RUN.md"
printf 'unaccounted\n' > "$UC/tracked"
unsourced_status="$(bash "$FS" "$UC" --closing "$UC/.charles/runs/unsourced-run" 2>&1)"; unsourced_status_rc=$?
unsourced_issues="$(grep -c '  ISSUE ' <<<"$unsourced_status" || true)"
if [ "$unsourced_status_rc" -eq 0 ] && [ "$unsourced_issues" -eq 0 ] \
  && grep -q 'NOTE.*working-tree changes' <<<"$unsourced_status" \
  && ! grep -q 'ISSUE.*working-tree changes' <<<"$unsourced_status"; then
  echo "  PASS  unsourced changes are a NOTE, never a close blocker"; pass=$((pass+1))
else
  echo "  FAIL  unsourced changes must be a NOTE (rc=$unsourced_status_rc)"; fail=$((fail+1))
fi
unsourced_close="$(bash "$RS" close "$UC" done --run unsourced-run 2>&1)"; unsourced_close_rc=$?
if [ "$unsourced_close_rc" -eq 0 ]; then
  echo "  PASS  close accepts unsourced working-tree changes"; pass=$((pass+1))
else
  echo "  FAIL  close must accept unsourced working-tree changes (rc=$unsourced_close_rc)"; fail=$((fail+1))
fi

MISSING_START="$BOX/close-missing-start"; mkdir -p "$MISSING_START/.charles/runs/closing"
printf '# Run closing\n\n- flow: feature\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  > "$MISSING_START/.charles/runs/closing/RUN.md"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"closing","dir":"%s","task":"own"}\n' \
  "$CS_IMPL" "$MISSING_START" > "$MISSING_START/.charles/dispatches.jsonl"
missing_start_status="$(bash "$FS" "$MISSING_START" --closing "$MISSING_START/.charles/runs/closing" 2>&1)"; missing_start_rc=$?
if [ "$missing_start_rc" -eq 1 ] && grep -q 'ISSUE.*never reviewed' <<<"$missing_start_status" \
  && grep -q 'attribution degraded' <<<"$missing_start_status" \
  && ! grep -q 'NOTE.*never reviewed' <<<"$missing_start_status"; then
  echo "  PASS  missing closing start blocks attribution"; pass=$((pass+1))
else
  echo "  FAIL  missing closing start must block, not note (rc=$missing_start_rc)"; fail=$((fail+1))
fi
printf '# Run closing\n\n- flow: feature\n- started: not-an-iso-timestamp\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  > "$MISSING_START/.charles/runs/closing/RUN.md"
malformed_start_status="$(bash "$FS" "$MISSING_START" --closing "$MISSING_START/.charles/runs/closing" 2>&1)"; malformed_start_rc=$?
if [ "$malformed_start_rc" -eq 1 ] && grep -q 'ISSUE.*never reviewed' <<<"$malformed_start_status" \
  && grep -q 'attribution degraded' <<<"$malformed_start_status" \
  && ! grep -q 'NOTE.*never reviewed' <<<"$malformed_start_status"; then
  echo "  PASS  malformed closing start blocks attribution"; pass=$((pass+1))
else
  echo "  FAIL  malformed closing start must block, not note (rc=$malformed_start_rc)"; fail=$((fail+1))
fi

UNREADABLE_START="$BOX/close-unreadable-start"
mkdir -p "$UNREADABLE_START/.charles/runs/closing"
printf '# Run closing\n\n- flow: feature\n- started: %s\n\n## Phases\n\n- [12:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_CLOSE" > "$UNREADABLE_START/.charles/runs/closing/RUN.md"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"closing","dir":"%s","task":"own"}\n' \
  "$CS_IMPL" "$UNREADABLE_START" > "$UNREADABLE_START/.charles/dispatches.jsonl"
if [ "$(id -u)" -eq 0 ]; then
  echo "  SKIP  unreadable closing RUN.md assertion as root"
else
  chmod 000 "$UNREADABLE_START/.charles/runs/closing/RUN.md"
  unreadable_start_status="$(bash "$FS" "$UNREADABLE_START" --closing "$UNREADABLE_START/.charles/runs/closing" 2>&1)"; unreadable_start_rc=$?
  chmod 644 "$UNREADABLE_START/.charles/runs/closing/RUN.md"
  if [ "$unreadable_start_rc" -eq 1 ] && grep -q 'ISSUE.*never reviewed' <<<"$unreadable_start_status" \
    && grep -q 'attribution degraded: closing run RUN.md is missing or unreadable' <<<"$unreadable_start_status" \
    && ! grep -q 'NOTE.*never reviewed' <<<"$unreadable_start_status"; then
    echo "  PASS  unreadable closing RUN.md blocks attribution"; pass=$((pass+1))
  else
    echo "  FAIL  unreadable closing RUN.md must block, not note (rc=$unreadable_start_rc)"; fail=$((fail+1))
  fi
fi

NO_REALPATH="$BOX/close-no-realpath"; NO_REALPATH_BIN="$BOX/no-realpath-bin"
mkdir -p "$NO_REALPATH/.charles/runs/own-plan" "$NO_REALPATH/docs/specs" "$NO_REALPATH_BIN"
printf '# Own ungrilled plan\n' > "$NO_REALPATH/docs/specs/own-ungrilled.md"
printf '# Run own-plan\n\n- flow: feature\n- spec: docs/specs/../specs/own-ungrilled.md\n- started: %s\n\n## Phases\n\n- [12:00Z] implement-chunk-A\n\n## Open items\n\n## Rollback\n\n' \
  "$CS_CLOSE" > "$NO_REALPATH/.charles/runs/own-plan/RUN.md"
printf '{"ts":"%s","event":"start","lane":"explore","run":"foreign-old","dir":"%s","task":"old"}\n' \
  "$CS_OLD" "$NO_REALPATH" > "$NO_REALPATH/.charles/dispatches.jsonl"
for tool in bash dirname sed head jq sort tail grep awk basename date git wc ls; do
  ln -s "$(command -v "$tool")" "$NO_REALPATH_BIN/$tool"
done
no_realpath_status="$(PATH="$NO_REALPATH_BIN" bash "$FS" "$NO_REALPATH" --closing "$NO_REALPATH/.charles/runs/own-plan/../own-plan" 2>&1)"; no_realpath_rc=$?
if [ "$no_realpath_rc" -eq 1 ] && grep -q 'NOTE.*grill verdict' <<<"$no_realpath_status" \
  && grep -q 'ISSUE.*died mid-flow' <<<"$no_realpath_status" \
  && grep -q 'WARN.*realpath' <<<"$no_realpath_status" \
  && ! grep -q 'NOTE.*died mid-flow' <<<"$no_realpath_status"; then
  echo "  PASS  non-canonical early and late findings block without realpath"; pass=$((pass+1))
else
  echo "  FAIL  unavailable realpath must fail closed for own paths (rc=$no_realpath_rc)"; fail=$((fail+1))
fi
if grep -q 'ISSUE.*orphan' <<<"$no_realpath_status" \
  && ! grep -q 'NOTE.*orphan' <<<"$no_realpath_status"; then
  echo "  PASS  early unavailable-realpath finding matches later classification"; pass=$((pass+1))
else
  echo "  FAIL  unavailable realpath must classify early findings consistently"; fail=$((fail+1))
fi
if [ "$no_realpath_rc" -ne 0 ] \
  && grep -q 'WARN.*realpath is unavailable for non-identical path attribution' <<<"$no_realpath_status"; then
  echo "  PASS  degraded attribution blocks the non-canonical close"; pass=$((pass+1))
else
  echo "  FAIL  degraded attribution must block the non-canonical close (rc=$no_realpath_rc)"; fail=$((fail+1))
fi

# --- [flow-graph] flow graph lookup -------------------------------------------------------
FG="$BOX/flow-graph"; mkdir -p "$FG"
bash "$RS" init "$FG" feature "prefix mapping" >/dev/null 2>&1
bash "$RS" phase "$FG" "implement-chunk-A" >/dev/null 2>"$FG/prefix.err"
prefix_show="$(bash "$RS" show "$FG" 2>"$FG/prefix-show.err")"
if grep -q 'next expected: review' <<<"$prefix_show"; then
  echo "  PASS  prefixed implement phase expects review"; pass=$((pass+1))
else
  echo "  FAIL  prefixed implement phase should expect review"; fail=$((fail+1))
fi

UNKNOWN="$BOX/flow-unknown"; mkdir -p "$UNKNOWN"
bash "$RS" init "$UNKNOWN" debug "unknown phase" >/dev/null 2>&1
bash "$RS" phase "$UNKNOWN" "green" >/dev/null 2>"$UNKNOWN/phase.err"; unknown_rc=$?
unknown_show="$(bash "$RS" show "$UNKNOWN" 2>/dev/null)"
if [ "$unknown_rc" -eq 2 ] \
  && [ "$(wc -l <"$UNKNOWN/phase.err")" -eq 1 ] \
  && grep -q "'green' is not a phase of the debug flow; valid phases: diagnose, explore, plan, implement, review, verify, ship" "$UNKNOWN/phase.err"; then
  echo "  PASS  phase outside the flow is refused with the valid phases"; pass=$((pass+1))
else
  echo "  FAIL  phase outside the flow must be refused (rc=$unknown_rc)"; fail=$((fail+1))
fi
if ! grep -q 'green' <<<"$unknown_show"; then
  echo "  PASS  refused phase is not recorded"; pass=$((pass+1))
else
  echo "  FAIL  refused phase must not be recorded"; fail=$((fail+1))
fi

RVG="$BOX/flow-review-gate"; mkdir -p "$RVG"
rvg_id="$(bash "$RS" init "$RVG" feature "review gate")"
rvg_try() { bash "$RS" phase "$RVG" review "$1" >/dev/null 2>"$RVG/err"; echo $?; }
rvg_bad="$(rvg_try 'PASS; open: 0')"
if [ "$rvg_bad" -eq 2 ] && [ "$(wc -l <"$RVG/err")" -eq 1 ] && grep -q 'cstack:claude-implementer' "$RVG/err" \
  && ! grep -q '\] review' "$RVG/.charles/runs/$rvg_id/RUN.md"; then
  echo "  PASS  review phase is refused without a worktree implement receipt"; pass=$((pass+1))
else
  echo "  FAIL  review phase must be refused without a worktree implement receipt (rc=$rvg_bad)"; fail=$((fail+1))
fi
jq -nc --arg r "$rvg_id" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im",dir:"/rvg-gone-wt"}' >> "$RVG/.charles/dispatches.jsonl"
rvg_fmt="$(rvg_try 'PASS; open 0 (notes)')"
if [ "$rvg_fmt" -eq 2 ] && grep -q '<verdict>; open: <n>' "$RVG/err" && ! grep -q '\] review' "$RVG/.charles/runs/$rvg_id/RUN.md"; then
  echo "  PASS  review proof without a trailing open: <n> is refused"; pass=$((pass+1))
else
  echo "  FAIL  review proof must end in open: <n> (rc=$rvg_fmt)"; fail=$((fail+1))
fi
rvg_ok="$(rvg_try 'PASS; open: 0')"
if [ "$rvg_ok" -eq 0 ] && grep -q '\] review' "$RVG/.charles/runs/$rvg_id/RUN.md"; then
  echo "  PASS  review phase records with a receipt and a well-formed proof"; pass=$((pass+1))
else
  echo "  FAIL  review phase must record with a receipt and good proof (rc=$rvg_ok)"; fail=$((fail+1))
fi

# the gate holds for a receipt whose dir is the run root, and for a suffixed phase name
RVR="$BOX/flow-review-root"; mkdir -p "$RVR"
rvr_id="$(bash "$RS" init "$RVR" feature "review gate root")"
jq -nc --arg r "$rvr_id" --arg d "$(cd "$RVR" && pwd -P)" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im",dir:$d}' >> "$RVR/.charles/dispatches.jsonl"
rvr_err="$(bash "$RS" phase "$RVR" review 'PASS; open: 0' 2>&1 >/dev/null)"; rvr_rc=$?
if [ "$rvr_rc" -eq 2 ] && [ -s "$RVR/.charles/dispatches.jsonl" ] && [ -f "$RVR/.charles/runs/$rvr_id/RUN.md" ] && [[ "$rvr_err" == *"linked worktree"* ]] && ! grep -q '\] review' "$RVR/.charles/runs/$rvr_id/RUN.md"; then
  echo "  PASS  review phase is refused when the implement receipt is the run root"; pass=$((pass+1))
else
  echo "  FAIL  review phase must be refused for a run-root implement receipt (rc=$rvr_rc)"; fail=$((fail+1))
fi
RV2="$BOX/flow-review-two"; mkdir -p "$RV2"
rv2_id="$(bash "$RS" init "$RV2" feature "review gate suffix")"
rv2_err="$(bash "$RS" phase "$RV2" 'review 2' 'PASS; open: 0' 2>&1 >/dev/null)"; rv2_rc=$?
if [ "$rv2_rc" -eq 2 ] && [ -f "$RV2/.charles/runs/$rv2_id/RUN.md" ] && [[ "$rv2_err" == *"linked worktree"* ]] && ! grep -q '\] review' "$RV2/.charles/runs/$rv2_id/RUN.md"; then
  echo "  PASS  'review 2' is refused without a worktree implement receipt"; pass=$((pass+1))
else
  echo "  FAIL  'review 2' must be refused without a worktree implement receipt (rc=$rv2_rc)"; fail=$((fail+1))
fi

TERMINAL="$BOX/flow-terminal"; mkdir -p "$TERMINAL"
bash "$RS" init "$TERMINAL" feature "terminal phase" >/dev/null 2>&1
bash "$RS" phase "$TERMINAL" verify >/dev/null 2>&1
terminal_show="$(bash "$RS" show "$TERMINAL" 2>/dev/null)"
if grep -q 'next expected: close' <<<"$terminal_show"; then
  echo "  PASS  terminal phase expects close"; pass=$((pass+1))
else
  echo "  FAIL  terminal phase should expect close"; fail=$((fail+1))
fi

FIRST="$BOX/flow-first"; mkdir -p "$FIRST"
bash "$RS" init "$FIRST" polish "first phase" >/dev/null 2>&1
first_show="$(bash "$RS" show "$FIRST" 2>/dev/null)"
if grep -q 'next expected: explore' <<<"$first_show"; then
  echo "  PASS  no-phase run expects the flow first phase"; pass=$((pass+1))
else
  echo "  FAIL  no-phase run should expect the flow first phase"; fail=$((fail+1))
fi

MID="$BOX/flow-mid"; mkdir -p "$MID"
bash "$RS" init "$MID" feature "mid-flow run" >/dev/null 2>&1
bash "$RS" phase "$MID" "implement-chunk-A" >/dev/null 2>&1
mid_out="$(bash "$FS" "$MID" 2>&1)"; mid_rc=$?
if [ "$mid_rc" -eq 1 ] && grep -q 'ISSUE.*died mid-flow at implement' <<<"$mid_out" \
  && grep -q 'expected next: review' <<<"$mid_out"; then
  echo "  PASS  open mapped mid-flow run is an ISSUE with its next phase"; pass=$((pass+1))
else
  echo "  FAIL  open mapped mid-flow run should be an ISSUE (rc=$mid_rc)"; fail=$((fail+1))
fi

UNKNOWN_FLOW="$BOX/flow-unknown-name"; mkdir -p "$UNKNOWN_FLOW"
uf_id="$(bash "$RS" init "$UNKNOWN_FLOW" feature "unknown flow" 2>/dev/null)"
sed -i 's/^- flow: feature$/- flow: mystery-flow/' "$UNKNOWN_FLOW/.charles/runs/$uf_id/RUN.md" # a run opened before init refused it
unknown_flow_status="$(bash "$FS" "$UNKNOWN_FLOW" 2>&1)"; unknown_flow_rc=$?
if [ "$unknown_flow_rc" -eq 1 ] \
  && grep -q 'run .*last phase: (none) | expected next: (no guidance)' <<<"$unknown_flow_status"; then
  echo "  PASS  unknown flow still gets a no-guidance status line"; pass=$((pass+1))
else
  echo "  FAIL  unknown flow must still get a no-guidance status line (rc=$unknown_flow_rc)"; fail=$((fail+1))
fi

fn_t() { if eval "$2"; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1"; fail=$((fail+1)); fi; }
bash "$RS" close "$UNKNOWN_FLOW" done >/dev/null 2>&1; fn_t "a run under an unknown flow name still closes" '[ $? -eq 0 ]'
FN="$BOX/flow-names"; mkdir -p "$FN/bad"
fn_known="known flows: feature, debug, polish, ui, release, ops, fast, chat, fast-flow"
for fn_bad in mystery-flow fas fast-flows 'fast flow' $'fast\nchat' 'fäst' 'fast\t' ''; do
  fn_err="$(bash "$RS" init "$FN/bad" "$fn_bad" g 2>&1)"; fn_rc=$?
  fn_t "init refuses the flow name ${fn_bad@Q}" '[ "$fn_rc" -ne 0 ] && [ ! -d "$FN/bad/.charles/runs" ]'
  [ -z "$fn_bad" ] || fn_t "and prints the known names for ${fn_bad@Q}" '[[ "$fn_err" == *"$fn_known"* ]]'
done
fn_id="$(bash "$RS" init "$FN" fast-flow g)"; fn_md="$FN/.charles/runs/$fn_id/RUN.md"
fn_t "fast-flow is recorded as fast" 'grep -qx -- "- flow: fast" "$fn_md"'
sed -i 's/^- flow: fast$/- flow: fast-flow/' "$fn_md" # a run already open under the old name
fn_t "an open fast-flow run: phase names are checked" '! bash "$RS" phase "$FN" nonsense >/dev/null 2>&1'
fn_err="$(bash "$RS" phase "$FN" review "whatever, no open count" 2>&1)"; fn_rc=$?
fn_t "an open fast-flow run: the review text is checked" '[ "$fn_rc" -eq 2 ] && [[ "$fn_err" == *"review proof must end in"* ]]'
fn_err="$(bash "$RS" phase "$FN" review "PASS; open: 0" 2>&1)"; fn_rc=$?
fn_t "an open fast-flow run: review needs the builder receipt" '[ "$fn_rc" -eq 2 ] && [[ "$fn_err" == *"linked worktree"* ]]'
fn_t "an open fast-flow run shows the fast flow next phase" 'bash "$RS" show "$FN" | grep -qx "next expected: explore"'
fn_t "an open fast-flow run still closes" 'bash "$RS" close "$FN" done >/dev/null 2>&1'
fn_id="$(bash "$RS" init "$FN" chat g)"; fn_md="$FN/.charles/runs/$fn_id/RUN.md"
fn_err="$(bash "$RS" phase "$FN" nonsense 2>&1)"; fn_rc=$?
fn_t "chat: an unknown phase name is refused" '[ "$fn_rc" -eq 2 ] && [[ "$fn_err" == *"not a phase of the chat flow"* ]]'
fn_t "chat: review text without an open count is refused" '! bash "$RS" phase "$FN" review "whatever, no open count" >/dev/null 2>&1'
fn_t "chat: review needs no builder receipt" 'bash "$RS" phase "$FN" review "PASS; open: 0" >/dev/null 2>&1'
fn_out="$(bash "$FS" "$FN" 2>&1)"
fn_t "chat: a run left after review is mid-flow, as under fast" 'grep -q "ISSUE.*died mid-flow at review" <<<"$fn_out"'
fn_t "chat has the phases of fast, no more and no fewer" 'jq -e ".chat == .fast" "$REPO_ROOT/scripts/flow.json" >/dev/null'
# mid-flow it closes as a fast run does: --force, or once it is verified or shipped
fn_t "an open chat run left mid-flow can still be closed by force" 'bash "$RS" close "$FN" done --force >/dev/null 2>&1'
fn_id="$(bash "$RS" init "$FN" chat g)"
fn_t "an open chat run can still be closed" 'bash "$RS" close "$FN" done >/dev/null 2>&1'
fn_id="$(bash "$RS" init "$FN" chat g)"; bash "$RS" phase "$FN" review "PASS; open: 0" >/dev/null 2>&1; bash "$RS" phase "$FN" ship >/dev/null 2>&1
fn_t "a reviewed and shipped chat run closes" 'bash "$RS" close "$FN" done >/dev/null 2>&1'

NOFLOW="$BOX/no-flow"; mkdir -p "$NOFLOW/scripts"
cp "$RS" "$NOFLOW/scripts/run-state.sh"
cp "$(dirname "$RS")/run-common.sh" "$NOFLOW/scripts/run-common.sh"
cp "$FS" "$NOFLOW/scripts/flow-status.sh"
chmod +x "$NOFLOW/scripts/run-state.sh" "$NOFLOW/scripts/run-common.sh" "$NOFLOW/scripts/flow-status.sh"
bash "$NOFLOW/scripts/run-state.sh" init "$NOFLOW" feature "missing graph" >/dev/null 2>&1
noflow_phase="$(bash "$NOFLOW/scripts/run-state.sh" phase "$NOFLOW" mystery 2>"$NOFLOW/phase.err")"
noflow_show="$(bash "$NOFLOW/scripts/run-state.sh" show "$NOFLOW" 2>"$NOFLOW/show.err")"
noflow_status="$(bash "$NOFLOW/scripts/flow-status.sh" "$NOFLOW" 2>"$NOFLOW/status.err")" || true
if ! grep -qi 'WARN' <<<"$noflow_phase$noflow_show$noflow_status" \
  && grep -qi 'WARN' "$NOFLOW/phase.err" \
  && grep -qi 'WARN' "$NOFLOW/show.err" \
  && grep -qi 'WARN' "$NOFLOW/status.err" \
  && grep -q 'expected next: (no guidance)' <<<"$noflow_status"; then
  echo "  PASS  absent flow graph degrades on stdout and warns on stderr"; pass=$((pass+1))
else
  echo "  FAIL  absent flow graph should warn only on stderr"; fail=$((fail+1))
fi

# --- [runs-sweep] read-only cross-repo run sweep -------------------------------------------
SW="$BOX/sweep"; mkdir -p "$SW/root/fixture-repo/.charles/runs/mapped-run" \
  "$SW/root/fixture-repo/.charles/runs/fallback-run" \
  "$SW/root/fixture-repo/.charles/runs/closed-run" \
  "$SW/root/fixture-repo/.charles/runs/unreadable-run" \
  "$SW/env-root/env-repo/.charles/runs/env-run"
printf 'green = "true"\n' > "$SW/root/fixture-repo/.charles.toml"
printf 'green = "true"\n' > "$SW/env-root/env-repo/.charles.toml"
printf '# Run env-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$SW/env-root/env-repo/.charles/runs/env-run/RUN.md"
mapped_started="$(date -u -d '3 days ago' +%Y-%m-%dT%H:%M:%SZ)"
printf '# Run mapped-run\n\n- flow: feature\n- goal: sweep\n- started: %s\n\n## Phases\n\n- [12:00Z] implement-chunk-C\n  ```\n- [99:99Z] proof-suffix\n  ```\n\n## Open items\n\n- [ ] **FAILED** — one\n- [ ] **PENDING-DECISION** — two\n\n## Rollback\n\n' \
  "$mapped_started" > "$SW/root/fixture-repo/.charles/runs/mapped-run/RUN.md"
printf '# Run fallback-run\n\n- flow: feature\n- goal: fallback\n\n## Phases\n\n- [12:00Z] mystery-step\n\n## Open items\n\n## Rollback\n\n' \
  > "$SW/root/fixture-repo/.charles/runs/fallback-run/RUN.md"
touch -d '5 days ago' "$SW/root/fixture-repo/.charles/runs/fallback-run/RUN.md"
printf '# Run closed-run\n\n- flow: feature\n- started: %s\n\n## Outcome\n\ndone\n' \
  "$mapped_started" > "$SW/root/fixture-repo/.charles/runs/closed-run/RUN.md"
UNREADABLE_RUN="$SW/root/fixture-repo/.charles/runs/unreadable-run/RUN.md"
printf '# Run unreadable-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$UNREADABLE_RUN"
if [ "$(id -u)" -eq 0 ]; then
  echo "  SKIP  unreadable RUN.md assertion as root"
else
  chmod 000 "$UNREADABLE_RUN"
  unreadable_out="$(bash "$SWEEP" "$SW/root" 2>&1)"; unreadable_rc=$?
  chmod 644 "$UNREADABLE_RUN"
  if [ "$unreadable_rc" -eq 0 ] && grep -q 'unreadable:.*unreadable-run' <<<"$unreadable_out"; then
    echo "  PASS  sweep reports an unreadable RUN.md"; pass=$((pass+1))
  else
    echo "  FAIL  sweep must report an unreadable RUN.md (rc=$unreadable_rc)"; fail=$((fail+1))
  fi
fi
missing_root="$SW/missing-root"
sweep_before="$(find "$SW/root" -type f -printf '%P %T@ %s\n' | sort)"
sweep_out="$(CHARLES_SWEEP_ROOTS="$SW/env-root" bash "$SWEEP" "$missing_root" "$SW/root" 2>"$SW/args.err")"; sweep_rc=$?
sweep_after="$(find "$SW/root" -type f -printf '%P %T@ %s\n' | sort)"
if [ "$sweep_rc" -eq 0 ] && grep -qF "root not found: $missing_root" <<<"$sweep_out" \
  && ! grep -q 'env-repo' <<<"$sweep_out"; then
  echo "  PASS  sweep args override env and missing roots stay non-fatal"; pass=$((pass+1))
else
  echo "  FAIL  sweep must prefer args and report missing roots (rc=$sweep_rc)"; fail=$((fail+1))
fi
if grep -qF 'fixture-repo · mapped-run · 3 · 2 · implement-chunk-C → review' <<<"$sweep_out" \
  && grep -qF 'fixture-repo · fallback-run · 5 · 0 · mystery-step → (unmapped)' <<<"$sweep_out" \
  && ! grep -q 'closed-run' <<<"$sweep_out"; then
  echo "  PASS  sweep reports started/mtime ages, items, and expected phases"; pass=$((pass+1))
else
  echo "  FAIL  sweep format or age/phase lookup is wrong"; fail=$((fail+1))
fi
sweep_flow_out="$(bash "$FS" "$SW/root/fixture-repo" 2>&1 || true)"
if grep -q 'run mapped-run: last phase: implement-chunk-C' <<<"$sweep_flow_out" \
  && ! grep -q 'proof-suffix' <<<"$sweep_out$sweep_flow_out"; then
  echo "  PASS  flow status and sweep ignore proof content when finding the phase"; pass=$((pass+1))
else
  echo "  FAIL  proof content must not become the displayed phase"; fail=$((fail+1))
fi
if [ "$sweep_before" = "$sweep_after" ]; then
  echo "  PASS  sweep is read-only"; pass=$((pass+1))
else
  echo "  FAIL  sweep changed its fixture"; fail=$((fail+1))
fi
sweep_env_out="$(CHARLES_SWEEP_ROOTS="$SW/root:$SW/env-root" bash "$SWEEP" 2>"$SW/env.err")"
if grep -q 'fixture-repo' <<<"$sweep_env_out" && grep -q 'env-repo' <<<"$sweep_env_out"; then
  echo "  PASS  sweep accepts colon-separated roots from env"; pass=$((pass+1))
else
  echo "  FAIL  sweep must scan colon-separated env roots"; fail=$((fail+1))
fi

# --- [reopen-abandon] R8 reopen and abandon ----------------------------------------------------
# These are real run-state fixtures; no Codex lane is invoked.
R8="$BOX/r8-reopen-abandon"; mkdir -p "$R8/reopen/docs/specs" "$R8/status/docs/specs"
printf 'green = "true"\n' > "$R8/reopen/.charles.toml"
printf 'green = "true"\n' > "$R8/status/.charles.toml"
printf '# R8 plan\n\n## Grill verdict\n\n- Rounds: 1\n' > "$R8/reopen/docs/specs/plan.md"
r8_reopen_id="$(bash "$RS" init "$R8/reopen" feature "reopen history" --spec docs/specs/plan.md 2>/dev/null)"
bash "$RS" close "$R8/reopen" "finished before reopen" --run "$r8_reopen_id" \
  --spec docs/specs/plan.md --force >/dev/null 2>&1
r8_reopen_md="$R8/reopen/.charles/runs/$r8_reopen_id/RUN.md"
r8_reopen_out="$(bash "$RS" reopen "$R8/reopen" --run "$r8_reopen_id" 2>&1)"; r8_reopen_rc=$?
if [ "$r8_reopen_rc" -eq 0 ] && ! grep -q '^## Outcome' "$r8_reopen_md" \
  && grep -q '^## Previous outcome' "$r8_reopen_md" \
  && grep -q 'finished before reopen' "$r8_reopen_md" \
  && grep -q '^## Run outcome' "$R8/reopen/docs/specs/plan.md" \
  && grep -q 'finished before reopen' "$R8/reopen/docs/specs/plan.md" \
  && grep -qF 'previous outcome preserved' <<<"$r8_reopen_out"; then
  echo "  PASS  reopen reopens the run and preserves RUN.md/spec history"; pass=$((pass+1))
else
  echo "  FAIL  reopen must reopen and preserve both outcome records (rc=$r8_reopen_rc)"; fail=$((fail+1))
fi
r8_open_out="$(bash "$RS" reopen "$R8/reopen" --run "$r8_reopen_id" 2>&1)"; r8_open_rc=$?
if [ "$r8_open_rc" -eq 8 ] && grep -q 'already open' <<<"$r8_open_out"; then
  echo "  PASS  reopen refuses an already-open run with exit 8"; pass=$((pass+1))
else
  echo "  FAIL  reopen must refuse an already-open run with exit 8 (rc=$r8_open_rc)"; fail=$((fail+1))
fi
r8_unknown_out="$(bash "$RS" reopen "$R8/reopen" --run no-such-r8-run 2>&1)"; r8_unknown_rc=$?
if [ "$r8_unknown_rc" -eq 7 ] && grep -q 'unknown run id' <<<"$r8_unknown_out"; then
  echo "  PASS  reopen refuses an unknown run id with exit 7"; pass=$((pass+1))
else
  echo "  FAIL  reopen must refuse an unknown run id with exit 7 (rc=$r8_unknown_rc)"; fail=$((fail+1))
fi

printf '# R8 status plan\n\n## Grill verdict\n\n- Rounds: 1\n' > "$R8/status/docs/specs/plan.md"
r8_abandon_id="$(bash "$RS" init "$R8/status" feature "abandon report" --spec docs/specs/plan.md 2>/dev/null)"
r8_abandon_out="$(bash "$RS" abandon "$R8/status" --run "$r8_abandon_id" \
  "lane died at phase 3" 2>&1)"; r8_abandon_rc=$?
r8_abandon_md="$R8/status/.charles/runs/$r8_abandon_id/RUN.md"
if [ "$r8_abandon_rc" -eq 0 ] && grep -q '^## Outcome$' "$r8_abandon_md" \
  && grep -q '^ABANDONED$' "$r8_abandon_md" \
  && grep -q '^## Abandoned$' "$r8_abandon_md" \
  && grep -q 'lane died at phase 3' "$r8_abandon_md" \
  && grep -q 'ABANDONED' "$R8/status/docs/specs/plan.md"; then
  echo "  PASS  abandon writes an ABANDONED outcome and reason"; pass=$((pass+1))
else
  echo "  FAIL  abandon must write an ABANDONED outcome (rc=$r8_abandon_rc)"; fail=$((fail+1))
fi

r8_finished_id="$(bash "$RS" init "$R8/status" feature "finished report" 2>/dev/null)"
bash "$RS" close "$R8/status" "finished" --run "$r8_finished_id" --force >/dev/null 2>&1
r8_finished_md="$R8/status/.charles/runs/$r8_finished_id/RUN.md"
cp "$r8_finished_md" "$R8/finished.before"
r8_closed_out="$(bash "$RS" abandon "$R8/status" --run "$r8_finished_id" "too late" 2>&1)"; r8_closed_rc=$?
if [ "$r8_closed_rc" -eq 9 ] && grep -q 'already closed' <<<"$r8_closed_out" \
  && cmp -s "$r8_finished_md" "$R8/finished.before"; then
  echo "  PASS  abandon refuses a closed run with exit 9"; pass=$((pass+1))
else
  echo "  FAIL  abandon must refuse a closed run with exit 9 (rc=$r8_closed_rc)"; fail=$((fail+1))
fi
r8_abandon_again_out="$(bash "$RS" abandon "$R8/status" --run "$r8_abandon_id" "again" 2>&1)"; r8_abandon_again_rc=$?
if [ "$r8_abandon_again_rc" -eq 9 ]; then
  echo "  PASS  abandon refuses an already-ABANDONED run"; pass=$((pass+1))
else
  echo "  FAIL  abandon must refuse an already-ABANDONED run (rc=$r8_abandon_again_rc)"; fail=$((fail+1))
fi

# A run whose spec was deleted with its worktree must still be abandonable.
r8_gone_id="$(bash "$RS" init "$R8/status" feature "spec gone" --spec docs/specs/plan.md 2>/dev/null)"
sed -i "s|^- spec: .*|- spec: docs/specs/deleted.md|" "$R8/status/.charles/runs/$r8_gone_id/RUN.md"
r8_gone_out="$(bash "$RS" abandon "$R8/status" --run "$r8_gone_id" "spec worktree deleted" 2>&1)"; r8_gone_rc=$?
if [ "$r8_gone_rc" -eq 0 ] && grep -q '^ABANDONED$' "$R8/status/.charles/runs/$r8_gone_id/RUN.md" \
  && grep -q 'RUN.md only' <<<"$r8_gone_out" && [ ! -e "$R8/status/docs/specs/deleted.md" ]; then
  echo "  PASS  abandon succeeds when the recorded spec is gone"; pass=$((pass+1))
else
  echo "  FAIL  abandon must succeed when the recorded spec is gone (rc=$r8_gone_rc)"; fail=$((fail+1))
fi

# A spec inside a linked worktree is inside the repository; a sibling dir is not.
R8W="$R8/wt-main"; mkdir -p "$R8W"
git -C "$R8W" init -q && git -C "$R8W" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$R8W" worktree add -q "$R8/wt-lane" -b r8-lane 2>/dev/null
mkdir -p "$R8/wt-lane/docs/specs" "$R8/wt-other"
printf '# R8 worktree plan\n' > "$R8/wt-lane/docs/specs/plan.md"
printf '# not this repo\n' > "$R8/wt-other/plan.md"
r8_wt_id="$(bash "$RS" init "$R8/wt-lane" feature "worktree spec" --spec "$R8/wt-lane/docs/specs/plan.md" 2>&1)"; r8_wt_rc=$?
r8_out_msg="$(bash "$RS" init "$R8/wt-lane" feature "outside spec" --spec "$R8/wt-other/plan.md" 2>&1)"; r8_out_rc=$?
r8_rel_id="$(cd "$R8/wt-lane" && bash "$RS" init "$(pwd)" feature "relative worktree spec" --spec docs/specs/plan.md 2>&1)"; r8_rel_rc=$?
r8_rel_md="$R8W/.charles/runs/$r8_rel_id/RUN.md"
if [ "$r8_rel_rc" -eq 0 ] && grep -qxF -- "- spec: $(realpath "$R8/wt-lane/docs/specs/plan.md")" "$r8_rel_md" \
  && printf -- '\n## Sign-off\n\n- [x] done\n' >> "$R8/wt-lane/docs/specs/plan.md" \
  && bash "$RS" close "$R8/wt-lane" "done" --run "$r8_rel_id" --spec docs/specs/plan.md >/dev/null 2>&1 \
  && grep -q '^## Run outcome' "$R8/wt-lane/docs/specs/plan.md"; then
  echo "  PASS  a relative spec typed in a worktree resolves there, is recorded absolute, and closes"; pass=$((pass+1))
else
  echo "  FAIL  a relative worktree spec must resolve in the worktree and close (rc=$r8_rel_rc)"; fail=$((fail+1))
fi
if [ "$r8_wt_rc" -eq 0 ] && [ -f "$R8W/.charles/runs/$r8_wt_id/RUN.md" ] \
  && [ "$r8_out_rc" -eq 2 ] && grep -q 'outside the repository' <<<"$r8_out_msg"; then
  echo "  PASS  a spec in a linked worktree is accepted; one outside every worktree is refused"; pass=$((pass+1))
else
  echo "  FAIL  worktree spec must be accepted (rc=$r8_wt_rc) and outside spec refused (rc=$r8_out_rc)"; fail=$((fail+1))
fi

r8_show_out="$(bash "$RS" show "$R8/status" --list 2>&1)"
if grep -q "^ABANDONED $r8_abandon_id$" <<<"$r8_show_out" \
  && grep -q "^closed $r8_finished_id$" <<<"$r8_show_out" \
  && ! grep -q "^ABANDONED $r8_finished_id$" <<<"$r8_show_out"; then
  echo "  PASS  run-state show distinguishes ABANDONED from closed"; pass=$((pass+1))
else
  echo "  FAIL  run-state show must distinguish ABANDONED from closed"; fail=$((fail+1))
fi
r8_flow_out="$(bash "$FS" "$R8/status" 2>&1)"; r8_flow_rc=$?
if [ "$r8_flow_rc" -eq 0 ] && grep -q 'ABANDONED' <<<"$r8_flow_out" \
  && grep -q 'no runs left open' <<<"$r8_flow_out" \
  && ! grep -q 'still open' <<<"$r8_flow_out"; then
  echo "  PASS  flow-status reports ABANDONED and counts no open run"; pass=$((pass+1))
else
  echo "  FAIL  flow-status must report ABANDONED without an open-run issue (rc=$r8_flow_rc)"; fail=$((fail+1))
fi
r8_sweep_out="$(bash "$SWEEP" "$R8" 2>&1)"; r8_sweep_rc=$?
if [ "$r8_sweep_rc" -eq 0 ] && grep -q 'status.*ABANDONED' <<<"$r8_sweep_out"; then
  echo "  PASS  runs-sweep reports ABANDONED distinctly"; pass=$((pass+1))
else
  echo "  FAIL  runs-sweep must report ABANDONED distinctly (rc=$r8_sweep_rc)"; fail=$((fail+1))
fi

R8_PLUGIN="$R8/plugin"; R8_HOME="$R8/home"
mkdir -p "$R8_PLUGIN/.claude-plugin" "$R8_PLUGIN/scripts" "$R8_HOME"
printf '{"version":"fixture"}\n' > "$R8_PLUGIN/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R8_PLUGIN/scripts/codex-run.sh"
chmod +x "$R8_PLUGIN/scripts/codex-run.sh"
r8_link_out="$(cd "$R8/status" && HOME="$R8_HOME" CLAUDE_PLUGIN_ROOT="$R8_PLUGIN" bash "$LINK" 2>&1)"
if ! grep -q 'ABANDONED' <<<"$r8_link_out" && ! grep -q 'open run(s)' <<<"$r8_link_out"; then
  echo "  PASS  SessionStart notice no longer lists ABANDONED runs"; pass=$((pass+1))
else
  echo "  FAIL  SessionStart notice must not print ABANDONED (output: $r8_link_out)"; fail=$((fail+1))
fi
r8_warn_out="$(cd "$R8/status" && bash "$WARN" 2>&1)"
if [ -z "$r8_warn_out" ]; then
  echo "  PASS  Stop hook never prints the ABANDONED line"; pass=$((pass+1))
else
  echo "  FAIL  Stop hook must stay silent for an ABANDONED run (output: $r8_warn_out)"; fail=$((fail+1))
fi

# R2: SessionStart abandons runs idle past CHARLES_STALE_DAYS; a fresh run stays open.
R2="$BOX/r2-stale"; mkdir -p "$R2/docs/specs"; touch "$R2/.charles.toml" "$R2/docs/specs/a.md" "$R2/docs/specs/b.md"
r2_old="$(bash "$RS" init "$R2" feature "old run" --spec docs/specs/a.md 2>/dev/null)"
r2_new="$(bash "$RS" init "$R2" feature "new run" --spec docs/specs/b.md 2>/dev/null)"
touch -d '8 days ago' "$R2/.charles/runs/$r2_old/RUN.md"
ln -sf "$RS" "$R8_PLUGIN/scripts/run-state.sh"
r2_out="$(cd "$R2" && HOME="$R8_HOME" CLAUDE_PLUGIN_ROOT="$R8/plugin" bash "$LINK" 2>&1)"
if grep -qF 'cstack: auto-abandoned 1 stale run(s)' <<<"$r2_out" \
  && grep -qF '1 open run(s) here' <<<"$r2_out" && grep -qF "Newest: $r2_new" <<<"$r2_out" \
  && grep -q '^## Abandoned$' "$R2/.charles/runs/$r2_old/RUN.md" \
  && grep -qF 'stale: no activity for 7 days' "$R2/.charles/runs/$r2_old/RUN.md" \
  && ! grep -q '^## Outcome' "$R2/.charles/runs/$r2_new/RUN.md"; then
  echo "  PASS  SessionStart abandons an 8-day-old run and leaves a fresh one open"; pass=$((pass+1))
else
  echo "  FAIL  stale-run abandon is wrong (output: $r2_out)"; fail=$((fail+1))
fi

# R2 edges: zero disables, a leading-zero value still works, closed/abandoned runs are untouched.
R2B="$BOX/r2b-stale"; mkdir -p "$R2B/docs/specs"; touch "$R2B/.charles.toml" "$R2B/docs/specs/a.md" "$R2B/docs/specs/b.md" "$R2B/docs/specs/c.md"
r2b_old="$(bash "$RS" init "$R2B" feature "old" --spec docs/specs/a.md 2>/dev/null)"
r2b_closed="$(bash "$RS" init "$R2B" feature "closed" --spec docs/specs/b.md 2>/dev/null)"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n## Sign-off\n\n- [x] shipped\n' > "$R2B/docs/specs/b.md"
bash "$RS" close "$R2B" "done" --run "$r2b_closed" --spec docs/specs/b.md >/dev/null 2>&1
r2b_abn="$(bash "$RS" init "$R2B" feature "abn" --spec docs/specs/c.md 2>/dev/null)"
bash "$RS" abandon "$R2B" --run "$r2b_abn" "earlier" >/dev/null 2>&1
for r2b_id in "$r2b_old" "$r2b_closed" "$r2b_abn"; do touch -d '30 days ago' "$R2B/.charles/runs/$r2b_id/RUN.md"; done
r2b_sum_before="$(cat "$R2B/.charles/runs/$r2b_closed/RUN.md" "$R2B/.charles/runs/$r2b_abn/RUN.md" | md5sum)"
r2b_zero="$(cd "$R2B" && CHARLES_STALE_DAYS=0 HOME="$R8_HOME" CLAUDE_PLUGIN_ROOT="$R8/plugin" bash "$LINK" 2>&1)"
if ! grep -q '^## Outcome' "$R2B/.charles/runs/$r2b_old/RUN.md" && ! grep -qF 'auto-abandoned' <<<"$r2b_zero"; then
  echo "  PASS  CHARLES_STALE_DAYS=0 abandons nothing"; pass=$((pass+1))
else
  echo "  FAIL  CHARLES_STALE_DAYS=0 must disable auto-abandon: $r2b_zero"; fail=$((fail+1))
fi
r2b_08="$(cd "$R2B" && CHARLES_STALE_DAYS=08 HOME="$R8_HOME" CLAUDE_PLUGIN_ROOT="$R8/plugin" bash "$LINK" 2>&1)"; r2b_08_rc=$?
r2b_sum_after="$(cat "$R2B/.charles/runs/$r2b_closed/RUN.md" "$R2B/.charles/runs/$r2b_abn/RUN.md" | md5sum)"
if [ "$r2b_08_rc" -eq 0 ] && grep -qF 'auto-abandoned 1 stale run(s)' <<<"$r2b_08" && [ "$r2b_sum_before" = "$r2b_sum_after" ]; then
  echo "  PASS  CHARLES_STALE_DAYS=08 works; closed and abandoned runs are untouched"; pass=$((pass+1))
else
  echo "  FAIL  STALE_DAYS=08 / closed-run handling is wrong (rc=$r2b_08_rc): $r2b_08"; fail=$((fail+1))
fi

# R3: the Stop hook warns only for FAILED items in a run touched in the last 24 hours.
R3="$BOX/r3-warn"; mkdir -p "$R3/docs/specs"; touch "$R3/.charles.toml" "$R3/docs/specs/a.md"
r3_id="$(bash "$RS" init "$R3" feature "failed run" --spec docs/specs/a.md 2>/dev/null)"
bash "$RS" item "$R3" FAILED "lane died" >/dev/null 2>&1
r3_fresh="$(cd "$R3" && bash "$WARN" 2>&1)"
touch -d '2 days ago' "$R3/.charles/runs/$r3_id/RUN.md"
r3_old="$(cd "$R3" && bash "$WARN" 2>&1)"
if grep -qF '1 FAILED item(s)' <<<"$r3_fresh" && [ -z "$r3_old" ]; then
  echo "  PASS  Stop hook warns for a fresh FAILED run and is silent for a 2-day-old one"; pass=$((pass+1))
else
  echo "  FAIL  Stop hook freshness gate is wrong (fresh: $r3_fresh | old: $r3_old)"; fail=$((fail+1))
fi

# --- [doctor-drift] doctor drift classes -----------------------------------------------------
DD="$BOX/doctor-drift"; mkdir -p "$DD/bin" "$DD/repo/scripts" "$DD/repo/docs/specs" \
  "$DD/repo/.claude-plugin" "$DD/home/.codex" "$DD/home/.config/lg-cc-deepseek" \
  "$DD/home/.claude/skills/codex-deepseek/scripts"
printf 'green = "true"\n' > "$DD/repo/.charles.toml"
printf '{"version":"fixture"}\n' > "$DD/repo/.claude-plugin/plugin.json"
cp "$DOCTOR" "$DD/repo/scripts/doctor.sh"
cp "$REPO_ROOT/scripts/run-common.sh" "$DD/repo/scripts/run-common.sh"
cp "$FS" "$DD/repo/scripts/flow-status.sh"
cp "$REPO_ROOT/scripts/flow.json" "$DD/repo/scripts/flow.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$DD/repo/scripts/codex-run.sh"
chmod +x "$DD/repo/scripts/doctor.sh" "$DD/repo/scripts/flow-status.sh" "$DD/repo/scripts/codex-run.sh"
printf 'current\n' > "$DD/repo/docs/specs/plan.md"
DRIFT_CACHE="$DD/home/.claude/plugins/cache/cstack/cstack/fixture"
mkdir -p "$DRIFT_CACHE/docs/specs" "$DRIFT_CACHE/scripts"
printf 'installed\n' > "$DRIFT_CACHE/docs/specs/plan.md"
cp "$DD/repo/scripts/codex-run.sh" "$DRIFT_CACHE/scripts/codex-run.sh"
ln -s "$DRIFT_CACHE/scripts/codex-run.sh" "$DD/bin/codex-run"
# Shadow the installed warcamp, or doctor fails the fixture on any machine that has the plugin.
cp "$DD/repo/scripts/codex-run.sh" "$DRIFT_CACHE/scripts/warcamp.sh"
ln -s "$DRIFT_CACHE/scripts/warcamp.sh" "$DD/bin/warcamp"
ln -s "$DRIFT_CACHE/scripts/warcamp.sh" "$DD/bin/shipyard"
for tool in codex treehouse tasks-axi; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$DD/bin/$tool"
  chmod +x "$DD/bin/$tool"
done
touch "$DD/home/.codex/luna.config.toml" "$DD/home/.codex/terra.config.toml" \
  "$DD/home/.codex/deepseek.config.toml" "$DD/home/.config/lg-cc-deepseek/key.env"
printf 'model = "gpt-6.1-sol"\n' > "$DD/home/.codex/config.toml"
printf '#!/usr/bin/env bash\nexit 0\n' > "$DD/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"
chmod +x "$DD/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"
doctor_spec_out="$(cd "$DD/repo" && HOME="$DD/home" PATH="$DD/bin:$PATH" bash scripts/doctor.sh 2>&1)"; doctor_spec_rc=$?
if [ "$doctor_spec_rc" -eq 0 ] && grep -q 'WARN.*docs/specs' <<<"$doctor_spec_out" \
  && ! grep -q '^  FAIL' <<<"$doctor_spec_out"; then
  echo "  PASS  doctor downgrades docs/specs drift to WARN"; pass=$((pass+1))
else
  echo "  FAIL  docs/specs-only drift must not fail doctor (rc=$doctor_spec_rc)"; fail=$((fail+1))
fi
printf 'current\n' > "$DD/repo/scripts/other.sh"
printf 'installed\n' > "$DRIFT_CACHE/scripts/other.sh"
doctor_other_out="$(cd "$DD/repo" && HOME="$DD/home" PATH="$DD/bin:$PATH" CHARLES_RELEASING=0 bash scripts/doctor.sh 2>&1)"; doctor_other_rc=$?
if [ "$doctor_other_rc" -ne 0 ] && grep -q '^  FAIL.*non-spec' <<<"$doctor_other_out"; then
  echo "  PASS  doctor keeps non-spec drift as FAIL"; pass=$((pass+1))
else
  echo "  FAIL  non-spec drift must fail doctor (rc=$doctor_other_rc)"; fail=$((fail+1))
fi

mkdir -p "$DD/repo/.charles/runs/open-run"
printf '# Run open-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$DD/repo/.charles/runs/open-run/RUN.md"
printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"open-impl","dir":"%s","task":"t"}\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$DD/repo" > "$DD/repo/.charles/dispatches.jsonl"
doctor_open_out="$(cd "$DD/repo" && HOME="$DD/home" PATH="$DD/bin:$PATH" CHARLES_RELEASING=0 bash scripts/doctor.sh 2>&1)"; doctor_open_rc=$?
if [ "$doctor_open_rc" -ne 0 ] \
  && grep -q 'WARN.*non-spec' <<<"$doctor_open_out" \
  && grep -q '^  FAIL.*never reviewed' <<<"$doctor_open_out"; then
  echo "  PASS  open-run doctor warns on drift but fails on unreviewed implement"; pass=$((pass+1))
else
  echo "  FAIL  open-run doctor severity must split drift WARN and review FAIL (rc=$doctor_open_rc)"; fail=$((fail+1))
fi

rm -f "$DD/bin/codex-run"
ln -s "$DD/repo/scripts/codex-run.sh" "$DD/bin/codex-run"
doctor_target_open_out="$(cd "$DD/repo" && HOME="$DD/home" PATH="$DD/bin:$PATH" CHARLES_RELEASING=0 bash scripts/doctor.sh 2>&1)"; doctor_target_open_rc=$?
if [ "$doctor_target_open_rc" -ne 0 ] \
  && grep -q '^  FAIL.*codex-run points at' <<<"$doctor_target_open_out"; then
  echo "  PASS  open-run doctor keeps dispatcher-target drift as FAIL"; pass=$((pass+1))
else
  echo "  FAIL  dispatcher-target drift must remain FAIL while a run is open (rc=$doctor_target_open_rc)"; fail=$((fail+1))
fi

# PATH holds only the fixture and the system, so the machine's own links cannot answer
dd_is() { # dd_is PATTERN LABEL
  if grep -q "$1" <<<"$(cd "$DD/repo" && HOME="$DD/home" PATH="$DD/bin:/usr/bin:/bin" CHARLES_RELEASING=0 bash scripts/doctor.sh 2>&1)"
  then echo "  PASS  doctor: $2"; pass=$((pass+1)); else echo "  FAIL  doctor: $2"; fail=$((fail+1)); fi
}
for dd_n in shipyard warcamp; do
  dd_is "^  OK.*$dd_n -> installed vfixture" "$dd_n right version"
  ln -sfn "$DD/repo/scripts/codex-run.sh" "$DD/bin/$dd_n"
  dd_is "^  FAIL.*$dd_n points at .*not vfixture" "$dd_n wrong version"
  rm "$DD/bin/$dd_n"
  dd_is "^  WARN.*$dd_n not on PATH" "$dd_n missing"
  ln -s "$DRIFT_CACHE/scripts/warcamp.sh" "$DD/bin/$dd_n"
done

# --- [simplicity] simplicity ladder --------------------------------------------------------
# codex cannot load Claude Code skills, so ponytail's constraint has to travel in
# the prompt or the implementer has none at all.
LB="$BOX/ladder"; mkdir -p "$LB/bin"
printf '#!/usr/bin/env bash\nfor a in "$@"; do echo "$a"; done > %s/prompt.txt\n' "$LB" > "$LB/bin/codex"
chmod +x "$LB/bin/codex"

PATH="$LB/bin:$PATH" CHARLES_STATE_DIR="$LB" bash "$RUN_SH" --lane implement --dir "$LB" --timeout 5 "t" >/dev/null 2>&1
if grep -q 'Does this need to exist at all' "$LB/prompt.txt" 2>/dev/null; then
  echo "  PASS  implement dispatch carries the simplicity ladder"; pass=$((pass+1))
else
  echo "  FAIL  implement dispatch is missing the ladder"; fail=$((fail+1))
fi
if grep -q 'Do NOT simplify away' "$LB/prompt.txt" 2>/dev/null; then
  echo "  PASS  ladder keeps its carve-outs (validation, security, a11y)"; pass=$((pass+1))
else
  echo "  FAIL  ladder must keep its carve-outs"; fail=$((fail+1))
fi

rm -f "$LB/prompt.txt"
PATH="$LB/bin:$PATH" CHARLES_STATE_DIR="$LB" bash "$RUN_SH" --lane explore --dir "$LB" --timeout 5 "t" >/dev/null 2>&1
if grep -q 'Does this need to exist at all' "$LB/prompt.txt" 2>/dev/null; then
  echo "  FAIL  explore should not carry the ladder; it writes no code"; fail=$((fail+1))
else
  echo "  PASS  explore correctly omits the ladder"; pass=$((pass+1))
fi

# --- [unsourced] unsourced changes --------------------------------------------------------
# An implementer reported FAILED while having edited two files, against an empty
# dispatch log. Prose forbade it; prose is what the agent contradicted.
UD="$BOX/unsourced"; mkdir -p "$UD"
( cd "$UD" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  echo orig > a.ts && git add -A && git commit -qm init ) >/dev/null 2>&1
printf 'edited by nobody\n' > "$UD/a.ts"

bash "$US" "$UD" >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  edits with no dispatch are flagged unsourced"; pass=$((pass+1)); } \
             || { echo "  FAIL  unsourced edits should be flagged"; fail=$((fail+1)); }

mkdir -p "$UD/.charles"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/x","task":"t"}\n' "$NOW" \
  > "$UD/.charles/dispatches.jsonl"
bash "$US" "$UD" >/dev/null 2>&1
[ $? -eq 0 ] && { echo "  PASS  the same edits with a real dispatch are accounted for"; pass=$((pass+1)); } \
             || { echo "  FAIL  dispatched edits should be accounted for"; fail=$((fail+1)); }

printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":143,"run":"/y","task":"t"}\n' "$NOW" \
  > "$UD/.charles/dispatches.jsonl"
# rc!=0 must never mean "accounted for". It now means "verify it yourself" (2)
# rather than "discard whole" (1): a lane cut short may still have written good
# code, and the receipt governs its claim, not its artifact.
bash "$US" "$UD" >/dev/null 2>&1
[ $? -eq 2 ] && { echo "  PASS  a failed dispatch does not launder edits (2, not 0)"; pass=$((pass+1)); } \
             || { echo "  FAIL  rc!=0 must not account for edits"; fail=$((fail+1)); }


US_CLEAN="$BOX/unsourced-clean-dead"; make_unsourced_repo "$US_CLEAN"
US_OLD="$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"start","lane":"implement","run":"dead-clean","dir":"%s","task":"t"}\n' \
  "$US_OLD" "$US_CLEAN" > "$US_CLEAN/.charles/dispatches.jsonl"
clean_orphan_out="$(CHARLES_STATE_DIR="$US_CLEAN/state" bash "$US" "$US_CLEAN" 2>&1)"; clean_orphan_rc=$?
if [ "$clean_orphan_rc" -eq 0 ] && grep -q 'ORPHAN: dead-clean' <<<"$clean_orphan_out" \
  && grep -q 'clean tree — nothing to account for' <<<"$clean_orphan_out"; then
  echo "  PASS  clean tree with dead orphan exits 0 and reports the orphan"; pass=$((pass+1))
else
  echo "  FAIL  clean dead orphan should be visible but non-blocking (rc=$clean_orphan_rc)"; fail=$((fail+1))
fi

US_FLIGHT="$BOX/unsourced-clean-inflight"; make_unsourced_repo "$US_FLIGHT"
printf '{"ts":"%s","event":"start","lane":"implement","run":"inflight-orphan","dir":"%s","task":"t"}\n' \
  "$US_OLD" "$US_FLIGHT" > "$US_FLIGHT/.charles/dispatches.jsonl"
bash -c 'while sleep 1; do :; done' inflight-orphan & flight_pid=$!
sleep 0.1
US_FLIGHT_STATE="$US_FLIGHT/state"; US_FLIGHT_PID_FILE="$US_FLIGHT_STATE/inflight-orphan.child.1"
mkdir -p "$US_FLIGHT_STATE"
printf '1|luna|m|||%s\n' "$US_FLIGHT_PID_FILE" > "$US_FLIGHT_STATE/inflight-orphan.watchdog.state"
printf '%s\n' "$flight_pid" > "$US_FLIGHT_PID_FILE"
flight_out="$(CHARLES_STATE_DIR="$US_FLIGHT/state" bash "$US" "$US_FLIGHT" 2>&1)"; flight_rc=$?
kill "$flight_pid" 2>/dev/null || true; wait "$flight_pid" 2>/dev/null || true
if [ "$flight_rc" -eq 3 ] && grep -q 'ORPHAN: inflight-orphan — lane in flight' <<<"$flight_out"; then
  echo "  PASS  clean tree with in-flight orphan exits 3"; pass=$((pass+1))
else
  echo "  FAIL  in-flight orphan must block a clean tree (rc=$flight_rc)"; fail=$((fail+1))
fi

US_DIRTY="$BOX/unsourced-dirty-dead"; make_unsourced_repo "$US_DIRTY"
printf 'changed\n' > "$US_DIRTY/tracked"
printf '{"ts":"%s","event":"start","lane":"implement","run":"dead-dirty","dir":"%s","task":"t"}\n' \
  "$US_OLD" "$US_DIRTY" > "$US_DIRTY/.charles/dispatches.jsonl"
dirty_orphan_out="$(CHARLES_STATE_DIR="$US_DIRTY/state" bash "$US" "$US_DIRTY" 2>&1)"; dirty_orphan_rc=$?
if [ "$dirty_orphan_rc" -eq 3 ] && grep -q 'ORPHAN: dead-dirty' <<<"$dirty_orphan_out"; then
  echo "  PASS  dirty tree with dead orphan still exits 3"; pass=$((pass+1))
else
  echo "  FAIL  dirty dead orphan must remain blocking (rc=$dirty_orphan_rc)"; fail=$((fail+1))
fi

US_TOCTOU="$BOX/unsourced-toctou"; make_unsourced_repo "$US_TOCTOU"
TOCTOU_BIN="$BOX/unsourced-toctou-bin"; mkdir -p "$TOCTOU_BIN"
TOCTOU_REAL_GIT="$(command -v git)"; TOCTOU_COUNT="$US_TOCTOU/.charles/status-count"
printf '%s\n' '#!/usr/bin/env bash' \
  'if [ "${1:-}" = "-C" ] && [ "${3:-}" = "status" ]; then' \
  '  n="$(cat "$TOCTOU_COUNT" 2>/dev/null || echo 0)"' \
  '  n=$((n + 1)); printf "%s\\n" "$n" > "$TOCTOU_COUNT"' \
  '  [ "$n" -eq 2 ] && printf "changed\\n" > "$TOCTOU_REPO/tracked"' \
  'fi' \
  'exec "$TOCTOU_REAL_GIT" "$@"' > "$TOCTOU_BIN/git"
chmod +x "$TOCTOU_BIN/git"
printf '{"ts":"%s","event":"start","lane":"implement","run":"dead-toctou","dir":"%s","task":"t"}\n' \
  "$US_OLD" "$US_TOCTOU" > "$US_TOCTOU/.charles/dispatches.jsonl"
toctou_out="$(TOCTOU_REPO="$US_TOCTOU" TOCTOU_COUNT="$TOCTOU_COUNT" TOCTOU_REAL_GIT="$TOCTOU_REAL_GIT" \
  PATH="$TOCTOU_BIN:$PATH" CHARLES_STATE_DIR="$US_TOCTOU/state" bash "$US" "$US_TOCTOU" 2>&1)"; toctou_rc=$?
if [ "$toctou_rc" -eq 3 ] && [ "$(cat "$US_TOCTOU/tracked")" = "changed" ] \
  && grep -q 'ORPHAN: dead-toctou' <<<"$toctou_out"; then
  echo "  PASS  changes made during orphan probing are recounted"; pass=$((pass+1))
else
  echo "  FAIL  orphan probing must recount changes made during the probe (rc=$toctou_rc)"; fail=$((fail+1))
fi

US_FRESH="$BOX/unsourced-fresh"; make_unsourced_repo "$US_FRESH"
fresh_log_out="$(CHARLES_STATE_DIR="$US_FRESH/state" bash "$US" "$US_FRESH" 2>&1)"; fresh_log_rc=$?
if [ "$fresh_log_rc" -eq 0 ] && grep -q 'clean tree — nothing to account for' <<<"$fresh_log_out" \
  && ! grep -q 'cannot read or parse' <<<"$fresh_log_out"; then
  echo "  PASS  fresh clean repo with no dispatch log exits 0"; pass=$((pass+1))
else
  echo "  FAIL  fresh clean repo with no dispatch log should exit 0 (rc=$fresh_log_rc)"; fail=$((fail+1))
fi

US_BAD="$BOX/unsourced-bad-log"; make_unsourced_repo "$US_BAD"
printf '{not json\n' > "$US_BAD/.charles/dispatches.jsonl"
bad_log_out="$(CHARLES_STATE_DIR="$US_BAD/state" bash "$US" "$US_BAD" 2>&1)"; bad_log_rc=$?
if [ "$bad_log_rc" -eq 3 ] && grep -q 'ORPHAN CENSUS IMPOSSIBLE: cannot read or parse' <<<"$bad_log_out"; then
  echo "  PASS  clean tree with unparseable dispatch log exits 3"; pass=$((pass+1))
else
  echo "  FAIL  existing unparseable dispatch log should exit 3 (rc=$bad_log_rc)"; fail=$((fail+1))
fi

mkdir -p "$US_CLEAN/.charles/runs/closing"
printf '# Run closing\n\n- flow: feature\n- started: %s\n- repo: %s\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$US_CLEAN" > "$US_CLEAN/.charles/runs/closing/RUN.md"
flow_clean_out="$(CHARLES_STATE_DIR="$US_CLEAN/state" bash "$REPO_ROOT/scripts/flow-status.sh" \
  "$US_CLEAN" --closing "$US_CLEAN/.charles/runs/closing" 2>&1)"; flow_clean_rc=$?
if [ "$flow_clean_rc" -eq 0 ] && grep -q 'flow complete: nothing outstanding' <<<"$flow_clean_out" \
  && ! grep -q 'ISSUE.*working-tree changes' <<<"$flow_clean_out"; then
  echo "  PASS  closing audit does not block on a clean dead orphan"; pass=$((pass+1))
else
  echo "  FAIL  clean dead orphan must not create a closing ISSUE (rc=$flow_clean_rc)"; fail=$((fail+1))
fi

# --- [engine-routing] engine routing -----------------------------------------------------------
# terra is the capability escalation; deepseek is the availability fallback.
ED="$BOX/engines"; mkdir -p "$ED/bin"
printf '#!/usr/bin/env bash\necho "$@" > %s/args.txt\n' "$ED" > "$ED/bin/codex"
chmod +x "$ED/bin/codex"

PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --engine terra --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-p terra' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  --engine terra dispatches the terra profile"; pass=$((pass+1))
else
  echo "  FAIL  terra profile not selected"; fail=$((fail+1))
fi

PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-p luna' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  luna remains the default engine"; pass=$((pass+1))
else
  echo "  FAIL  default should still be luna"; fail=$((fail+1))
fi

PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --engine terra --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '--disable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  terra runs with fast_mode disabled"; pass=$((pass+1))
else
  echo "  FAIL  terra must not use fast_mode"; fail=$((fail+1))
fi

# R8: the local weekly quota disables fast_mode only once 20% remains.
R8="$BOX/r8-sessions"
for r8_case in 85 28; do
  mkdir -p "$R8/$r8_case/2026/08/28"
  printf '{"rate_limits":{"primary":{"used_percent":%s,"window_minutes":10080}}}\n' "$r8_case" \
    > "$R8/$r8_case/2026/08/28/rollout-$r8_case.jsonl"
done
mkdir -p "$R8/empty/2026/08/28"

PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/28" bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '--enable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  luna keeps fast_mode enabled"; pass=$((pass+1))
else
  echo "  FAIL  luna should keep fast_mode"; fail=$((fail+1))
fi

for r8_case in 85 28 empty; do
  case "$r8_case" in 85) r8_expected=disable ;; *) r8_expected=enable ;; esac
  PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/$r8_case" \
    bash "$RUN_SH" --lane implement --engine luna --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
  if grep -q -- "--$r8_expected fast_mode" "$ED/args.txt" 2>/dev/null; then
    echo "  PASS  R8 luna $r8_case% used_percent selects --$r8_expected fast_mode"; pass=$((pass+1))
  else
    echo "  FAIL  R8 luna $r8_case% used_percent must select --$r8_expected fast_mode"; fail=$((fail+1))
  fi

  PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/$r8_case" \
    bash "$RUN_SH" --lane implement --engine terra --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
  if grep -q -- '--disable fast_mode' "$ED/args.txt" 2>/dev/null; then
    echo "  PASS  R8 terra $r8_case% used_percent keeps --disable fast_mode"; pass=$((pass+1))
  else
    echo "  FAIL  R8 terra must keep --disable fast_mode ($r8_case% fixture)"; fail=$((fail+1))
  fi
done

# R9: fast-flow forces luna fast_mode on, leaves terra disabled, and preserves
# the quota result when CHARLES_FAST_MODE is unset.
rm -f "$ED/args.txt"
PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/85" \
  CHARLES_FAST_MODE=1 bash "$RUN_SH" --lane implement --engine luna --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '--enable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  R9 CHARLES_FAST_MODE=1 forces luna --enable fast_mode"; pass=$((pass+1))
else
  echo "  FAIL  R9 CHARLES_FAST_MODE=1 must force luna --enable fast_mode"; fail=$((fail+1))
fi

rm -f "$ED/args.txt"
PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/85" \
  CHARLES_FAST_MODE=1 bash "$RUN_SH" --lane implement --engine terra --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '--disable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  R9 CHARLES_FAST_MODE=1 leaves terra --disable fast_mode"; pass=$((pass+1))
else
  echo "  FAIL  R9 CHARLES_FAST_MODE=1 must leave terra --disable fast_mode"; fail=$((fail+1))
fi

rm -f "$ED/args.txt"
env -u CHARLES_FAST_MODE PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" \
  CHARLES_CODEX_SESSIONS_DIR="$R8/85" bash "$RUN_SH" --lane implement --engine luna --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '--disable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  R9 unset CHARLES_FAST_MODE preserves the --disable quota result"; pass=$((pass+1))
else
  echo "  FAIL  R9 unset CHARLES_FAST_MODE must preserve the --disable quota result"; fail=$((fail+1))
fi

out="$(PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --engine nonsense --dir "$ED" --timeout 5 "t" 2>&1)"
if grep -q 'unknown engine' <<<"$out"; then
  echo "  PASS  an unknown engine is rejected"; pass=$((pass+1))
else
  echo "  FAIL  unknown engine should be rejected"; fail=$((fail+1))
fi

# Unrecognised preference must refuse by name (not silently become luna).
mkdir -p "$ED/.charles"
printf 'bogus\n' > "$ED/.charles/engine"
rm -f "$ED/args.txt"
out="$(PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && grep -q bogus <<<"$out" && grep -q 'project file' <<<"$out" && [ ! -e "$ED/args.txt" ]; then
  echo "  PASS  project engine file of bogus is refused by name"; pass=$((pass+1))
else
  echo "  FAIL  project engine file of bogus must exit 2 naming value and source (rc=$rc)"; fail=$((fail+1))
fi

rm -f "$ED/.charles/engine" "$ED/args.txt"
out="$(PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_ENGINE=bogus bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && grep -q bogus <<<"$out" && grep -q 'from env' <<<"$out" && [ ! -e "$ED/args.txt" ]; then
  echo "  PASS  CHARLES_ENGINE=bogus is refused by name"; pass=$((pass+1))
else
  echo "  FAIL  CHARLES_ENGINE=bogus must exit 2 naming value and source (rc=$rc)"; fail=$((fail+1))
fi

printf 'bogus\n' > "$ED/.charles/engine"
printf '#!/usr/bin/env bash\ntouch %s/grok-ran\n' "$ED" > "$ED/bin/grok"
chmod +x "$ED/bin/grok"
rm -f "$ED/grok-ran" "$ED/args.txt"
PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" bash "$RUN_SH" --lane implement --engine grok --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if [ -e "$ED/grok-ran" ]; then
  echo "  PASS  --engine grok still runs with a bogus file present"; pass=$((pass+1))
else
  echo "  FAIL  --engine grok must beat a bogus engine file"; fail=$((fail+1))
fi
rm -f "$ED/.charles/engine" "$ED/bin/grok" "$ED/grok-ran"

# the global layer names itself too — "global file", not the project string
mkdir -p "$ED/global-state"
printf 'bogus\n' > "$ED/global-state/engine"
rm -f "$ED/args.txt"
out="$(PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED/global-state" bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && grep -q bogus <<<"$out" && grep -q 'global file' <<<"$out" && [ ! -e "$ED/args.txt" ]; then
  echo "  PASS  global engine file of bogus is refused naming the global layer"; pass=$((pass+1))
else
  echo "  FAIL  global engine file of bogus must exit 2 naming 'global file' (rc=$rc)"; fail=$((fail+1))
fi
rm -rf "$ED/global-state"

# --- [claude-lane] claude lane contracts (engine=claude hands off to a plugin subagent) -----
CL="$BOX/claude-lane"; mkdir -p "$CL/bin" "$CL/state"
make_unsourced_repo "$CL/repo"
touch "$CL/repo/.charles.toml"
git -C "$CL/repo" worktree add -q "$CL/worktree" HEAD
cat > "$CL/bin/codex" <<'SH'
#!/usr/bin/env bash
jq -nc '$ARGS.positional' --args -- "$@" > "$CLAUDE_TEST_CODEX"
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then printf 'codex result\n' > "$2"; break; fi
  shift
done
SH
chmod +x "$CL/bin/codex"
claude_run() {
  PATH="$CL/bin:$PATH" CHARLES_STATE_DIR="$CL/state" CHARLES_ENGINE="${CLAUDE_TEST_ENGINE:-}" \
    CLAUDE_TEST_CODEX="$CL/codex.json" \
    bash "$RUN_SH" --dir "$CL/repo" --timeout 10 "$@" "claude task"
}

# explore: a SPAWN block on stdout, one start event, and no process run at all —
# the hand-off IS the dispatch (R2).
cl_out="$(claude_run --lane explore --engine claude)"; cl_rc=$?
cl_explore_run="$(jq -r 'select(.event == "start") | .run' "$CL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$cl_rc" -eq 0 ] \
  && [[ "$cl_out" == "SPAWN: cstack:claude-explorer"$'\n'PROMPT:* ]] \
  && grep -qF "charles-run: $cl_explore_run" <<<"$cl_out" \
  && grep -qF "charles-dir: $CL/repo" <<<"$cl_out" \
  && grep -qF "claude task" <<<"$cl_out" \
  && jq -se --arg r "$cl_explore_run" \
    'map(select(.run == $r)) | length == 1 and .[0].event == "start" and .[0].engine == "claude" and .[0].lane == "explore"' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null \
  && [ ! -e "$CL/codex.json" ]; then
  echo "  PASS  claude explore prints a SPAWN block, logs one start event, runs no process"; pass=$((pass+1))
else
  echo "  FAIL  claude explore SPAWN/start contract is wrong (rc=$cl_rc)"; echo "        $cl_out"; fail=$((fail+1))
fi

# implement: same contract, plus the plan path and requirement IDs it validated.
cat > "$CL/repo/plan.md" <<'EOF'
# test plan

## Requirements
- [ ] **R1** do the thing

## Grill verdict
Grill waived: test.

## Sign-off
EOF
cl_out="$(claude_run --lane implement --engine claude --allow-main-tree --plan "$CL/repo/plan.md" --req R1 "implement R1")"; cl_rc=$?
cl_implement_run="$(jq -r 'select(.event == "start") | .run' "$CL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$cl_rc" -eq 0 ] && [[ "$cl_out" == "SPAWN: cstack:claude-implementer"$'\n'* ]] \
  && grep -qF "charles-plan: $CL/repo/plan.md" <<<"$cl_out" && grep -qF "charles-req: R1" <<<"$cl_out" \
  && jq -se --arg r "$cl_implement_run" \
    'map(select(.run == $r and .event == "start")) | length == 1 and .[0].req == ["R1"]' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  claude implement SPAWN carries the plan path and requirement IDs"; pass=$((pass+1))
else
  echo "  FAIL  claude implement SPAWN/start contract is wrong (rc=$cl_rc)"; echo "        $cl_out"; fail=$((fail+1))
fi

# review: the box is built exactly as the codex path builds it, marked, named in
# the SPAWN prompt, and — unlike the codex/grok paths — NOT deleted (R2/R3).
echo x > "$CL/repo/change.txt"
cl_out="$(claude_run --lane review --engine claude --plan "$CL/repo/tracked" "check it")"; cl_rc=$?
cl_review_run="$(jq -r 'select(.event == "start") | .run' "$CL/repo/.charles/dispatches.jsonl" | tail -1)"
cl_box="$(sed -n 's/^charles-box: //p' <<<"$cl_out" | head -1)"
if [ "$cl_rc" -eq 0 ] && [[ "$cl_out" == "SPAWN: cstack:claude-reviewer"$'\n'* ]] \
  && [ -n "$cl_box" ] && [ -f "$cl_box/.charles-review-box" ] \
  && [ -f "$cl_box/plan.md" ] && [ -s "$cl_box/changes.diff" ]; then
  echo "  PASS  claude review builds the box, marks it, names it, and does not delete it"; pass=$((pass+1))
else
  echo "  FAIL  claude review box contract is wrong (rc=$cl_rc)"; echo "        $cl_out"; fail=$((fail+1))
fi

# --- [review-box-hook: claude-lane] review-box hook: claude-reviewer is confined to $cl_box; no one else is --
REVIEWBOX="$(cd "$(dirname "$0")/.." && pwd)/hooks/claude-review-box.sh"
rb_check() { # rb_check NAME EXPECT TOOL TOOL_INPUT_JSON AGENT_TYPE
  local name="$1" expect="$2" out decision
  out="$(jq -nc --argjson ti "$4" --arg t "$3" --arg a "$5" '{tool_name:$t,tool_input:$ti,agent_type:$a}' | bash "$REVIEWBOX" 2>/dev/null)"
  if [ -z "$out" ]; then decision=allow; else decision="$(jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<<"$out" 2>/dev/null)"; fi
  if [ "$decision" = "$expect" ]; then
    echo "  PASS  $name (expected $expect)"; pass=$((pass+1))
  else
    echo "  FAIL  $name — expected $expect, got $decision"; echo "        $out"; fail=$((fail+1))
  fi
}
rb_reviewer="cstack:claude-reviewer"
rb_check "reviewer Read inside its box" allow Read "$(jq -nc --arg p "$cl_box/plan.md" '{file_path:$p}')" "$rb_reviewer"
rb_check "reviewer Read outside its box" deny Read "$(jq -nc --arg p "$CL/repo/tracked" '{file_path:$p}')" "$rb_reviewer"
rb_check "reviewer Read of a missing path" deny Read "$(jq -nc --arg p "$cl_box/nope.md" '{file_path:$p}')" "$rb_reviewer"
rb_check "reviewer Bash is denied outright" deny Bash '{"command":"ls"}' "$rb_reviewer"
rb_check "non-reviewer agent is ignored" allow Read "$(jq -nc --arg p "$CL/repo/tracked" '{file_path:$p}')" "cstack:claude-implementer"
rb_check "main thread (no agent_type) is ignored" allow Read "$(jq -nc --arg p "$CL/repo/tracked" '{file_path:$p}')" ""
# a marker planted outside the temp root unlocks nothing
: > "$CL/repo/.charles-review-box"
rb_check "reviewer Read under a planted marker" deny Read "$(jq -nc --arg p "$CL/repo/tracked" '{file_path:$p}')" "$rb_reviewer"
# the box may sit under a different temp root than the hook's TMPDIR
RBALT="$CL/alt-tmp/charles-review.abc123"; mkdir -p "$RBALT/sub"; : > "$RBALT/.charles-review-box"; printf 'p\n' > "$RBALT/plan.md"; printf 'p\n' > "$RBALT/sub/x.md"
TMPDIR="$CL/elsewhere" rb_check "reviewer Read in a box under another temp root" allow Read "$(jq -nc --arg p "$RBALT/plan.md" '{file_path:$p}')" "$rb_reviewer"
TMPDIR="$CL/elsewhere" rb_check "reviewer Read in a subdir of that box" allow Read "$(jq -nc --arg p "$RBALT/sub/x.md" '{file_path:$p}')" "$rb_reviewer"
TMPDIR="$CL/elsewhere" rb_check "reviewer Read climbing out of that box" deny Read "$(jq -nc --arg p "$RBALT/../../repo/tracked" '{file_path:$p}')" "$rb_reviewer"
mkdir -p "$CL/alt-tmp/charles-review.nomark"; printf 'p\n' > "$CL/alt-tmp/charles-review.nomark/plan.md"
TMPDIR="$CL/elsewhere" rb_check "reviewer Read in a charles-review.* dir with no marker" deny Read "$(jq -nc --arg p "$CL/alt-tmp/charles-review.nomark/plan.md" '{file_path:$p}')" "$rb_reviewer"
ln -sfn "$CL/repo" "$RBALT/link"
TMPDIR="$CL/elsewhere" rb_check "reviewer Read through a symlink out of the box" deny Read "$(jq -nc --arg p "$RBALT/link/tracked" '{file_path:$p}')" "$rb_reviewer"
rb_check "reviewer Grep with no path" deny Grep '{"pattern":"x"}' "$rb_reviewer"
rb_check "reviewer Glob inside its box" allow Glob "$(jq -nc --arg p "$cl_box" '{path:$p,pattern:"*.md"}')" "$rb_reviewer"
rb_check "reviewer Glob climbing out with .." deny Glob "$(jq -nc --arg p "$cl_box" '{path:$p,pattern:"../*/changes.diff"}')" "$rb_reviewer"
jq -nc --arg s "cstack:claude-reviewer" --arg p "charles-run: none
charles-dir: $CL/repo
charles-box: $CL/repo" '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$(cd "$(dirname "$0")/.." && pwd)/hooks/claude-lane-receipt.sh"
if [ -f "$CL/repo/tracked" ]; then
  echo "  PASS  receipt hook never deletes a marked dir outside the temp root"; pass=$((pass+1))
else
  echo "  FAIL  receipt hook deleted a marked dir outside the temp root"; fail=$((fail+1))
fi
rm -f "$CL/repo/.charles-review-box"

# --- [captain-block] captain block (cb_): the hook itself, a made-up C13 chat database, temp WARCAMP_HOME ------------
cb_root="$(cd "$(dirname "$0")/.." && pwd)"; CB="$BOX/cb"; CBR="$CB/repo"; CBH="$CB/home"
mkdir -p "$CBR/docs/specs" "$CBR/src" "$CB/other" "$CBH/proj"
git -C "$CBR" init -q; printf '%s\n' "$CBR" > "$CBH/proj/path"
python3 -I - "$CB/db" "$CBR" "$CB/other" <<'PY'
import json, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("create table orchestration_v2_projection_threads (thread_id text, project_id text, payload_json text)")
db.execute("create table projection_projects (project_id text, workspace_root text)")
db.executemany("insert into projection_projects values (?, ?)", [("p", sys.argv[2]), ("o", sys.argv[3])])
for thread, project, persona in (("cap", "p", "commander"), ("sailor", "p", "soldier"), ("elsewhere", "o", "commander")):
    db.execute("insert into orchestration_v2_projection_threads values (?, ?, ?)",
               (thread, project, json.dumps({"agentPersonaAssignment": {"personaId": persona}})))
db.commit()
PY
cb_w() { WARCAMP_HOME="$CBH" bash "$cb_root/scripts/warcamp.sh" "$@"; }
cb_hook() { # cb_hook THREAD TOOL INPUT_JSON [AGENT_ID [DB]] -> the hook's output
  # a here-string, not a pipe: the hook may exit without reading
  T3CODE_THREAD_ID="$1" WARCAMP_HOME="$CBH" WARCAMP_C13_DB="${5:-$CB/db}" bash "$cb_root/hooks/captain-block.sh" \
    <<<"$(jq -nc --arg t "$2" --argjson i "$3" --arg d "$CBR" --arg a "${4:-}" \
      '{tool_name:$t,tool_input:$i,cwd:$d} + (if $a == "" then {} else {agent_id:$a} end)')"
}
cb_t() { # cb_t NAME RC
  if [ "$2" -eq 0 ]; then echo "  PASS  captain block: $1"; pass=$((pass+1))
  else echo "  FAIL  captain block: $1"; echo "        ${cb_out:-}"; fail=$((fail+1)); fi
}
cb_old() { sed -E 's/(^|[^A-Za-z0-9_.-])shipyard([^A-Za-z0-9_.-]|$)/\1warcamp\2/g' <<<"$1"; }  # the command's old name
cb_silent() { # cb_silent NAME THREAD TOOL INPUT_JSON [AGENT_ID [DB]]
  cb_out="$(cb_hook "${@:2}")" && [ -z "$cb_out" ]; cb_t "$1" $?
  local old; old="$(cb_old "$4")"; [ "$old" = "$4" ] || cb_silent "$(cb_old "$1") (old name)" "$2" "$3" "$old" "${@:5}"
}
cb_deny() { # cb_deny NAME WAY THREAD TOOL INPUT_JSON
  cb_out="$(cb_hook "${@:3}")"
  jq -e --arg w "$2" '.hookSpecificOutput | .hookEventName == "PreToolUse" and .permissionDecision == "deny"
    and (.permissionDecisionReason | contains($w) and (contains("\n") | not))' <<<"$cb_out" >/dev/null 2>&1; cb_t "$1" $?
  local old; old="$(cb_old "$5")"; [ "$old" = "$5" ] || cb_deny "$(cb_old "$1") (old name)" "$2" "$3" "$4" "$old"
}
cb_cmd() { jq -nc --arg c "$1" '{command:$c}'; }
cb_no() { cb_deny "refused: $2" "$1" cap Bash "$(cb_cmd "$2")"; }
# a crash is silent too, so a pass is proven by the refusal of a wait added after it
cb_yes() {
  cb_silent "passes: $1" cap Bash "$(cb_cmd "$1")"
  cb_deny "judged to its end: $1" '`sleep 1` refused' cap Bash "$(cb_cmd "$1"$'\nsleep 1')"
}
CB_BG="background"; CB_CHECK="cstack:claude-checker"; CB_Q="shipyard queue"; CB_PUSH="shipyard push"

cb_silent "never switched on" cap Bash "$(cb_cmd 'sleep 1')"
cb_deny "shipyard block is refused while never switched on" "$CB_PUSH" cap Bash "$(cb_cmd 'shipyard block proj off')"
cb_out="$(cb_w block proj on)" && [ "$(cat "$CBH/proj/captain-block")" = on ]; cb_t "shipyard block on" $?
cb_out="$(cb_w show)" && grep -q '^proj .*captain block on' <<<"$cb_out"; cb_t "show prints it when on" $?
cb_out="$(cb_w block nope on 2>&1)"; [ $? -ne 0 ] && [ ! -e "$CBH/nope" ]; cb_t "unknown project cannot be switched" $?
cb_deny "switched on, a captain's sleep is refused" "$CB_BG" cap Bash "$(cb_cmd 'sleep 1')"
cb_silent "a helper's call" cap Bash "$(cb_cmd 'sleep 1')" agent-1
cb_silent "a chat that is not a captain" sailor Bash "$(cb_cmd 'sleep 1')"
cb_silent "a chat the database does not know" nobody Bash "$(cb_cmd 'sleep 1')"
cb_silent "a captain of an unknown project" elsewhere Bash "$(cb_cmd 'sleep 1')"
cb_silent "no database" cap Bash "$(cb_cmd 'sleep 1')" "" "$CB/no-db"
cb_silent "no chat id" "" Bash "$(cb_cmd 'sleep 1')"
cb_out="$(cd "$CB" && env -u T3CODE_THREAD_ID bash -u "$cb_root/hooks/captain-block.sh" </dev/null 2>&1)" && [ -z "$cb_out" ]; cb_t "chat id unset under set -u" $?
[ ! -e "$CB/no-db" ]; cb_t "a missing database is not created" $?

# --- [captain-block-commands: captain-block] captain block: each kind of command
# 1 waiting
cb_no "$CB_BG" 'echo a && sleep 30'
cb_no "$CB_BG" 'gh pr checks 1 --watch'
cb_no "$CB_BG" 'gh run watch 123'
cb_silent "passes: a background sleep" cap Bash '{"command":"sleep 30","run_in_background":true}'
cb_silent "passes: a Monitor wait" cap Monitor "$(cb_cmd 'until gh run view 1; do sleep 30; done')"
cb_yes 'echo "sleep 30; cargo test" # sleep 1'
# 2 building, testing, own programs
cb_no "$CB_CHECK" 'cargo test --workspace'
cb_no "$CB_CHECK" $'cd src\nW=1 env -u X timeout 200 nice -n 5 nohup time command bun test 2>&1 | tail -3'
cb_no "$CB_CHECK" 'for f in a b; do python3 -I x.py "$f"; done'
cb_no "$CB_CHECK" 'if true; then { npm run x; }; fi'
cb_no "$CB_CHECK" $'python3 - <<\'E\'\nprint(1)\nE'
cb_no "$CB_CHECK" 'bash -c "bunx tsc"'
cb_no "$CB_CHECK" 'bash ./deploy.sh'
cb_no "$CB_CHECK" 'x=$(node -v)'
cb_no "$CB_CHECK" './scripts/fresh.sh cargo'
cb_no "$CB_CHECK" 'B="timeout 40 agent-browser"; $B open x'
cb_no "$CB_CHECK" 'systemd-run --user --scope -p MemoryMax=8G cargo build'
cb_no "$CB_CHECK" 'echo "at `pytest -q`"'
cb_yes 'bash ~/.local/bin/codex-run --help'
cb_yes 'bash "$S/run-state.sh" phase /tmp/x review "bun test; sleep 3"'
cb_yes 'S="$(dirname "$(readlink -f "$(command -v shipyard)")")"; bash $S/ship.sh /tmp/x 4 --commander "$(node -v)"'
cb_yes 'shipyard golive /tmp/x --deploy "cd front && wrangler deploy"; tlog done x --note "$(cargo test)"'
cb_yes $'cat > /tmp/plan.md <<\'E\'\nsleep 3; cargo test\n$(node -v)\nE\necho done'
# nothing can follow what cannot be parsed
cb_silent "passes: an unclosed quote" cap Bash "$(cb_cmd 'echo "unclosed; cargo test')"
cb_no "$CB_CHECK" 'bash -o pipefail -c "cargo test"'
cb_no "$CB_CHECK" 'bash -euo pipefail ./deploy.sh'
cb_yes 'bash -o pipefail -c "gh pr view 4"; bash -eo pipefail -c "true"'
# a variable that contains itself is unknown, and no command keeps the judge busy
for c in 'B="timeout 9 $B"; $B true' 'RUN="env $RUN"; $RUN x' 'A="env $B"; B="env $A"; $A x' \
    "A='\$B x'; B='env \$A'; A='env \$B'; \$A y" 'for B in "env $B"; do $B x; done' \
    "A='bash -c \"\$B\"; bash -c \"\$B\"'; B='bash -c \"\$A\"; bash -c \"\$A\"'; bash -c \"\$A\"" \
    "A=xxxxxxxxxx$(printf '; A="$A$A$A$A$A$A$A$A"%.0s' {1..12}); true \$A" \
    "A=/a/a/a/a; A=$(printf '$A%.0s' {1..8}); A=$(printf '$A%.0s' {1..8}); A=$(printf '$A%.0s' {1..8}); cat $(printf '$A%.0s' {1..1000})" \
    'A='\''env $B'\''; B='\''env $C'\''; C='\''$A'\''; $A x' \
    'A='\''env $B x'\''; B='\''env $C y'\''; C='\''env $A z'\''; $A x' \
    'A='\''bash -c "$B"; bash -c "$B"'\''; B='\''bash -c "$C"; bash -c "$C"'\''; C='\''bash -c "$A"; bash -c "$A"'\''; bash -c "$A"'; do
  cb_out="$(jq -nc --arg c "$c" '{tool:"Bash",input:$c,cwd:"/tmp"}' | timeout 1 python3 -I "$cb_root/scripts/warcamp-block.py" --replay)" \
    && [ "$cb_out" = pass ]; cb_t "ends at once: ${c:0:60}" $?
done
# 3 live servers
cb_no "$CB_CHECK" 'ssh host uptime'
cb_no "$CB_CHECK" 'lg run --env prod -- env'
cb_no "$CB_CHECK" '(curl -s https://x) & wait'
cb_yes 'lg whoami; command -v wrangler'
# 4 reading code
cb_no "$CB_CHECK" 'cat src/a.ts'
cb_no "$CB_CHECK" "sed -n 1,80p $CBR/src/a.ts"
cb_no "$CB_CHECK" 'rg -n foo'
cb_no "$CB_CHECK" 'grep -rn foo'
cb_no "$CB_CHECK" 'find . -name "*.ts"'
cb_no "$CB_CHECK" "W=$CBR; cd /tmp; head -n 5 \$W/src/a.ts"
cb_no "$CB_CHECK" "cd /tmp && cd $CBR && wc -l < src/a.ts"
cb_no "$CB_CHECK" 'for f in src/a.ts src/b.ts; do cat "$f"; done'
cb_no "$CB_CHECK" 'git ls-files | xargs -n 5 cat'
cb_no "$CB_CHECK" 'git ls-files | xargs -I{} cat {}'
cb_no "$CB_CHECK" 'git ls-files | xargs -0 -I {} cat {}'
cb_no "$CB_CHECK" 'git ls-files | xargs -0I {} cat {}'
cb_no "$CB_CHECK" 'git ls-files | xargs --replace cat {}'
cb_yes 'ls /tmp | xargs -I{} cat /tmp/{}; ls /tmp | xargs -i cat /tmp/{}; ls /tmp | xargs --replace={} cat /tmp/{}'
cb_yes 'ls /tmp | xargs -I{} cp /tmp/{} /tmp/out; ls /tmp | xargs -rI {} cat /tmp/{}'
cb_yes 'gh pr view 1 | jq --indent 2 .body | grep --after-context 3 foo'
cb_yes 'grep -rn foo --include "*.md" docs/specs; grep --exclude-dir node_modules --regexp x docs/specs/a.md'
cb_yes 'rg --type-not js --max-depth 2 --color never foo docs/specs; rg --iglob "*.md" --sort path foo docs/specs'
cb_yes 'ls | head --lines 3 | tail --max-unchanged-stats 1 | diff --label a --label b /tmp/x -'
cb_no "$CB_CHECK" 'grep --color foo src/a.ts'
cb_no "$CB_CHECK" 'diff --from-file src/a.ts /tmp/x'
cb_yes 'git show -s HEAD; git show --no-patch --format=%H HEAD'
cb_no "$CB_CHECK" 'true "$(cargo test)"'
cb_yes 'true "$((SECONDS/60)) min"; true "$((n > 3))"'
cb_no "$CB_CHECK" 'echo "$(( $(cargo test | wc -l) + 1 ))"'
cb_no "$CB_CHECK" 'echo $(( $(cargo test | wc -l) + 1 ))'
cb_no "$CB_CHECK" 'echo "$(( `cargo test | wc -l` + 1 ))"'
cb_no "$CB_CHECK" 'echo $(( `cargo test | wc -l` + 1 ))'
cb_no "$CB_CHECK" '(( $(cargo test | wc -l) > 0 ))'
cb_no "$CB_CHECK" 'echo $(( $((cargo test) | wc -l) + 1 ))'
cb_no "$CB_CHECK" 'out="$((cargo test) 2>&1 | tail -5)"; true'
cb_no "$CB_CHECK" '((cargo test) 2>&1 | tail -5)'
cb_yes 'echo "$(( (n+1) * 2 ))" $(( (n+1) * 2 )); (( n > 3 )) && echo x'
cb_no "$CB_CHECK" 'git show -s HEAD:scripts/ship.sh'
cb_no "$CB_CHECK" 'git show --stat HEAD:scripts/ship.sh'
cb_yes 'git show -s --format=%h:%s HEAD'
cb_yes "sed --expression 's/a/b/' /tmp/x; sed --file /tmp/s.sed /tmp/x; sed --line-length 9 p /tmp/x; sed -i --expression s/a/b/ /tmp/x"
cb_yes "awk --file /tmp/p.awk /tmp/x; awk --assign a=1 --field-separator : '{print}' /tmp/x"
cb_no "$CB_CHECK" 'sed --file /tmp/s.sed src/a.ts'
cb_no "$CB_CHECK" 'awk --file /tmp/p.awk src/a.ts'
cb_yes "cat src$(printf '/.%.0s' {1..6000})/a.ts"  # a path past the size limit is unknown
cb_no "$CB_CHECK" 'git grep foo'
cb_no "$CB_CHECK" 'git -C /tmp blame a'
cb_no "$CB_CHECK" 'git log -p -3'
cb_no "$CB_CHECK" 'gh pr diff 4'
cb_no "$CB_CHECK" 'git diff origin/main'
cb_no "$CB_CHECK" 'git show HEAD'
cb_yes 'cat README.md CLAUDE.md docs/specs/x.md .charles/runs/r/RUN.md shot.png'
cb_yes 'cat /etc/hostname; head -40 /tmp/x.log; git log --oneline | grep fix; gh pr view 1 | tail -n 5'
cb_yes 'git diff --stat; git show --name-only HEAD; git diff --quiet; (cd /tmp && cat x); grep -rn a docs/specs'
# 5 changing files
cb_no "$CB_Q" 'sed -i s/a/b/ src/a.ts'
cb_no "$CB_Q" 'echo x > src/a.ts'
cb_no "$CB_Q" 'echo x > ~/.claude/settings.json'
cb_no "$CB_Q" 'echo x >> /nonexistent/a'
cb_no "$CB_Q" 'echo x | tee -a src/a.ts'
cb_no "$CB_Q" 'cp /tmp/x src/a.ts'
cb_no "$CB_Q" 'rm -f src/a.ts'
cb_no "$CB_Q" 'mkdir -p src/new'
cb_no "$CB_Q" 'mv src/a.ts /tmp/a.ts'
cb_no "$CB_Q" 'git apply /tmp/x.patch'
cb_yes 'echo x > /tmp/x 2>&1; ls >/dev/null 2>/tmp/e; cp src/a.ts /tmp/a; echo y >> .charles/notes; touch docs/specs/x.md; mkdir -p /tmp/a/b; [[ b > a ]] && git apply --check /tmp/p'
# 6 going around the crew's scripts
cb_no "$CB_PUSH" 'git -C /tmp/x push -q origin HEAD'
cb_no "$CB_PUSH" 'gh pr merge 4 --squash'
cb_no "$CB_PUSH" 'gh -R o/r pr create --fill'
cb_no "$CB_PUSH" 'bash "$S/warcamp.sh" block proj off'
cb_no 'pr merge`' 'gh -R an-owner-with-a-long-name/a-repository-with-a-very-long-name-that-goes-on-and-on pr merge'
cb_no "$CB_PUSH" 'gh pr --repo o/r merge 4'
cb_no "$CB_PUSH" 'gh pr --repo o/r create --fill'
cb_no "$CB_BG" 'gh run --repo o/r watch 1'
cb_yes 'git commit -qm "git push later"; gh pr view 4; shipyard push /tmp/x --title T --body-file /tmp/b'

# R3: the other tools
cb_path() { jq -nc --arg k "$1" --arg v "$2" '{($k):$v}'; }
cb_deny "Read of code" "$CB_CHECK" cap Read "$(cb_path file_path "$CBR/src/a.ts")"
cb_silent "Read of an own file" cap Read "$(cb_path file_path "$CBR/docs/specs/x.md")"
cb_silent "Read outside a checkout" cap Read "$(cb_path file_path /etc/hostname)"
cb_deny "Grep of the checkout" "$CB_CHECK" cap Grep '{"pattern":"a"}'
cb_silent "Grep of the plans" cap Grep '{"pattern":"a","path":"docs/specs"}'
cb_deny "Glob of code" "$CB_CHECK" cap Glob '{"pattern":"**/*.ts"}'
cb_silent "Glob of the plans by pattern" cap Glob '{"pattern":"docs/specs/**/*.md"}'
cb_silent "Glob of the plans under a path" cap Glob '{"pattern":"specs/**/*.md","path":"docs"}'
cb_deny "Glob of code by pattern" "$CB_CHECK" cap Glob '{"pattern":"src/**/*.ts"}'
cb_silent "Glob of images" cap Glob "$(cb_path pattern "$CBR/shots/*.png")"
cb_deny "Edit of code" "$CB_Q" cap Edit "$(cb_path file_path "$CBR/src/a.ts")"
cb_deny "Write outside /tmp" "$CB_Q" cap Write "$(cb_path file_path /nonexistent/x)"
cb_silent "Write of a plan" cap Write "$(cb_path file_path "$CBR/docs/specs/x.md")"
cb_silent "Write of a /tmp file" cap Write "$(cb_path file_path /tmp/x)"
cb_silent "Write of a scratch file" cap Write "$(cb_path file_path /nonexistent/tmp/x)"
mkdir -p "$CB/user/.claude/projects/p"; ln -s "$CBR" "$CB/user/.claude/projects/p/memory"
HOME="$CB/user" cb_silent "Write of a handoff, memory being a link" cap Write "$(cb_path file_path "$CB/user/.claude/projects/p/memory/handoffs/x.md")"
mkdir -p "$CB/user2/.claude/projects/p/memory"; git -C "$CB/user2/.claude" init -q
cb_h="$(cb_path file_path "$CB/user2/.claude/projects/p/memory/handoffs/x.md")"
HOME="$CB/user2" cb_silent "Write of a handoff, ~/.claude being a repo" cap Write "$cb_h"
HOME="$CB/user2" cb_silent "Read of a handoff, ~/.claude being a repo" cap Read "$cb_h"
cb_deny "NotebookEdit of code" "$CB_Q" cap NotebookEdit "$(cb_path notebook_path "$CBR/src/a.ipynb")"
cb_deny "Agent that builds" "$CB_CHECK" cap Agent '{"subagent_type":"cstack:claude-implementer"}'
cb_deny "Task with no type" "$CB_CHECK" cap Task '{}'
cb_deny "Agent that builds: told to queue it" "$CB_Q" cap Agent '{"subagent_type":"general-purpose"}'
for a in checker reviewer explorer; do
  cb_silent "Agent claude-$a" cap Agent "{\"subagent_type\":\"cstack:claude-$a\"}"
  cb_deny "Agent claude-$a on a model of the captain's choice" "$CB_Q" cap Agent "{\"subagent_type\":\"cstack:claude-$a\",\"model\":\"opus\"}"
done

jq -e '.hooks.PreToolUse | any(.matcher == "Bash|Monitor|Edit|Write|NotebookEdit|Read|Grep|Glob|Agent|Task"
  and (.hooks[0].command | endswith("/hooks/captain-block.sh")))' "$cb_root/hooks/hooks.json" >/dev/null; cb_t "hooks.json wires it" $?
cb_out="$(printf '%s\n' '{"tool":"Bash","input":"sleep 2","cwd":"/tmp","background":false}' '{"tool":"Bash","input":{"command":"sleep 2"},"cwd":"/tmp","background":true}' \
  | WARCAMP_C13_DB="$CB/no-db" python3 -I "$cb_root/scripts/warcamp-block.py" --replay)" \
  && [[ "$cb_out" == "refuse"$'\t'*"$CB_BG"*$'\n'"pass" ]]; cb_t "--replay needs no database" $?
cb_out="$(cd "$CB" && WARCAMP_C13_DB="$CB/db" bash "$cb_root/scripts/doctor.sh")"; grep -q 'OK .*chat records' <<<"$cb_out"; cb_t "doctor: records readable" $?
cb_out="$(cd "$CB" && WARCAMP_C13_DB="$CB/no-db" bash "$cb_root/scripts/doctor.sh")"; grep -q 'WARN .*chat records' <<<"$cb_out"; cb_t "doctor: records unreadable" $?
cb_w block proj off >/dev/null
for c in 'bash ~/.local/bin/shipyard block proj off' '~/.local/bin/shipyard vice proj off' 'bash -e /x/shipyard block proj off'; do
  cb_no "$CB_PUSH" "$c"
done
cb_silent "switched off again" cap Bash "$(cb_cmd 'sleep 1')"
cb_out="$(cb_w show)" && ! grep -q 'captain block' <<<"$cb_out"; cb_t "show is quiet when off" $?

# --- [captain-start] captain start (cs_): jobs and open asks after a compaction --------------------------------------
cs_root="$(cd "$(dirname "$0")/.." && pwd)"; CS="$BOX/cs"; CSR="$CS/repo"; CSH="$CS/home"
mkdir -p "$CSR" "$CS/plain" "$CSH/repo" "$CS/bin"
cs_git() { git -C "$CSR" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
cs_git init -q; cs_git commit -qm start --allow-empty; cs_git update-ref refs/remotes/origin/main HEAD
cs_git worktree add -q -b piece-one "$CS/piece" 2>/dev/null
mkdir "$CSR/.charles"
for e in start end; do
  jq -nc --arg e "$e" --arg d "$CS/piece" '{ts:"2026-01-01T00:00:00Z",event:$e,lane:"implement",run:"r1",dir:$d,soldier:"ada",rc:0}'
done > "$CSR/.charles/dispatches.jsonl"
printf '%s\n' "$CSR" > "$CSH/repo/path"
python3 -I - "$CS" "$CSR" <<'PY'
import json, sqlite3, sys
box, repo = sys.argv[1:3]
def make(name, records=True):
    db = sqlite3.connect("%s/%s" % (box, name))
    db.execute("create table orchestration_v2_projection_threads (thread_id text, project_id text, payload_json text)")
    db.execute("create table projection_projects (project_id text, workspace_root text)")
    db.executemany("insert into projection_projects values (?, ?)", [("p", repo), ("o", box + "/plain")])
    for thread, project, persona in (("cap", "p", "commander"), ("idle", "p", "commander"), ("busy", "p", "commander"), ("sailor", "p", "soldier"),
                                     ("broken", "o", "commander")):
        db.execute("insert into orchestration_v2_projection_threads values (?, ?, ?)",
                   (thread, project, json.dumps({"agentPersonaAssignment": {"personaId": persona}})))
    if records:
        db.execute("create table j5_a2a_exchange (project_id, exchange_id, sender_id, receiver_id, status, intent, "
                   "urgency, opened_seq, closed_seq, created_at, updated_at)")
        db.execute("create table j5_a2a_membership (project_id, participant_id, participant_kind, thread_id, "
                   "joined_seq, updated_seq, payload, archived_at)")
        db.executemany("insert into j5_a2a_membership (project_id, participant_id, thread_id) values (?, ?, ?)",
                       [("p", "agent:cap", "cap"), ("p", "agent:idle", "idle"), ("p", "agent:busy", "busy")])
        def ask(n, sender, receiver, intent, status="open", day=2, project="p"):
            db.execute("insert into j5_a2a_exchange (project_id, exchange_id, sender_id, receiver_id, status, intent, "
                       "opened_seq, created_at) values (?, ?, ?, ?, ?, ?, ?, ?)",
                       (project, n, sender, receiver, status, intent, day, "2026-01-%02dT10:00:00Z" % day))
        for i in range(12, 0, -1):
            ask("sent-%02d" % i, "agent:cap", "agent:bo", "question %d" % i, day=i)
        ask("owed-1", "human:ann", "agent:cap", "a\x1b[31mb\nc\x07\x9bd" + "x" * 300)
        ask("owed-2-" + "y" * 200, "agent:bo", "agent:cap", "long id", day=3)
        for i in range(20):
            ask("busy-%02d-" % i + "y" * 250, *(("agent:busy", "agent:bo") if i % 2 else ("agent:bo", "agent:busy")), "x" * 200)
        ask("done-1", "agent:cap", "agent:bo", "closed one", status="answered")
        ask("else-1", "agent:bo", "agent:cy", "not mine")
        ask("else-2", "agent:cap", "agent:bo", "another project", project="q")
    db.commit()
make("db")
make("old-db", records=False)
PY
printf '#!/usr/bin/env bash\necho "[]"\n' > "$CS/bin/gh"; chmod +x "$CS/bin/gh"
cs_hook() { # cs_hook THREAD [DB [AGENT_ID]] -> the hook's output
  T3CODE_THREAD_ID="$1" WARCAMP_HOME="$CSH" WARCAMP_C13_DB="${2:-$CS/db}" PATH="$CS/bin:$PATH" \
    bash "$cs_root/hooks/captain-start.sh" <<<"$(jq -nc --arg a "${3:-}" \
      '{hook_event_name:"SessionStart",source:"compact"} + (if $a == "" then {} else {agent_id:$a} end)')"
}
cs_t() { # cs_t NAME RC
  if [ "$2" -eq 0 ]; then echo "  PASS  captain start: $1"; pass=$((pass+1))
  else echo "  FAIL  captain start: $1"; echo "        ${cs_out:-}" | head -c 1500; fail=$((fail+1)); fi
}
cs_has() { grep -qF -- "$1" <<<"$cs_out"; }
cs_silent() { cs_out="$(cs_hook "${@:2}" 2>&1)" && [ -z "$cs_out" ]; cs_t "$1" $?; }

cs_out="$(cs_hook cap)"; cs_t "never fails" $?
[[ "${cs_out%%$'\n'*}" == *compacted*"records, not orders"*"not Charles's word"* ]]; cs_t "the first line: compacted, records, not his word" $?
cs_has "do not ask again" && cs_has "2026-01-01 sent-01 agent:bo question 1"; cs_t "asks it sent: date, id, other side, intent" $?
cs_has "sent-10 " && ! cs_has "sent-11" && cs_has "and 2 more"; cs_t "10 lines a group, then how many more" $?
[ "$(grep -o 'sent-[0-9]*' <<<"$cs_out" | head -n 2 | tr '\n' ' ')" = "sent-01 sent-02 " ]; cs_t "oldest first" $?
cs_has "you still owe" && cs_has "owed-1 human:ann a[31mb cdxxx"; cs_t "asks it owes, control characters removed" $?
[ "$(grep -F owed-1 <<<"$cs_out" | sed 's/^.*human:ann //' | tr -d '\n' | wc -c)" -eq 200 ]; cs_t "an intent is cut at 200" $?
cs_has "owed-2-$(printf 'y%.0s' $(seq 200)) agent:bo long id"; cs_t "a long ask id stays whole: the answer needs it" $?
! cs_has done-1 && ! cs_has else-1 && ! cs_has else-2; cs_t "closed and other chats' asks stay out" $?
cs_has "piece-one  ada" && cs_has "next: " && [[ "${cs_out%%piece-one*}" == *owed-1* ]]; cs_t "then the job list" $?
cs_out="$(cs_hook idle)"; cs_has "No open asks." && ! cs_has "do not ask again" && cs_has "piece-one"; cs_t "none open" $?
cs_out="$(cs_hook cap "$CS/old-db")"; cs_has "open asks could not be read" && cs_has "piece-one"; cs_t "no table: said, and the jobs still come" $?
cs_out="$(cs_hook broken)"; cs_has 'run `shipyard next`' && cs_has "No open asks." && ! cs_has "cannot list"; cs_t "a failing job list" $?
printf '#!/usr/bin/env bash\nexec sleep 31.%s\n' "$$" > "$CS/bin/gh"  # own number: another self-test may run beside this one
cs_t0=$SECONDS; cs_out="$(WARCAMP_NEXT_TIMEOUT=3 cs_hook cap)"
cs_has 'run `shipyard next`' && cs_has owed-1 && [ $((SECONDS - cs_t0)) -le 10 ]; cs_t "a slow job list: said, and the asks are shown" $?
sleep 0.5; ! pgrep -f "^sleep 31[.]$$\$" >/dev/null; cs_t "a slow job list leaves no process" $?
printf '#!/usr/bin/env bash\nexec sleep 32.%s\n' "$$" > "$CS/bin/gh"
T3CODE_THREAD_ID=cap WARCAMP_HOME="$CSH" WARCAMP_C13_DB="$CS/db" PATH="$CS/bin:$PATH" \
  python3 -I "$cs_root/scripts/warcamp-start.py" <<<'{"source":"compact"}' >/dev/null 2>&1 & cs_pid=$!
for i in $(seq 100); do pgrep -f "^sleep 32[.]$$\$" >/dev/null && break; sleep 0.1; done
pgrep -f "^sleep 32[.]$$\$" >/dev/null; cs_started=$?
kill "$cs_pid"; wait "$cs_pid" 2>/dev/null; sleep 0.5
[ "$cs_started" -eq 0 ] && ! pgrep -f "^sleep 32[.]$$\$" >/dev/null; cs_t "a stopped hook leaves no process" $?
printf '#!/usr/bin/env bash\necho "[]"\n' > "$CS/bin/gh"
cs_out="$(WARCAMP_NEXT_TIMEOUT=soon cs_hook cap)"; cs_has 'run `shipyard next`' && cs_has owed-1; cs_t "an error in the job list: said, and the asks are shown" $?
for i in $(seq 400); do echo "waiting: job number $i of a long list"; done > "$CSH/repo/waiting"
cs_out="$(cs_hook cap; printf .)"; cs_out="${cs_out%.}"
[ "${#cs_out}" -lt 9000 ] && [ "${#cs_out}" -gt 8900 ]; cs_t "the whole output stays under 9,000 characters" $?
[[ "$cs_out" =~ "of a long list"$'\n'[^$'\n']*'run `shipyard next` for the rest'[^$'\n']*$'\n'$ ]]; cs_t "cut at a line end, then: run shipyard next" $?
cs_out="$(cs_hook busy; printf .)"; cs_out="${cs_out%.}"
[ "${#cs_out}" -lt 9000 ] && cs_has "do not ask again" && cs_has "you still owe" && cs_has "and 4 more" && cs_has "waiting: job number 1 "
cs_t "20 asks with long ids: both groups and jobs, still under 9,000 characters" $?
rm "$CSH/repo/waiting"
cs_silent "a helper's call" cap "" agent-1
cs_silent "a chat that is not a captain" sailor
cs_silent "an unknown chat" nobody
cs_silent "no database" cap "$CS/no-db"
[ ! -e "$CS/no-db" ]; cs_t "a missing database is not created" $?
mkdir "$CS/py"; printf '#!/usr/bin/env bash\ntouch "%s/py.ran"\nexit 1\n' "$CS" > "$CS/py/python3"; chmod +x "$CS/py/python3"
PATH="$CS/py:$PATH" cs_silent "no chat id" ""
PATH="$CS/py:$PATH" cs_silent "a helper's call starts nothing" cap "" agent-1
[ ! -e "$CS/py.ran" ]; cs_t "Python starts only for a C13 chat's own call" $?
PATH="$CS/py:$PATH" cs_silent "a Python that fails" cap
cs_out="$(env -u T3CODE_THREAD_ID bash -u "$cs_root/hooks/captain-start.sh" </dev/null 2>&1)" && [ -z "$cs_out" ]; cs_t "chat id unset under set -u" $?
jq -e '.hooks.SessionStart | length == 2 and (.[0] | has("matcher") | not) and (.[0].hooks[0].command | endswith("/hooks/link-dispatcher.sh"))
  and .[1].matcher == "compact" and .[1].hooks[0].timeout == 60 and (.[1].hooks[0].command | endswith("/hooks/captain-start.sh"))' \
  "$cs_root/hooks/hooks.json" >/dev/null && [ -x "$cs_root/hooks/captain-start.sh" ]; cs_t "hooks.json wires it" $?

# --- [receipt-hook: claude-lane] receipt hook: PostToolUse writes the end event a spawn cannot write itself
cl_review_prompt="charles-run: $cl_review_run
charles-dir: $CL/repo
charles-box: $cl_box

check it"
# A background spawn's PostToolUse fires at LAUNCH (isAsync): no end yet, and
# the box must survive for the reviewer that is about to read it.
jq -nc --arg s "cstack:claude-reviewer" --arg p "$cl_review_prompt" \
  '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p},tool_response:{isAsync:true,status:"async_launched"}}' | bash "$RECEIPT"
if [ -f "$cl_box/.charles-review-box" ] && ! jq -se --arg r "$cl_review_run" \
    'map(select(.run == $r and .event == "end")) | length > 0' "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  async launch writes no end event and keeps the review box"; pass=$((pass+1))
else
  echo "  FAIL  async launch must not write an end event or delete the review box"; fail=$((fail+1))
fi
# SubagentStop is real completion; the prompt comes from the first user message.
cl_transcript="$CL/agent-transcript.jsonl"
jq -nc '{type:"user",message:{role:"user",content:"<system-reminder>injected context</system-reminder>"}}' > "$cl_transcript"
jq -nc '{type:"user",message:{role:"user",content:null}}' >> "$cl_transcript"
jq -nc --arg p "$cl_review_prompt" '{type:"user",message:{role:"user",content:$p}}' >> "$cl_transcript"
jq -nc --arg t "$cl_transcript" \
  '{hook_event_name:"SubagentStop",agent_type:"cstack:claude-reviewer",agent_transcript_path:$t}' | bash "$RECEIPT"
if jq -se --arg r "$cl_review_run" \
    'map(select(.run == $r and .event == "end")) | length == 1 and .[0].engine == "claude" and .[0].model == "opus" and .[0].rc == 0' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null && [ ! -e "$cl_box" ]; then
  echo "  PASS  claude-lane-receipt.sh appends the reviewer's end event and deletes its box"; pass=$((pass+1))
else
  echo "  FAIL  claude-lane-receipt.sh must append a matching end event and delete the box"; fail=$((fail+1))
fi
# a foreground call fires SubagentStop AND PostToolUse: still exactly one end.
jq -nc --arg s "cstack:claude-reviewer" --arg p "$cl_review_prompt" \
  '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
if jq -se --arg r "$cl_review_run" 'map(select(.run == $r and .event == "end")) | length == 1' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  SubagentStop then PostToolUse for one call writes one end event"; pass=$((pass+1))
else
  echo "  FAIL  a double-fired receipt must not append a second end event"; fail=$((fail+1))
fi
if bash "$VR" "$CL/repo" --lane review --run "$cl_review_run" >/dev/null 2>&1; then
  echo "  PASS  verify-receipt.sh accepts the hook-written review receipt"; pass=$((pass+1))
else
  echo "  FAIL  verify-receipt.sh must accept the hook-written review receipt"; fail=$((fail+1))
fi

cl_explore_prompt="charles-run: $cl_explore_run
charles-dir: $CL/repo

find the main entrypoint"
jq -nc --arg s "cstack:claude-explorer" --arg p "$cl_explore_prompt" \
  '{tool_name:"Task",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
if jq -se --arg r "$cl_explore_run" \
    'map(select(.run == $r and .event == "end")) | length == 1 and .[0].engine == "claude" and .[0].model == "haiku" and .[0].rc == 0' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  claude-lane-receipt.sh maps claude-explorer to the haiku model"; pass=$((pass+1))
else
  echo "  FAIL  claude-lane-receipt.sh must map claude-explorer to haiku"; fail=$((fail+1))
fi


# --- [records] the private record of every finished review: .charles/records.jsonl in the run root
RR="$BOX/records"; mkdir -p "$RR"; rr_git() { sl_git -C "$RR/repo" "$@"; }
sl_git init -q -b main "$RR/repo"; echo a > "$RR/repo/a"; echo '*.log' > "$RR/repo/.gitignore"; rr_git add -A; rr_git commit -qm base
rr_git worktree add -q -b side "$RR/wt é 1"; rr_head="$(rr_git rev-parse HEAD)"
rr_f="$RR/repo/.charles/records.jsonl"; mkdir -p "$RR/repo/.charles" "$RR/wt é 1/.charles"
rr_review() { # rr_review RUN DIR TEXT [RC] : a review start, then the hook sees its reviewer finish
  jq -nc --arg r "$1" --arg d "$2" --arg h "$rr_head" '{ts:"t",event:"start",lane:"review",engine:"review",run:$r,dir:$d,task:"t",head:$h,flow_run_id:"flow-1"}' >> "$2/.charles/dispatches.jsonl"
  printf '%s' "$3" | jq -Rsc --arg p "charles-run: $1"$'\n'"charles-dir: $2" '{tool_name:"Agent",tool_input:{subagent_type:"cstack:claude-reviewer",prompt:$p},tool_response:.}' \
    | CHARLES_LANE_RC="${4:-0}" bash "$RECEIPT" 2> "$RR/err"
}
rr_one() { jq -e --arg r "$1" -s "map(select(.run == \$r)) | length == 1 and (.[0] | $2)" "$rr_f" >/dev/null 2>&1; }
rr_t() { if [ "$2" -eq 0 ]; then echo "  PASS  records: $1"; pass=$((pass+1)); else echo "  FAIL  records: $1: $(cat "$RR/err" "$rr_f" 2>/dev/null | tail -c 900)"; fail=$((fail+1)); fi; }
rr_block() { printf 'Prose é "kept"\\n\n\n```json\n%s\n```' "$1"; }
rr_text="$(rr_block '{"verdict":"GAPS FOUND","findings":[{"severity":"Required","title":"t","file":"a","line":7,"repro":"false","extra":1}]}')"
rr_status="$(rr_git status --porcelain -uall)"
rr_review rv-1 "$RR/wt é 1" "$rr_text"
[ ! -e "$RR/wt é 1/.charles/records.jsonl" ] && rr_one rv-1 '.kind == "review" and .flow_run_id == "flow-1" and .round == 1 and .commit == "'"$rr_head"'" and .lane == "review" and .engine == "claude" and .model == "opus" and .rc == 0 and (.ts | test("Z$"))
  and .findings == [{severity:"Required",title:"t",file:"a",line:7,repro:"false"}]' && [ "$(jq -r .text "$rr_f")" = "$rr_text" ] && [ "$(stat -c %a "$rr_f")" = 600 ]
rr_t "a review from a worktree leaves one private line in the main checkout, whole text and findings" $?
# git status of the repo, which ignores no .charles, shows nothing of the record (dispatches.jsonl was there before)
! rr_git status --porcelain -uall | grep -q 'records' && [ "$(rr_git status --porcelain -uall | grep -v dispatches)" = "$(grep -v dispatches <<<"$rr_status")" ] \
  && [ "$(cat "$RR/repo/.gitignore")" = '*.log' ] && rr_git add -A -n | { ! grep -q records; }
rr_t "git ignores the record through info/exclude, and .gitignore is untouched" $?
rr_review rv-2 "$RR/repo" "$(rr_block '{"verdict":"SATISFIES PLAN","findings":[]}')"
rr_one rv-2 '.round == 2 and .findings == []' && [ "$(grep -cxF '**/.charles/records.*' "$RR/repo/.git/info/exclude")" = 1 ]
rr_t "a second review is round 2; an empty list is a real empty list; one exclude line" $?
rr_review rv-3 "$RR/repo" "the reviewer broke off" 130
rr_one rv-3 '.round == 3 and .rc == 130 and .findings == null and .text == "the reviewer broke off"'
rr_t "a failed review is kept with its exit code" $?
rr_bad="$(rr_block '{"verdict":"GAPS FOUND","findings":[')"
rr_review rv-4 "$RR/repo" "$rr_bad"
rr_review rv-5 "$RR/repo" "$(rr_block '{"verdict":"SATISFIES PLAN","findings":[]}')"$'\n```json\n{"verdict":"GAPS FOUND","findings":[{"severity":"Cri'
rr_one rv-4 '.findings == null' && [ "$(jq -r 'select(.run == "rv-4").text' "$rr_f")" = "$rr_bad" ] && rr_one rv-5 '.findings == null and (.text | endswith("Cri"))'
rr_t "a broken or cut-off findings block keeps the whole text, findings null" $?
rr_review rv-big "$RR/repo" "$(head -c 300000 /dev/zero | tr '\0' x)"; rr_one rv-big '.text | length == 300000'
rr_t "a report larger than one argument may be is kept whole" $?
rr_save() { jq -nc --arg r "$1" '{kind:"review",run:$r,flow_run_id:"flow-2",text:"x",findings:null}' | bash -c '. "$1" && charles_save_record "$2"' _ "$REPO_ROOT/scripts/run-common.sh" "${2:-$RR/repo}" 2> "$RR/err"; }
for rr_i in 1 2 3 4 5 6 7 8; do rr_save "p-$rr_i" & done; rr_save same & rr_save same & wait
[ "$(jq -s '[.[] | select(.flow_run_id == "flow-2") | .round] | sort == [range(1; 10)]' "$rr_f")" = true ]
rr_t "writers at once: every line whole, rounds 1 to 9, the same run once" $?
printf '{"half' >> "$rr_f"; rr_save after-torn && [ "$(tail -n 1 "$rr_f" | jq -r .run)" = after-torn ]
rr_t "a half-written line costs only itself" $?
echo '!.charles/records.jsonl' >> "$RR/repo/.gitignore"; rr_n="$(wc -l < "$rr_f")"
! rr_save unignored && grep -q 'record NOT saved' "$RR/err" && [ "$(wc -l < "$rr_f")" = "$rr_n" ]
rr_t "where git would not ignore it, nothing is written and it is said" $?
rr_save unignored; rr_save unignored; [ "$(grep -cxF '**/.charles/records.*' "$RR/repo/.git/info/exclude")" = 1 ]; rr_t "refused saves add no second exclude line" $?
sl_git init -q -b main "$RR/br"; sl_git -C "$RR/br" commit -q --allow-empty -m base; sl_git -C "$RR/br" branch old
echo '.charles/' > "$RR/br/.gitignore"; sl_git -C "$RR/br" add .gitignore; sl_git -C "$RR/br" commit -qm ignore
rr_save on-main "$RR/br"; sl_git -C "$RR/br" checkout -q old; sl_git -C "$RR/br" add -A
[ -s "$RR/br/.charles/records.jsonl" ] && ! sl_git -C "$RR/br" diff --cached --name-only | grep -q records
rr_t "a record saved where .gitignore covers .charles stays out of a branch that does not" $?
echo '*.log' > "$RR/repo/.gitignore"; mv "$rr_f" "$RR/kept"; mkdir "$rr_f"
rr_review rv-6 "$RR/repo" "text"; rr_rc=$?
[ "$rr_rc" -eq 0 ] && grep -q 'record NOT saved' "$RR/err" && jq -se 'any(.run == "rv-6" and .event == "end")' "$RR/repo/.charles/dispatches.jsonl" >/dev/null
rr_t "a record that cannot be written is said, and the review's end and exit code stay" $?
rmdir "$rr_f"
mkdir -p "$RR/nogit"; rr_save n1 "$RR/nogit" && [ -s "$RR/nogit/.charles/records.jsonl" ]; rr_t "outside a git repo the record is kept" $?
mkdir -p "$RR/badgit/.git"; ! rr_save n2 "$RR/badgit" && grep -q 'git cannot read' "$RR/err" && [ ! -e "$RR/badgit/.charles/records.jsonl" ]; rr_t "a repo git cannot read gets no record" $?
rr_review rv-7 "$RR/repo" "$(rr_block '{"verdict":"GAPS FOUND","findings":[{"severity":"Nit","title":"t","line":{}}]}')"; rr_one rv-7 '.findings == null'
rr_t "a finding whose line is no number or text leaves findings null" $?

# --- [mission-capture: claude-lane] mission record, capture half (R1, R2, R4, R5)
# R1: the lane headers survive a torn transcript line and a transcript that lost its
# first lines (the prompt then lives only inside an api-request-blob record).
MR="$BOX/mr"; mkdir -p "$MR/.charles"
mr_start() { jq -nc --arg r "$1" --arg l "$2" --arg d "$MR" '{ts:"2026-01-01T00:00:00Z",event:"start",lane:$l,engine:"claude",run:$r,dir:$d,task:"t"}' >> "$MR/.charles/dispatches.jsonl"; }
mr_end() { jq -c --arg r "$1" 'select(.run == $r and .event == "end")' "$MR/.charles/dispatches.jsonl"; }
mr_prompt() { printf 'charles-run: %s\ncharles-dir: %s\n\nwork' "$1" "$MR"; }
mr_hook() { bash "${MR_HOOK:-$RECEIPT}"; }
mr_stop() { # mr_stop TRANSCRIPT AGENT [LAST_MESSAGE]
  jq -nc --arg t "$1" --arg a "$2" --arg m "${3:-}" \
    '{hook_event_name:"SubagentStop",agent_type:$a,agent_transcript_path:$t} + (if $m == "" then {} else {last_assistant_message:$m} end)' | mr_hook
}

mr_start mr-torn implement
{ printf '{"type":"user","message":{"content":"cut sh\n'
  jq -nc --arg p "$(mr_prompt mr-torn)" '{type:"user",message:{role:"user",content:$p}}'; } > "$MR/torn.jsonl"
mr_stop "$MR/torn.jsonl" cstack:claude-implementer
mr_start mr-blob implement
{ jq -nc '{type:"assistant",message:{content:[{type:"text",text:"midway"}]}}'
  jq -nc --arg p "$(mr_prompt mr-blob)" '{type:"api-request-blob",agentId:"a1",hash:"h",message:{role:"user",content:[{type:"text",text:$p}]}}'; } > "$MR/blob.jsonl"
mr_stop "$MR/blob.jsonl" cstack:claude-implementer
mr_start mr-first implement; mr_start mr-second implement
{ jq -nc --arg p "$(mr_prompt mr-first)" '{type:"user",message:{role:"user",content:$p}}'
  jq -nc --arg p "$(mr_prompt mr-second)" '{type:"user",message:{role:"user",content:$p}}'; } > "$MR/two.jsonl"
mr_stop "$MR/two.jsonl" cstack:claude-implementer
if [ -n "$(mr_end mr-torn)" ] && [ -n "$(mr_end mr-blob)" ] && [ -n "$(mr_end mr-first)" ] && [ -z "$(mr_end mr-second)" ]; then
  echo "  PASS  receipt hook finds the headers past a torn line and in a blob record, first match wins"; pass=$((pass+1))
else
  echo "  FAIL  receipt hook lost the headers (torn: $(mr_end mr-torn | wc -l), blob: $(mr_end mr-blob | wc -l), first: $(mr_end mr-first | wc -l), second: $(mr_end mr-second | wc -l))"; fail=$((fail+1))
fi

# An intact transcript with no headers of its own closes nobody's run, whatever it read.
mr_start mr-victim implement
{ jq -nc '{type:"user",message:{role:"user",content:"ad hoc, no headers"}}'
  jq -nc --arg p "$(mr_prompt mr-victim)" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$p}]}},
    {type:"user",message:{role:"user",content:[{type:"tool_result",content:$p}]},toolUseResult:{stdout:$p}},
    {type:"api-request-blob",message:{role:"user",content:[{type:"tool_result",content:[{type:"text",text:$p}]}]}}'; } > "$MR/victim.jsonl"
mr_stop "$MR/victim.jsonl" cstack:claude-implementer
if [ -z "$(mr_end mr-victim)" ]; then
  echo "  PASS  headers quoted in a tool result or by the agent never end another run"; pass=$((pass+1))
else
  echo "  FAIL  receipt hook ended a run the agent only read about"; fail=$((fail+1))
fi

# R4: the reviewer's last fenced json block lands in the end event as `review`, on both
# hook paths; an invalid block or a hostile string leaves the end event without it.
mr_good='Spec: fine.
```json
{"verdict":"GAPS FOUND","findings":[{"severity":"Required","title":"no test","file":"a.sh","repro":"bash a.sh","extra":"dropped"}]}
```'
mr_start mr-post review; mr_start mr-stop review; mr_start mr-bad review; mr_start mr-sev review; mr_start mr-evil review; mr_start mr-tx review
jq -nc --arg p "$(mr_prompt mr-post)" --arg t "$mr_good" '{tool_name:"Agent",tool_input:{subagent_type:"cstack:claude-reviewer",prompt:$p},tool_response:{content:[{type:"text",text:$t}]}}' | mr_hook
jq -nc --arg p "$(mr_prompt mr-stop)" '{type:"user",message:{content:$p}}' > "$MR/rv.jsonl"
mr_stop "$MR/rv.jsonl" cstack:claude-reviewer "$mr_good"
jq -nc --arg p "$(mr_prompt mr-tx)" '{type:"user",message:{content:$p}}' > "$MR/tx.jsonl"
jq -nc --arg t "$mr_good" '{type:"assistant",message:{content:[{type:"text",text:$t}]}}' >> "$MR/tx.jsonl"
mr_stop "$MR/tx.jsonl" cstack:claude-reviewer
jq -nc --arg p "$(mr_prompt mr-bad)" '{type:"user",message:{content:$p}}' > "$MR/bad.jsonl"
mr_stop "$MR/bad.jsonl" cstack:claude-reviewer 'ok
```json
{"verdict":"MAYBE","findings":[]}
```'
jq -nc --arg p "$(mr_prompt mr-sev)" '{type:"user",message:{content:$p}}' > "$MR/sev.jsonl"
mr_stop "$MR/sev.jsonl" cstack:claude-reviewer '```json
{"verdict":"GAPS FOUND","findings":[{"severity":"Huge","title":"x","file":"f","repro":"r"}]}
```'
jq -nc --arg p "$(mr_prompt mr-evil)" '{type:"user",message:{content:$p}}' > "$MR/evil.jsonl"
mr_stop "$MR/evil.jsonl" cstack:claude-reviewer '```json
{"verdict":"SATISFIES PLAN","findings":[{"severity":"Nit","title":"$(touch '"$MR"'/pwned)`touch '"$MR"'/pwned2`","file":"","repro":"none"}]}
```'
mr_want='{"verdict":"GAPS FOUND","findings":[{"severity":"Required","title":"no test","file":"a.sh","repro":"bash a.sh"}]}'
if [ "$(mr_end mr-post | jq -c .review)" = "$mr_want" ] && [ "$(mr_end mr-stop | jq -c .review)" = "$mr_want" ] \
  && [ "$(mr_end mr-tx | jq -c .review)" = "$mr_want" ]; then
  echo "  PASS  review lane's json block reaches the end event on PostToolUse, SubagentStop and the transcript fallback"; pass=$((pass+1))
else
  echo "  FAIL  review lane's json block must reach the end event on both hook paths"; fail=$((fail+1))
fi
if [ -n "$(mr_end mr-bad)" ] && [ "$(mr_end mr-bad | jq 'has("review")')" = false ] \
  && [ -n "$(mr_end mr-sev)" ] && [ "$(mr_end mr-sev | jq 'has("review")')" = false ]; then
  echo "  PASS  an out-of-contract verdict or severity writes the end event without review"; pass=$((pass+1))
else
  echo "  FAIL  an out-of-contract review block must keep the end event and drop review"; fail=$((fail+1))
fi
# backticks inside a string do not close the fence, and a block past the 128 KB argument limit keeps its event
mr_start mr-ticks review; mr_start mr-big review
for mr_c in 'mr-ticks|1|unclosed ``` fence' 'mr-big|140000|x'; do
  IFS='|' read -r mr_r mr_n mr_t <<<"$mr_c"
  jq -nc --arg p "$(mr_prompt "$mr_r")" --argjson n "$mr_n" --arg t "$mr_t" '
    ({verdict:"GAPS FOUND",findings:[{severity:"Nit",title:($t * $n),file:"f",repro:"none"}]} | tojson) as $j
    | {tool_name:"Agent",tool_input:{subagent_type:"cstack:claude-reviewer",prompt:$p},tool_response:{content:[{type:"text",text:("```json\n" + $j + "\n```")}]}}' | mr_hook
done
if [ "$(mr_end mr-ticks | jq -r '.review.findings[0].title')" = 'unclosed ``` fence' ] \
  && [ "$(mr_end mr-big | jq '.review.findings[0].title | length')" = 140000 ]; then
  echo "  PASS  a review block with backticks inside, or over 128 KB, reaches the end event whole"; pass=$((pass+1))
else
  echo "  FAIL  review block lost (ticks: $(mr_end mr-ticks | wc -l), big: $(mr_end mr-big | wc -l))"; fail=$((fail+1))
fi
if [ "$(mr_end mr-evil | jq -r '.review.findings[0].title' | head -c 2)" = '$(' ] && [ ! -e "$MR/pwned" ] && [ ! -e "$MR/pwned2" ]; then
  echo "  PASS  reviewer text is kept as data and never executed"; pass=$((pass+1))
else
  echo "  FAIL  reviewer text must stay data"; fail=$((fail+1))
fi

# R2: the start event names the commit and branch the lane began on; either is omitted
# when it does not exist, and the dispatch still works.
mr_explore() { # mr_explore DIR -> the start record it logged
  CHARLES_STATE_DIR="$BOX/mr-state" bash "$RUN_SH" --dir "$1" --lane explore --engine claude --timeout 10 "t" >/dev/null 2>&1
  jq -c 'select(.event == "start")' "$1/.charles/dispatches.jsonl" | tail -1
}
MG="$BOX/mr-git"; mkdir -p "$MG"
mr_git "$MG" init -q -b main; mr_git "$MG" config user.name tester; mr_git "$MG" config user.email tester@example.invalid
mr_empty="$(mr_explore "$MG")"
mr_git "$MG" commit -q --allow-empty -m init; mr_sha="$(mr_git "$MG" rev-parse HEAD)"
mr_onbranch="$(mr_explore "$MG")"
mr_git "$MG" checkout -q --detach; mr_detached="$(mr_explore "$MG")"
MN="$BOX/mr-nogit"; mkdir -p "$MN"; mr_nogit="$(mr_explore "$MN")"
if jq -e --arg s "$mr_sha" '.head == $s and .branch == "main"' <<<"$mr_onbranch" >/dev/null \
  && jq -e --arg s "$mr_sha" '.head == $s and (has("branch") | not)' <<<"$mr_detached" >/dev/null \
  && jq -e '.event == "start" and (has("head") | not) and (has("branch") | not)' <<<"$mr_empty" >/dev/null \
  && jq -e '.event == "start" and (has("head") | not) and (has("branch") | not)' <<<"$mr_nogit" >/dev/null; then
  echo "  PASS  start event records head and branch, and omits them when detached, uncommitted or outside git"; pass=$((pass+1))
else
  echo "  FAIL  start event head/branch wrong: branch=$mr_onbranch detached=$mr_detached empty=$mr_empty nogit=$mr_nogit"; fail=$((fail+1))
fi

# R5: green.sh appends a green event, never changes its own output or exit code, and
# leaves no new untracked .charles folder in a repo that does not ignore it.
mr_green() { # mr_green DIR CMD -> sets mr_g_out, mr_g_rc
  printf 'green = "%s"\n' "$2" > "$1/.charles.toml"
  mr_g_out="$(bash "$GREEN" "$1" 2>&1)"; mr_g_rc=$?
}
mr_last_green() { jq -c 'select(.event == "green")' "$1/.charles/dispatches.jsonl" 2>/dev/null | tail -1; }
MGR="$BOX/mr-green"; mkdir -p "$MGR/.charles"
mr_git "$MGR" init -q; mr_git "$MGR" config user.name tester; mr_git "$MGR" config user.email tester@example.invalid
printf 'x\n' > "$MGR/f"; mr_git "$MGR" add f; mr_git "$MGR" commit -qm init
printf 'green = "echo hi; exit 3"\n' > "$MGR/.charles.toml"; mr_git "$MGR" add .charles.toml; mr_git "$MGR" commit -qm toml
mr_green "$MGR" 'echo hi; exit 3'; mr_gr="$(mr_last_green "$MGR")"; mr_gout1="$mr_g_out"; mr_grc1=$mr_g_rc
printf 'y\n' >> "$MGR/f"; mr_green "$MGR" 'true'; mr_gr2="$(mr_last_green "$MGR")"
if [ "$mr_grc1" = 3 ] && grep -qF 'RED (exit 3)' <<<"$mr_gout1" \
  && jq -e --arg h "$(mr_git "$MGR" rev-parse HEAD)" --arg d "$MGR" \
       '.rc == 3 and .head == $h and .dirty == false and .dir == $d and (.secs | type == "number") and (.ts | test("^[0-9]{4}-"))' <<<"$mr_gr" >/dev/null \
  && jq -e '.rc == 0 and .dirty == true' <<<"$mr_gr2" >/dev/null; then
  echo "  PASS  green.sh appends a green event with rc, head, dirty, dir and secs"; pass=$((pass+1))
else
  echo "  FAIL  green.sh green event wrong (rc=$mr_grc1): $mr_gr / $mr_gr2"; fail=$((fail+1))
fi
MGN="$BOX/mr-green-bare"; mkdir -p "$MGN"; mr_git "$MGN" init -q
mr_green "$MGN" 'true'
MGI="$BOX/mr-green-ign"; mkdir -p "$MGI"; mr_git "$MGI" init -q; printf '.charles/\n' > "$MGI/.gitignore"
mr_green "$MGI" 'true'
if [ ! -e "$MGN/.charles" ] && [ -n "$(mr_last_green "$MGI")" ]; then
  echo "  PASS  green.sh creates .charles only where it is ignored"; pass=$((pass+1))
else
  echo "  FAIL  green.sh must not create an unignored .charles (bare: $(ls -A "$MGN"), ignored: $(mr_last_green "$MGI"))"; fail=$((fail+1))
fi
MGF="$BOX/mr-green-fail"; mkdir -p "$MGF/.charles/dispatches.jsonl"
mr_green "$MGF" 'echo out; exit 4'
if [ "$mr_g_rc" = 4 ] && [ "$mr_g_out" = "green.sh: echo out; exit 4
out
RED (exit 4) — \`echo out; exit 4\` failed" ]; then
  echo "  PASS  a failed green-event write changes neither green.sh's output nor its exit code"; pass=$((pass+1))
else
  echo "  FAIL  a failed write changed green.sh's behaviour (rc=$mr_g_rc): $mr_g_out"; fail=$((fail+1))
fi
# every reader ignores a green event sitting among real records
TG="$BOX/mr-readers"; make_unsourced_repo "$TG"; tg_now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{ printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"g-impl","dir":"%s","task":"t"}\n' "$tg_now" "$TG"
  printf '{"ts":"%s","event":"green","rc":0,"head":"abc","dirty":false,"dir":"%s","secs":1}\n' "$tg_now" "$TG"
  printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"g-impl","dir":"%s","task":"t"}\n' "$tg_now" "$TG"
  printf '{"ts":"%s","event":"green","rc":1,"head":"abc","dirty":true,"dir":"%s","secs":1}\n' "$tg_now" "$TG"
} > "$TG/.charles/dispatches.jsonl"
tg_bad=""
bash "$VR" "$TG" --run g-impl >/dev/null 2>&1 || tg_bad="$tg_bad verify-receipt"
tg_ls="$(CHARLES_STATE_DIR="$TG/state" bash "$LS" --dir "$TG" g-impl 2>&1)"
grep -qE 'not recorded|names no runs' <<<"$tg_ls" && tg_bad="$tg_bad lane-status"
tg_fs="$(CHARLES_STATE_DIR="$TG/state" bash "$FS" "$TG" 2>&1)"
grep -q 'never reviewed' <<<"$tg_fs" || tg_bad="$tg_bad flow-status"
grep -qiE 'FAILED|orphan' <<<"$tg_fs" && tg_bad="$tg_bad flow-status-noise"
CHARLES_STATE_DIR="$TG/state" bash "$US" "$TG" >/dev/null 2>&1 || tg_bad="$tg_bad unsourced"
if [ -z "$tg_bad" ]; then
  echo "  PASS  receipt readers ignore a green event"; pass=$((pass+1))
else
  echo "  FAIL  a green event disturbed:$tg_bad"; fail=$((fail+1))
fi
# A worktree implementer: codex-run logs the start in the worktree and mirrors it
# to the main checkout; the end must reach the main log too, exactly once.
WTM="$BOX/wt-main"; WTL="$BOX/wt-lane"; wt_run="20260101-000000-1-implement"
( unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; cd "$BOX" && git init -q wt-main && cd wt-main && git config user.name tester \
    && git config user.email tester@example.invalid && git commit -q --allow-empty -m init \
    && git worktree add -q "$WTL" -b wt-lane ) >/dev/null 2>&1
mkdir -p "$WTM/.charles" "$WTL/.charles"
jq -nc --arg r "$wt_run" --arg d "$WTL" '{ts:"2026-01-01T00:00:00Z",event:"start",lane:"implement",engine:"claude",run:$r,dir:$d,task:"t"}' \
  | tee -a "$WTL/.charles/dispatches.jsonl" >> "$WTM/.charles/dispatches.jsonl"
wt_prompt="charles-run: $wt_run
charles-dir: $WTL

implement R1"
wt_ends() { jq -s --arg r "$2" 'map(select(.run == $r and .event == "end")) | length' "$1"; }
# PostToolUse, then SubagentStop for the same call
jq -nc --arg s "cstack:claude-implementer" --arg p "$wt_prompt" \
  '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
jq -nc --arg p "$wt_prompt" '{type:"user",message:{role:"user",content:$p}}' > "$BOX/wt-transcript.jsonl"
jq -nc --arg t "$BOX/wt-transcript.jsonl" \
  '{hook_event_name:"SubagentStop",agent_type:"cstack:claude-implementer",agent_transcript_path:$t}' | bash "$RECEIPT"
# the main-log guard alone must stop a second mirror: drop the worktree's end and fire again
grep -v '"event":"end"' "$WTL/.charles/dispatches.jsonl" > "$BOX/wt-log" && cp "$BOX/wt-log" "$WTL/.charles/dispatches.jsonl"
jq -nc --arg s "cstack:claude-implementer" --arg p "$wt_prompt" \
  '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
# a run whose start never reached the main log is not mirrored there
wt_run2="20260101-000001-2-implement"
jq -nc --arg r "$wt_run2" --arg d "$WTL" '{ts:"2026-01-01T00:00:01Z",event:"start",lane:"implement",engine:"claude",run:$r,dir:$d,task:"t"}' \
  >> "$WTL/.charles/dispatches.jsonl"
jq -nc --arg s "cstack:claude-implementer" --arg p "charles-run: $wt_run2
charles-dir: $WTL" '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
if [ "$(wt_ends "$WTM/.charles/dispatches.jsonl" "$wt_run")" = 1 ] && [ "$(wt_ends "$WTL/.charles/dispatches.jsonl" "$wt_run")" = 1 ] \
  && [ "$(wt_ends "$WTM/.charles/dispatches.jsonl" "$wt_run2")" = 0 ] && [ "$(wt_ends "$WTL/.charles/dispatches.jsonl" "$wt_run2")" = 1 ]; then
  echo "  PASS  a worktree lane's end event reaches the main checkout's log once, only where its start is"; pass=$((pass+1))
else
  echo "  FAIL  a worktree lane's end event must be mirrored once, and only to a main log holding its start"; fail=$((fail+1))
fi
# A torn line earlier in a log (seen in gtm-studio's main log, 2026-12-15) must not
# hide the start: strict jq stopped there, the end never reached the run root, and
# ship.sh held the merge for "0 receipts". Two fires still make one end per log.
wt_run3="20260101-000002-3-review"
printf '{"ts":"2026-01-01T00:00:00Z","event":"end","task":"cut sh{"ts":"x"}\n' \
  | tee -a "$WTL/.charles/dispatches.jsonl" >> "$WTM/.charles/dispatches.jsonl"
jq -nc --arg r "$wt_run3" --arg d "$WTL" '{ts:"2026-01-01T00:00:02Z",event:"start",lane:"review",engine:"review",run:$r,dir:$d,task:"t",flow_run_id:"f3"}' \
  | tee -a "$WTL/.charles/dispatches.jsonl" >> "$WTM/.charles/dispatches.jsonl"
for _ in 1 2; do
  jq -nc --arg s "cstack:claude-reviewer" --arg p "charles-run: $wt_run3
charles-dir: $WTL" '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT"
done
wt_rcpt() { jq -rR --arg r "$2" 'fromjson? | select(.event=="end" and .lane=="review" and .rc==0 and .flow_run_id=="f3" and .run==$r) | .run' "$1" | wc -l; }
if [ "$(wt_rcpt "$WTM/.charles/dispatches.jsonl" "$wt_run3")" = 1 ] && [ "$(wt_rcpt "$WTL/.charles/dispatches.jsonl" "$wt_run3")" = 1 ]; then
  echo "  PASS  a torn line in either log does not stop a worktree lane's end reaching the run root once"; pass=$((pass+1))
else
  echo "  FAIL  a worktree lane's end must reach the run root's log once past a torn line (main $(wt_rcpt "$WTM/.charles/dispatches.jsonl" "$wt_run3"), worktree $(wt_rcpt "$WTL/.charles/dispatches.jsonl" "$wt_run3"))"; fail=$((fail+1))
fi

# Every reader skips a torn line the way ship.sh does, instead of stopping there
# (streaming jq) or reading nothing at all (jq -s).
TR="$BOX/torn-readers"; make_unsourced_repo "$TR"; tr_now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{ printf '{"ts":"%s","event":"end","task":"cut sh{"ts":"x"}\n' "$tr_now"
  printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"torn-impl","dir":"%s","task":"t"}\n' "$tr_now" "$TR"
  printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"torn-impl","dir":"%s","task":"t"}\n' "$tr_now" "$TR"
} > "$TR/.charles/dispatches.jsonl"
tr_bad=""
bash "$VR" "$TR" --run torn-impl >/dev/null 2>&1 || tr_bad="$tr_bad verify-receipt"
tr_ls="$(CHARLES_STATE_DIR="$TR/state" bash "$LS" --dir "$TR" torn-impl 2>&1)"
grep -qE 'not recorded|names no runs' <<<"$tr_ls" && tr_bad="$tr_bad lane-status"
grep -q 'never reviewed' <<<"$(CHARLES_STATE_DIR="$TR/state" bash "$FS" "$TR" 2>&1)" || tr_bad="$tr_bad flow-status"
CHARLES_STATE_DIR="$TR/state" bash "$US" "$TR" >/dev/null 2>&1 || tr_bad="$tr_bad unsourced"
if [ -z "$tr_bad" ]; then
  echo "  PASS  receipt readers skip a torn line and still see the records after it"; pass=$((pass+1))
else
  echo "  FAIL  receipt readers stopped at a torn line:$tr_bad"; fail=$((fail+1))
fi

# Writers: many receipts appended at once, onto a log whose last record was cut
# with no newline (a full disk cut gtm-studio's at a 4 KiB boundary), must each
# land as one whole line. Records over 4 KiB make an unlocked printf split its write.
WA="$BOX/wa-main"; WAL="$BOX/wa-lane"
( unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE; cd "$BOX" && git init -q wa-main && cd wa-main && git config user.name tester \
    && git config user.email tester@example.invalid && git commit -q --allow-empty -m init \
    && git worktree add -q "$WAL" -b wa-lane ) >/dev/null 2>&1
mkdir -p "$WA/.charles" "$WAL/.charles"
wa_task="$(head -c 6000 /dev/zero | tr '\0' x)"
for i in $(seq 1 40); do
  jq -nc --arg r "wa-$i" --arg d "$WAL" --arg t "$wa_task" '{ts:"2026-01-01T00:00:00Z",event:"start",lane:"explore",engine:"claude",run:$r,dir:$d,task:$t}'
done | tee "$WAL/.charles/dispatches.jsonl" > "$WA/.charles/dispatches.jsonl"
printf '{"ts":"cut' | tee -a "$WAL/.charles/dispatches.jsonl" >> "$WA/.charles/dispatches.jsonl"
for i in $(seq 1 40); do
  jq -nc --arg p "charles-run: wa-$i
charles-dir: $WAL" '{tool_name:"Agent",tool_input:{subagent_type:"cstack:claude-explorer",prompt:$p}}' | bash "$RECEIPT" &
done
wait
wa_check() { # every line but the one cut record parses, and all 40 ends are there
  [ "$(jq -R 'fromjson? // "BAD"' "$1" | grep -c '^"BAD"$')" = 1 ] \
    && [ "$(jq -R 'fromjson? | select(.event == "end") | .run' "$1" | sort -u | wc -l)" = 40 ]
}
if wa_check "$WAL/.charles/dispatches.jsonl" && wa_check "$WA/.charles/dispatches.jsonl"; then
  echo "  PASS  40 receipts appended at once onto a cut last line each land as one whole line"; pass=$((pass+1))
else
  echo "  FAIL  concurrent receipt appends must each land as one whole line after a cut record"; fail=$((fail+1))
fi

# The watchdog's wrapper_death end for a worktree lane reaches the run root's log
# too, like every other end receipt; a second watchdog for the run adds none.
wd_run="20260101-000003-4-implement"; mkdir -p "$BOX/wd-state"
jq -nc --arg r "$wd_run" --arg d "$WTL" '{ts:"2026-01-01T00:00:03Z",event:"start",lane:"implement",engine:"luna",run:$r,dir:$d,task:"t"}' \
  | tee -a "$WTL/.charles/dispatches.jsonl" >> "$WTM/.charles/dispatches.jsonl"
for _ in 1 2; do
  # a parent pid that is not ours reads as a dead wrapper at once
  CHARLES_WATCHDOG=1 CHARLES_WATCHDOG_PARENT=999999999 CHARLES_WATCHDOG_STATE_FILE="$BOX/wd-state/none" \
    CHARLES_WATCHDOG_STOP_FILE="$BOX/wd-state/stop" CHARLES_WATCHDOG_RUN="$wd_run" \
    CHARLES_WATCHDOG_DONE="$BOX/wd-state/$wd_run.done" CHARLES_WATCHDOG_LOG="$WTL/.charles/dispatches.jsonl" \
    CHARLES_WATCHDOG_LANE=implement CHARLES_WATCHDOG_DIR="$WTL" CHARLES_WATCHDOG_TASK=t \
    bash "$RUN_SH" >/dev/null 2>&1
done
wd_ends() { jq -cR --arg r "$wd_run" 'fromjson? | select(.event == "end" and .run == $r and .wrapper_death == true and .rc == 143)' "$1" | grep -c .; }
if [ "$(wd_ends "$WTL/.charles/dispatches.jsonl")" = 1 ] && [ "$(wd_ends "$WTM/.charles/dispatches.jsonl")" = 1 ]; then
  echo "  PASS  a watchdog-ended worktree lane leaves exactly one end in both logs"; pass=$((pass+1))
else
  echo "  FAIL  a watchdog-ended worktree lane must leave one end in both logs (worktree $(wd_ends "$WTL/.charles/dispatches.jsonl"), main $(wd_ends "$WTM/.charles/dispatches.jsonl"))"; fail=$((fail+1))
fi

# a claude preference (any source) now hands review off to claude-reviewer too —
# no more silently pinning sol now that a claude review lane exists (R2).
for cl_source in project environment global; do
  printf 'terra\n' > "$CL/state/engine"
  printf 'claude\n' > "$CL/repo/.charles/engine"
  cl_env=""
  case "$cl_source" in
    environment) printf 'terra\n' > "$CL/repo/.charles/engine"; cl_env=claude ;;
    global) rm -f "$CL/repo/.charles/engine"; printf 'claude\n' > "$CL/state/engine" ;;
  esac
  cl_pref_out="$(CLAUDE_TEST_ENGINE="$cl_env" claude_run --lane review --plan "$CL/repo/tracked" "check it")"; cl_pref_rc=$?
  cl_pref_box="$(sed -n 's/^charles-box: //p' <<<"$cl_pref_out" | head -1)"
  if [ "$cl_pref_rc" -eq 0 ] && [[ "$cl_pref_out" == "SPAWN: cstack:claude-reviewer"$'\n'* ]] && [ -d "$cl_pref_box" ]; then
    echo "  PASS  $cl_source claude preference hands review to claude-reviewer"; pass=$((pass+1))
  else
    echo "  FAIL  $cl_source claude preference must hand review to claude-reviewer (rc=$cl_pref_rc)"; fail=$((fail+1))
  fi
  rm -rf "$cl_pref_box"
done

# --- [resume-refused: claude-lane] resume is refused before any hand-off happens -----------------------------
rm -f "$CL/codex.json"
cl_out="$(claude_run --lane explore --engine claude --resume 2>&1)"; cl_rc=$?
if [ "$cl_rc" -eq 2 ] && [[ "$cl_out" == *"--resume"* ]] && [ ! -e "$CL/codex.json" ]; then
  echo "  PASS  claude --resume is refused before dispatch with exit 2"; pass=$((pass+1))
else
  echo "  FAIL  claude --resume must be refused (rc=$cl_rc)"; fail=$((fail+1))
fi

# --- [engine-precedence: claude-lane] engine precedence: flag > environment > project file > global file -------
printf 'terra\n' > "$CL/state/engine"
printf 'claude\n' > "$CL/repo/.charles/engine"
for cl_source in flag environment project worktree; do
  cl_env=""; cl_flags=(); cl_expected=claude; cl_dir="$CL/repo"; cl_lane=explore
  case "$cl_source" in
    flag) cl_env=luna; cl_flags=(--engine claude) ;;
    environment) cl_env=luna; cl_expected=luna ;;
    worktree) cl_dir="$CL/worktree"; cl_lane=implement ;;
  esac
  # log_start writes to <dir>/.charles, i.e. the worktree's OWN log for the
  # worktree case — the "shared run root" is only what the engine preference
  # walk-up reads, not where receipts land.
  mkdir -p "$cl_dir/.charles" 2>/dev/null || true
  : > "$cl_dir/.charles/dispatches.jsonl"; rm -f "$CL/codex.json"
  CLAUDE_TEST_ENGINE="$cl_env" claude_run --lane "$cl_lane" --dir "$cl_dir" "${cl_flags[@]}" >/dev/null 2>&1; cl_rc=$?
  cl_ok=0
  if [ "$cl_expected" = claude ]; then
    [ "$cl_rc" -eq 0 ] && [ ! -s "$CL/codex.json" ] \
      && jq -se 'map(select(.event == "start")) | last | .engine == "claude"' \
        "$cl_dir/.charles/dispatches.jsonl" >/dev/null 2>&1 && cl_ok=1
  else
    [ "$cl_rc" -eq 0 ] \
      && jq -se --arg e "$cl_expected" 'map(select(.event == "end")) | last | .engine == $e' \
        "$cl_dir/.charles/dispatches.jsonl" >/dev/null 2>&1 && cl_ok=1
  fi
  if [ "$cl_ok" -eq 1 ] && [ ! -e "$CL/worktree/.charles/engine" ]; then
    echo "  PASS  $cl_source engine precedence resolves to $cl_expected at the shared run root"; pass=$((pass+1))
  else
    echo "  FAIL  $cl_source engine precedence or linked-worktree resolution is wrong (rc=$cl_rc)"; fail=$((fail+1))
  fi
done

# --- [doctor-claude] doctor: engine=claude needs no CLI; it checks the three agent files (R6) -
CD="$BOX/claude-doctor"; mkdir -p "$CD/bin" "$CD/repo/scripts" "$CD/repo/agents" "$CD/repo/.claude-plugin" "$CD/home/.codex"
cp "$DOCTOR" "$REPO_ROOT/scripts/run-common.sh" "$CD/repo/scripts/"
printf '{"version":"fixture"}\n' > "$CD/repo/.claude-plugin/plugin.json"
for cl_tool in bash dirname readlink cat git jq grep sed date; do
  ln -s "$(command -v "$cl_tool")" "$CD/bin/$cl_tool"
done
for cl_agent in claude-explorer claude-implementer claude-reviewer; do
  cp "$REPO_ROOT/agents/$cl_agent.md" "$CD/repo/agents/$cl_agent.md"
done
cd_out="$(cd "$CD/repo" && HOME="$CD/home" CHARLES_ENGINE=claude PATH="$CD/bin" bash scripts/doctor.sh 2>&1)"; cd_rc=$?
if [ "$cd_rc" -eq 0 ] \
  && grep -q '^  OK.*agents/claude-explorer.md' <<<"$cd_out" \
  && grep -q '^  OK.*agents/claude-implementer.md' <<<"$cd_out" \
  && grep -q '^  OK.*agents/claude-reviewer.md' <<<"$cd_out" \
  && grep -q '^  WARN.*codex CLI not on PATH — not needed while engine=claude' <<<"$cd_out" \
  && grep -q '^  WARN.*luna.config.toml — not needed while engine=claude' <<<"$cd_out"; then
  echo "  PASS  doctor checks the three agent files and downgrades codex/luna to WARN under engine=claude"; pass=$((pass+1))
else
  echo "  FAIL  doctor must check agent files and downgrade codex/luna under engine=claude (rc=$cd_rc)"; echo "        $cd_out"; fail=$((fail+1))
fi

rm -f "$CD/repo/agents/claude-reviewer.md"
cd_missing_out="$(cd "$CD/repo" && HOME="$CD/home" CHARLES_ENGINE=claude PATH="$CD/bin" bash scripts/doctor.sh 2>&1)"; cd_missing_rc=$?
if [ "$cd_missing_rc" -ne 0 ] && grep -q '^  FAIL.*missing agents/claude-reviewer.md' <<<"$cd_missing_out"; then
  echo "  PASS  doctor fails when a claude agent file is missing"; pass=$((pass+1))
else
  echo "  FAIL  doctor must fail when a claude agent file is missing"; fail=$((fail+1))
fi

cp "$REPO_ROOT/agents/claude-reviewer.md" "$CD/repo/agents/claude-reviewer.md"
ln -s "$(command -v codex)" "$CD/bin/codex"
cd_luna_out="$(cd "$CD/repo" && HOME="$CD/home" PATH="$CD/bin" bash scripts/doctor.sh 2>&1)"; cd_luna_rc=$?
if [ "$cd_luna_rc" -ne 0 ] && grep -q '^  FAIL.*luna.config.toml — explore AND implement dead' <<<"$cd_luna_out"; then
  echo "  PASS  a non-claude engine still fails doctor on a missing luna profile"; pass=$((pass+1))
else
  echo "  FAIL  non-claude luna check must still FAIL (rc=$cd_luna_rc)"; fail=$((fail+1))
fi

# --- [doctor-omp] doctor: omp missing is WARN normally, FAIL when engine=omp, and softens
# codex/luna to WARN under engine=omp the same way engine=claude does (R4) ---
OD="$BOX/omp-doctor"; mkdir -p "$OD/bin" "$OD/repo/scripts" "$OD/repo/.claude-plugin" "$OD/home/.codex"
cp "$DOCTOR" "$REPO_ROOT/scripts/run-common.sh" "$OD/repo/scripts/"
printf '{"version":"fixture"}\n' > "$OD/repo/.claude-plugin/plugin.json"
for od_tool in bash dirname readlink cat git jq grep sed date; do
  ln -s "$(command -v "$od_tool")" "$OD/bin/$od_tool"
done

od_missing_out="$(cd "$OD/repo" && HOME="$OD/home" CHARLES_ENGINE=omp PATH="$OD/bin" bash scripts/doctor.sh 2>&1)"; od_missing_rc=$?
if [ "$od_missing_rc" -ne 0 ] \
  && grep -q '^  FAIL.*omp CLI not on PATH' <<<"$od_missing_out" \
  && grep -q '^  WARN.*codex CLI not on PATH — not needed while engine=omp' <<<"$od_missing_out" \
  && grep -q '^  WARN.*luna.config.toml — not needed while engine=omp' <<<"$od_missing_out" \
  && ! grep -qE '^  FAIL.*(codex|luna)' <<<"$od_missing_out"; then
  echo "  PASS  doctor fails on missing omp under engine=omp but softens codex/luna to WARN"; pass=$((pass+1))
else
  echo "  FAIL  doctor must fail on missing omp and soften codex/luna under engine=omp (rc=$od_missing_rc)"; fail=$((fail+1))
fi

# same engine=omp behaviour when it comes from the global engine file
# (CHARLES_STATE_DIR/engine) rather than CHARLES_ENGINE (R4 precedence)
mkdir -p "$OD/state"
printf 'omp\n' > "$OD/state/engine"
od_global_out="$(unset CHARLES_ENGINE; cd "$OD/repo" && HOME="$OD/home" CHARLES_STATE_DIR="$OD/state" PATH="$OD/bin" bash scripts/doctor.sh 2>&1)"; od_global_rc=$?
if [ "$od_global_rc" -ne 0 ] \
  && grep -q '^  FAIL.*omp CLI not on PATH' <<<"$od_global_out" \
  && grep -q '^  WARN.*codex CLI not on PATH — not needed while engine=omp' <<<"$od_global_out" \
  && grep -q '^  WARN.*luna.config.toml — not needed while engine=omp' <<<"$od_global_out" \
  && ! grep -qE '^  FAIL.*(codex|luna)' <<<"$od_global_out"; then
  echo "  PASS  doctor reads engine=omp from the global engine file too"; pass=$((pass+1))
else
  echo "  FAIL  doctor must read engine=omp from the global engine file (rc=$od_global_rc)"; fail=$((fail+1))
fi

printf '#!/usr/bin/env bash\nexit 0\n' > "$OD/bin/omp"; chmod +x "$OD/bin/omp"
od_present_out="$(cd "$OD/repo" && HOME="$OD/home" CHARLES_ENGINE=omp PATH="$OD/bin" bash scripts/doctor.sh 2>&1)"
if grep -q '^  OK.*omp CLI on PATH' <<<"$od_present_out"; then
  echo "  PASS  doctor reports omp OK when it is on PATH"; pass=$((pass+1))
else
  echo "  FAIL  doctor must report omp OK when it is on PATH"; fail=$((fail+1))
fi

rm -f "$OD/bin/omp"
od_default_out="$(unset CHARLES_ENGINE; cd "$OD/repo" && HOME="$OD/home" PATH="$OD/bin" bash scripts/doctor.sh 2>&1)"
if grep -q '^  WARN.*omp CLI not on PATH' <<<"$od_default_out"; then
  echo "  PASS  doctor warns, not fails, on missing omp under a non-omp engine"; pass=$((pass+1))
else
  echo "  FAIL  doctor must warn (not fail) on missing omp under a non-omp engine"; fail=$((fail+1))
fi

# --- [release-omp: claude-lane] release.sh omp refresh (R4) -----------------------------------------------
# release.sh has no seam to unit-test the omp block in isolation, so this runs
# the real script against a throwaway git snapshot of the current worktree
# (a plain `git clone` would only see the last commit, missing this chunk's
# staged scripts/release.sh) with stub claude/omp and no-op green/doctor.
# unset in every subshell below: an inherited GIT_DIR/GIT_WORK_TREE/GIT_COMMON_DIR/
# GIT_INDEX_FILE/GIT_OBJECT_DIRECTORY would point these git commands (and the
# release.sh runs, which shell out to git) at the real repo instead of the throwaway clone.
RS_GIT_UNSET='unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY;'
RS_CLONE="$BOX/release-clone"; mkdir -p "$RS_CLONE"
( eval "$RS_GIT_UNSET"; cd "$REPO_ROOT" && git ls-files -z | tar -czf - --null -T - ) | ( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && tar -xzf - )
( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && git init -q \
    && git config user.name tester && git config user.email tester@example.invalid \
    && git add -A && git commit -qm snapshot ) >/dev/null 2>&1
printf '#!/usr/bin/env bash\nexit 0\n' > "$RS_CLONE/scripts/green.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$RS_CLONE/scripts/doctor.sh"
chmod +x "$RS_CLONE/scripts/green.sh" "$RS_CLONE/scripts/doctor.sh"

RS_BIN="$BOX/release-bin"; mkdir -p "$RS_BIN"
cat > "$RS_BIN/claude" <<'SH'
#!/usr/bin/env bash
if [ "$*" = "plugin install cstack@cstack" ]; then
  dest="$HOME/.claude/plugins/cache/cstack/cstack/${RS_TEST_VERSION:?}/scripts"
  mkdir -p "$dest"
  for t in codex-run warcamp warcamp-claude; do
    printf '#!/usr/bin/env bash\n' > "$dest/$t.sh"; chmod +x "$dest/$t.sh"
  done
fi
exit 0
SH
cat > "$RS_BIN/omp" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "plugin marketplace update cstack")
    [ "${RS_TEST_OMP_FAIL_MARKETPLACE:-0}" = 1 ] && exit 1 ;;
  "plugin install cstack@cstack --force")
    [ "${RS_TEST_OMP_FAIL_INSTALL:-0}" = 1 ] && exit 1
    if [ "${RS_TEST_OMP_SKIP_CACHE:-0}" != 1 ]; then
      mkdir -p "$HOME/.omp/plugins/cache/plugins/cstack___cstack___${RS_TEST_VERSION:?}"
    fi
    ;;
esac
exit 0
SH
chmod +x "$RS_BIN/claude" "$RS_BIN/omp"
RS_VERSION="9.5.1"

RS_HOME="$BOX/release-home-mkt-fail"; mkdir -p "$RS_HOME"
( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && git checkout -q -- .claude-plugin/
  HOME="$RS_HOME" PATH="$RS_BIN:$PATH" RS_TEST_VERSION="$RS_VERSION" \
    RS_TEST_OMP_FAIL_MARKETPLACE=1 bash scripts/release.sh "$RS_VERSION"
) >"$BOX/release-mkt-fail.out" 2>&1; rs_mkt_rc=$?
if [ "$rs_mkt_rc" -ne 0 ] && grep -qF 'omp plugin refresh failed' "$BOX/release-mkt-fail.out"; then
  echo "  PASS  release.sh fails when omp plugin marketplace update fails"; pass=$((pass+1))
else
  echo "  FAIL  release.sh must fail when omp marketplace update fails (rc=$rs_mkt_rc)"; fail=$((fail+1))
fi

RS_HOME="$BOX/release-home-install-fail"; mkdir -p "$RS_HOME"
( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && git checkout -q -- .claude-plugin/
  HOME="$RS_HOME" PATH="$RS_BIN:$PATH" RS_TEST_VERSION="$RS_VERSION" \
    RS_TEST_OMP_FAIL_INSTALL=1 bash scripts/release.sh "$RS_VERSION"
) >"$BOX/release-install-fail.out" 2>&1; rs_install_rc=$?
if [ "$rs_install_rc" -ne 0 ] && grep -qF 'omp plugin refresh failed' "$BOX/release-install-fail.out"; then
  echo "  PASS  release.sh fails when omp plugin install --force fails"; pass=$((pass+1))
else
  echo "  FAIL  release.sh must fail when omp plugin install fails (rc=$rs_install_rc)"; fail=$((fail+1))
fi

RS_HOME="$BOX/release-home-cache-missing"; mkdir -p "$RS_HOME"
( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && git checkout -q -- .claude-plugin/
  HOME="$RS_HOME" PATH="$RS_BIN:$PATH" RS_TEST_VERSION="$RS_VERSION" \
    RS_TEST_OMP_SKIP_CACHE=1 bash scripts/release.sh "$RS_VERSION"
) >"$BOX/release-cache-missing.out" 2>&1; rs_cache_rc=$?
if [ "$rs_cache_rc" -ne 0 ] && grep -qF 'omp cache directory is missing' "$BOX/release-cache-missing.out"; then
  echo "  PASS  release.sh fails when the versioned omp cache dir is missing"; pass=$((pass+1))
else
  echo "  FAIL  release.sh must fail when the omp cache dir is missing (rc=$rs_cache_rc)"; fail=$((fail+1))
fi

RS_HOME="$BOX/release-home-ok"; mkdir -p "$RS_HOME"
( eval "$RS_GIT_UNSET"; cd "$RS_CLONE" && git checkout -q -- .claude-plugin/
  HOME="$RS_HOME" PATH="$RS_BIN:$PATH" RS_TEST_VERSION="$RS_VERSION" \
    bash scripts/release.sh "$RS_VERSION"
) >"$BOX/release-ok.out" 2>&1; rs_ok_rc=$?
if [ "$rs_ok_rc" -eq 0 ] \
  && [ -d "$RS_HOME/.omp/plugins/cache/plugins/cstack___cstack___$RS_VERSION" ]; then
  echo "  PASS  release.sh succeeds and refreshes omp when the stub creates the cache dir"; pass=$((pass+1))
else
  echo "  FAIL  release.sh must succeed when omp refresh creates the cache dir (rc=$rs_ok_rc)"; fail=$((fail+1))
fi
rs_bad=""
for rs_t in codex-run warcamp shipyard warcamp-claude; do
  grep -qE "for tool in .*\b$rs_t\b" "$REPO_ROOT/hooks/link-dispatcher.sh" && grep -qE "for tool in .*\b$rs_t\b" "$REPO_ROOT/scripts/release.sh" \
    && [ "$(readlink "$RS_HOME/.local/bin/$rs_t")" = "$RS_HOME/.claude/plugins/cache/cstack/cstack/$RS_VERSION/scripts/${rs_t/shipyard/warcamp}.sh" ] || rs_bad="$rs_bad $rs_t"
done
if [ -z "$rs_bad" ]; then echo "  PASS  release.sh relinks every command the session hook links"; pass=$((pass+1))
else echo "  FAIL  release.sh did not relink:$rs_bad"; fail=$((fail+1)); fi

IS_HOME="$BOX/install-home"; mkdir -p "$IS_HOME"
HOME="$IS_HOME" bash "$REPO_ROOT/scripts/install-skills.sh" >/dev/null 2>&1
if [ "$(readlink "$IS_HOME/.local/bin/shipyard")" = "$REPO_ROOT/scripts/warcamp.sh" ] \
  && [ "$(readlink "$IS_HOME/.local/bin/warcamp")" = "$REPO_ROOT/scripts/warcamp.sh" ]; then
  echo "  PASS  install-skills.sh links shipyard and warcamp"; pass=$((pass+1))
else
  echo "  FAIL  install-skills.sh must link shipyard and warcamp"; fail=$((fail+1))
fi

# Execute the documented /engine command so its scope rules stay reviewable.
ln -s "$RUN_SH" "$CL/bin/codex-run"
awk '/^```bash$/ { block=1; next } block && /^```$/ { exit } block { print }' \
  "$REPO_ROOT/commands/engine.md" > "$CL/engine-command.sh"
engine_command() {
  ( cd "$1" && CHARLES_ENGINE="${CLAUDE_TEST_ENGINE:-}" PATH="$CL/bin:$PATH" \
    CHARLES_STATE_DIR="$CL/state" ARGUMENTS="$2" bash "$CL/engine-command.sh" )
}
mkdir -p "$CL/repo/subdir"
for cl_dir in "$CL/repo/subdir" "$CL/worktree"; do
  printf 'terra\n' > "$CL/repo/.charles/engine"
  printf 'luna\n' > "$CL/state/engine"
  cl_out="$(engine_command "$cl_dir" claude)"; cl_rc=$?
  if [ "$cl_rc" -eq 0 ] && [ "$(cat "$CL/repo/.charles/engine")" = claude ] \
    && [ "$(cat "$CL/state/engine")" = luna ] && [ ! -e "$CL/worktree/.charles/engine" ] \
    && [ "$cl_out" = 'engine (project): claude' ]; then
    echo "  PASS  /engine writes the shared project preference from ${cl_dir##*/}"; pass=$((pass+1))
  else
    echo "  FAIL  /engine must write the shared project preference ($cl_out)"; fail=$((fail+1))
  fi
done
cl_out="$(engine_command "$CL/repo" 'global terra')"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ "$(cat "$CL/state/engine")" = terra ] \
  && [ "$(cat "$CL/repo/.charles/engine")" = claude ] && [ "$cl_out" = 'engine (project): claude' ]; then
  echo "  PASS  /engine global changes global and reports the effective project override"; pass=$((pass+1))
else
  echo "  FAIL  /engine global must preserve and show the project override"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL/worktree" default)"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ ! -e "$CL/repo/.charles/engine" ] \
  && [ "$(cat "$CL/state/engine")" = terra ] && [ "$cl_out" = 'engine (global): terra' ]; then
  echo "  PASS  /engine default clears only the project preference"; pass=$((pass+1))
else
  echo "  FAIL  /engine default must clear only the project preference"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL" claude)"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ "$(cat "$CL/state/engine")" = claude ] \
  && [ ! -e "$CL/.charles/engine" ] && [ "$cl_out" = 'engine (global): claude' ]; then
  echo "  PASS  /engine outside an opted-in repo writes global"; pass=$((pass+1))
else
  echo "  FAIL  /engine outside an opted-in repo must write global"; fail=$((fail+1))
fi
printf 'claude\n' > "$CL/repo/.charles/engine"
cl_out="$(engine_command "$CL/repo" 'global default')"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ ! -e "$CL/state/engine" ] \
  && [ "$(cat "$CL/repo/.charles/engine")" = claude ] && [ "$cl_out" = 'engine (project): claude' ]; then
  echo "  PASS  /engine global default clears only global"; pass=$((pass+1))
else
  echo "  FAIL  /engine global default must clear only global"; fail=$((fail+1))
fi
cl_out="$(CLAUDE_TEST_ENGINE=luna engine_command "$CL/repo" '')"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ "$cl_out" = 'engine (environment): luna' ]; then
  echo "  PASS  /engine reports the environment override"; pass=$((pass+1))
else
  echo "  FAIL  /engine must report the resolved environment engine"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL/repo" nonsense 2>&1)"; cl_rc=$?
if [ "$cl_rc" -eq 2 ] && [ "$(cat "$CL/repo/.charles/engine")" = claude ] && [ ! -e "$CL/state/engine" ]; then
  echo "  PASS  /engine refuses invalid values without changing preferences"; pass=$((pass+1))
else
  echo "  FAIL  /engine must validate values before writing"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL/repo" omp)"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ "$(cat "$CL/repo/.charles/engine")" = omp ] \
  && [ "$cl_out" = 'engine (project): omp' ]; then
  echo "  PASS  /engine accepts omp"; pass=$((pass+1))
else
  echo "  FAIL  /engine must accept omp (rc=$cl_rc out=$cl_out)"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL/repo" 'omp:openai-codex/gpt-6-luna')"; cl_rc=$?
if [ "$cl_rc" -eq 0 ] && [ "$(cat "$CL/repo/.charles/engine")" = 'omp:openai-codex/gpt-6-luna' ] \
  && [ "$cl_out" = 'engine (project): omp:openai-codex/gpt-6-luna' ]; then
  echo "  PASS  /engine writes and reports omp:<provider>/<model> verbatim"; pass=$((pass+1))
else
  echo "  FAIL  /engine must write and report omp:<provider>/<model> verbatim (rc=$cl_rc out=$cl_out)"; fail=$((fail+1))
fi
cl_out="$(engine_command "$CL/repo" 'omp:' 2>&1)"; cl_rc=$?
if [ "$cl_rc" -eq 2 ] && [ "$(cat "$CL/repo/.charles/engine")" = 'omp:openai-codex/gpt-6-luna' ]; then
  echo "  PASS  /engine refuses an empty omp: without changing the preference"; pass=$((pass+1))
else
  echo "  FAIL  /engine must refuse an empty omp: (rc=$cl_rc)"; fail=$((fail+1))
fi

# --- [claude-dispatch-hook: claude-lane] claude lane dispatch hook (R1/R2/R3): one Agent call is the dispatch -----
DISPATCH="$(cd "$(dirname "$0")/.." && pwd)/hooks/claude-lane-dispatch.sh"
cd_dispatch() { # cd_dispatch SUBAGENT PROMPT CWD
  jq -nc --arg s "$1" --arg p "$2" --arg c "$3" \
    '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p},cwd:$c}' \
    | CHARLES_STATE_DIR="$CL/state" env "${cd_env[@]}" bash "$DISPATCH"
}
cd_check_silent() { # cd_check_silent NAME SUBAGENT PROMPT CWD
  local name="$1" out; cd_env=()
  out="$(cd_dispatch "$2" "$3" "$4" 2>/dev/null)"
  if [ -z "$out" ]; then
    echo "  PASS  $name"; pass=$((pass+1))
  else
    echo "  FAIL  $name — expected silence, got: $out"; fail=$((fail+1))
  fi
}

# explore: the rewrite carries charles-run:, charles-dir: and the task, and
# logs one start event (engine claude); feeding it to claude-lane-receipt.sh
# makes verify-receipt.sh --lane explore pass (R1/R3).
cd_env=()
cd_explore_out="$(cd_dispatch "cstack:claude-explorer" "find the main entrypoint" "$CL/repo")"; cd_explore_rc=$?
cd_explore_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_explore_out")"
cd_explore_prompt="$(jq -r '.hookSpecificOutput.updatedInput.prompt // empty' <<<"$cd_explore_out")"
cd_explore_run="$(sed -n 's/^charles-run: //p' <<<"$cd_explore_prompt" | head -1)"
if [ "$cd_explore_rc" -eq 0 ] && [ "$cd_explore_decision" = allow ] \
  && grep -qF "charles-run: $cd_explore_run" <<<"$cd_explore_prompt" \
  && grep -qF "charles-dir: $CL/repo" <<<"$cd_explore_prompt" \
  && grep -qF "find the main entrypoint" <<<"$cd_explore_prompt" \
  && jq -se --arg r "$cd_explore_run" \
    'map(select(.run == $r)) | length == 1 and .[0].event == "start" and .[0].engine == "claude" and .[0].lane == "explore"' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  dispatch hook rewrites an explore prompt and logs one start event"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook explore rewrite/start contract is wrong (rc=$cd_explore_rc)"; echo "        $cd_explore_out"; fail=$((fail+1))
fi
jq -nc --arg s "cstack:claude-explorer" --arg p "$cd_explore_prompt" \
  '{tool_name:"Agent",tool_input:{subagent_type:$s,prompt:$p}}' | bash "$RECEIPT" >/dev/null
if bash "$VR" "$CL/repo" --lane explore --run "$cd_explore_run" >/dev/null 2>&1; then
  echo "  PASS  the dispatch hook's rewrite satisfies verify-receipt.sh once the receipt hook fires"; pass=$((pass+1))
else
  echo "  FAIL  verify-receipt.sh must accept the dispatch hook's rewritten explore receipt"; fail=$((fail+1))
fi

# implement: charles-plan/charles-req carry through, resolved against the dir
# (R1/R3). Main tree, so CHARLES_ALLOW_MAIN_TREE=1 is needed for the dispatch
# to succeed at all — the denial-without-it case is the next assertion.
cd_impl_prompt="charles-plan: plan.md
charles-req: R1

implement R1"
cd_env=(CHARLES_ALLOW_MAIN_TREE=1)
cd_impl_out="$(cd_dispatch "cstack:claude-implementer" "$cd_impl_prompt" "$CL/repo")"; cd_impl_rc=$?
cd_impl_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_impl_out")"
cd_impl_new_prompt="$(jq -r '.hookSpecificOutput.updatedInput.prompt // empty' <<<"$cd_impl_out")"
cd_impl_run="$(sed -n 's/^charles-run: //p' <<<"$cd_impl_new_prompt" | head -1)"
if [ "$cd_impl_rc" -eq 0 ] && [ "$cd_impl_decision" = allow ] \
  && grep -qF "charles-plan: $CL/repo/plan.md" <<<"$cd_impl_new_prompt" \
  && grep -qF "charles-req: R1" <<<"$cd_impl_new_prompt" \
  && jq -se --arg r "$cd_impl_run" \
    'map(select(.run == $r and .event == "start")) | length == 1 and .[0].req == ["R1"]' \
    "$CL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  dispatch hook implement rewrite carries the resolved plan path and requirement IDs"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook implement rewrite is wrong (rc=$cd_impl_rc)"; echo "        $cd_impl_out"; fail=$((fail+1))
fi

# same prompt, no CHARLES_ALLOW_MAIN_TREE=1: codex-run refuses the main tree,
# and the hook denies with that refusal in the reason (R1/R3).
cd_env=()
cd_impl_deny_out="$(cd_dispatch "cstack:claude-implementer" "$cd_impl_prompt" "$CL/repo")"; cd_impl_deny_rc=$?
cd_impl_deny_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_impl_deny_out")"
cd_impl_deny_reason="$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$cd_impl_deny_out")"
if [ "$cd_impl_deny_rc" -eq 0 ] && [ "$cd_impl_deny_decision" = deny ] \
  && grep -q "primary working tree" <<<"$cd_impl_deny_reason"; then
  echo "  PASS  dispatch hook denies an implement dispatch on the main tree, reason names the refusal"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook must deny the main tree with codex-run's refusal (rc=$cd_impl_deny_rc)"; echo "        $cd_impl_deny_out"; fail=$((fail+1))
fi

# review: the rewrite carries charles-box:, and the box holds the marker (R1/R3).
echo x > "$CL/repo/change.txt"
cd_env=()
cd_review_out="$(cd_dispatch "cstack:claude-reviewer" "charles-plan: tracked

check it" "$CL/repo")"; cd_review_rc=$?
cd_review_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_review_out")"
cd_review_prompt="$(jq -r '.hookSpecificOutput.updatedInput.prompt // empty' <<<"$cd_review_out")"
cd_review_box="$(sed -n 's/^charles-box: //p' <<<"$cd_review_prompt" | head -1)"
if [ "$cd_review_rc" -eq 0 ] && [ "$cd_review_decision" = allow ] \
  && [ -n "$cd_review_box" ] && [ -f "$cd_review_box/.charles-review-box" ]; then
  echo "  PASS  dispatch hook review rewrite carries charles-box: and the box holds the marker"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook review rewrite/box contract is wrong (rc=$cd_review_rc)"; echo "        $cd_review_out"; fail=$((fail+1))
fi
rm -rf "$cd_review_box"

# an empty diff is denied — a clean worktree, no changes since HEAD (R3).
mkdir -p "$CL/worktree/.charles"; touch "$CL/worktree/.charles.toml"
# opt-in marker only: ignore it so the clean worktree stays empty now that review no longer excludes .charles.toml
printf ".charles.toml\n" >> "$(git -C "$CL/worktree" rev-parse --git-path info/exclude)"
cd_env=()
cd_empty_out="$(cd_dispatch "cstack:claude-reviewer" "charles-plan: tracked

check it" "$CL/worktree")"; cd_empty_rc=$?
cd_empty_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_empty_out")"
cd_empty_reason="$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$cd_empty_out")"
if [ "$cd_empty_rc" -eq 0 ] && [ "$cd_empty_decision" = deny ] \
  && grep -q "nothing to review" <<<"$cd_empty_reason"; then
  echo "  PASS  dispatch hook denies a review with an empty diff"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook must deny an empty review diff (rc=$cd_empty_rc)"; echo "        $cd_empty_out"; fail=$((fail+1))
fi

# stays silent: a legacy SPAWN prompt, a non-claude agent, an un-opted-in repo (R1/R3).
cd_check_silent "a prompt that already has charles-run: passes through silently" \
  "cstack:claude-explorer" \
  "charles-run: existing-run
charles-dir: $CL/repo

find the main entrypoint" "$CL/repo"
cd_check_silent "a non-claude agent is ignored" "Explore" "find the main entrypoint" "$CL/repo"
cd_check_silent "a repo without .charles.toml is ignored" \
  "cstack:claude-explorer" "find the main entrypoint" "$BOX/plain"

# explicit charles-* headers at a dir that never opted in: deny and name the fix, never spawn a lane
# agent with no box (it would find every read blocked and return CANNOT TELL).
cd_env=()
cd_noopt_out="$(cd_dispatch "cstack:claude-reviewer" "charles-dir: $BOX/plain
charles-plan: $BOX/plain/plan.md

grade it" "$CL/repo")"
cd_noopt_reason="$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$cd_noopt_out")"
if [ "$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_noopt_out")" = deny ] \
  && grep -q "charles-optin-local" <<<"$cd_noopt_reason"; then
  echo "  PASS  explicit headers at an un-opted-in dir are denied with the opt-in fix"; pass=$((pass+1))
else
  echo "  FAIL  explicit headers at an un-opted-in dir must be denied naming charles-optin-local, got: $cd_noopt_out"; fail=$((fail+1))
fi
for cd_hdr in "charles-req: R1" "charles-base: main"; do  # any one header asks for a lane, not just dir/plan
  cd_hdr_out="$(cd_dispatch "cstack:claude-reviewer" "$cd_hdr

grade it" "$BOX/plain")"
  if [ "$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_hdr_out")" = deny ] \
    && jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$cd_hdr_out" | grep -q charles-optin-local; then
    echo "  PASS  a lone '${cd_hdr%%:*}' header at an un-opted-in dir is denied"; pass=$((pass+1))
  else
    echo "  FAIL  a lone '${cd_hdr%%:*}' header at an un-opted-in dir must be denied, got: $cd_hdr_out"; fail=$((fail+1))
  fi
done

# an unknown charles-foo: header is denied, naming it (R1/R3).
cd_env=()
cd_unknown_out="$(cd_dispatch "cstack:claude-explorer" "charles-foo: bar

find the main entrypoint" "$CL/repo")"
cd_unknown_decision="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_unknown_out")"
cd_unknown_reason="$(jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$cd_unknown_out")"
if [ "$cd_unknown_decision" = deny ] && grep -q "charles-foo" <<<"$cd_unknown_reason"; then
  echo "  PASS  dispatch hook denies an unknown charles-foo: header, naming it"; pass=$((pass+1))
else
  echo "  FAIL  dispatch hook must deny an unknown header, naming it"; echo "        $cd_unknown_out"; fail=$((fail+1))
fi

cd_hy_out="$(cd_dispatch "cstack:claude-explorer" "charles-dir: $CL/repo
charles-grill-verdict: yes

find the main entrypoint" "$CL/repo")"
if [ "$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$cd_hy_out")" = deny ] \
  && grep -q "charles-grill-verdict" <<<"$cd_hy_out"; then
  echo "  PASS  dispatch hook denies a hyphenated unknown header after a known one"; pass=$((pass+1))
else
  echo "  FAIL  a hyphenated unknown header must be denied, not passed on as task text"; echo "        $cd_hy_out"; fail=$((fail+1))
fi

# --- [grok-lane] grok lane contracts -------------------------------------------------------
GL="$BOX/grok-lane"; mkdir -p "$GL/bin" "$GL/state"
make_unsourced_repo "$GL/repo"
touch "$GL/repo/.charles.toml"
cat > "$GL/bin/grok" <<'SH'
#!/usr/bin/env bash
jq -nc --arg cwd "$PWD" --arg stdin "$(readlink /proc/$$/fd/0)" \
  '{argv:$ARGS.positional,cwd:$cwd,stdin:$stdin}' \
  --args -- "$@" > "$GROK_TEST_CAPTURE"
# no default: a fork that drops --cwd must fail the exact-listing check, not
# silently pass because run_attempt happened to cd into the box.
gl_cwd_arg=""; gl_prev=""
for gl_a in "$@"; do
  [ "$gl_prev" = "--cwd" ] && gl_cwd_arg="$gl_a"
  gl_prev="$gl_a"
done
ls -A "$gl_cwd_arg" > "$GROK_TEST_LS" 2>/dev/null || true
printf 'grok result\n'
exit "${GROK_TEST_RC:-0}"
SH
cat > "$GL/bin/codex" <<'SH'
#!/usr/bin/env bash
jq -nc '$ARGS.positional' --args -- "$@" > "${GROK_TEST_CODEX:?}"
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then printf 'codex result\n' > "$2"; break; fi
  shift
done
SH
chmod +x "$GL/bin/grok" "$GL/bin/codex"
grok_run() {
  PATH="$GL/bin:$PATH" CHARLES_STATE_DIR="$GL/state" CHARLES_ENGINE="${GROK_TEST_ENGINE:-}" \
    GROK_TEST_CAPTURE="$GL/grok.json" GROK_TEST_CODEX="$GL/codex.json" GROK_TEST_LS="$GL/ls.txt" \
    bash "$RUN_SH" --dir "$GL/repo" --timeout 10 "$@" "grok task"
}

rm -f "$GL/grok.json" "$GL/codex.json"
grok_run --lane explore --engine grok >"$GL/stdout" 2>"$GL/stderr"; gl_rc=$?
if [ "$gl_rc" -eq 0 ] && [ ! -e "$GL/codex.json" ] && jq -e --arg dir "$GL/repo" '
    .argv[0] == "-p"
    and (.argv[1] | contains("grok task") and contains("Git is READ-ONLY")
      and contains("You ARE the worker lane") and contains("Do not dispatch another lane")
      and contains("invoke codex-run") and contains("spawn a subagent")
      and (contains("Does this need to exist at all") | not))
    and .argv[(.argv | index("--model")) + 1] == "grok-4.6"
    and .argv[(.argv | index("--reasoning-effort")) + 1] == "high"
    and .argv[(.argv | index("--output-format")) + 1] == "plain"
    and .argv[(.argv | index("--cwd")) + 1] == $dir
    and (.argv | index("--no-subagents")) != null
    and (.argv | index("--permission-mode")) == null
    and .argv[(.argv | index("--disallowed-tools")) + 1] == "write,search_replace"
    and .stdin == "/dev/null"' "$GL/grok.json" >/dev/null \
  && ! grep -q 'fast_mode=' "$GL/stderr"; then
  echo "  PASS  grok explore builds --model/--reasoning-effort high and read-only posture"; pass=$((pass+1))
else
  echo "  FAIL  grok explore argv, posture, stdin, or receipt is wrong (rc=$gl_rc)"; fail=$((fail+1))
fi

for gl_posture in workspace-write read-only; do
  gl_flags=(); [ "$gl_posture" = "read-only" ] && gl_flags=(--read-only)
  rm -f "$GL/grok.json"
  grok_run --lane implement --engine grok --allow-main-tree "${gl_flags[@]}" >/dev/null 2>"$GL/stderr"; gl_rc=$?
  if [ "$gl_rc" -eq 0 ] && jq -e --arg posture "$gl_posture" '
    (.argv[1] | contains("Does this need to exist at all") and contains("Do NOT simplify away"))
    and if $posture == "workspace-write" then
      .argv[(.argv | index("--permission-mode")) + 1] == "bypassPermissions"
      and (.argv | index("--disallowed-tools")) == null
    else (.argv | index("--permission-mode")) == null
      and .argv[(.argv | index("--disallowed-tools")) + 1] == "write,search_replace"
    end' "$GL/grok.json" >/dev/null \
    && ! grep -q 'fast_mode=' "$GL/stderr"; then
    echo "  PASS  grok implement $gl_posture uses the sandbox posture and carries the ladder"; pass=$((pass+1))
  else
    echo "  FAIL  grok implement $gl_posture permissions or ladder is wrong (rc=$gl_rc)"; fail=$((fail+1))
  fi
done

rm -f "$GL/grok.json"
grok_run --lane explore --engine grok --effort max >/dev/null 2>&1; gl_rc=$?
if [ "$gl_rc" -eq 0 ] && jq -e '.argv[(.argv | index("--reasoning-effort")) + 1] == "xhigh"' "$GL/grok.json" >/dev/null; then
  echo "  PASS  grok --effort max is translated to xhigh"; pass=$((pass+1))
else
  echo "  FAIL  grok --effort max must translate to xhigh"; fail=$((fail+1))
fi

rm -f "$GL/grok.json"
grok_run --lane explore --engine grok --effort medium >/dev/null 2>&1; gl_rc=$?
if [ "$gl_rc" -eq 0 ] && jq -e '.argv[(.argv | index("--reasoning-effort")) + 1] == "medium"' "$GL/grok.json" >/dev/null; then
  echo "  PASS  explicit grok --effort medium survives"; pass=$((pass+1))
else
  echo "  FAIL  explicit grok --effort medium must be honoured"; fail=$((fail+1))
fi

rm -f "$GL/grok.json"
gl_out="$(grok_run --lane explore --engine grok --effort bogus 2>&1)"; gl_rc=$?
if [ "$gl_rc" -eq 2 ] && [[ "$gl_out" == *"xhigh"*"high"*"medium"*"low"* ]] && [ ! -e "$GL/grok.json" ]; then
  echo "  PASS  invalid grok --effort exits 2 naming the four levels without spawning grok"; pass=$((pass+1))
else
  echo "  FAIL  invalid grok --effort must be refused before dispatch (rc=$gl_rc)"; fail=$((fail+1))
fi

rm -f "$GL/grok.json"
grok_run --lane explore --engine grok >/dev/null 2>&1; gl_rc=$?
gl_run="$(jq -r 'select(.event == "start") | .run' "$GL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$gl_rc" -eq 0 ] && [ "$(cat "$GL/state/$gl_run.last" 2>/dev/null)" = 'grok result' ] \
  && jq -se 'map(select(.event == "end")) | last | .engine == "grok" and .model == "grok-4.6" and .rc == 0' \
    "$GL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  successful grok rc=0 publishes .last and records engine/model"; pass=$((pass+1))
else
  echo "  FAIL  successful grok dispatch must publish .last and record grok/grok-4.6 (rc=$gl_rc)"; fail=$((fail+1))
fi

GROK_TEST_RC=7 grok_run --lane explore --engine grok --no-fallback >/dev/null 2>&1; gl_rc=$?
gl_run="$(jq -r 'select(.event == "start") | .run' "$GL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$gl_rc" -eq 7 ] && [ -f "$GL/state/$gl_run.last" ] && [ ! -s "$GL/state/$gl_run.last" ] \
  && jq -se --arg r "$gl_run" 'map(select(.event == "end" and .run == $r)) |
    length == 1 and .[0].engine == "grok" and .[0].model == "grok-4.6" and .[0].rc == 7' \
    "$GL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  failed grok rc leaves .last empty and records failure without fallback"; pass=$((pass+1))
else
  echo "  FAIL  failed grok dispatch must leave .last empty and record no fallback (rc=$gl_rc)"; fail=$((fail+1))
fi

rm -f "$GL/grok.json" "$GL/codex.json"
gl_out="$(grok_run --engine grok --lane explore --resume 2>&1)"; gl_rc=$?
if [ "$gl_rc" -eq 2 ] && [[ "$gl_out" == *"--resume"* ]] \
  && [ ! -e "$GL/grok.json" ] && [ ! -e "$GL/codex.json" ]; then
  echo "  PASS  explicit grok --resume is refused before dispatch with exit 2"; pass=$((pass+1))
else
  echo "  FAIL  grok --resume must be refused (rc=$gl_rc)"; fail=$((fail+1))
fi

# review runs grok, not codex, in a box holding exactly plan.md and changes.diff
rm -f "$GL/grok.json" "$GL/codex.json" "$GL/ls.txt"
printf 'review change\n' > "$GL/repo/change.txt"
gl_out="$(grok_run --engine grok --lane review --plan "$GL/repo/tracked" 2>"$GL/stderr")"; gl_rc=$?
if [ "$gl_rc" -eq 0 ] && [ ! -e "$GL/codex.json" ] && [ -e "$GL/grok.json" ] \
  && [ "$(sort "$GL/ls.txt" 2>/dev/null | paste -sd, -)" = "changes.diff,plan.md" ] \
  && jq -e '.argv[(.argv | index("--disallowed-tools")) + 1] == "write,search_replace"
    and (.argv | index("--permission-mode")) == null
    and .argv[(.argv | index("--model")) + 1] == "grok-4.6"
    and .argv[(.argv | index("--reasoning-effort")) + 1] == "high"
    and .argv[(.argv | index("--output-format")) + 1] == "plain"
    and (.argv | index("--cwd")) != null
    and (.argv | index("--no-subagents")) != null
    and .argv[0] == "-p" and (.argv[1] | contains("adversarial reviewer"))
    and .stdin == "/dev/null"' "$GL/grok.json" >/dev/null \
  && ! grep -q 'fast_mode=' "$GL/stderr"; then
  echo "  PASS  --engine grok --lane review runs grok in an isolated box, no fast_mode receipt"; pass=$((pass+1))
else
  echo "  FAIL  grok review must run grok, not codex, in a two-file box (rc=$gl_rc)"; fail=$((fail+1))
fi
# F3: the review-lane grok fork publishes .last/.diff and removes the box on every path
GL_RTMP="$GL/rtmp"; rm -rf "$GL_RTMP"; mkdir -p "$GL_RTMP"

rm -f "$GL/grok.json"
TMPDIR="$GL_RTMP" grok_run --engine grok --lane review --plan "$GL/repo/tracked" >/dev/null 2>&1; gl_rc=$?
gl_run="$(jq -r 'select(.event == "start" and .lane == "review") | .run' "$GL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$gl_rc" -eq 0 ] && [ "$(cat "$GL/state/$gl_run.last" 2>/dev/null)" = 'grok result' ] \
  && grep -q 'review change' "$GL/state/$gl_run.diff" 2>/dev/null && [ -z "$(ls -A "$GL_RTMP")" ] \
  && jq -e '.argv[(.argv | index("--model")) + 1] == "grok-4.6"
    and .argv[(.argv | index("--reasoning-effort")) + 1] == "high"
    and (.argv | index("--no-subagents")) != null
    and .stdin == "/dev/null"' "$GL/grok.json" >/dev/null; then
  echo "  PASS  successful grok review publishes .last, copies .diff, and removes the box"; pass=$((pass+1))
else
  echo "  FAIL  successful grok review must publish .last/.diff and remove the box (rc=$gl_rc)"; fail=$((fail+1))
fi

rm -f "$GL/grok.json"
GROK_TEST_RC=9 TMPDIR="$GL_RTMP" grok_run --engine grok --lane review --plan "$GL/repo/tracked" >/dev/null 2>&1; gl_rc=$?
gl_run="$(jq -r 'select(.event == "start" and .lane == "review") | .run' "$GL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$gl_rc" -eq 9 ] && [ -f "$GL/state/$gl_run.last" ] && [ ! -s "$GL/state/$gl_run.last" ] \
  && grep -q 'review change' "$GL/state/$gl_run.diff" 2>/dev/null && [ -z "$(ls -A "$GL_RTMP")" ] \
  && jq -e '.argv[(.argv | index("--model")) + 1] == "grok-4.6"
    and .argv[(.argv | index("--reasoning-effort")) + 1] == "high"
    and (.argv | index("--no-subagents")) != null
    and .stdin == "/dev/null"' "$GL/grok.json" >/dev/null; then
  echo "  PASS  failed grok review rc leaves .last empty, still copies .diff, and removes the box"; pass=$((pass+1))
else
  echo "  FAIL  failed grok review must leave .last empty and still clean up (rc=$gl_rc)"; fail=$((fail+1))
fi

# resolve_grok_effort fails before run_attempt on this path, so no "start"
# event is ever written; the previous test's run would still be the newest
# one in dispatches.jsonl. Identify THIS invocation's run by snapshotting the
# state dir before the call and taking the *-review.last file that's new.
rm -f "$GL/grok.json"
gl_before="$(ls "$GL/state"/*-review.last 2>/dev/null | sort)"
gl_out="$(TMPDIR="$GL_RTMP" grok_run --engine grok --lane review --plan "$GL/repo/tracked" --effort bogus 2>&1)"; gl_rc=$?
gl_last_file="$(comm -13 <(printf '%s\n' "$gl_before") <(ls "$GL/state"/*-review.last 2>/dev/null | sort))"
gl_diff_file="${gl_last_file%.last}.diff"
if [ "$gl_rc" -eq 2 ] && [[ "$gl_out" == *"xhigh"*"high"*"medium"*"low"* ]] && [ ! -e "$GL/grok.json" ] \
  && [ -n "$gl_last_file" ] && [ -f "$gl_last_file" ] && [ ! -s "$gl_last_file" ] \
  && grep -q 'review change' "$gl_diff_file" 2>/dev/null && [ -z "$(ls -A "$GL_RTMP")" ]; then
  echo "  PASS  invalid grok --effort on review exits 2 without spawning grok and cleans up the box"; pass=$((pass+1))
else
  echo "  FAIL  invalid grok --effort on review must be refused before dispatch (rc=$gl_rc)"; fail=$((fail+1))
fi
rm -rf "$GL_RTMP"
rm -f "$GL/repo/change.txt"

# same shape as the claude preference test above: a grok preference follows onto review too
rm -f "$GL/grok.json" "$GL/codex.json"
printf 'grok\n' > "$GL/repo/.charles/engine"
printf 'precedence change\n' > "$GL/repo/precedence.txt"
grok_run --lane review --plan "$GL/repo/tracked" >/dev/null 2>&1; gl_rc=$?
rm -f "$GL/repo/precedence.txt"
if [ "$gl_rc" -eq 0 ] && [ -e "$GL/grok.json" ] && [ ! -e "$GL/codex.json" ] \
  && jq -se 'map(select(.event == "end")) | last | .engine == "review" and .model == "grok-4.6"' \
    "$GL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  a project grok preference runs review on grok"; pass=$((pass+1))
else
  echo "  FAIL  a project grok preference must run review on grok (rc=$gl_rc)"; fail=$((fail+1))
fi
rm -f "$GL/repo/.charles/engine"

# R16: codex and grok dependencies are required only by the engine that needs them.
R16="$BOX/r16-deps"; mkdir -p "$R16/grok-only" "$R16/codex-only"
ln -s "$GL/bin/grok" "$R16/grok-only/grok"
R16_TOOLS="bash dirname readlink cat git jq grep sed date flock timeout head tail env mktemp mkdir mv sort ls
  awk basename kill ps rm cp setsid sleep touch tr realpath printf"
for t in $R16_TOOLS; do
  ln -s "$(command -v "$t")" "$R16/grok-only/$t" 2>/dev/null || true
done
ln -s "$(command -v codex 2>/dev/null || echo /bin/false)" "$R16/codex-only/codex" 2>/dev/null || true
for t in $R16_TOOLS; do
  ln -s "$(command -v "$t")" "$R16/codex-only/$t" 2>/dev/null || true
done

R16G="$R16/repo-grok-only"; make_unsourced_repo "$R16G"
r16_out="$(PATH="$R16/grok-only" CHARLES_STATE_DIR="$R16/state1" GROK_TEST_CAPTURE="$R16/g.json" \
  bash "$RUN_SH" --lane explore --engine grok --dir "$R16G" --timeout 10 "t" 2>&1)"; r16_rc=$?
if [ "$r16_rc" -eq 0 ] && [ -e "$R16/g.json" ]; then
  echo "  PASS  a grok-only PATH (no codex) still runs a grok dispatch"; pass=$((pass+1))
else
  echo "  FAIL  a grok dispatch must not require codex on PATH (rc=$r16_rc)"; fail=$((fail+1))
fi

r16_out="$(PATH="$R16/grok-only" CHARLES_STATE_DIR="$R16/state2" \
  bash "$RUN_SH" --lane explore --engine luna --dir "$R16G" --timeout 10 "t" 2>&1)"; r16_rc=$?
if [ "$r16_rc" -eq 127 ] && grep -q 'codex CLI not on PATH' <<<"$r16_out"; then
  echo "  PASS  a codex engine still requires codex on PATH even when grok is present"; pass=$((pass+1))
else
  echo "  FAIL  luna must still require codex on PATH (rc=$r16_rc)"; fail=$((fail+1))
fi

R16C="$R16/repo-codex-only"; make_unsourced_repo "$R16C"
r16_out="$(PATH="$R16/codex-only" CHARLES_STATE_DIR="$R16/state3" \
  bash "$RUN_SH" --lane explore --engine grok --dir "$R16C" --timeout 10 "t" 2>&1)"; r16_rc=$?
if [ "$r16_rc" -eq 127 ] && grep -q 'grok CLI not on PATH' <<<"$r16_out"; then
  echo "  PASS  a grok engine requires grok on PATH even when codex is present"; pass=$((pass+1))
else
  echo "  FAIL  grok must require grok on PATH (rc=$r16_rc)"; fail=$((fail+1))
fi

# F4: the review-lane command -v split is engine-keyed too, not just explore/implement
printf 'r16 review change\n' > "$R16G/r16-change.txt"
r16_out="$(PATH="$R16/grok-only" CHARLES_STATE_DIR="$R16/state4" GROK_TEST_CAPTURE="$R16/g-review.json" \
  bash "$RUN_SH" --lane review --engine grok --dir "$R16G" --plan "$R16G/tracked" --timeout 10 "t" 2>&1)"; r16_rc=$?
if [ "$r16_rc" -eq 0 ] && [ -e "$R16/g-review.json" ]; then
  echo "  PASS  a grok-only PATH (no codex) still runs a grok review"; pass=$((pass+1))
else
  echo "  FAIL  a grok review must not require codex on PATH (rc=$r16_rc)"; fail=$((fail+1))
fi

r16_out="$(PATH="$R16/grok-only" CHARLES_STATE_DIR="$R16/state5" \
  bash "$RUN_SH" --lane review --engine luna --dir "$R16G" --plan "$R16G/tracked" --timeout 10 "t" 2>&1)"; r16_rc=$?
if [ "$r16_rc" -eq 127 ] && grep -q 'codex CLI not on PATH' <<<"$r16_out"; then
  echo "  PASS  a codex-family review still requires codex on PATH even when grok is present"; pass=$((pass+1))
else
  echo "  FAIL  a codex-family review must still require codex on PATH (rc=$r16_rc)"; fail=$((fail+1))
fi
rm -f "$R16G/r16-change.txt"

# --- [omp-lane] omp lane contracts ---------------------------------------------------------
OL="$BOX/omp-lane"; mkdir -p "$OL/bin" "$OL/state"
make_unsourced_repo "$OL/repo"
touch "$OL/repo/.charles.toml"
cat > "$OL/bin/omp" <<'SH'
#!/usr/bin/env bash
jq -nc --arg cwd "$PWD" --arg stdin "$(readlink /proc/$$/fd/0)" \
 '{argv:$ARGS.positional,cwd:$cwd,stdin:$stdin}' \
  --args -- "$@" > "$OMP_TEST_CAPTURE"
# no default: a fork that drops --cwd must fail the exact-listing check, not
# silently pass because run_attempt happened to cd into the box.
ol_cwd_arg=""; ol_prev=""
for ol_a in "$@"; do
  [ "$ol_prev" = "--cwd" ] && ol_cwd_arg="$ol_a"
  ol_prev="$ol_a"
done
ls -A "$ol_cwd_arg" > "$OMP_TEST_LS" 2>/dev/null || true
printf 'omp result\n'
exit "${OMP_TEST_RC:-0}"
SH
cat > "$OL/bin/codex" <<'SH'
#!/usr/bin/env bash
jq -nc '$ARGS.positional' --args -- "$@" > "${OMP_TEST_CODEX:?}"
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then printf 'codex result\n' > "$2"; break; fi
  shift
done
SH
chmod +x "$OL/bin/omp" "$OL/bin/codex"
omp_run() {
  PATH="$OL/bin:$PATH" CHARLES_STATE_DIR="$OL/state" CHARLES_ENGINE="${OMP_TEST_ENGINE:-}" \
    OMP_TEST_CAPTURE="$OL/omp.json" OMP_TEST_CODEX="$OL/codex.json" OMP_TEST_LS="$OL/ls.txt" \
    bash "$RUN_SH" --dir "$OL/repo" --timeout 10 "$@" "omp task"
}

rm -f "$OL/omp.json"
omp_run --lane explore --engine omp >"$OL/stdout" 2>"$OL/stderr"; ol_rc=$?
if [ "$ol_rc" -eq 0 ] && [ ! -e "$OL/codex.json" ] && jq -e --arg dir "$OL/repo" '
    .argv[0] == "-p"
    and (.argv[1] | contains("omp task") and contains("Git is READ-ONLY")
      and contains("You ARE the worker lane") and contains("Do not dispatch another lane")
      and contains("invoke codex-run") and contains("spawn a subagent"))
    and .argv[(.argv | index("--model")) + 1] == "cursor/composer-2.5-fast"
    and .argv[(.argv | index("--thinking")) + 1] == "high"
    and .argv[(.argv | index("--cwd")) + 1] == $dir
    and (.argv | index("--no-session")) != null
    and (.argv | index("--no-skills")) != null
    and (.argv | index("--no-title")) != null
    and (.argv | index("--no-lsp")) != null
    and .argv[(.argv | index("--approval-mode")) + 1] == "yolo"
    and .argv[(.argv | index("--tools")) + 1] == "read,grep,glob,bash"
    and .stdin == "/dev/null"' "$OL/omp.json" >/dev/null; then
  echo "  PASS  omp explore builds --model/--thinking/--tools, and yolo"; pass=$((pass+1))
else
  echo "  FAIL  omp explore argv, posture, stdin, or env is wrong (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json"
omp_run --lane explore --engine omp --effort max >/dev/null 2>&1; ol_rc=$?
if [ "$ol_rc" -eq 0 ] && jq -e '.argv[(.argv | index("--thinking")) + 1] == "max"' "$OL/omp.json" >/dev/null; then
  echo "  PASS  omp explore defaults to high effort but an explicit --effort max still reaches omp"; pass=$((pass+1))
else
  echo "  FAIL  omp explore --effort max must pass through (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json"
omp_run --lane implement --engine omp --allow-main-tree >/dev/null 2>"$OL/stderr"; ol_rc=$?
if [ "$ol_rc" -eq 0 ] && jq -e '
    (.argv[1] | contains("Does this need to exist at all") and contains("Do NOT simplify away"))
    and .argv[(.argv | index("--model")) + 1] == "cursor/composer-2.5"
    and .argv[(.argv | index("--thinking")) + 1] == "max"
    and (.argv | index("--tools")) == null
    and (.argv | index("--no-lsp")) == null' "$OL/omp.json" >/dev/null; then
  echo "  PASS  omp implement defaults to cursor/composer-2.5, full tools, and carries the ladder"; pass=$((pass+1))
else
  echo "  FAIL  omp implement default model/tools/ladder is wrong (rc=$ol_rc)"; fail=$((fail+1))
fi

# omp:<provider>/<model> overrides the model for every lane; the '/' must
# never leak into a .end/.child filename.
rm -f "$OL/omp.json"
omp_run --lane explore --engine 'omp:openai-codex/gpt-5.7-nova' >/dev/null 2>&1; ol_rc=$?
if [ "$ol_rc" -eq 0 ] && jq -e '.argv[(.argv | index("--model")) + 1] == "openai-codex/gpt-5.7-nova"' "$OL/omp.json" >/dev/null \
  && jq -se 'map(select(.event == "end")) | last | .engine == "omp" and .model == "openai-codex/gpt-5.7-nova"' \
    "$OL/repo/.charles/dispatches.jsonl" >/dev/null \
  && [ -z "$(find "$OL/state" -maxdepth 1 -name '*openai-codex*' 2>/dev/null)" ]; then
  echo "  PASS  omp:<model> with a '/' overrides the model without leaking into a filename"; pass=$((pass+1))
else
  echo "  FAIL  omp:<model> override must set the model without stray files (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json"
omp_run --lane explore --engine omp >/dev/null 2>&1; ol_rc=$?
ol_run="$(jq -r 'select(.event == "start") | .run' "$OL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$ol_rc" -eq 0 ] && [ "$(cat "$OL/state/$ol_run.last" 2>/dev/null)" = 'omp result' ] \
  && jq -se 'map(select(.event == "end")) | last | .engine == "omp" and .model == "cursor/composer-2.5-fast" and .rc == 0' \
    "$OL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  successful omp rc=0 publishes .last and records engine/model"; pass=$((pass+1))
else
  echo "  FAIL  successful omp dispatch must publish .last and record omp/cursor/composer-2.5-fast (rc=$ol_rc)"; fail=$((fail+1))
fi

OMP_TEST_RC=7 omp_run --lane explore --engine omp >/dev/null 2>&1; ol_rc=$?
ol_run="$(jq -r 'select(.event == "start") | .run' "$OL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$ol_rc" -eq 7 ] && [ -f "$OL/state/$ol_run.last" ] && [ ! -s "$OL/state/$ol_run.last" ] \
  && jq -se --arg r "$ol_run" 'map(select(.event == "end" and .run == $r)) |
    length == 1 and .[0].engine == "omp" and .[0].model == "cursor/composer-2.5-fast" and .[0].rc == 7' \
    "$OL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  failed omp rc leaves .last empty and records failure without fallback"; pass=$((pass+1))
else
  echo "  FAIL  failed omp dispatch must leave .last empty and record no fallback (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json" "$OL/codex.json"
ol_out="$(omp_run --engine omp --lane explore --resume 2>&1)"; ol_rc=$?
if [ "$ol_rc" -eq 2 ] && [[ "$ol_out" == *"--resume"* ]] \
  && [ ! -e "$OL/omp.json" ] && [ ! -e "$OL/codex.json" ]; then
  echo "  PASS  explicit omp --resume is refused before dispatch with exit 2"; pass=$((pass+1))
else
  echo "  FAIL  omp --resume must be refused (rc=$ol_rc)"; fail=$((fail+1))
fi

# empty "omp:" is an unknown engine, from a flag or from a preference file
rm -f "$OL/omp.json"
ol_out="$(omp_run --lane explore --engine 'omp:' 2>&1)"; ol_rc=$?
if [ "$ol_rc" -eq 2 ] && [[ "$ol_out" == *"omp"* ]] && [ ! -e "$OL/omp.json" ]; then
  echo "  PASS  empty --engine omp: is rejected before dispatch"; pass=$((pass+1))
else
  echo "  FAIL  empty --engine omp: must be rejected with exit 2 naming omp (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json"
printf 'omp:\n' > "$OL/repo/.charles/engine"
ol_out="$(omp_run --lane explore 2>&1)"; ol_rc=$?
rm -f "$OL/repo/.charles/engine"
if [ "$ol_rc" -eq 2 ] && [[ "$ol_out" == *"omp"* ]] && [ ! -e "$OL/omp.json" ]; then
  echo "  PASS  an empty 'omp:' project preference is rejected before dispatch"; pass=$((pass+1))
else
  echo "  FAIL  an empty 'omp:' project preference must be rejected with exit 2 naming omp (rc=$ol_rc)"; fail=$((fail+1))
fi

# review runs omp, not codex, in a box holding exactly plan.md and changes.diff,
# with the read-only --tools list (R2)
rm -f "$OL/omp.json" "$OL/codex.json" "$OL/ls.txt"
printf 'review change\n' > "$OL/repo/change.txt"
ol_out="$(omp_run --engine omp --lane review --plan "$OL/repo/tracked" 2>"$OL/stderr")"; ol_rc=$?
if [ "$ol_rc" -eq 0 ] && [ ! -e "$OL/codex.json" ] && [ -e "$OL/omp.json" ] \
  && [ "$(sort "$OL/ls.txt" 2>/dev/null | paste -sd, -)" = "changes.diff,plan.md" ] \
  && jq -e '.argv[(.argv | index("--model")) + 1] == "openai-codex/gpt-6.1-sol"
    and .argv[(.argv | index("--thinking")) + 1] == "medium"
    and .argv[(.argv | index("--tools")) + 1] == "read,grep,glob"
    and .argv[(.argv | index("--approval-mode")) + 1] == "yolo"
    and (.argv | index("--no-lsp")) != null
    and (.argv | index("--cwd")) != null
    and (.argv | index("--no-session")) != null
    and (.argv | index("--no-skills")) != null
    and .argv[0] == "-p" and (.argv[1] | contains("adversarial reviewer"))
    and .stdin == "/dev/null"' "$OL/omp.json" >/dev/null; then
  echo "  PASS  --engine omp --lane review runs omp in an isolated box with read,grep,glob tools, defaulting sol to medium effort"; pass=$((pass+1))
else
  echo "  FAIL  omp review must run omp, not codex, in a two-file box and default sol to medium effort (rc=$ol_rc)"; fail=$((fail+1))
fi

OL_RTMP="$OL/rtmp"; rm -rf "$OL_RTMP"; mkdir -p "$OL_RTMP"

rm -f "$OL/omp.json"
TMPDIR="$OL_RTMP" omp_run --engine omp --lane review --plan "$OL/repo/tracked" >/dev/null 2>&1; ol_rc=$?
ol_run="$(jq -r 'select(.event == "start" and .lane == "review") | .run' "$OL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$ol_rc" -eq 0 ] && [ "$(cat "$OL/state/$ol_run.last" 2>/dev/null)" = 'omp result' ] \
  && grep -q 'review change' "$OL/state/$ol_run.diff" 2>/dev/null && [ -z "$(ls -A "$OL_RTMP")" ]; then
  echo "  PASS  successful omp review publishes .last, copies .diff, and removes the box"; pass=$((pass+1))
else
  echo "  FAIL  successful omp review must publish .last/.diff and remove the box (rc=$ol_rc)"; fail=$((fail+1))
fi

rm -f "$OL/omp.json"
OMP_TEST_RC=9 TMPDIR="$OL_RTMP" omp_run --engine omp --lane review --plan "$OL/repo/tracked" >/dev/null 2>&1; ol_rc=$?
ol_run="$(jq -r 'select(.event == "start" and .lane == "review") | .run' "$OL/repo/.charles/dispatches.jsonl" | tail -1)"
if [ "$ol_rc" -eq 9 ] && [ -f "$OL/state/$ol_run.last" ] && [ ! -s "$OL/state/$ol_run.last" ] \
  && grep -q 'review change' "$OL/state/$ol_run.diff" 2>/dev/null && [ -z "$(ls -A "$OL_RTMP")" ]; then
  echo "  PASS  failed omp review rc leaves .last empty, still copies .diff, and removes the box"; pass=$((pass+1))
else
  echo "  FAIL  failed omp review must leave .last empty and still clean up (rc=$ol_rc)"; fail=$((fail+1))
fi
rm -rf "$OL_RTMP"
rm -f "$OL/repo/change.txt"

# a project omp preference follows onto review too, same shape as grok's
rm -f "$OL/omp.json" "$OL/codex.json"
printf 'omp\n' > "$OL/repo/.charles/engine"
printf 'precedence change\n' > "$OL/repo/precedence.txt"
omp_run --lane review --plan "$OL/repo/tracked" >/dev/null 2>&1; ol_rc=$?
rm -f "$OL/repo/precedence.txt"
if [ "$ol_rc" -eq 0 ] && [ -e "$OL/omp.json" ] && [ ! -e "$OL/codex.json" ] \
  && jq -se 'map(select(.event == "end")) | last | .engine == "review" and .model == "openai-codex/gpt-6.1-sol"' \
    "$OL/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  a project omp preference runs review on omp"; pass=$((pass+1))
else
  echo "  FAIL  a project omp preference must run review on omp (rc=$ol_rc)"; fail=$((fail+1))
fi
rm -f "$OL/repo/.charles/engine"

# a project 'omp:<provider>/<model>' preference (not the --engine flag) also
# governs review, and the '/' still never leaks into a filename (R3/R6)
rm -f "$OL/omp.json" "$OL/codex.json"
printf 'omp:openai-codex/gpt-5.7-nova\n' > "$OL/repo/.charles/engine"
printf 'slash preference change\n' > "$OL/repo/slash-precedence.txt"
omp_run --lane review --plan "$OL/repo/tracked" >/dev/null 2>&1; ol_rc=$?
rm -f "$OL/repo/slash-precedence.txt"
if [ "$ol_rc" -eq 0 ] && [ -e "$OL/omp.json" ] && [ ! -e "$OL/codex.json" ] \
  && jq -e '.argv[(.argv | index("--model")) + 1] == "openai-codex/gpt-5.7-nova"' "$OL/omp.json" >/dev/null \
  && jq -se 'map(select(.event == "end")) | last | .engine == "review" and .model == "openai-codex/gpt-5.7-nova"' \
    "$OL/repo/.charles/dispatches.jsonl" >/dev/null \
  && [ -z "$(find "$OL/state" -maxdepth 1 -name '*openai-codex*' 2>/dev/null)" ]; then
  echo "  PASS  a project 'omp:<model>' preference with a '/' runs review on that model without stray files"; pass=$((pass+1))
else
  echo "  FAIL  a project 'omp:<model>' preference must run review on that model without stray files (rc=$ol_rc)"; fail=$((fail+1))
fi
rm -f "$OL/repo/.charles/engine"

# an omp-only PATH (no codex, no grok) still runs, and other engines still
# require their own CLI even when omp is present (R16, engine-keyed)
ROMP="$BOX/romp-deps"; mkdir -p "$ROMP/omp-only"
ln -s "$OL/bin/omp" "$ROMP/omp-only/omp"
ROMP_TOOLS="bash dirname readlink cat git jq grep sed date flock timeout head tail env mktemp mkdir mv sort ls
  awk basename kill ps rm cp setsid sleep touch tr realpath printf"
for t in $ROMP_TOOLS; do
  ln -s "$(command -v "$t")" "$ROMP/omp-only/$t" 2>/dev/null || true
done
ROMPG="$ROMP/repo-omp-only"; make_unsourced_repo "$ROMPG"
romp_out="$(PATH="$ROMP/omp-only" CHARLES_STATE_DIR="$ROMP/state1" OMP_TEST_CAPTURE="$ROMP/o.json" \
  bash "$RUN_SH" --lane explore --engine omp --dir "$ROMPG" --timeout 10 "t" 2>&1)"; romp_rc=$?
if [ "$romp_rc" -eq 0 ] && [ -e "$ROMP/o.json" ]; then
  echo "  PASS  an omp-only PATH (no codex, no grok) still runs an omp dispatch"; pass=$((pass+1))
else
  echo "  FAIL  an omp dispatch must not require codex or grok on PATH (rc=$romp_rc)"; fail=$((fail+1))
fi

romp_out="$(PATH="$ROMP/omp-only" CHARLES_STATE_DIR="$ROMP/state2" \
  bash "$RUN_SH" --lane explore --engine grok --dir "$ROMPG" --timeout 10 "t" 2>&1)"; romp_rc=$?
if [ "$romp_rc" -eq 127 ] && grep -q 'grok CLI not on PATH' <<<"$romp_out"; then
  echo "  PASS  a grok engine still requires grok on PATH even when omp is present"; pass=$((pass+1))
else
  echo "  FAIL  grok must still require grok on PATH when omp is present (rc=$romp_rc)"; fail=$((fail+1))
fi

R16CX="$BOX/r16cx-deps"; mkdir -p "$R16CX/codex-only"
ln -s "$(command -v codex 2>/dev/null || echo /bin/false)" "$R16CX/codex-only/codex" 2>/dev/null || true
for t in $ROMP_TOOLS; do
  ln -s "$(command -v "$t")" "$R16CX/codex-only/$t" 2>/dev/null || true
done
R16CXG="$R16CX/repo"; make_unsourced_repo "$R16CXG"
r16cx_out="$(PATH="$R16CX/codex-only" CHARLES_STATE_DIR="$R16CX/state" \
  bash "$RUN_SH" --lane explore --engine omp --dir "$R16CXG" --timeout 10 "t" 2>&1)"; r16cx_rc=$?
if [ "$r16cx_rc" -eq 127 ] && grep -q 'omp CLI not on PATH' <<<"$r16cx_out"; then
  echo "  PASS  an omp engine requires omp on PATH even when codex is present"; pass=$((pass+1))
else
  echo "  FAIL  omp must require omp on PATH (rc=$r16cx_rc)"; fail=$((fail+1))
fi

# --- [lane-kill: omp-lane] timeouts, killed wrappers, late receipts, watchdogs
# R1: a real timeout is not rescued, but an engine that merely returns 124 is.
R1="$BOX/r1-fallback"; mkdir -p "$R1/bin" "$R1/home/.claude/skills/codex-deepseek/scripts"
printf '#!/usr/bin/env bash\ncase "${CHARLES_R1_MODE:-}" in\n  deadline) sleep 2 ;;\n  early124) exit 124 ;;\n  failure) exit 1 ;;\nesac\n' > "$R1/bin/codex"
chmod +x "$R1/bin/codex"
printf '#!/usr/bin/env bash\n: > "${CHARLES_R1_DEEPSEEK_RAN:?}"\nprintf "grok result\\n"\n' > "$R1/bin/grok"
chmod +x "$R1/bin/grok"

R1D="$R1/deadline"; mkdir -p "$R1D/repo"
r1_dead_out="$(HOME="$R1/home" CHARLES_R1_MODE=deadline CHARLES_R1_DEEPSEEK_RAN="$R1D/deepseek-ran" \
  CHARLES_STATE_DIR="$R1D/state" PATH="$R1/bin:$PATH" \
  bash "$RUN_SH" --lane explore --dir "$R1D/repo" --timeout 1 "deadline" 2>&1)"; r1_dead_rc=$?
r1_dead_ends="$(jq -r 'select(.event == "end") | .engine' "$R1D/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
if [ "$r1_dead_rc" -eq 124 ] && grep -qF 'fallback was skipped because the task timed out' <<<"$r1_dead_out" \
  && [ ! -e "$R1D/deepseek-ran" ] && [ "$r1_dead_ends" -eq 1 ]; then
  echo "  PASS  rc=124 at the timeout deadline skips the grok fallback"; pass=$((pass+1))
else
  echo "  FAIL  rc=124 at the timeout deadline must skip fallback (rc=$r1_dead_rc, ends=$r1_dead_ends)"; fail=$((fail+1))
fi

R1F="$R1/failure"; mkdir -p "$R1F/repo"
r1_fail_out="$(HOME="$R1/home" CHARLES_R1_MODE=failure CHARLES_R1_DEEPSEEK_RAN="$R1F/deepseek-ran" \
  CHARLES_STATE_DIR="$R1F/state" PATH="$R1/bin:$PATH" \
  bash "$RUN_SH" --lane explore --dir "$R1F/repo" --timeout 1 "failure" 2>&1)"; r1_fail_rc=$?
r1_fail_ends="$(jq -r 'select(.event == "end") | .engine' "$R1F/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
if [ "$r1_fail_rc" -eq 0 ] && [ -e "$R1F/deepseek-ran" ] && [ "$r1_fail_ends" -eq 2 ]; then
  echo "  PASS  rc=1 still falls back to grok"; pass=$((pass+1))
else
  echo "  FAIL  rc=1 must still fall back to grok (rc=$r1_fail_rc, ends=$r1_fail_ends)"; fail=$((fail+1))
fi

R1E="$R1/early-124"; mkdir -p "$R1E/repo"
r1_early_out="$(HOME="$R1/home" CHARLES_R1_MODE=early124 CHARLES_R1_DEEPSEEK_RAN="$R1E/deepseek-ran" \
  CHARLES_STATE_DIR="$R1E/state" PATH="$R1/bin:$PATH" \
  bash "$RUN_SH" --lane explore --dir "$R1E/repo" --timeout 1 "early 124" 2>&1)"; r1_early_rc=$?
if [ "$r1_early_rc" -eq 0 ] && [ -e "$R1E/deepseek-ran" ]; then
  echo "  PASS  early rc=124 still falls back to grok"; pass=$((pass+1))
else
  echo "  FAIL  early rc=124 must still fall back to grok (rc=$r1_early_rc)"; fail=$((fail+1))
fi

# R2: kill a live wrapper and prove its detached child group and receipt finish.
R2="$BOX/r2-watchdog"; mkdir -p "$R2/bin" "$R2/repo"
printf '%s\n' '#!/usr/bin/env bash' \
  'trap "" TERM INT HUP' \
  'printf "%s\n" "$$" > "$CHARLES_R2_READY"' \
  'while :; do sleep 1; done' > "$R2/bin/codex"
chmod +x "$R2/bin/codex"
( CHARLES_STATE_DIR="$R2/state" CHARLES_R2_READY="$R2/ready" PATH="$R2/bin:$PATH" \
  exec bash "$RUN_SH" --lane explore --dir "$R2/repo" --no-fallback --timeout 30 "watchdog" ) \
  >"$R2/wrapper.out" 2>&1 &
r2_wrapper_pid=$!
r2_run=""
for _ in $(seq 1 100); do
  r2_run="$(jq -r 'select(.event == "start") | .run' "$R2/repo/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
  [ -n "$r2_run" ] && [ -s "$R2/ready" ] && break
  sleep 0.05
done
r2_fake_pid="$(cat "$R2/ready" 2>/dev/null || true)"
r2_pgid="$(ps -o pgid= -p "$r2_fake_pid" 2>/dev/null | tr -d '[:space:]')"
r2_watchdog_pid=""
r2_watchdog_cmd=""
if [[ "$r2_wrapper_pid" =~ ^[0-9]+$ ]] && [ -n "$r2_run" ]; then
  for _ in $(seq 1 100); do
    for r2_proc in /proc/[0-9]*; do
      r2_pid="${r2_proc##*/}"
      [ "$r2_pid" = "$r2_wrapper_pid" ] && continue
      r2_env="$(tr '\0' '\n' < "$r2_proc/environ" 2>/dev/null || true)"
      if grep -qF "CHARLES_WATCHDOG_RUN=$r2_run" <<<"$r2_env"; then
        r2_watchdog_pid="$r2_pid"
        r2_watchdog_cmd="$(tr '\0' ' ' < "$r2_proc/cmdline" 2>/dev/null || true)"
        break 2
      fi
    done
    sleep 0.05
  done
fi
r2_cmdline_ok=0
[ -n "$r2_watchdog_pid" ] && ! grep -qF "$r2_run" <<<"$r2_watchdog_cmd" && r2_cmdline_ok=1
if [[ "$r2_wrapper_pid" =~ ^[0-9]+$ ]]; then kill -KILL "$r2_wrapper_pid" 2>/dev/null || true; fi
wait "$r2_wrapper_pid" 2>/dev/null || true
r2_group_dead=0
r2_receipt_ready=0
for _ in $(seq 1 150); do
  [ -n "$r2_pgid" ] && ! kill -0 -- "-$r2_pgid" 2>/dev/null && r2_group_dead=1
  if [ -n "$r2_run" ] && [ -f "$R2/state/$r2_run.done" ] \
    && jq -e --arg r "$r2_run" 'select(.event == "end" and .run == $r and .rc == 143 and .wrapper_death == true)' \
      "$R2/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
    r2_receipt_ready=1
  fi
  [ "$r2_group_dead" -eq 1 ] && [ "$r2_receipt_ready" -eq 1 ] && break
  sleep 0.1
done
r2_end_count="$(jq -r --arg r "$r2_run" 'select(.event == "end" and .run == $r) | .run' \
  "$R2/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
r2_identity_omitted=0
if jq -e --arg r "$r2_run" \
  'select(.event == "end" and .run == $r and .wrapper_death == true
    and (has("flow_run_id") | not) and (has("spec_path") | not))' \
  "$R2/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  r2_identity_omitted=1
fi
r2_status_out="$(CHARLES_STATE_DIR="$R2/state" bash "$LS" --dir "$R2/repo" "$r2_run" 2>&1)"; r2_status_rc=$?
if [ "$r2_group_dead" -eq 1 ] && [ "$r2_receipt_ready" -eq 1 ] && [ "$r2_end_count" -eq 1 ] \
  && [ "$r2_identity_omitted" -eq 1 ] \
  && [ "$(cat "$R2/state/$r2_run.done" 2>/dev/null)" = 143 ] \
  && [ "$r2_status_rc" -eq 2 ] && grep -qF "DEAD: $r2_run" <<<"$r2_status_out" \
  && ! grep -qF "RUNNING: $r2_run" <<<"$r2_status_out"; then
  echo "  PASS  SIGKILLed wrapper leaves no child group and completes one end marker"; pass=$((pass+1))
else
  echo "  FAIL  SIGKILLed wrapper must clean its child group and receipt (group=$r2_group_dead, receipt=$r2_receipt_ready, identity_omitted=$r2_identity_omitted, ends=$r2_end_count, status=$r2_status_rc)"; fail=$((fail+1))
fi
if [ "$r2_cmdline_ok" -eq 1 ]; then
  echo "  PASS  watchdog is detached and its command line omits the run id"; pass=$((pass+1))
else
  echo "  FAIL  watchdog must be detached and omit the run id from its command line"; fail=$((fail+1))
fi

# R2I: kill a live wrapper with flow identity and prove the watchdog preserves it.
R2I="$BOX/r2i-watchdog-identity"; mkdir -p "$R2I/bin" "$R2I/repo/docs/specs"
printf '%s\n' '#!/usr/bin/env bash' \
  'trap "" TERM INT HUP' \
  'printf "%s\n" "$$" > "$CHARLES_R2I_READY"' \
  'while :; do sleep 1; done' > "$R2I/bin/codex"
chmod +x "$R2I/bin/codex"
( cd "$R2I/repo" && git init -q )
printf 'green = "true"\n' > "$R2I/repo/.charles.toml"
r2i_spec_path="$R2I/repo/docs/specs/identity.md"
printf '%s\n' '# Plan' '' '- [ ] **R1. watchdog identity**' '' '## Grill verdict' '' '- Rounds: 1' \
  > "$r2i_spec_path"
r2i_flow_run_id="$(bash "$RS" init "$R2I/repo" polish "watchdog identity" --spec docs/specs/identity.md 2>/dev/null)"
( \
  CHARLES_STATE_DIR="$R2I/state" CHARLES_R2I_READY="$R2I/ready" PATH="$R2I/bin:$PATH" \
  exec bash "$RUN_SH" --lane explore --dir "$R2I/repo" --no-fallback --timeout 30 "watchdog identity" ) \
  >"$R2I/wrapper.out" 2>&1 &
r2i_wrapper_pid=$!
r2i_run=""
for _ in $(seq 1 100); do
  r2i_run="$(jq -r 'select(.event == "start") | .run' "$R2I/repo/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
  [ -n "$r2i_run" ] && [ -s "$R2I/ready" ] && break
  sleep 0.05
done
r2i_watchdog_pid=""
if [[ "$r2i_wrapper_pid" =~ ^[0-9]+$ ]] && [ -n "$r2i_run" ]; then
  for _ in $(seq 1 100); do
    for r2i_proc in /proc/[0-9]*; do
      r2i_pid="$(basename "$r2i_proc")"
      [ "$r2i_pid" = "$r2i_wrapper_pid" ] && continue
      r2i_env="$(tr '\0' '\n' < "$r2i_proc/environ" 2>/dev/null || true)"
      if grep -qF "CHARLES_WATCHDOG_RUN=$r2i_run" <<<"$r2i_env"; then
        r2i_watchdog_pid="$r2i_pid"
        break 2
      fi
    done
    sleep 0.05
  done
fi
if [[ "$r2i_wrapper_pid" =~ ^[0-9]+$ ]]; then
  kill -KILL "$r2i_wrapper_pid" 2>/dev/null || true
  for _ in $(seq 1 100); do
    kill -0 "$r2i_wrapper_pid" 2>/dev/null || break
    sleep 0.05
  done
  wait "$r2i_wrapper_pid" 2>/dev/null || true
fi
r2i_identity_ok=0
for _ in $(seq 1 150); do
  if [ -n "$r2i_run" ] && jq -e --arg r "$r2i_run" \
    --arg f "$r2i_flow_run_id" --arg s "$r2i_spec_path" \
    'select(.event == "end" and .run == $r and .wrapper_death == true
      and .flow_run_id == $f and .spec_path == $s)' \
    "$R2I/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
    r2i_identity_ok=1
    break
  fi
  sleep 0.1
done
if [ -n "$r2i_watchdog_pid" ] && [ "$r2i_identity_ok" -eq 1 ]; then
  echo "  PASS  watchdog wrapper-death receipt preserves flow_run_id and spec_path"; pass=$((pass+1))
else
  echo "  FAIL  watchdog wrapper-death receipt must preserve identity (watchdog=$r2i_watchdog_pid, identity=$r2i_identity_ok)"; fail=$((fail+1))
fi

# R3: a real TERM reaches the wrapper and leaves its own terminal receipt.
R3="$BOX/r3-term-handler"; mkdir -p "$R3/bin" "$R3/repo"
printf '%s\n' '#!/usr/bin/env bash' \
  'trap "exit 0" TERM INT HUP' \
  'printf "%s\n" "$$" > "$CHARLES_R3_READY"' \
  'while :; do sleep 1; done' > "$R3/bin/codex"
chmod +x "$R3/bin/codex"
( CHARLES_STATE_DIR="$R3/state" CHARLES_R3_READY="$R3/ready" PATH="$R3/bin:$PATH" \
  exec bash "$RUN_SH" --lane explore --dir "$R3/repo" --no-fallback --timeout 30 "term handler" ) \
  >"$R3/wrapper.out" 2>&1 &
r3_wrapper_pid=$!
r3_run=""
for _ in $(seq 1 100); do
  r3_run="$(jq -r 'select(.event == "start") | .run' "$R3/repo/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
  [ -n "$r3_run" ] && [ -s "$R3/ready" ] && break
  sleep 0.05
done
r3_fake_pid="$(cat "$R3/ready" 2>/dev/null || true)"
r3_pgid="$(ps -o pgid= -p "$r3_fake_pid" 2>/dev/null | tr -d '[:space:]')"
r3_watchdog_pid=""
if [[ "$r3_wrapper_pid" =~ ^[0-9]+$ ]] && [ -n "$r3_run" ]; then
  for _ in $(seq 1 100); do
    for r3_proc in /proc/[0-9]*; do
      r3_pid="${r3_proc##*/}"
      [ "$r3_pid" = "$r3_wrapper_pid" ] && continue
      r3_env="$(tr '\0' '\n' < "$r3_proc/environ" 2>/dev/null || true)"
      if grep -qF "CHARLES_WATCHDOG_RUN=$r3_run" <<<"$r3_env"; then
        r3_watchdog_pid="$r3_pid"
        break 2
      fi
    done
    sleep 0.05
  done
fi
r3_watchdog_killed=0
if [[ "$r3_watchdog_pid" =~ ^[1-9][0-9]*$ ]] && [ "$r3_watchdog_pid" -gt 1 ]; then
  kill -KILL "$r3_watchdog_pid" 2>/dev/null || true
  r3_watchdog_killed=1
fi
r3_term_sent=0
if [[ "$r3_wrapper_pid" =~ ^[1-9][0-9]*$ ]]; then
  kill -TERM "$r3_wrapper_pid" 2>/dev/null && r3_term_sent=1
fi
r3_wrapper_gone=0
for _ in $(seq 1 100); do
  if ! kill -0 "$r3_wrapper_pid" 2>/dev/null; then r3_wrapper_gone=1; break; fi
  sleep 0.05
done
if [ "$r3_wrapper_gone" -eq 0 ] && [[ "$r3_wrapper_pid" =~ ^[1-9][0-9]*$ ]]; then
  kill -KILL "$r3_wrapper_pid" 2>/dev/null || true
fi
wait "$r3_wrapper_pid" 2>/dev/null || true
r3_done_seen=0
r3_end_count=0
r3_nonzero_end=0
for _ in $(seq 1 100); do
  [ -e "$R3/state/$r3_run.done" ] && r3_done_seen=1
  r3_end_count="$(jq -r --arg r "$r3_run" 'select(.event == "end" and .run == $r) | .run' \
    "$R3/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
  if jq -e --arg r "$r3_run" \
      'select(.event == "end" and .run == $r and (.rc | type) == "number" and .rc != 0)' \
      "$R3/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
    r3_nonzero_end=1
  fi
  [ "$r3_done_seen" -eq 1 ] && [ "$r3_end_count" -eq 1 ] && [ "$r3_nonzero_end" -eq 1 ] && break
  sleep 0.05
done
r3_self_pgid="$(ps -o pgid= -p $$ 2>/dev/null | tr -d '[:space:]')"
if [[ "$r3_pgid" =~ ^[1-9][0-9]*$ ]] && [ "$r3_pgid" -gt 1 ] && [ "$r3_pgid" != "$r3_self_pgid" ]; then
  kill -KILL -- "-$r3_pgid" 2>/dev/null || true
fi
if [ "$r3_term_sent" -eq 1 ] && [ "$r3_wrapper_gone" -eq 1 ] \
  && [ "$r3_watchdog_killed" -eq 1 ] && [ "$r3_done_seen" -eq 1 ] \
  && [ "$r3_end_count" -eq 1 ] && [ "$r3_nonzero_end" -eq 1 ]; then
  echo "  PASS  real SIGTERM leaves one non-zero end record and .done"; pass=$((pass+1))
else
  echo "  FAIL  real SIGTERM must leave one non-zero end record and .done (sent=$r3_term_sent, gone=$r3_wrapper_gone, watchdog=$r3_watchdog_killed, done=$r3_done_seen, ends=$r3_end_count, nonzero=$r3_nonzero_end)"; fail=$((fail+1))
fi

# R3 second half: cleanup waits for a late terminal receipt and retains a
# worktree when no terminal receipt can ever arrive. Replace both dispatcher
# calls in a temporary copy so this uses stub children, not a real Codex lane.
R3P="$BOX/r3-parallel-cleanup"; mkdir -p "$R3P/bin"
PARALLEL_SCRIPTS="$(cd -- "$(dirname -- "$PARALLEL")" && pwd -P)"
cp "$PARALLEL" "$R3P/parallel-chunks.sh"
sed -i \
  -e "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$PARALLEL_SCRIPTS\"|" \
  -e 's|"\$SCRIPTS/codex-run\.sh"|"\$CHARLES_TEST_CHILD"|g' \
  "$R3P/parallel-chunks.sh"

parallel_fixture "$R3P/late-repo" "$R3P/late-alpha" true
git -C "$R3P/late-repo" worktree add -q "$R3P/late-beta" HEAD
parallel_fixture "$R3P/expiry-repo" "$R3P/expiry-alpha" true
git -C "$R3P/expiry-repo" worktree add -q "$R3P/expiry-beta" HEAD
printf '[{"name":"alpha","files":["alpha"],"task":"late"},{"name":"beta","files":["beta"],"task":"fast"}]\n' \
  > "$R3P/late.chunks.json"
printf '[{"name":"alpha","files":["alpha"],"task":"never"},{"name":"beta","files":["beta"],"task":"fast"}]\n' \
  > "$R3P/expiry.chunks.json"
cat > "$R3P/bin/treehouse" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  get)
    case "\${PWD##*/}:\${4:-}" in
      late-repo:chunk-alpha) printf '%s\n' "$R3P/late-alpha" ;;
      late-repo:chunk-beta) printf '%s\n' "$R3P/late-beta" ;;
      expiry-repo:chunk-alpha) printf '%s\n' "$R3P/expiry-alpha" ;;
      expiry-repo:chunk-beta) printf '%s\n' "$R3P/expiry-beta" ;;
      *) exit 1 ;;
    esac
    ;;
  return)
    path="\${2:-}"
    printf '%s\n' "\$path" >> "\${CHARLES_RETURN_RECORD:?}"
    [ -z "\$path" ] || rm -rf -- "\$path"
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$R3P/bin/treehouse"
cat > "$R3P/bin/child" <<'EOF'
#!/usr/bin/env bash
child_dir=""
while [ "$#" -gt 0 ]; do
  case "${1:-}" in
    --dir) child_dir="${2:-}"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$child_dir" ] || exit 2
case "$child_dir" in
  */late-alpha)
    mkdir -p "$child_dir/.charles"
    receipt="$child_dir/.charles/dispatches.jsonl"
    printf '%s\n' '{"event":"start","run":"late-alpha"}' > "$receipt"
    printf 'late alpha\n' > "$child_dir/alpha"
    ( sleep 1; printf '%s\n' '{"event":"end","run":"late-alpha","rc":0}' >> "$receipt" ) &
    ;;
  */late-beta)
    mkdir -p "$child_dir/.charles"
    receipt="$child_dir/.charles/dispatches.jsonl"
    printf '%s\n' '{"event":"start","run":"late-beta"}' > "$receipt"
    printf '%s\n' '{"event":"end","run":"late-beta","rc":0}' >> "$receipt"
    printf 'late beta\n' > "$child_dir/beta"
    ;;
  */expiry-alpha)
    mkdir -p "$child_dir/.charles"
    printf '%s\n' '{"event":"end","run":"previous-lease","rc":0}' \
      '{"event":"start","run":"expiry-alpha"}' > "$child_dir/.charles/dispatches.jsonl"
    printf 'expiry alpha\n' > "$child_dir/alpha"
    ;;
  */expiry-beta)
    mkdir -p "$child_dir/.charles"
    receipt="$child_dir/.charles/dispatches.jsonl"
    printf '%s\n' '{"event":"start","run":"expiry-beta"}' > "$receipt"
    printf '%s\n' '{"event":"end","run":"expiry-beta","rc":0}' >> "$receipt"
    printf 'expiry beta\n' > "$child_dir/beta"
    ;;
  *)
    # Scope validation targets the parent repo and needs no fixture receipt.
    ;;
esac
exit 0
EOF
chmod +x "$R3P/bin/child"

: > "$R3P/late-returns"
late_cleanup_out="$(PATH="$R3P/bin:$PATH" CHARLES_TEST_CHILD="$R3P/bin/child" \
  CHARLES_PARALLEL_MIN_CHUNKS=2 CHARLES_RETURN_RECORD="$R3P/late-returns" \
  timeout 8s bash "$R3P/parallel-chunks.sh" "$R3P/late-repo" "$R3P/late.chunks.json" --no-green 2>&1)"; late_cleanup_rc=$?
if [ "$late_cleanup_rc" -eq 0 ] \
  && jq -e 'select(.run == "late-alpha" and .event == "end")' \
       "$R3P/late-repo/.charles/dispatches.jsonl" >/dev/null 2>&1 \
  && grep -Fxq "$R3P/late-alpha" "$R3P/late-returns" \
  && grep -Fxq "$R3P/late-beta" "$R3P/late-returns" \
  && [ ! -d "$R3P/late-alpha" ] && [ ! -d "$R3P/late-beta" ]; then
  echo "  PASS  cleanup waits for a late terminal receipt before aggregating and returning"; pass=$((pass+1))
else
  echo "  FAIL  cleanup must wait for a late terminal receipt (rc=$late_cleanup_rc): $late_cleanup_out"; fail=$((fail+1))
fi

: > "$R3P/expiry-returns"
expiry_cleanup_out="$(PATH="$R3P/bin:$PATH" CHARLES_TEST_CHILD="$R3P/bin/child" \
  CHARLES_PARALLEL_MIN_CHUNKS=2 CHARLES_RETURN_RECORD="$R3P/expiry-returns" \
  timeout 8s bash "$R3P/parallel-chunks.sh" "$R3P/expiry-repo" "$R3P/expiry.chunks.json" --no-green 2>&1)"; expiry_cleanup_rc=$?
if [ "$expiry_cleanup_rc" -eq 3 ] \
  && grep -qF 'no terminal record after bounded wait' <<<"$expiry_cleanup_out" \
  && grep -qF "$R3P/expiry-alpha" <<<"$expiry_cleanup_out" \
  && grep -qF 'unaggregated receipt' <<<"$expiry_cleanup_out" \
  && [ -d "$R3P/expiry-alpha" ] \
  && ! grep -Fxq "$R3P/expiry-alpha" "$R3P/expiry-returns" \
  && grep -Fxq "$R3P/expiry-beta" "$R3P/expiry-returns"; then
  echo "  PASS  cleanup expiry marks failure and retains the unaggregated receipt"; pass=$((pass+1))
else
  echo "  FAIL  cleanup expiry must retain and report its worktree (rc=$expiry_cleanup_rc): $expiry_cleanup_out"; fail=$((fail+1))
fi

# A clean one-attempt dispatch must reap its watchdog and log exactly one end.
R2C="$R2/clean"; mkdir -p "$R2C/bin" "$R2C/repo"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R2C/bin/codex"
chmod +x "$R2C/bin/codex"
sleep 1
CHARLES_STATE_DIR="$R2C/state" PATH="$R2C/bin:$PATH" bash "$RUN_SH" \
  --lane explore --dir "$R2C/repo" --no-fallback --timeout 5 "clean" >/dev/null 2>&1
r2_clean_rc=$?
r2_clean_run="$(jq -r 'select(.event == "start") | .run' "$R2C/repo/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
r2_clean_ends="$(jq -r --arg r "$r2_clean_run" 'select(.event == "end" and .run == $r) | .run' \
  "$R2C/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
r2_clean_survivor=0
for _ in $(seq 1 30); do
  if grep -qsF "CHARLES_WATCHDOG_RUN=$r2_clean_run" /proc/[0-9]*/environ; then r2_clean_survivor=1; break; fi
  sleep 0.05
done
if [ "$r2_clean_rc" -eq 0 ] && [ "$r2_clean_ends" -eq 1 ] \
  && [ "$(cat "$R2C/state/$r2_clean_run.done" 2>/dev/null)" = 0 ] \
  && [ "$r2_clean_survivor" -eq 0 ]; then
  echo "  PASS  clean dispatch has one end per attempt and no watchdog survivor"; pass=$((pass+1))
else
  echo "  FAIL  clean dispatch must reap its watchdog and log one end (rc=$r2_clean_rc, ends=$r2_clean_ends, survivor=$r2_clean_survivor)"; fail=$((fail+1))
fi

# A clean fallback must log one end for each of its two attempts and reap the watchdog.
R2F="$R2/clean-fallback"; mkdir -p "$R2F/bin" "$R2F/home/.claude/skills/codex-deepseek/scripts" "$R2F/repo"
printf '#!/usr/bin/env bash\ncase " $* " in *" -p luna "*) exit 1;; esac\nexit 0\n' > "$R2F/bin/codex"
chmod +x "$R2F/bin/codex"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R2F/bin/grok"
chmod +x "$R2F/bin/grok"
HOME="$R2F/home" CHARLES_STATE_DIR="$R2F/state" PATH="$R2F/bin:$PATH" bash "$RUN_SH" \
  --lane explore --dir "$R2F/repo" --timeout 5 "clean fallback" >/dev/null 2>&1
r2_fallback_rc=$?
r2_fallback_run="$(jq -r 'select(.event == "start") | .run' "$R2F/repo/.charles/dispatches.jsonl" 2>/dev/null | head -1)"
r2_fallback_luna_ends="$(jq -r --arg r "$r2_fallback_run" 'select(.event == "end" and .run == $r and .engine == "luna") | .run' \
  "$R2F/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
r2_fallback_deepseek_ends="$(jq -r --arg r "$r2_fallback_run" 'select(.event == "end" and .run == $r and .engine == "grok") | .run' \
  "$R2F/repo/.charles/dispatches.jsonl" 2>/dev/null | wc -l)"
r2_fallback_survivor=0
for _ in $(seq 1 30); do
  if grep -qsF "CHARLES_WATCHDOG_RUN=$r2_fallback_run" /proc/[0-9]*/environ; then r2_fallback_survivor=1; break; fi
  sleep 0.05
done
r2_fallback_ends=$((r2_fallback_luna_ends + r2_fallback_deepseek_ends))
if [ "$r2_fallback_rc" -eq 0 ] && [ "$r2_fallback_luna_ends" -eq 1 ] \
  && [ "$r2_fallback_deepseek_ends" -eq 1 ] && [ "$r2_fallback_ends" -eq 2 ] \
  && [ "$r2_fallback_survivor" -eq 0 ]; then
  echo "  PASS  clean fallback logs one end per attempt and leaves no watchdog survivor"; pass=$((pass+1))
else
  echo "  FAIL  clean fallback must log two ends and reap its watchdog (rc=$r2_fallback_rc, luna=$r2_fallback_luna_ends, deepseek=$r2_fallback_deepseek_ends, survivor=$r2_fallback_survivor)"; fail=$((fail+1))
fi

# --- [lane-fallback: omp-lane] start-event writes, fallbacks, orchestrator defaults
# A missing start-event write is fatal for implement, but read-only lanes warn
# and continue so their investigation result is still available.
STARTFAIL="$BOX/start-write-fail"; mkdir -p "$STARTFAIL/bin" "$STARTFAIL/.charles"
mkdir "$STARTFAIL/.charles/dispatches.jsonl"
printf '#!/usr/bin/env bash\ntouch "%s/codex-ran"\n' "$STARTFAIL" > "$STARTFAIL/bin/codex"
chmod +x "$STARTFAIL/bin/codex"
start_out="$(CHARLES_STATE_DIR="$STARTFAIL/state" PATH="$STARTFAIL/bin:$PATH" bash "$RUN_SH" --lane implement --dir "$STARTFAIL" --no-fallback --timeout 5 "start write failure" 2>&1)"; start_rc=$?
if [ "$start_rc" -eq 6 ] && grep -q 'failed to write implement start event' <<<"$start_out" \
  && [ ! -e "$STARTFAIL/codex-ran" ]; then
  echo "  PASS  implement aborts when its start event cannot be written"; pass=$((pass+1))
else
  echo "  FAIL  implement start-write failure should abort distinctly (rc=$start_rc)"; fail=$((fail+1))
fi

STARTWARN="$BOX/start-write-warn"; mkdir -p "$STARTWARN/bin" "$STARTWARN/.charles"
mkdir "$STARTWARN/.charles/dispatches.jsonl"
printf '#!/usr/bin/env bash\ntouch "%s/codex-ran"\n' "$STARTWARN" > "$STARTWARN/bin/codex"
chmod +x "$STARTWARN/bin/codex"
start_out="$(CHARLES_STATE_DIR="$STARTWARN/state" PATH="$STARTWARN/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$STARTWARN" --no-fallback --timeout 5 "start write warning" 2>&1)"; start_rc=$?
if [ "$start_rc" -eq 0 ] && grep -q 'WARNING.*failed to write explore start event' <<<"$start_out" \
  && [ -e "$STARTWARN/codex-ran" ]; then
  echo "  PASS  explore warns loudly and continues when its start event fails"; pass=$((pass+1))
else
  echo "  FAIL  explore start-write failure should warn and continue (rc=$start_rc)"; fail=$((fail+1))
fi

# fallback receipt fields stay on the rescue end and the shared result file
FB="$BOX/fallback"; mkdir -p "$FB/bin" "$FB/home/.claude/skills/codex-deepseek/scripts" "$FB/repo"
printf '#!/usr/bin/env bash\ncase " $* " in *" -p luna "*) exit 7;; esac\nexit 0\n' > "$FB/bin/codex"
chmod +x "$FB/bin/codex"
printf '#!/usr/bin/env bash\nprintf "grok result\\n"\n' > "$FB/bin/grok"
chmod +x "$FB/bin/grok"
fb_out="$(HOME="$FB/home" CHARLES_STATE_DIR="$FB/state" PATH="$FB/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$FB/repo" --timeout 2 "fallback" 2>&1)"; fb_rc=$?
fb_run="$(jq -r 'select(.event == "end") | .run' "$FB/repo/.charles/dispatches.jsonl" 2>/dev/null | tail -1)"
if [ "$fb_rc" -eq 0 ] && grep -q 'fallback_from:luna' <<<"$fb_out" && grep -q 'primary_rc:7' <<<"$fb_out"; then
  echo "  PASS  fallback receipt is printed on stderr"; pass=$((pass+1))
else
  echo "  FAIL  fallback stderr receipt is missing its fields (rc=$fb_rc)"; fail=$((fail+1))
fi
if jq -e --arg r "$fb_run" 'select(.event == "end" and .run == $r and .fallback_from == "luna" and .primary_rc == 7)' "$FB/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  rescue end carries fallback fields"; pass=$((pass+1))
else
  echo "  FAIL  rescue end should carry fallback fields"; fail=$((fail+1))
fi
if ! jq -e --arg r "$fb_run" 'select(.event == "end" and .run == $r and .engine == "luna" and has("fallback_from"))' "$FB/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  primary end does not carry fallback fields"; pass=$((pass+1))
else
  echo "  FAIL  fallback fields belong on the rescue end only"; fail=$((fail+1))
fi
if grep -q 'fallback_from:luna' "$FB/state/$fb_run.last" 2>/dev/null && grep -q 'primary_rc:7' "$FB/state/$fb_run.last" 2>/dev/null; then
  echo "  PASS  fallback result carries the same fields"; pass=$((pass+1))
else
  echo "  FAIL  fallback result should carry the same fields"; fail=$((fail+1))
fi

# R8: grok falls back to luna; deepseek is never an automatic fallback.
FBG="$BOX/fallback-grok"; mkdir -p "$FBG/bin" "$FBG/repo"
printf '#!/usr/bin/env bash\nexit 3\n' > "$FBG/bin/grok"
printf '#!/usr/bin/env bash\nprintf "luna result\\n"\n' > "$FBG/bin/codex"
chmod +x "$FBG/bin/grok" "$FBG/bin/codex"
fbg_out="$(CHARLES_STATE_DIR="$FBG/state" PATH="$FBG/bin:$PATH" bash "$RUN_SH" --lane explore --engine grok --dir "$FBG/repo" --timeout 5 "grok falls back" 2>&1)"; fbg_rc=$?
if [ "$fbg_rc" -eq 0 ] && grep -q 'fallback_from:grok primary_rc:3' <<<"$fbg_out" \
  && jq -e 'select(.event == "end" and .engine == "luna" and .fallback_from == "grok" and .primary_rc == 3)' "$FBG/repo/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  grok falls back to luna with the fallback receipt"; pass=$((pass+1))
else
  echo "  FAIL  grok must fall back to luna (rc=$fbg_rc): $fbg_out"; fail=$((fail+1))
fi
FBU="$BOX/fallback-usage"; mkdir -p "$FBU/bin" "$FBU/repo"
printf '#!/usr/bin/env bash\nexit 2\n' > "$FBU/bin/grok"
printf '#!/usr/bin/env bash\n: > "%s/luna-ran"\n' "$FBU" > "$FBU/bin/codex"
chmod +x "$FBU/bin/grok" "$FBU/bin/codex"
fbu_out="$(CHARLES_STATE_DIR="$FBU/state" PATH="$FBU/bin:$PATH" bash "$RUN_SH" --lane explore --engine grok --dir "$FBU/repo" --timeout 5 "usage error" 2>&1)"; fbu_rc=$?
if [ "$fbu_rc" -eq 2 ] && [ ! -e "$FBU/luna-ran" ] && ! grep -q 'fallback_from' <<<"$fbu_out" \
  && [ "$(jq -s '[.[] | select(.event == "end")] | length' "$FBU/repo/.charles/dispatches.jsonl" 2>/dev/null)" = 1 ]; then
  echo "  PASS  a grok usage error (rc 2) does not fall back"; pass=$((pass+1))
else
  echo "  FAIL  rc 2 must not fall back (rc=$fbu_rc): $fbu_out"; fail=$((fail+1))
fi
DEF="$BOX/default-claude"; mkdir -p "$DEF/repo"
git -C "$DEF/repo" init -q; printf -- '- [ ] **R1** — x\n' > "$DEF/repo/plan.md"; echo a > "$DEF/repo/f"
git -C "$DEF/repo" add -A; git -C "$DEF/repo" -c user.email=t@t -c user.name=t commit -qm init; echo b >> "$DEF/repo/f"
def_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE CHARLES_STATE_DIR="$DEF/state" bash "$RUN_SH" --lane explore --dir "$DEF/repo" "default engine" 2>&1)"; def_rc=$?
defr_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE CHARLES_STATE_DIR="$DEF/state" bash "$RUN_SH" --lane review --plan "$DEF/repo/plan.md" --dir "$DEF/repo" "default review" 2>&1)"; defr_rc=$?
if [ "$def_rc" -eq 0 ] && [ "$defr_rc" -eq 0 ] && grep -q '^SPAWN: cstack:claude-explorer' <<<"$def_out" \
  && grep -q '^SPAWN: cstack:claude-reviewer' <<<"$defr_out"; then
  echo "  PASS  unconfigured lanes default to claude subagents"; pass=$((pass+1))
else
  echo "  FAIL  unconfigured lanes must default to claude (rc=$def_rc/$defr_rc): $def_out | $defr_out"; fail=$((fail+1))
fi
mkdir -p "$DEF/bin"; printf '#!/usr/bin/env bash\nprintf "luna ran\\n"\n' > "$DEF/bin/codex"; chmod +x "$DEF/bin/codex"
# 3.1.0 R3: a Codex or Grok orchestrator swaps only the built-in claude default.
printf '#!/usr/bin/env bash\nprintf "grok ran\\n"\n' > "$DEF/bin/grok"; chmod +x "$DEF/bin/grok"
orch_last() { jq -sr '[.[] | select(.event == "end")] | last | .engine' "$DEF/repo/.charles/dispatches.jsonl" 2>/dev/null; }
for o in codex:luna grok:grok; do
  oo_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE -u CLAUDECODE CHARLES_ORCHESTRATOR="${o%%:*}" PATH="$DEF/bin:$PATH" CHARLES_STATE_DIR="$DEF/state" bash "$RUN_SH" --lane explore --dir "$DEF/repo" --timeout 5 "orch ${o%%:*}" 2>&1)"
  if ! grep -q '^SPAWN:' <<<"$oo_out" && grep -q "orchestrated from" <<<"$oo_out" && [ "$(orch_last)" = "${o##*:}" ]; then
    echo "  PASS  a ${o%%:*} orchestrator runs default lanes on ${o##*:}"; pass=$((pass+1))
  else
    echo "  FAIL  a ${o%%:*} orchestrator must run default lanes on ${o##*:} (last=$(orch_last)): $oo_out"; fail=$((fail+1))
  fi
done
mkdir -p "$DEF/anc"; ln -sf "$(command -v bash)" "$DEF/anc/codex"
oa_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE -u CLAUDECODE -u CHARLES_ORCHESTRATOR PATH="$DEF/bin:$PATH" CHARLES_STATE_DIR="$DEF/state" RUN_SH="$RUN_SH" DEFR="$DEF/repo" "$DEF/anc/codex" -c 'bash "$RUN_SH" --lane explore --dir "$DEFR" --timeout 5 "orch detect"; true' 2>&1)"
if grep -q "orchestrated from Codex" <<<"$oa_out" && [ "$(orch_last)" = luna ]; then
  echo "  PASS  a codex ancestor process is detected without CHARLES_ORCHESTRATOR"; pass=$((pass+1))
else
  echo "  FAIL  a codex ancestor must be detected (last=$(orch_last)): $oa_out"; fail=$((fail+1))
fi
# Codex hides itself from the walk (PID namespace): an orphaned run, whose
# parent chain is only the init/subreaper, must fall back to CODEX_THREAD_ID.
of="$DEF/orphan.out"; : > "$of"
env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE -u CLAUDECODE -u CHARLES_ORCHESTRATOR CODEX_THREAD_ID=t1 \
  PATH="$DEF/bin:$PATH" CHARLES_STATE_DIR="$DEF/state" RUN_SH="$RUN_SH" DEFR="$DEF/repo" OF="$of" \
  bash -c '( sleep 0.3; bash "$RUN_SH" --lane explore --dir "$DEFR" --timeout 5 "orch env" > "$OF" 2>&1; echo __done >> "$OF" ) & exit 0'
timeout 30 bash -c 'until grep -q __done "$1"; do sleep 0.1; done' _ "$of"
if grep -q "orchestrated from Codex" "$of" && [ "$(orch_last)" = luna ]; then
  echo "  PASS  a hidden Codex parent is detected from CODEX_THREAD_ID"; pass=$((pass+1))
else
  echo "  FAIL  a hidden Codex parent must be detected from CODEX_THREAD_ID (last=$(orch_last)): $(cat "$of")"; fail=$((fail+1))
fi
oe_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE -u CLAUDECODE CHARLES_ORCHESTRATOR=codex CHARLES_STATE_DIR="$DEF/state" bash "$RUN_SH" --lane explore --engine claude --dir "$DEF/repo" "explicit claude" 2>&1)"
if grep -q '^SPAWN: cstack:claude-explorer' <<<"$oe_out"; then
  echo "  PASS  an explicit --engine claude is never swapped"; pass=$((pass+1))
else
  echo "  FAIL  an explicit --engine claude must not be swapped: $oe_out"; fail=$((fail+1))
fi
grep -q 'Repro:' "$RUN_SH" && grep -q 'Repro:' "$(dirname "$RUN_SH")/../agents/claude-reviewer.md" \
  && { echo "  PASS  both review prompts ask for a Repro: line"; pass=$((pass+1)); } \
  || { echo "  FAIL  both review prompts must ask for a Repro: line"; fail=$((fail+1)); }
for defp in global project; do
  rm -f "$DEF/state/engine" "$DEF/repo/.charles/engine"
  if [ "$defp" = global ]; then mkdir -p "$DEF/state"; printf 'luna\n' > "$DEF/state/engine"
  else mkdir -p "$DEF/repo/.charles"; printf 'luna\n' > "$DEF/repo/.charles/engine"; fi
  defp_out="$(env -u CHARLES_DEFAULT_ENGINE -u CHARLES_ENGINE PATH="$DEF/bin:$PATH" CHARLES_STATE_DIR="$DEF/state" bash "$RUN_SH" --lane explore --dir "$DEF/repo" --timeout 5 "pref beats default" 2>&1)"
  if ! grep -q '^SPAWN:' <<<"$defp_out" && grep -q 'codex/gpt-6-luna' <<<"$defp_out"; then
    echo "  PASS  a $defp engine preference beats the claude default"; pass=$((pass+1))
  else
    echo "  FAIL  a $defp preference must beat the claude default: $defp_out"; fail=$((fail+1))
  fi
done
rm -f "$DEF/state/engine" "$DEF/repo/.charles/engine"
FBD="$BOX/fallback-no-deepseek"; mkdir -p "$FBD/bin" "$FBD/repo" "$FBD/home/.claude/skills/codex-deepseek/scripts"
printf '#!/usr/bin/env bash\nexit 1\n' > "$FBD/bin/codex"; printf '#!/usr/bin/env bash\nexit 1\n' > "$FBD/bin/grok"
printf '#!/usr/bin/env bash\n: > "%s/ds-ran"\n' "$FBD" > "$FBD/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"
chmod +x "$FBD/bin/codex" "$FBD/bin/grok" "$FBD/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"
HOME="$FBD/home" CHARLES_STATE_DIR="$FBD/state" PATH="$FBD/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$FBD/repo" --timeout 5 "both fail" >/dev/null 2>&1
if [ ! -e "$FBD/ds-ran" ]; then
  echo "  PASS  deepseek is not an automatic fallback"; pass=$((pass+1))
else
  echo "  FAIL  deepseek must not run as an automatic fallback"; fail=$((fail+1))
fi

# R7: a dispatch in a linked worktree also lands in the main checkout's log, once.
WM="$BOX/mirror"; mkdir -p "$WM/bin"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WM/bin/codex"; chmod +x "$WM/bin/codex"
( cd "$WM" && env -u GIT_DIR -u GIT_WORK_TREE git init -q main && cd main && git config user.name t && git config user.email t@t.invalid \
  && printf 'x\n' > f && git add f && git commit -qm i && git worktree add -q ../wt -b wt ) >/dev/null 2>&1
CHARLES_STATE_DIR="$WM/state" PATH="$WM/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$WM/wt" --timeout 5 "from worktree" >/dev/null 2>&1
CHARLES_STATE_DIR="$WM/state" PATH="$WM/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$WM/main" --timeout 5 "from main" >/dev/null 2>&1
mkdir -p "$WM/main/sub"
CHARLES_STATE_DIR="$WM/state" PATH="$WM/bin:$PATH" bash "$RUN_SH" --lane explore --dir "$WM/main/sub" --timeout 5 "from subfolder" >/dev/null 2>&1
if [ -s "$WM/main/sub/.charles/dispatches.jsonl" ] && ! jq -e 'select(.task == "from subfolder")' "$WM/main/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  a --dir in a subfolder of the main checkout is not mirrored to the repo root"; pass=$((pass+1))
else
  echo "  FAIL  subfolder dispatch must not write to the repo root log"; fail=$((fail+1))
fi
if [ "$(jq -r 'select(.task == "from worktree") | .event' "$WM/wt/.charles/dispatches.jsonl" | sort | tr '\n' ' ')" = "end start " ] \
  && [ "$(jq -r 'select(.task == "from worktree") | .event' "$WM/main/.charles/dispatches.jsonl" | sort | tr '\n' ' ')" = "end start " ] \
  && [ "$(jq -r 'select(.task == "from main") | .event' "$WM/main/.charles/dispatches.jsonl" | wc -l)" -eq 2 ]; then
  echo "  PASS  worktree dispatch records are mirrored to the main checkout, with no duplicates for main itself"; pass=$((pass+1))
else
  echo "  FAIL  worktree receipt mirroring is wrong: $(cat "$WM/main/.charles/dispatches.jsonl" 2>/dev/null)"; fail=$((fail+1))
fi

# --- [omp-bridge] omp bridge (hooks/pre/charles.ts): task tool, lane models, review box, receipts
# Runs the real module under omp's own Bun (BUN_BE_BUN=1) against a fake pi
# that records handlers; the shell hooks and codex-run.sh underneath are real.
OMP_BIN="$(command -v omp 2>/dev/null || true)"
if [ -z "$OMP_BIN" ] || ! BUN_BE_BUN=1 "$OMP_BIN" --version >/dev/null 2>&1; then
  echo "  SKIP  omp bridge: no omp binary to run charles.ts with"
else
OB="$BOX/omp-bridge"; mkdir -p "$OB/state"
make_unsourced_repo "$OB/repo"; touch "$OB/repo/.charles.toml"
make_unsourced_repo "$OB/repo2"; touch "$OB/repo2/.charles.toml"
mkdir -p "$OB/plain"
OB_PLUGIN="$(cd "$(dirname "$0")/.." && pwd)/hooks/pre/charles.ts"
cat > "$OB/harness.ts" <<TS
import plugin, { laneModel, stripSelector, splitGlob } from "$OB_PLUGIN";
const fns: Record<string, Function> = { laneModel, stripSelector, splitGlob };
const handlers: Record<string, Function[]> = {};
plugin({ on: (ev: string, fn: Function) => (handlers[ev] ??= []).push(fn), pi: {} });
const out: unknown[] = [];
for (const s of JSON.parse(await Bun.stdin.text())) {
  if (s.fn) { out.push(fns[s.fn](...s.args) ?? null); continue; }
  const ctx = { cwd: s.cwd, agent: s.agent, model: s.model,
    ui: { confirm: async () => !!s.confirm, notify() {} } };
  let r: unknown;
  for (const h of handlers[s.ev] ?? []) r = (await h(s.e ?? {}, ctx)) ?? r;
  out.push(r ?? null);
}
console.log(JSON.stringify(out));
TS
ob() { CHARLES_STATE_DIR="$OB/state" BUN_BE_BUN=1 "$OMP_BIN" "$OB/harness.ts" 2>"$OB/err"; }
ob_check() { # ob_check NAME JQ_FILTER OUTPUT
  if jq -e "$2" <<<"$3" >/dev/null 2>&1; then
    echo "  PASS  $1"; pass=$((pass+1))
  else
    echo "  FAIL  $1 — got: $3 $(tail -3 "$OB/err" 2>/dev/null)"; fail=$((fail+1))
  fi
}

# lane models: each claude-<lane> agent gets its own provider, namespaced or
# not; a user's task.agentModelOverrides entry wins; other agents are untouched.
ob_out="$(jq -nc '[
  {fn:"laneModel",args:["claude-explorer"]},
  {fn:"laneModel",args:["cstack:claude-implementer"]},
  {fn:"laneModel",args:["claude-reviewer"]},
  {fn:"laneModel",args:["claude-explorer",{"claude-explorer":"x/y"}]},
  {fn:"laneModel",args:["scout"]}]' | ob)"
ob_check "omp bridge routes explore/implement/review to composer-2.5-fast, composer-2.5, gpt-6.1-sol:medium; overrides and other agents untouched" \
  '. == ["cursor/composer-2.5-fast","cursor/composer-2.5","openai-codex/gpt-6.1-sol:medium",null,null]' "$ob_out"
ob_parity="$(for l in explore implement review; do
  bash -c 'source <(sed -n "/^gpt_model()/,/^}/p;/^omp_default_model()/,/^}/p" "$1"); omp_default_model "$2"' _ "$RUN_SH" "$l"
done | jq -Rsc 'split("\n") | map(select(. != ""))')"
ob_check "omp bridge lane models match codex-run.sh omp_default_model" \
  "[.[0:3][] | split(\":\")[0]] == $ob_parity" "$ob_out"
ob_out="$(jq -nc '[
  {fn:"stripSelector",args:["a.txt:10-20"]}, {fn:"stripSelector",args:["a.txt"]},
  {fn:"splitGlob",args:["/b/x/*.md","/c"]}, {fn:"splitGlob",args:["*.md","/c"]}]' | ob)"
ob_check "omp bridge maps read selectors and glob paths onto Claude tool shapes" \
  '. == ["a.txt","a.txt",{path:"/b/x",pattern:"*.md"},{path:"/c",pattern:"*.md"}]' "$ob_out"

ob_out="$(jq -nc --arg r "$OB/repo" --arg p "$OB/plain" '[
  {ev:"before_subagent_spawn",cwd:$r,e:{agent:"claude-explorer"}},
  {ev:"before_subagent_spawn",cwd:$p,e:{agent:"claude-explorer"}},
  {ev:"before_subagent_spawn",cwd:$r,e:{agent:"scout"}}]' | ob)"
ob_check "before_subagent_spawn sets the lane model only in an opted-in repo, only for lane agents" \
  '.[0].model == "cursor/composer-2.5-fast" and (.[0].note | contains("explore")) and .[1] == null and .[2] == null' "$ob_out"

# task tool: a batch of lane items is dispatched item by item — each brief is
# rewritten with charles-run: and each logs one start receipt; context survives.
ob_out="$(jq -nc --arg r "$OB/repo" '[{ev:"tool_call",cwd:$r,agent:{kind:"main",name:"main"},
  e:{toolName:"task",input:{context:"shared ctx",tasks:[
    {name:"A",agent:"claude-explorer",task:("charles-dir: "+$r+"\n\nfind the entrypoint")},
    {name:"B",agent:"claude-explorer",task:("charles-dir: "+$r+"\n\nsecond question")}]}}}]' | ob)"
ob_brief1="$(jq -r '.[0].input.tasks[0].task // empty' <<<"$ob_out")"
ob_brief2="$(jq -r '.[0].input.tasks[1].task // empty' <<<"$ob_out")"
ob_run1="$(sed -n 's/^charles-run: //p' <<<"$ob_brief1" | head -1)"
ob_run2="$(sed -n 's/^charles-run: //p' <<<"$ob_brief2" | head -1)"
if [ -n "$ob_run1" ] && [ -n "$ob_run2" ] && [ "$ob_run1" != "$ob_run2" ] \
  && jq -e '.[0].input.context == "shared ctx" and (.[0].input.tasks[0].task | contains("find the entrypoint"))
      and .[0].input.tasks[1].name == "B"' <<<"$ob_out" >/dev/null \
  && jq -se --arg a "$ob_run1" --arg b "$ob_run2" \
    '[.[] | select(.event == "start" and (.run == $a or .run == $b) and .engine == "claude" and .lane == "explore")] | length == 2' \
    "$OB/repo/.charles/dispatches.jsonl" >/dev/null; then
  echo "  PASS  omp task batch: every lane item is dispatched, rewritten with charles-run:, and logs a start receipt"; pass=$((pass+1))
else
  echo "  FAIL  omp task batch dispatch is wrong — got: $ob_out $(tail -3 "$OB/err")"; fail=$((fail+1))
fi
ob_out="$(jq -nc --arg r "$OB/repo" '[{ev:"tool_call",cwd:$r,agent:{kind:"main",name:"main"},
  e:{toolName:"task",input:{agent:"claude-explorer",task:("charles-dir: "+$r+"\n\nflat question")}}}]' | ob)"
ob_check "omp task flat shape is rewritten in place" \
  '(.[0].input.task | test("(^|\n)charles-run: ")) and (.[0].input.task | contains("flat question")) and (.[0].input | has("tasks") | not)' "$ob_out"
ob_out="$(jq -nc --arg r "$OB/repo" '[{ev:"tool_call",cwd:$r,agent:{kind:"main",name:"main"},
  e:{toolName:"task",input:{context:"c",tasks:[{agent:"claude-explorer",task:("charles-dir: "+$r+"\ncharles-bogus: 1\n\nq")}]}}}]' | ob)"
ob_check "omp task with an unknown charles- header is blocked with the dispatcher's reason" \
  '.[0].block == true and (.[0].reason | contains("unknown header"))' "$ob_out"

# reviewer confinement: only read/grep/glob inside a marked review box (plus
# yield to finish); the repo, bash, write and a relative glob are all denied.
OB_BOX="$(mktemp -d "${TMPDIR:-/tmp}/charles-review.XXXXXX")"
: > "$OB_BOX/.charles-review-box"; printf 'plan\n' > "$OB_BOX/plan.md"; printf 'diff\n' > "$OB_BOX/changes.diff"
ob_out="$(jq -nc --arg r "$OB/repo" --arg b "$OB_BOX" '
  {kind:"sub",name:"claude-reviewer",id:"R1"} as $a | [
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"read",input:{path:($b+"/plan.md:1")}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"grep",input:{pattern:"x",path:$b}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"glob",input:{path:($b+"/*.diff")}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"yield",input:{data:"ok"}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"read",input:{path:"tracked"}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"glob",input:{path:"*.md"}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"glob",input:{path:($b+"/../*")}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"bash",input:{command:"ls"}}},
  {ev:"tool_call",cwd:$r,agent:$a,e:{toolName:"write",input:{path:($b+"/x"),content:"x"}}}]' | ob)"
ob_check "the claude-reviewer subagent may read/grep/glob only inside its review box and yield; all else is blocked" \
  '.[0:4] == [null,null,null,null] and ([.[4:][] | .block] | all)' "$ob_out"

# receipts: a section yield is not the end; the final yield writes exactly one
# end record naming the model that ran, and verify-receipt.sh accepts it.
jq -nc --arg r "$OB/repo" --arg p "Complete assignment thoroughly:

$ob_brief2" '
  {kind:"sub",name:"claude-explorer",id:"E2"} as $a | [
  {ev:"before_agent_start",cwd:$r,agent:$a,e:{prompt:$p}},
  {ev:"tool_result",cwd:$r,agent:$a,e:{toolName:"yield",details:{type:"findings"}}}]' | ob >/dev/null
ob_before_kill="$(jq -sc --arg b "$ob_run2" '[.[] | select(.event == "end" and .run == $b)] | length' "$OB/repo/.charles/dispatches.jsonl")"
jq -nc --arg r "$OB/repo" --arg p "Complete assignment thoroughly:

$ob_brief2" '
  {kind:"sub",name:"claude-explorer",id:"E2"} as $a | [
  {ev:"before_agent_start",cwd:$r,agent:$a,e:{prompt:$p}},
  {ev:"session_shutdown",cwd:$r,agent:$a}]' | ob >/dev/null
jq -nc --arg r "$OB/repo" --arg p "Complete assignment thoroughly:

$ob_brief1" '
  {kind:"sub",name:"claude-explorer",id:"E1"} as $a | {provider:"cursor",id:"composer-2.5-fast"} as $m | [
  {ev:"before_agent_start",cwd:$r,agent:$a,model:$m,e:{prompt:$p}},
  {ev:"tool_result",cwd:$r,agent:$a,model:$m,e:{toolName:"yield",details:{type:"findings"}}},
  {ev:"tool_result",cwd:$r,agent:$a,model:$m,e:{toolName:"yield",details:{status:"success"}}},
  {ev:"session_shutdown",cwd:$r,agent:$a,model:$m}]' | ob >/dev/null
if jq -se --arg a "$ob_run1" --arg b "$ob_run2" '
    ([.[] | select(.event == "end" and .run == $a)] | length == 1 and .[0].model == "cursor/composer-2.5-fast" and .[0].engine == "claude" and .[0].rc == 0)
    and ([.[] | select(.event == "end" and .run == $b)] | length == 1 and .[0].rc == 130)' \
    "$OB/repo/.charles/dispatches.jsonl" >/dev/null \
  && [ "$ob_before_kill" = 0 ] \
  && bash "$VR" "$OB/repo" --lane explore --run "$ob_run1" >/dev/null 2>&1; then
  echo "  PASS  an omp lane's final yield writes one end receipt (rc 0) with the real model; a section yield writes none; a shutdown before the final yield records rc 130"; pass=$((pass+1))
else
  echo "  FAIL  omp lane end receipt is wrong: $(grep -F "$ob_run1" "$OB/repo/.charles/dispatches.jsonl" 2>/dev/null)"; fail=$((fail+1))
fi
jq -nc --arg r "$OB/repo" --arg b "$OB_BOX" '
  {kind:"sub",name:"claude-reviewer",id:"R2"} as $a | [
  {ev:"before_agent_start",cwd:$r,agent:$a,e:{prompt:("charles-run: ob-review\ncharles-dir: "+$r+"\ncharles-box: "+$b+"\n\ngrade it")}},
  {ev:"tool_result",cwd:$r,agent:$a,e:{toolName:"yield",details:{}}}]' | ob >/dev/null
if [ ! -e "$OB_BOX" ]; then
  echo "  PASS  the claude-reviewer subagent's final yield removes its review box"; pass=$((pass+1))
else
  echo "  FAIL  the review box must be removed after the reviewer's final yield"; fail=$((fail+1)); rm -rf "$OB_BOX"
fi
fi

# --- [parent-walk] relative paths must not hang the parent walk -----------------------------
# dirname "." is "." forever. Both hooks span-locked at rc 124 when a payload
# carried a relative path from a directory with no .charles.toml above it.
NC="$BOX/nocharles"; mkdir -p "$NC"

( cd "$NC" && timeout 5 bash "$WARN" ) >/dev/null 2>&1
[ $? -ne 124 ] && { echo "  PASS  stop hook does not hang outside an opted-in repo"; pass=$((pass+1)); } \
               || { echo "  FAIL  stop hook hung"; fail=$((fail+1)); }

# --- [partial-work] partial work is not fabricated work --------------------------------------
# A lane cut short at its timeout may have written correct code before the clock
# stopped it. Discarding that is as wrong as accepting work no lane produced.
PW="$BOX/partial"; mkdir -p "$PW/.charles"
( cd "$PW" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'orig\n' > a.ts && git add -A && git commit -qm init ) >/dev/null 2>&1
printf 'changed\n' > "$PW/a.ts"
PNOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

bash "$US" "$PW" >/dev/null 2>&1
[ $? -eq 1 ] && { echo "  PASS  no dispatch at all -> discard whole (1)"; pass=$((pass+1)); } \
             || { echo "  FAIL  no dispatch should exit 1"; fail=$((fail+1)); }

printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":124,"run":"/x","task":"t"}\n' \
  "$PNOW" > "$PW/.charles/dispatches.jsonl"
bash "$US" "$PW" >/dev/null 2>&1
[ $? -eq 2 ] && { echo "  PASS  timed-out lane -> verify it yourself (2), not discard"; pass=$((pass+1)); } \
             || { echo "  FAIL  partial work should exit 2"; fail=$((fail+1)); }

printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/y","task":"t"}\n' \
  "$PNOW" >> "$PW/.charles/dispatches.jsonl"
bash "$US" "$PW" >/dev/null 2>&1
[ $? -eq 0 ] && { echo "  PASS  successful lane -> accounted for (0)"; pass=$((pass+1)); } \
             || { echo "  FAIL  successful dispatch should exit 0"; fail=$((fail+1)); }

# orphaned implement start: census is required before classifying tree changes
OR="$BOX/orphan"; OR_STATE="$BOX/orphan-state"; OR_RUN="orphan-run"
mkdir -p "$OR/.charles" "$OR_STATE"
( cd "$OR" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'orig\n' > a.ts && git add -A && git commit -qm init && printf 'changed\n' > a.ts ) >/dev/null 2>&1
OR_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"start","lane":"implement","engine":"luna","run":"%s","dir":"%s","task":"orphan"}\n' "$OR_NOW" "$OR_RUN" "$OR" > "$OR/.charles/dispatches.jsonl"
touch "$OR_STATE/$OR_RUN.jsonl"
printf '143\n' > "$OR_STATE/$OR_RUN.done"
orphan_out="$(CHARLES_STATE_DIR="$OR_STATE" bash "$US" "$OR" 2>&1)"; orphan_rc=$?
if [ "$orphan_rc" -eq 3 ] && grep -q 'killed lane may own these changes' <<<"$orphan_out"; then
  echo "  PASS  orphaned implement start gets census exit 3"; pass=$((pass+1))
else
  echo "  FAIL  orphaned implement start should exit 3 (rc=$orphan_rc)"; fail=$((fail+1))
fi
orphan_flow="$(CHARLES_STATE_DIR="$OR_STATE" bash "$FS" "$OR" 2>&1)"; orphan_flow_rc=$?
if [ "$orphan_flow_rc" -eq 1 ] && grep -q 'ISSUE.*orphan' <<<"$orphan_flow"; then
  echo "  PASS  flow status lists the orphan as an ISSUE"; pass=$((pass+1))
else
  echo "  FAIL  flow status should list the orphan (rc=$orphan_flow_rc)"; fail=$((fail+1))
fi
bash "$RS" init "$OR" feature "orphan close" >/dev/null 2>&1
# re-stamp after init: close only attributes dispatches at or after "- started:", and the
# checks above can cross a second boundary on a loaded machine.
sed -i "s/$OR_NOW/$(date -u +%Y-%m-%dT%H:%M:%SZ)/" "$OR/.charles/dispatches.jsonl"
orphan_close="$(CHARLES_STATE_DIR="$OR_STATE" bash "$RS" close "$OR" done 2>&1)"; orphan_close_rc=$?
if [ "$orphan_close_rc" -eq 5 ] && grep -q 'orphan' <<<"$orphan_close"; then
  echo "  PASS  close refuses while an orphan exists"; pass=$((pass+1))
else
  echo "  FAIL  close should refuse on an orphan (rc=$orphan_close_rc)"; fail=$((fail+1))
fi

# no-mistakes as the final gate: an ungraded implement closes only with the remote AND a no-mistakes review phase
nm_case() { # <name> <with_remote> <review proof, empty = no review phase> <verify proof> <expect_rc>
  local d="$BOX/nm-$1" st="$BOX/nm-$1-state" fs_out close_out rc
  mkdir -p "$d/.charles" "$st"
  ( cd "$d" && git init -q && git config user.name tester && git config user.email tester@example.invalid
    mkdir -p docs/specs && printf '# plan\n' > docs/specs/p.md
    printf 'x\n' > a.ts && git add -A && git commit -qm init
    [ "$2" = 1 ] && git remote add no-mistakes https://example.invalid/x.git ) >/dev/null 2>&1
  CHARLES_STATE_DIR="$st" bash "$RS" init "$d" feature "nm $1" >/dev/null 2>&1
  CHARLES_STATE_DIR="$st" bash "$RS" phase "$d" implement "1 file changed" >/dev/null 2>&1
  jq -nc --arg r "$(basename "$(ls -d "$d"/.charles/runs/*/ | head -1)")" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"nm-im",dir:"/nm-gone-wt"}' >> "$d/.charles/dispatches.jsonl"
  [ -n "$3" ] && CHARLES_STATE_DIR="$st" bash "$RS" phase "$d" review "$3; open: 0" >/dev/null 2>&1
  CHARLES_STATE_DIR="$st" bash "$RS" phase "$d" verify "$4" >/dev/null 2>&1
  printf '{"ts":"%s","lane":"implement","engine":"luna","model":"m","rc":0,"run":"/nm","task":"t"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$d/.charles/dispatches.jsonl"
  # a successful close prints no flow-status lines, so the NOTE is read from flow-status itself
  fs_out="$(CHARLES_STATE_DIR="$st" bash "$FS" "$d" --closing "$(ls -d "$d"/.charles/runs/*/ | head -1)" 2>&1)"
  close_out="$(CHARLES_STATE_DIR="$st" bash "$RS" close "$d" done 2>&1)"; rc=$?
  if [ "$rc" -eq "$5" ] && { [ "$5" -ne 0 ] || grep -q 'NOTE.*graded by no-mistakes' <<<"$fs_out"; } \
     && { [ "$5" -eq 0 ] || grep -q 'ISSUE.*never reviewed' <<<"$close_out"; }; then
    echo "  PASS  no-mistakes close: $1 (rc=$rc)"; pass=$((pass+1))
  else
    echo "  FAIL  no-mistakes close: $1 expected rc=$5 got $rc"; fail=$((fail+1))
  fi
}
NM_OK="no-mistakes: passed, https://example.invalid/pr/1"
nm_case graded 1 "$NM_OK" "1 passed, 0 failed" 0
nm_case no-remote 0 "$NM_OK" "1 passed, 0 failed" 5
nm_case no-phase 1 "" "1 passed, 0 failed" 5
nm_case failed 1 "no-mistakes: failed, https://example.invalid/pr/1" "1 passed, 0 failed" 5
nm_case later-phase 1 "PASS" "1 passed, 0 failed; $NM_OK" 5

# The flow skill is loaded on every flow; keep it at most 260 lines.
skill_lines="$(wc -l < "$(cd "$(dirname "$0")/.." && pwd)/skills/charles-flow/SKILL.md")"
if [ "$skill_lines" -le 260 ]; then
  echo "  PASS  charles-flow SKILL.md is $skill_lines lines (cap 260)"; pass=$((pass+1))
else
  echo "  FAIL  charles-flow SKILL.md is $skill_lines lines, over the 260 cap"; fail=$((fail+1))
fi

# The orphan census must fail closed when it cannot inspect the dispatch log.
CF="$BOX/census-fail"; mkdir -p "$CF"
( cd "$CF" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'orig\n' > a.ts && git add -A && git commit -qm init && printf 'changed\n' > a.ts ) >/dev/null 2>&1
NOJQ_BIN="$BOX/no-jq-bin"; mkdir -p "$NOJQ_BIN"
ln -s "$(command -v bash)" "$NOJQ_BIN/bash"
ln -s "$(command -v git)" "$NOJQ_BIN/git"
census_out="$(PATH="$NOJQ_BIN" bash "$US" "$CF" 2>&1)"; census_rc=$?
if [ "$census_rc" -eq 3 ] && grep -qi 'census impossible' <<<"$census_out"; then
  echo "  PASS  missing jq makes the orphan census fail closed"; pass=$((pass+1))
else
  echo "  FAIL  missing jq should return orphan code 3 (rc=$census_rc)"; fail=$((fail+1))
fi

mkdir -p "$CF/.charles"
printf '{malformed\n' > "$CF/.charles/dispatches.jsonl"
census_out="$(bash "$US" "$CF" 2>&1)"; census_rc=$?
if [ "$census_rc" -eq 3 ] && grep -qi 'census impossible' <<<"$census_out"; then
  echo "  PASS  malformed dispatch log makes the orphan census fail closed"; pass=$((pass+1))
else
  echo "  FAIL  malformed dispatch log should return orphan code 3 (rc=$census_rc)"; fail=$((fail+1))
fi

chmod 000 "$CF/.charles/dispatches.jsonl"
census_out="$(bash "$US" "$CF" 2>&1)"; census_rc=$?
chmod 644 "$CF/.charles/dispatches.jsonl"
if [ "$census_rc" -eq 3 ] && grep -qi 'census impossible' <<<"$census_out"; then
  echo "  PASS  unreadable dispatch log makes the orphan census fail closed"; pass=$((pass+1))
else
  echo "  FAIL  unreadable dispatch log should return orphan code 3 (rc=$census_rc)"; fail=$((fail+1))
fi

# --- [review-engine] review engine selection --------------------------------------------------
# Two models reviewing the same code overlapped on 1 finding out of 13, and
# review is the cheapest lane, so a second opinion is close to free.
RD="$BOX/reviewengine"; mkdir -p "$RD/bin" "$RD/docs"
printf '#!/usr/bin/env bash\necho "$@" > %s/args.txt\ncp changes.diff %s/review-captured.diff\n' "$RD" "$BOX" > "$RD/bin/codex"
chmod +x "$RD/bin/codex"
( cd "$RD" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'x\n' > a.ts && git add -A && git commit -qm init && printf 'changed\n' > a.ts ) >/dev/null 2>&1
printf '# Plan\n' > "$RD/docs/p.md"

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane review --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6.1-sol' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  review defaults to sol even though luna is the global default"; pass=$((pass+1))
else
  echo "  FAIL  review must default to sol"; fail=$((fail+1))
fi
if grep -q -- '-c model_reasoning_effort=medium' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  sol review defaults to medium effort"; pass=$((pass+1))
else
  echo "  FAIL  sol review must default to medium effort"; fail=$((fail+1))
fi
if [ -s "$BOX/review-captured.diff" ] && grep -q '^+changed$' "$BOX/review-captured.diff"; then
  echo "  PASS  review without --base uses the working-tree diff"; pass=$((pass+1))
else
  echo "  FAIL  review without --base must use the working-tree diff"; fail=$((fail+1))
fi

# --base reviews committed work from the chosen ref, plus changes made on top.
RB="$BOX/reviewbase"; RBBIN="$BOX/reviewbase-bin"; mkdir -p "$RB/docs" "$RBBIN"
printf '#!/usr/bin/env bash\necho "$@" > %s/base-args.txt\ncp changes.diff %s/base-captured.diff\n' "$BOX" "$BOX" > "$RBBIN/codex"
chmod +x "$RBBIN/codex"
( cd "$RB" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'base\n' > a.ts && git add -A && git commit -qm base ) >/dev/null 2>&1
base_ref="$(git -C "$RB" rev-parse HEAD)"
( cd "$RB" && printf 'committed\n' >> a.ts && git add -A && git commit -qm committed && printf 'working\n' >> a.ts ) >/dev/null 2>&1
printf '# Plan\n' > "$RB/docs/p.md"

PATH="$RBBIN:$PATH" CHARLES_STATE_DIR="$RB" bash "$RUN_SH" --lane review --dir "$RB" --plan "$RB/docs/p.md" --base "$base_ref" --timeout 5 "t" >/dev/null 2>&1
if [ $? -eq 0 ] && [ -s "$BOX/base-captured.diff" ] \
  && grep -q '^+committed$' "$BOX/base-captured.diff" \
  && grep -q '^+working$' "$BOX/base-captured.diff" \
  && [ -s "$BOX/base-args.txt" ]; then
  echo "  PASS  valid --base diff dispatches committed and working changes"; pass=$((pass+1))
else
  echo "  FAIL  valid --base must dispatch a non-empty committed-work diff"; fail=$((fail+1))
fi

# A branch behind its base: what landed on the base later is not a removal by the branch. Six real
# reviews raised "removes merged work" because the diff was taken against the tip.
( cd "$RB" && git stash -q && git checkout -q -b moved "$base_ref" && printf 'landed\n' > landed.ts && git add landed.ts \
  && git commit -qm landed && git checkout -q - && git stash pop -q ) >/dev/null 2>&1
rm -f "$BOX/base-captured.diff"
PATH="$RBBIN:$PATH" CHARLES_STATE_DIR="$RB" bash "$RUN_SH" --lane review --dir "$RB" --plan "$RB/docs/p.md" --base moved --timeout 5 "t" >/dev/null 2>&1
if git -C "$RB" cat-file -e moved:landed.ts 2>/dev/null && ! grep -q 'landed' "$BOX/base-captured.diff" \
  && grep -q '^+committed$' "$BOX/base-captured.diff" && grep -q '^+working$' "$BOX/base-captured.diff"; then
  echo "  PASS  --base on a branch that is behind shows only the branch's own changes"; pass=$((pass+1))
else
  echo "  FAIL  --base must not show the base's newer work as removed"; fail=$((fail+1))
fi

base_out="$(PATH="$RBBIN:$PATH" CHARLES_STATE_DIR="$RB" bash "$RUN_SH" --lane review --dir "$RB" --plan "$RB/docs/p.md" --base does-not-exist --timeout 5 "t" 2>&1)"; base_rc=$?
if [ "$base_rc" -eq 2 ] && grep -q "invalid --base ref 'does-not-exist'" <<<"$base_out"; then
  echo "  PASS  nonexistent --base ref exits 2"; pass=$((pass+1))
else
  echo "  FAIL  nonexistent --base ref should exit 2 (rc=$base_rc)"; fail=$((fail+1))
fi

nonreview_out="$(PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane implement --dir "$RD" --base HEAD --timeout 5 "t" 2>&1)"; nonreview_rc=$?
if [ "$nonreview_rc" -eq 2 ] && grep -q 'only valid with --lane review' <<<"$nonreview_out"; then
  echo "  PASS  --base is rejected outside the review lane"; pass=$((pass+1))
else
  echo "  FAIL  --base outside review should exit 2 (rc=$nonreview_rc)"; fail=$((fail+1))
fi

# --- [review-diff: review-engine] review diff boundaries and fail-closed assembly --------------------------
RDIFF="$BOX/reviewdiff"; RDIFFBIN="$BOX/reviewdiff-bin"; mkdir -p "$RDIFF/docs" "$RDIFF/.charles" "$RDIFFBIN"
RDIFF_STATE="$BOX/reviewdiff-state"
printf '#!/usr/bin/env bash\n: > %s/review-dispatched\ncp changes.diff %s/reviewdiff-captured.diff\n' \
  "$BOX" "$BOX" > "$RDIFFBIN/codex"
chmod +x "$RDIFFBIN/codex"
( cd "$RDIFF" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'base\n' > tracked.txt
  printf 'base charles\n' > .charles/state
  printf 'base config\n' > .charles.toml
  git add tracked.txt .charles.toml && git add -f .charles/state && git commit -qm base
  printf 'changed\n' > tracked.txt
  printf 'changed charles\n' > .charles/state
  printf 'changed config\n' > .charles.toml ) >/dev/null 2>&1
printf '# outside plan sentinel\n' > "$BOX/outside-review-plan.md"

rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
outside_review_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" bash "$RUN_SH" \
  --lane review --dir "$RDIFF" --plan "$BOX/outside-review-plan.md" --timeout 5 "t" 2>&1)"; outside_review_rc=$?
if [ "$outside_review_rc" -eq 0 ] && [ -s "$BOX/reviewdiff-captured.diff" ] \
  && grep -q '^+changed$' "$BOX/reviewdiff-captured.diff" \
  && ! grep -qF 'outside plan sentinel' "$BOX/reviewdiff-captured.diff" \
  && ! grep -qF 'changed charles' "$BOX/reviewdiff-captured.diff" \
  && grep -qF 'changed config' "$BOX/reviewdiff-captured.diff"; then
  echo "  PASS  outside plan keeps tracked review changes (incl. .charles.toml) and excludes internal scratch"; pass=$((pass+1))
else
  echo "  FAIL  outside plan must keep tracked changes incl. .charles.toml and exclude .charles scratch (rc=$outside_review_rc)"; fail=$((fail+1))
fi

# A failing TRACKED diff must refuse, never fall through to untracked-only.
# The incident: --plan outside --dir made the tracked halves fatal while the
# untracked enumeration (a case filter, not the exclude pathspec) still appended
# its additions, so changes.diff was PARTIAL. The reviewer graded plausible input
# and reported every tracked change as absent. Partial is worse than empty:
# empty announces itself, partial does not.
printf 'untracked\n' > "$RDIFF/untracked-sentinel.txt"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = diff ] && { echo "fatal: simulated" >&2; exit 128; }; done\nexec %s "$@"\n' \
  "$(command -v git)" > "$RDIFFBIN/git"
chmod +x "$RDIFFBIN/git"
rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
trkfail_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" bash "$RUN_SH" \
  --lane review --dir "$RDIFF" --plan "$BOX/outside-review-plan.md" --timeout 5 "t" 2>&1)"; trkfail_rc=$?
rm -f "$RDIFFBIN/git" "$RDIFF/untracked-sentinel.txt"
if [ "$trkfail_rc" -ne 0 ] && grep -qF 'git error while assembling review diff' <<<"$trkfail_out" \
  && [ ! -f "$BOX/review-dispatched" ]; then
  echo "  PASS  a failing tracked diff refuses instead of grading untracked-only"; pass=$((pass+1))
else
  echo "  FAIL  a failing tracked diff must refuse before dispatch (rc=$trkfail_rc)"; fail=$((fail+1))
fi

# Staged changes must appear ONCE. `git diff HEAD` already covers staged and
# unstaged; a second `--cached` pass appended every staged hunk again, so the
# reviewer saw duplicates of exactly the changes most likely to be mid-commit.
printf 'staged-sentinel\n' > "$RDIFF/staged.txt"
( cd "$RDIFF" && git add staged.txt ) >/dev/null 2>&1
rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
staged_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" bash "$RUN_SH" \
  --lane review --dir "$RDIFF" --plan "$BOX/outside-review-plan.md" --timeout 5 "t" 2>&1)"; staged_rc=$?
staged_hits="$(grep -c '^+staged-sentinel$' "$BOX/reviewdiff-captured.diff" 2>/dev/null || echo 0)"
( cd "$RDIFF" && git rm -q --cached staged.txt ) >/dev/null 2>&1; rm -f "$RDIFF/staged.txt"
if [ "$staged_rc" -eq 0 ] && [ "$staged_hits" -eq 1 ]; then
  echo "  PASS  a staged change appears once in the review diff"; pass=$((pass+1))
else
  echo "  FAIL  staged change must appear exactly once (hits=$staged_hits rc=$staged_rc)"; fail=$((fail+1))
fi

printf '# inside plan sentinel\n' > "$RDIFF/docs/inside.md"
rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
inside_review_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" bash "$RUN_SH" \
  --lane review --dir "$RDIFF" --plan "$RDIFF/docs/inside.md" --timeout 5 "t" 2>&1)"; inside_review_rc=$?
if [ "$inside_review_rc" -eq 0 ] && [ -s "$BOX/reviewdiff-captured.diff" ] \
  && grep -q '^+changed$' "$BOX/reviewdiff-captured.diff" \
  && ! grep -qF 'inside plan sentinel' "$BOX/reviewdiff-captured.diff" \
  && ! grep -qF 'changed charles' "$BOX/reviewdiff-captured.diff" \
  && grep -qF 'changed config' "$BOX/reviewdiff-captured.diff"; then
  echo "  PASS  inside plan stays excluded; .charles.toml change is kept"; pass=$((pass+1))
else
  echo "  FAIL  inside plan must be excluded and keep the .charles.toml change (rc=$inside_review_rc)"; fail=$((fail+1))
fi

# A repo whose ONLY change is .charles.toml must still yield a reviewable diff.
RCFG="$BOX/reviewcfg"; mkdir -p "$RCFG"
( cd "$RCFG" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'base config\n' > .charles.toml && git add .charles.toml && git commit -qm base
  printf 'changed config\n' > .charles.toml ) >/dev/null 2>&1
rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
cfgonly_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" bash "$RUN_SH" \
  --lane review --dir "$RCFG" --plan "$BOX/outside-review-plan.md" --timeout 5 "t" 2>&1)"; cfgonly_rc=$?
if [ "$cfgonly_rc" -eq 0 ] && grep -qF '+changed config' "$BOX/reviewdiff-captured.diff" 2>/dev/null \
  && ! grep -qF 'nothing to review' <<<"$cfgonly_out"; then
  echo "  PASS  a .charles.toml-only change is reviewed, not an empty diff"; pass=$((pass+1))
else
  echo "  FAIL  .charles.toml-only change must produce a review diff (rc=$cfgonly_rc)"; fail=$((fail+1))
fi

RDIFF_REAL_GIT="$(command -v git)"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'case "${CHARLES_FAIL_GIT:-}" in' \
  '  head) [ "${1:-}" = "-C" ] && [ "${3:-}" = "diff" ] && [ "${4:-}" = "HEAD" ] ;;' \
  '  untracked) [ "${1:-}" = "-C" ] && [ "${3:-}" = "ls-files" ] ;;' \
  '  *) false ;;' \
  'esac' \
  'if [ "$?" -eq 0 ]; then' \
  '  echo "fatal: synthetic git assembly failure" >&2' \
  '  exit 91' \
  'fi' \
  "exec \"$RDIFF_REAL_GIT\" \"\$@\"" > "$RDIFFBIN/git"
chmod +x "$RDIFFBIN/git"
for fail_mode in head untracked; do
  rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
  git_error_out="$(CHARLES_FAIL_GIT="$fail_mode" PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RDIFF_STATE" \
    bash "$RUN_SH" --lane review --dir "$RDIFF" --plan "$RDIFF/docs/inside.md" --timeout 5 "t" 2>&1)"; git_error_rc=$?
  if [ "$git_error_rc" -ne 0 ] && grep -qF 'git error while assembling review diff' <<<"$git_error_out" \
    && ! grep -qF 'nothing to review (empty diff)' <<<"$git_error_out" \
    && [ ! -e "$BOX/review-dispatched" ]; then
    echo "  PASS  git $fail_mode failure refuses review input"; pass=$((pass+1))
  else
    echo "  FAIL  git $fail_mode failure must refuse distinctly (rc=$git_error_rc)"; fail=$((fail+1))
  fi
done

RCLEAN="$BOX/reviewclean"; mkdir -p "$RCLEAN/docs"
RCLEAN_STATE="$BOX/reviewclean-state"
( cd "$RCLEAN" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf 'clean\n' > tracked.txt
  printf '# clean plan\n' > docs/p.md
  git add -A && git commit -qm clean ) >/dev/null 2>&1
rm -f "$BOX/review-dispatched" "$BOX/reviewdiff-captured.diff"
clean_review_out="$(PATH="$RDIFFBIN:$PATH" CHARLES_STATE_DIR="$RCLEAN_STATE" bash "$RUN_SH" \
  --lane review --dir "$RCLEAN" --plan "$RCLEAN/docs/p.md" --timeout 5 "t" 2>&1)"; clean_review_rc=$?
if [ "$clean_review_rc" -eq 3 ] && grep -qF 'nothing to review (empty diff)' <<<"$clean_review_out" \
  && ! grep -qF 'git error while assembling review diff' <<<"$clean_review_out" \
  && [ ! -e "$BOX/review-dispatched" ]; then
  echo "  PASS  clean review tree keeps the empty-diff refusal"; pass=$((pass+1))
else
  echo "  FAIL  clean review tree must refuse as an empty diff (rc=$clean_review_rc)"; fail=$((fail+1))
fi

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane review --engine luna --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6-luna' "$RD/args.txt" 2>/dev/null \
  && grep -q -- '-c model_reasoning_effort=max' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  review with --engine luna defaults to max"; pass=$((pass+1))
else
  echo "  FAIL  review with --engine luna must default to max"; fail=$((fail+1))
fi

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane review --engine terra --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6-astra' "$RD/args.txt" 2>/dev/null \
  && grep -q -- '-c model_reasoning_effort=max' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  review with --engine terra defaults to max"; pass=$((pass+1))
else
  echo "  FAIL  review with --engine terra must default to max"; fail=$((fail+1))
fi

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane review --engine luna --effort medium --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6-luna' "$RD/args.txt" 2>/dev/null \
  && grep -q -- '-c model_reasoning_effort=medium' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  explicit --effort medium overrides luna review default"; pass=$((pass+1))
else
  echo "  FAIL  explicit --effort medium must override luna review default"; fail=$((fail+1))
fi

rm -f "$RD/args.txt"
luna_err="$(PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane explore --engine luna --dir "$RD" --timeout 5 "t" 2>&1 >/dev/null)"
if grep -q -- '-m gpt-6-luna' "$RD/args.txt" 2>/dev/null && grep -q -- '-p luna' "$RD/args.txt" 2>/dev/null \
  && grep -qF 'codex/gpt-6-luna' <<<"$luna_err"; then
  echo "  PASS  explore on luna passes -m gpt-6-luna and reports it"; pass=$((pass+1))
else
  echo "  FAIL  explore on luna must pass -m gpt-6-luna and report it"; fail=$((fail+1))
fi

rm -f "$RD/args.txt"
terra_err="$(PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane explore --engine terra --dir "$RD" --timeout 5 "t" 2>&1 >/dev/null)"
if grep -q -- '-m gpt-6-astra' "$RD/args.txt" 2>/dev/null && grep -q -- '-p terra' "$RD/args.txt" 2>/dev/null \
  && grep -qF 'codex/gpt-6-astra' <<<"$terra_err"; then
  echo "  PASS  explore on terra passes -m gpt-6-astra and reports it"; pass=$((pass+1))
else
  echo "  FAIL  explore on terra must pass -m gpt-6-astra and report it"; fail=$((fail+1))
fi

# --- [engine-switch: engine-routing review-engine] global engine switch -----------------------------------------------------
# Codex quota runs out; the lanes should move to another engine without a
# restart or a reinstall. The file is read at dispatch time, so they do.
printf 'deepseek\n' > "$RD/engine"
# CHARLES_PEAK_HOUR pins the clock: off-peak, so the deepseek pick stands.
PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" CHARLES_PEAK_HOUR=12 bash "$RUN_SH" --lane review --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-p deepseek' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  engine file switches the review lane to deepseek"; pass=$((pass+1))
else
  echo "  FAIL  engine file must switch the review lane"; fail=$((fail+1))
fi

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" bash "$RUN_SH" --lane review --engine terra --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6-astra' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  --engine still beats the engine file"; pass=$((pass+1))
else
  echo "  FAIL  --engine must override the engine file"; fail=$((fail+1))
fi

PATH="$RD/bin:$PATH" CHARLES_STATE_DIR="$RD" CHARLES_ENGINE=luna bash "$RUN_SH" --lane review --dir "$RD" --plan "$RD/docs/p.md" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-m gpt-6-luna' "$RD/args.txt" 2>/dev/null; then
  echo "  PASS  CHARLES_ENGINE beats the engine file"; pass=$((pass+1))
else
  echo "  FAIL  CHARLES_ENGINE must beat the engine file"; fail=$((fail+1))
fi
printf 'deepseek\n' > "$ED/engine"
# DeepSeek peak window: borrow luna on Codex quota; R8 applies luna's fast-mode
# selection to the substitution too.
PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_CODEX_SESSIONS_DIR="$R8/empty" CHARLES_PEAK_HOUR=07 bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if grep -q -- '-p luna' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  deepseek engine swaps to luna in a peak window"; pass=$((pass+1))
else
  echo "  FAIL  peak window must swap deepseek to luna"; fail=$((fail+1))
fi
if grep -q -- '--enable fast_mode' "$ED/args.txt" 2>/dev/null; then
  echo "  PASS  the peak swap runs luna with fast_mode enabled"; pass=$((pass+1))
else
  echo "  FAIL  peak-swapped luna must use fast_mode by default"; fail=$((fail+1))
fi

# The deepseek lane runs codex-ds.sh, not codex, so it needs its own HOME —
# without one these two cases would reach the real wrapper and bill a live call.
mkdir -p "$ED/home/.claude/skills/codex-deepseek/scripts"
printf '#!/usr/bin/env bash\ntouch %s/ds-ran\nprintf "ds\\n"\n' "$ED" \
  > "$ED/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"
chmod +x "$ED/home/.claude/skills/codex-deepseek/scripts/codex-ds.sh"

rm -f "$ED/ds-ran"
HOME="$ED/home" PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_PEAK_HOUR=12 bash "$RUN_SH" --lane implement --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if [ -e "$ED/ds-ran" ]; then
  echo "  PASS  off-peak keeps the deepseek engine"; pass=$((pass+1))
else
  echo "  FAIL  off-peak must stay on deepseek"; fail=$((fail+1))
fi

# the fallback path passes --engine deepseek explicitly; swapping it back to luna
# would send a failed luna dispatch straight back to luna.
rm -f "$ED/ds-ran"
HOME="$ED/home" PATH="$ED/bin:$PATH" CHARLES_STATE_DIR="$ED" CHARLES_PEAK_HOUR=07 bash "$RUN_SH" --lane implement --engine deepseek --dir "$ED" --timeout 5 "t" >/dev/null 2>&1
if [ -e "$ED/ds-ran" ]; then
  echo "  PASS  explicit --engine deepseek is never peak-swapped"; pass=$((pass+1))
else
  echo "  FAIL  explicit --engine deepseek must survive a peak window"; fail=$((fail+1))
fi
rm -f "$RD/engine" "$ED/engine"

# --- [sign-off] sign-off gate ------------------------------------------------------------
SG="$BOX/signoff"; mkdir -p "$SG/docs/specs"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n' > "$SG/docs/specs/no-section.md"
sg_run="$(bash "$RS" init "$SG" feature "sign-off gate" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
cp "$sg_run_md" "$SG/no-section.run.before"
cp "$SG/docs/specs/no-section.md" "$SG/no-section.spec.before"
no_section_out="$(bash "$RS" close "$SG" done --spec docs/specs/no-section.md 2>&1)"; no_section_rc=$?
if [ "$no_section_rc" -eq 6 ] && grep -qF 'docs/specs/no-section.md' <<<"$no_section_out" \
  && grep -qF '## Sign-off' <<<"$no_section_out"; then
  echo "  PASS  close refuses spec with no Sign-off section"; pass=$((pass+1))
else
  echo "  FAIL  missing Sign-off section should refuse with exit 6 (rc=$no_section_rc)"; fail=$((fail+1))
fi
if cmp -s "$sg_run_md" "$SG/no-section.run.before" \
  && cmp -s "$SG/docs/specs/no-section.md" "$SG/no-section.spec.before"; then
  echo "  PASS  no-section refusal leaves RUN.md and spec byte-identical"; pass=$((pass+1))
else
  echo "  FAIL  no-section refusal must leave RUN.md and spec byte-identical"; fail=$((fail+1))
fi
bash "$RS" close "$SG" forced --spec docs/specs/no-section.md --force >/dev/null 2>&1
if [ $? -eq 0 ]; then
  echo "  PASS  --force overrides missing Sign-off section"; pass=$((pass+1))
else
  echo "  FAIL  --force should override missing Sign-off section"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n\n- [ ] unticked requirement — no proof yet\n' \
  > "$SG/docs/specs/unticked.md"
sg_run="$(bash "$RS" init "$SG" feature "unticked sign-off" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
cp "$sg_run_md" "$SG/unticked.run.before"
cp "$SG/docs/specs/unticked.md" "$SG/unticked.spec.before"
unticked_out="$(bash "$RS" close "$SG" done --spec docs/specs/unticked.md 2>&1)"; unticked_rc=$?
if [ "$unticked_rc" -eq 6 ] && grep -qF 'docs/specs/unticked.md' <<<"$unticked_out" \
  && grep -qF 'unticked' <<<"$unticked_out"; then
  echo "  PASS  close refuses unticked sign-off requirement"; pass=$((pass+1))
else
  echo "  FAIL  unticked Sign-off should refuse with exit 6 (rc=$unticked_rc)"; fail=$((fail+1))
fi
if cmp -s "$sg_run_md" "$SG/unticked.run.before" \
  && cmp -s "$SG/docs/specs/unticked.md" "$SG/unticked.spec.before"; then
  echo "  PASS  unticked refusal leaves RUN.md and spec byte-identical"; pass=$((pass+1))
else
  echo "  FAIL  unticked refusal must leave RUN.md and spec byte-identical"; fail=$((fail+1))
fi
bash "$RS" close "$SG" forced --spec docs/specs/unticked.md --force >/dev/null 2>&1
if [ $? -eq 0 ]; then
  echo "  PASS  --force overrides unticked sign-off requirement"; pass=$((pass+1))
else
  echo "  FAIL  --force should override unticked Sign-off"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n\n- [x] checked requirement — selftest output\n' \
  > "$SG/docs/specs/ticked.md"
sg_run="$(bash "$RS" init "$SG" feature "ticked sign-off" 2>/dev/null)"
bash "$RS" close "$SG" done --spec docs/specs/ticked.md >/dev/null 2>&1
if [ $? -eq 0 ] && grep -q '^## Outcome$' "$SG/.charles/runs/$sg_run/RUN.md" \
  && grep -q '^## Run outcome' "$SG/docs/specs/ticked.md"; then
  echo "  PASS  close succeeds with every Sign-off box ticked"; pass=$((pass+1))
else
  echo "  FAIL  ticked Sign-off should allow close"; fail=$((fail+1))
fi

sg_run="$(bash "$RS" init "$SG" feature "no spec close" 2>/dev/null)"
bash "$RS" close "$SG" done >/dev/null 2>&1
if [ $? -eq 0 ] && grep -q '^## Outcome$' "$SG/.charles/runs/$sg_run/RUN.md"; then
  echo "  PASS  close without --spec remains unaffected"; pass=$((pass+1))
else
  echo "  FAIL  close without --spec should remain unaffected"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n' \
  > "$SG/docs/specs/empty.md"
sg_run="$(bash "$RS" init "$SG" feature "empty sign-off" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
cp "$sg_run_md" "$SG/empty.run.before"
cp "$SG/docs/specs/empty.md" "$SG/empty.spec.before"
empty_out="$(bash "$RS" close "$SG" done --spec docs/specs/empty.md 2>&1)"; empty_rc=$?
if [ "$empty_rc" -eq 6 ] && grep -qF 'section is empty' <<<"$empty_out"; then
  echo "  PASS  close refuses Sign-off section with no ticked line"; pass=$((pass+1))
else
  echo "  FAIL  empty Sign-off should refuse with exit 6 (rc=$empty_rc)"; fail=$((fail+1))
fi
if cmp -s "$sg_run_md" "$SG/empty.run.before" \
  && cmp -s "$SG/docs/specs/empty.md" "$SG/empty.spec.before"; then
  echo "  PASS  empty Sign-off refusal leaves RUN.md and spec byte-identical"; pass=$((pass+1))
else
  echo "  FAIL  empty Sign-off refusal must leave RUN.md and spec byte-identical"; fail=$((fail+1))
fi
bash "$RS" close "$SG" forced --spec docs/specs/empty.md --force >/dev/null 2>&1
if [ $? -eq 0 ] && grep -q '^## Outcome$' "$sg_run_md"; then
  echo "  PASS  --force overrides empty Sign-off refusal"; pass=$((pass+1))
else
  echo "  FAIL  --force should override empty Sign-off refusal"; fail=$((fail+1))
fi

mkdir -p "$BOX/outside"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n\n- [x] outside target — selftest output\n' \
  > "$BOX/outside/outside.md"
sg_run="$(bash "$RS" init "$SG" feature "outside spec" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
cp "$sg_run_md" "$SG/outside.run.before"
cp "$BOX/outside/outside.md" "$SG/outside.spec.before"
outside_out="$(bash "$RS" close "$SG" done --spec ../outside/outside.md 2>&1)"; outside_rc=$?
if [ "$outside_rc" -eq 6 ] && grep -qF 'outside the repository' <<<"$outside_out"; then
  echo "  PASS  close refuses --spec outside the repository"; pass=$((pass+1))
else
  echo "  FAIL  outside --spec should refuse with exit 6 (rc=$outside_rc)"; fail=$((fail+1))
fi
if cmp -s "$sg_run_md" "$SG/outside.run.before" \
  && cmp -s "$BOX/outside/outside.md" "$SG/outside.spec.before"; then
  echo "  PASS  outside-spec refusal leaves RUN.md and spec byte-identical"; pass=$((pass+1))
else
  echo "  FAIL  outside-spec refusal must leave RUN.md and spec byte-identical"; fail=$((fail+1))
fi
# --force is a bookkeeping override, not a licence to write outside the repo.
forced_out="$(bash "$RS" close "$SG" forced --spec ../outside/outside.md --force 2>&1)"; forced_rc=$?
if [ "$forced_rc" -eq 6 ] && grep -qF 'outside the repository' <<<"$forced_out" \
  && cmp -s "$sg_run_md" "$SG/outside.run.before" \
  && cmp -s "$BOX/outside/outside.md" "$SG/outside.spec.before"; then
  echo "  PASS  --force does not override the outside-spec boundary"; pass=$((pass+1))
else
  echo "  FAIL  --force must not write outside the repo (rc=$forced_rc)"; fail=$((fail+1))
fi

# the outside-spec run is still open now that --force cannot close it past the
# boundary; retire it without a spec so the next case has exactly one open run.
bash "$RS" close "$SG" "retired" >/dev/null 2>&1

# no realpath on PATH: a final symlink out of the repo must be refused, not
# written through. PATH is stripped to a shim dir holding everything but realpath.
mkdir -p "$BOX/norp"
# mirror the whole PATH into a shim dir, minus realpath itself
while IFS= read -r tp; do
  tn="${tp##*/}"
  [ "$tn" = "realpath" ] && continue
  [ -e "$BOX/norp/$tn" ] || ln -sf "$tp" "$BOX/norp/$tn" 2>/dev/null
done < <(find ${PATH//:/ } -maxdepth 1 \( -type f -perm -u+x -o -type l \) 2>/dev/null)
ln -sf "$BOX/outside/outside.md" "$SG/docs/specs/link.md"
sg_run="$(bash "$RS" init "$SG" feature "symlink spec" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
cp "$BOX/outside/outside.md" "$SG/link.spec.before"
link_out="$(PATH="$BOX/norp" bash "$RS" close "$SG" done --spec docs/specs/link.md 2>&1)"; link_rc=$?
if [ "$link_rc" -eq 6 ] && cmp -s "$BOX/outside/outside.md" "$SG/link.spec.before"; then
  echo "  PASS  symlinked --spec is refused when realpath is unavailable"; pass=$((pass+1))
else
  echo "  FAIL  symlinked --spec must not be written through (rc=$link_rc)"; fail=$((fail+1))
fi
bash "$RS" close "$SG" "retired" >/dev/null 2>&1

printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n## Sign-off\n\n- [x] in-repo target — selftest output\n' \
  > "$SG/docs/specs/inside.md"
sg_run="$(bash "$RS" init "$SG" feature "inside spec" 2>/dev/null)"
sg_run_md="$SG/.charles/runs/$sg_run/RUN.md"
bash "$RS" close "$SG" done --spec docs/specs/inside.md >/dev/null 2>&1
if [ $? -eq 0 ] && grep -q '^## Outcome$' "$sg_run_md" \
  && grep -q '^## Run outcome' "$SG/docs/specs/inside.md"; then
  echo "  PASS  ordinary in-repo --spec close still succeeds"; pass=$((pass+1))
else
  echo "  FAIL  ordinary in-repo --spec close should succeed"; fail=$((fail+1))
fi

# --- [docs-contracts] documentation contracts: background dispatch and UI router ---------------
# Keep this list documentation-only: executable `&` in dispatcher scripts is
# legitimate and is intentionally outside this assertion.
DOCS=(
  "$REPO_ROOT/skills/charles-flow/SKILL.md"
  "$REPO_ROOT/README.md"
  "$REPO_ROOT/agents/codex-reviewer.md"
  "$REPO_ROOT/commands/debug.md"
  "$REPO_ROOT/commands/fast-flow.md"
  "$REPO_ROOT/commands/polish.md"
  "$REPO_ROOT/commands/ui.md"
  "$REPO_ROOT/commands/status.md"
)
doc_background_bad="$(grep -nE 'nohup|codex-run.*[^&]&[[:space:]]*$|\$RUN.*[^&]&[[:space:]]*$' "${DOCS[@]}" 2>/dev/null || true)"
if [ -z "$doc_background_bad" ]; then
  echo "  PASS  instructional docs use no shell backgrounding"; pass=$((pass+1))
else
  echo "  FAIL  instructional docs contain shell backgrounding"; echo "        $doc_background_bad"; fail=$((fail+1))
fi

background_marker_missing=""
for doc in "${DOCS[@]}"; do
  case "$doc" in
    */skills/charles-flow/SKILL.md|*/README.md|*/agents/codex-reviewer.md|*/commands/debug.md|*/commands/fast-flow.md|*/commands/polish.md|*/commands/ui.md) \
      grep -qF 'run_in_background: true' "$doc" || background_marker_missing="$background_marker_missing ${doc#"$REPO_ROOT"/}" ;;
  esac
done
if [ -z "$background_marker_missing" ]; then
  echo "  PASS  explore/implement background docs name run_in_background"; pass=$((pass+1))
else
  echo "  FAIL  background docs missing run_in_background: true:$background_marker_missing"; fail=$((fail+1))
fi

review_doc="$REPO_ROOT/agents/codex-reviewer.md"
if grep -qF 'outer Bash' "$review_doc" \
  && grep -qF 'timeout: 600' "$review_doc" \
  && grep -qF '600s is the ceiling' "$review_doc" \
  && grep -qF 'defaults to' "$review_doc" \
  && grep -qF '120s' "$review_doc"; then
  echo "  PASS  foreground review documents the outer timeout limits"; pass=$((pass+1))
else
  echo "  FAIL  foreground review must document timeout: 600, the 600s ceiling, and 120s default"; fail=$((fail+1))
fi

ui_doc="$REPO_ROOT/commands/ui.md"
ui_green_line="$(grep -nF '"$SCRIPTS/green.sh" "$(pwd)"' "$ui_doc" | head -1 | cut -d: -f1)"
ui_init_line="$(grep -nF '"$SCRIPTS/run-state.sh" init' "$ui_doc" | head -1 | cut -d: -f1)"
if [ -n "$ui_green_line" ] && [ -n "$ui_init_line" ] && [ "$ui_green_line" -lt "$ui_init_line" ]; then
  echo "  PASS  UI runs baseline green before opening the run"; pass=$((pass+1))
else
  echo "  FAIL  UI baseline green must precede run-state init"; fail=$((fail+1))
fi
if grep -qF '"$SCRIPTS/run-state.sh" spec "$(pwd)" docs/specs/<plan>.md' "$ui_doc"; then
  echo "  PASS  UI binds the written plan with run-state spec"; pass=$((pass+1))
else
  echo "  FAIL  UI must bind the written plan with run-state spec"; fail=$((fail+1))
fi
ui_signoff_line="$(grep -nF '## Sign-off' "$ui_doc" | head -1 | cut -d: -f1)"
ui_close_line="$(grep -nF '"$SCRIPTS/run-state.sh" close' "$ui_doc" | head -1 | cut -d: -f1)"
if grep -qF 'run-state.sh" item "$(pwd)" FAILED' "$ui_doc" \
  && [ -n "$ui_signoff_line" ] && [ -n "$ui_close_line" ] \
  && [ "$ui_signoff_line" -lt "$ui_close_line" ] \
  && grep -qF 'unsourced working-tree changes' "$REPO_ROOT/commands/status.md"; then
  echo "  PASS  UI records failed receipts, signs off before close, and status names unsourced changes"; pass=$((pass+1))
else
  echo "  FAIL  UI/status lifecycle wording is incomplete"; fail=$((fail+1))
fi

flow_skill="$REPO_ROOT/skills/charles-flow/SKILL.md"
if grep -qF '## Select by work-kind' "$flow_skill" \
  && grep -qF '| Work-kind | Destination |' "$flow_skill" \
  && grep -qF '| UI/UX work — router, not a flow |' "$flow_skill" \
  && grep -qF 'This one is a **router, not a flow**' "$flow_skill"; then
  echo "  PASS  flow selector table keeps UI as a router"; pass=$((pass+1))
else
  echo "  FAIL  flow selector table must keep UI as a router"; fail=$((fail+1))
fi
if grep -qE 'top-level bullets.*optional.*\[ \].*\[x\].*\[X\]' "$flow_skill" \
  && grep -qF '`**ID`' "$flow_skill" \
  && grep -qE 'terminated by.*\*\*.*whitespace.*dot' "$flow_skill" \
  && grep -qE 'non-digit.*end of line' "$flow_skill" \
  && grep -qF -- 'Example: `- [ ] **R1**' "$flow_skill" \
  && grep -qF 'IDs below `## Sign-off`' "$flow_skill" \
  && grep -qF 'do not count for dispatch' "$flow_skill"; then
  echo "  PASS  flow docs spell out dispatchable requirement bullets"; pass=$((pass+1))
else
  echo "  FAIL  flow docs must spell out dispatchable requirement bullets"; fail=$((fail+1))
fi

# Small debug fixes take a short path: no spec, run-state or review, one final green.
debug_doc="$REPO_ROOT/commands/debug.md"
short_body="$(awk '/^## Small fix: the short path$/{on=1;next} /^## /{on=0} on' "$debug_doc")"
short_line="$(grep -nF '## Small fix: the short path' "$debug_doc" | head -1 | cut -d: -f1)"
full_line="$(grep -nF '## Full loop' "$debug_doc" | head -1 | cut -d: -f1)"
short_ok=1
for want in 'auth, permissions or tenant scoping' 'money or billing' 'migrations or schema' \
  'deletes or other data loss' 'concurrency' 'own machinery' 'at most 2 non-test source files' \
  'the spec doc' 'the review lane' 'switch to' 'green.sh" "$(pwd)"` once, at the end' \
  'any grepped caller' 'external writes' '.charles.toml' 'watch it fail' 'roles, seats' 'Unsure whether it is risky: it is.'; do
  grep -qF -- "$want" <<<"$short_body" || { short_ok=0; echo "        missing: $want"; }
done
if [ "$short_ok" = 1 ] && [ -n "$short_line" ] && [ -n "$full_line" ] && [ "$short_line" -lt "$full_line" ] \
  && [ "$(printf '%s' "$short_body" | grep -oF '$SCRIPTS/green.sh' | wc -l)" -eq 1 ] \
  && ! grep -qE 'run-state\.sh`? (init|phase|close)' <<<"$short_body" \
  && grep -qF 'short path at the top of `commands/debug.md`' "$flow_skill"; then
  echo "  PASS  debug short path comes first, names the risk limits and skips the paperwork"; pass=$((pass+1))
else
  echo "  FAIL  debug short path is missing, out of order or incomplete"; fail=$((fail+1))
fi

# --- [grill-gate: hardening req-scope] R5 grill gate ------------------------------------------------------------
R5DIR="$BOX/r5-grill"; mkdir -p "$R5DIR/bin" "$R5DIR/docs/specs" "$R5DIR/.charles/runs/open-run"
cp "$REQDIR/bin/codex" "$R5DIR/bin/codex"
r5_run_md="$R5DIR/.charles/runs/open-run/RUN.md"
r5_log="$R5DIR/.charles/dispatches.jsonl"

printf '# Plan\n\n- [ ] **R1. ungrilled**\n' > "$R5DIR/docs/specs/ungrilled.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/ungrilled.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$r5_run_md"
r5_out="$(PATH="$R5DIR/bin:$PATH" CHARLES_STATE_DIR="$R5DIR/state" \
  CHARLES_LANE_MARKER="$R5DIR/lane-ran" \
  bash "$RUN_SH" --lane implement --dir "$R5DIR" --req R1 --no-fallback --timeout 2 "r5 ungrilled" 2>&1)"; r5_rc=$?
if [ "$r5_rc" -eq 0 ] \
  && grep -qF 'WARN — spec docs/specs/ungrilled.md has no' <<<"$r5_out" \
  && [ -e "$R5DIR/lane-ran" ] && jq -e 'select(.event == "start")' "$r5_log" >/dev/null 2>&1; then
  echo "  PASS  R5 warns on an ungrilled spec and still dispatches"; pass=$((pass+1))
else
  echo "  FAIL  R5 must warn, not refuse, an ungrilled spec (rc=$r5_rc): $r5_out"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n- Reviewer note: first section has no marker.\n\n## Grill verdict\n\n- Rounds: 2\n\n- [ ] **R1. duplicate heading**\n' > "$R5DIR/docs/specs/duplicate.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/duplicate.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$r5_run_md"
r5_duplicate_out="$(PATH="$R5DIR/bin:$PATH" CHARLES_STATE_DIR="$R5DIR/state" \
  bash "$RUN_SH" --lane implement --dir "$R5DIR" --req R1 --validate-only --no-fallback --timeout 2 \
  "r5 duplicate verdict" 2>&1)"; r5_duplicate_rc=$?
if [ "$r5_duplicate_rc" -eq 0 ] \
  && grep -qF 'WARN — spec docs/specs/duplicate.md has no' <<<"$r5_duplicate_out"; then
  echo "  PASS  R5 uses only the first duplicate Grill verdict section (warns)"; pass=$((pass+1))
else
  echo "  FAIL  R5 must warn on a marker found only in a duplicate verdict section (rc=$r5_duplicate_rc): $r5_duplicate_out"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n- Rounds: 2\n\n- [ ] **R1. rounds acceptance**\n' > "$R5DIR/docs/specs/rounds.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/rounds.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$r5_run_md"
r5_out="$(PATH="$R5DIR/bin:$PATH" CHARLES_STATE_DIR="$R5DIR/state" \
  bash "$RUN_SH" --lane implement --dir "$R5DIR" --req R1 --no-fallback --timeout 2 "r5 rounds" 2>&1)"; r5_rc=$?
if [ "$r5_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .grill == "rounds")' "$r5_log" >/dev/null 2>&1 \
  && jq -e 'select(.event == "end" and .grill == "rounds")' "$r5_log" >/dev/null 2>&1; then
  echo "  PASS  R5 accepts a Rounds verdict and records it on both events"; pass=$((pass+1))
else
  echo "  FAIL  R5 must accept and record a Rounds verdict (rc=$r5_rc): $r5_out"; fail=$((fail+1))
fi

: > "$r5_log"
printf '# Plan\n\n## Grill verdict\n\nGrill waived: UI router has no grill step by design.\n\n- [ ] **R1. waiver acceptance**\n' > "$R5DIR/docs/specs/waiver.md"
printf '# Run open-run\n\n- flow: ui\n- spec: docs/specs/waiver.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$r5_run_md"
r5_out="$(PATH="$R5DIR/bin:$PATH" CHARLES_STATE_DIR="$R5DIR/state" \
  bash "$RUN_SH" --lane implement --dir "$R5DIR" --req R1 --no-fallback --timeout 2 "r5 waiver" 2>&1)"; r5_rc=$?
if [ "$r5_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .grill == "waived")' "$r5_log" >/dev/null 2>&1 \
  && jq -e 'select(.event == "end" and .grill == "waived")' "$r5_log" >/dev/null 2>&1; then
  echo "  PASS  R5 accepts a non-empty waiver and records it on both events"; pass=$((pass+1))
else
  echo "  FAIL  R5 must accept and record a waiver (rc=$r5_rc): $r5_out"; fail=$((fail+1))
fi

printf '# Plan\n\n## Grill verdict\n\n_(pending)_\n\n- [ ] **R1. pending verdict**\n' > "$R5DIR/docs/specs/pending.md"
printf '# Run open-run\n\n- flow: feature\n- spec: docs/specs/pending.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' > "$r5_run_md"
r5_out="$(PATH="$R5DIR/bin:$PATH" CHARLES_STATE_DIR="$R5DIR/state" \
  bash "$RUN_SH" --lane implement --dir "$R5DIR" --req R1 --validate-only --no-fallback --timeout 2 "r5 pending" 2>&1)"; r5_rc=$?
if [ "$r5_rc" -eq 0 ] \
  && grep -qF 'WARN — spec docs/specs/pending.md has no' <<<"$r5_out"; then
  echo "  PASS  R5 warns on a placeholder pending verdict"; pass=$((pass+1))
else
  echo "  FAIL  R5 must warn on a placeholder pending verdict (rc=$r5_rc): $r5_out"; fail=$((fail+1))
fi

printf '# Plan\n\n- [ ] **R1. parallel ungrilled**\n' > "$PD/r10-repo/docs/specs/parallel-ungrilled.md"
printf '[{"name":"alpha","files":["r5-parallel-alpha"],"task":"x","req":["R1"]},{"name":"beta","files":["r5-parallel-beta"],"task":"x","req":["R1"]}]\n' \
  > "$PD/r10-repo/docs/specs/parallel-ungrilled.chunks.json"
mkdir -p "$PD/r10-repo/.charles/runs/r5-parallel"
printf '# Run r5-parallel\n\n- flow: feature\n- spec: docs/specs/parallel-ungrilled.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$PD/r10-repo/.charles/runs/r5-parallel/RUN.md"
r5_parallel_out="$(PATH="$PD/bin:$PATH" CHARLES_STATE_DIR="$PD/state" \
  bash "$PARALLEL" "$PD/r10-repo" "$PD/r10-repo/docs/specs/parallel-ungrilled.chunks.json" \
  --run r5-parallel --no-green 2>&1)"; r5_parallel_rc=$?
# Reaching dispatch proves preflight accepted the ungrilled spec; the fixture's chunks are rejected later on purpose.
if grep -qF 'dispatching 2 chunks in parallel' <<<"$r5_parallel_out" && ! grep -qF 'was refused' <<<"$r5_parallel_out"; then
  echo "  PASS  parallel-chunks does not refuse an ungrilled spec"; pass=$((pass+1))
else
  echo "  FAIL  parallel-chunks must not refuse an ungrilled spec (rc=$r5_parallel_rc): $r5_parallel_out"; fail=$((fail+1))
fi

# --- [review-coverage: req-scope] R6 review coverage -------------------------------------------------------
# Use the real dispatcher and status scripts with the existing fake codex lane;
# reviews are receipt fixtures, never live model calls.
R6DIR="$BOX/r6-review-scope"; mkdir -p "$R6DIR/bin" "$R6DIR/docs/specs" "$R6DIR/.charles/runs/run-a"
cp "$REQDIR/bin/codex" "$R6DIR/bin/codex"
printf 'green = "true"\n' > "$R6DIR/.charles.toml"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. review scope**\n' > "$R6DIR/docs/specs/plan.md"
printf '# Run run-a\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$R6DIR/.charles/runs/run-a/RUN.md"
( cd "$R6DIR" && git init -q && git config user.name tester && git config user.email tester@example.invalid && \
  printf 'base\n' > tracked && git add .charles.toml docs/specs/plan.md tracked && git commit -qm init ) >/dev/null 2>&1
r6_impl_out="$(PATH="$R6DIR/bin:$PATH" CHARLES_STATE_DIR="$R6DIR/state" \
  bash "$RUN_SH" --lane implement --allow-main-tree --dir "$R6DIR" --req R1 --no-fallback --timeout 2 "r6 implement" 2>&1)"; r6_impl_rc=$?
r6_spec_path="$(realpath "$R6DIR/docs/specs/plan.md")"
r6_impl_ts="$(jq -r 'select(.event == "end" and .lane == "implement") | .ts' \
  "$R6DIR/.charles/dispatches.jsonl" 2>/dev/null | tail -1)"
r6_identity_ok=0
if jq -e -s --arg f run-a --arg s "$r6_spec_path" \
  'length > 0 and all(.[]; (.flow_run_id == $f and .spec_path == $s))' \
  "$R6DIR/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  r6_identity_ok=1
fi
printf '\n## Outcome\n\nfixture closed\n' >> "$R6DIR/.charles/runs/run-a/RUN.md"
r6_review_b_ts="$(date -u -d "${r6_impl_ts:-1970-01-01T00:00:00Z} + 1 second" +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"end","lane":"review","engine":"review","model":"m","rc":0,"run":"dispatch-b","dir":"%s","task":"run B","flow_run_id":"run-b","spec_path":"%s/other.md"}\n' \
  "$r6_review_b_ts" "$R6DIR" "$R6DIR/docs/specs" >> "$R6DIR/.charles/dispatches.jsonl"
r6_cross_out="$(CHARLES_STATE_DIR="$R6DIR/state" bash "$FS" "$R6DIR" 2>&1)"; r6_cross_rc=$?
if [ "$r6_impl_rc" -eq 0 ] && [ "$r6_identity_ok" -eq 1 ] && [ "$r6_cross_rc" -eq 1 ] \
  && grep -q 'ISSUE.*1 implement dispatch(es) never reviewed' <<<"$r6_cross_out"; then
  echo "  PASS  R6 run B review does not clear run A implement (fields recorded)"; pass=$((pass+1))
else
  echo "  FAIL  R6 review coverage must stay within its run (rc=$r6_cross_rc, implement rc=$r6_impl_rc): $r6_cross_out"; fail=$((fail+1))
fi

r6_legacy_review_ts="$(date -u -d "${r6_impl_ts:-1970-01-01T00:00:00Z} + 3 seconds" +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"end","lane":"review","engine":"review","model":"m","rc":0,"run":"dispatch-legacy","dir":"%s","task":"legacy review"}\n' \
  "$r6_legacy_review_ts" "$R6DIR" >> "$R6DIR/.charles/dispatches.jsonl"
r6_legacy_out="$(CHARLES_STATE_DIR="$R6DIR/state" bash "$FS" "$R6DIR" 2>&1)"; r6_legacy_rc=$?
if [ "$r6_legacy_rc" -eq 0 ] && ! grep -q 'never reviewed' <<<"$r6_legacy_out"; then
  echo "  PASS  R6 legacy review clears an identity-bearing implement"; pass=$((pass+1))
else
  echo "  FAIL  R6 legacy review must clear an identity-bearing implement (rc=$r6_legacy_rc): $r6_legacy_out"; fail=$((fail+1))
fi

r6_review_a_ts="$(date -u -d "${r6_impl_ts:-1970-01-01T00:00:00Z} + 2 seconds" +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"end","lane":"review","engine":"review","model":"m","rc":0,"run":"dispatch-c","dir":"%s","task":"same run","flow_run_id":"run-a","spec_path":"%s"}\n' \
  "$r6_review_a_ts" "$R6DIR" "$r6_spec_path" >> "$R6DIR/.charles/dispatches.jsonl"
r6_same_out="$(CHARLES_STATE_DIR="$R6DIR/state" bash "$FS" "$R6DIR" 2>&1)"; r6_same_rc=$?
if [ "$r6_same_rc" -eq 0 ] && ! grep -q 'never reviewed' <<<"$r6_same_out"; then
  echo "  PASS  R6 same-run review clears the implement"; pass=$((pass+1))
else
  echo "  FAIL  R6 same-run review must clear the implement (rc=$r6_same_rc): $r6_same_out"; fail=$((fail+1))
fi

: > "$R6DIR/.charles/dispatches.jsonl"
r6_old_i1="$(date -u -d '3 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
r6_old_review="$(date -u -d '2 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
r6_old_i2="$(date -u -d '1 minute ago' +%Y-%m-%dT%H:%M:%SZ)"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"old-implement-a","dir":"%s","task":"old A"}\n' \
  "$r6_old_i1" "$R6DIR" > "$R6DIR/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"review","engine":"review","model":"m","rc":0,"run":"old-review-b","dir":"%s","task":"old B"}\n' \
  "$r6_old_review" "$R6DIR" >> "$R6DIR/.charles/dispatches.jsonl"
printf '{"ts":"%s","event":"end","lane":"implement","engine":"luna","model":"m","rc":0,"run":"old-implement-c","dir":"%s","task":"old C"}\n' \
  "$r6_old_i2" "$R6DIR" >> "$R6DIR/.charles/dispatches.jsonl"
r6_old_out="$(CHARLES_STATE_DIR="$R6DIR/state" bash "$FS" "$R6DIR" 2>&1)"; r6_old_rc=$?
if [ "$r6_old_rc" -eq 1 ] && grep -q 'ISSUE.*1 implement dispatch(es) never reviewed' <<<"$r6_old_out" \
  && grep -q 'repo total: 2 implements, 1 reviews' <<<"$r6_old_out" \
  && jq -e -s 'all(.[]; (has("flow_run_id") | not) and (has("spec_path") | not))' "$R6DIR/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  R6 old-format records retain global review behavior"; pass=$((pass+1))
else
  echo "  FAIL  R6 old-format records must match the prior global result (rc=$r6_old_rc): $r6_old_out"; fail=$((fail+1))
fi

# --- [release-flow] release flow coverage ----------------------------------------------------
if jq -e '
  def strings: type == "array" and all(.[]; type == "string");
  . as $root |
  ($root | type == "object") and
  all(["feature", "debug", "polish", "ui", "release", "fast"][];
    . as $flow |
    ($root[$flow] | type == "object") and
    ($root[$flow].phases | type == "object") and
    ($root[$flow].first | type == "string") and
    ($root[$flow].terminal | strings) and
    ([$root[$flow].phases[] | type == "object" and (.next | strings) and (.proof | type == "string")] | all)
  ) and
  ($root.release.first == "guard") and
  ($root.release.terminal == ["ship"]) and
  ($root.release.phases.guard.next == ["green"]) and
  ($root.release.phases.green.next == ["version"]) and
  ($root.release.phases.version.next == ["ship"]) and
  ($root.release.phases.ship.next == ["close"])
' "$FLOW_JSON" >/dev/null 2>&1; then
  echo "  PASS  flow.json validates all six flows, including fast and release"; pass=$((pass+1))
else
  echo "  FAIL  flow.json must structurally validate the fast and release flows"; fail=$((fail+1))
fi

RELEASE_FLOW="$BOX/flow-release"; mkdir -p "$RELEASE_FLOW"
release_init="$(bash "$RS" init "$RELEASE_FLOW" release "release fixture" 2>"$RELEASE_FLOW/init.err")"; release_init_rc=$?
release_run="$RELEASE_FLOW/.charles/runs/$release_init/RUN.md"
release_guard_out="$(bash "$RS" phase "$RELEASE_FLOW" guard "clean .claude-plugin/" 2>"$RELEASE_FLOW/guard.err")"; release_guard_rc=$?
release_status="$(bash "$FS" "$RELEASE_FLOW" 2>&1)"; release_status_rc=$?
if [ "$release_status_rc" -eq 1 ] && [ "$release_guard_rc" -eq 0 ] \
  && grep -q 'expected next: green' <<<"$release_status" \
  && ! grep -qi 'not in flow.json' <<<"$release_status"; then
  echo "  PASS  release flow-status gives phase guidance"; pass=$((pass+1))
else
  echo "  FAIL  release flow-status must guide the next phase (rc=$release_status_rc): $release_status"; fail=$((fail+1))
fi

release_phase_rc="$release_guard_rc"
bash "$RS" phase "$RELEASE_FLOW" green "green command passed" >/dev/null 2>&1 || release_phase_rc=1
bash "$RS" phase "$RELEASE_FLOW" version "version fields written" >/dev/null 2>&1 || release_phase_rc=1
bash "$RS" phase "$RELEASE_FLOW" ship "installed cache verified" >/dev/null 2>&1 || release_phase_rc=1
release_close_out="$(bash "$RS" close "$RELEASE_FLOW" "release fixture complete" 2>&1)"; release_close_rc=$?
if [ "$release_init_rc" -eq 0 ] && [ "$release_phase_rc" -eq 0 ] \
  && [ "$release_close_rc" -eq 0 ] && [ -f "$release_run" ] \
  && grep -q ' guard$' "$release_run" \
  && grep -q ' green$' "$release_run" \
  && grep -q ' version$' "$release_run" \
  && grep -q ' ship$' "$release_run" \
  && grep -q '^## Outcome$' "$release_run"; then
  echo "  PASS  release run opens, records phases, and closes normally"; pass=$((pass+1))
else
  echo "  FAIL  release run must use init, phase, and normal close (init rc=$release_init_rc, phase rc=$release_phase_rc, close rc=$release_close_rc): $release_close_out"; fail=$((fail+1))
fi

# --- [ops-flow] ops flow coverage --------------------------------------------------------
if jq -e '
  def strings: type == "array" and all(.[]; type == "string");
  . as $root |
  ($root | type == "object") and
  ($root.ops | type == "object") and
  ($root.ops.phases | type == "object") and
  ($root.ops.first == "survey") and
  ($root.ops.terminal == ["report"]) and
  ([$root.ops.phases[] | type == "object" and (.next | strings) and (.proof | type == "string")] | all) and
  ($root.ops.phases.survey.next == ["select"]) and
  ($root.ops.phases.select.next == ["recover"]) and
  ($root.ops.phases.recover.next == ["report"]) and
  ($root.ops.phases.report.next == ["close"])
' "$FLOW_JSON" >/dev/null 2>&1; then
  echo "  PASS  flow.json structurally validates the ops flow"; pass=$((pass+1))
else
  echo "  FAIL  flow.json must structurally validate the ops flow"; fail=$((fail+1))
fi

OPS_FLOW="$BOX/flow-ops"; mkdir -p "$OPS_FLOW"
ops_init="$(bash "$RS" init "$OPS_FLOW" ops "ops fixture" 2>"$OPS_FLOW/init.err")"; ops_init_rc=$?
ops_status="$(bash "$FS" "$OPS_FLOW" 2>&1)"; ops_status_rc=$?
if [ "$ops_init_rc" -eq 0 ] && [ "$ops_status_rc" -eq 1 ] \
  && grep -q 'expected next: survey' <<<"$ops_status" \
  && ! grep -q "flow 'ops' is not in flow.json" <<<"$ops_status"; then
  echo "  PASS  ops flow-status gives phase guidance"; pass=$((pass+1))
else
  echo "  FAIL  ops flow-status must guide the first phase (init rc=$ops_init_rc, status rc=$ops_status_rc): $ops_status"; fail=$((fail+1))
fi

ops_run="$OPS_FLOW/.charles/runs/$ops_init/RUN.md"
ops_phase_rc=0
for ops_phase in survey select recover report; do
  bash "$RS" phase "$OPS_FLOW" "$ops_phase" "ops fixture $ops_phase" >/dev/null 2>"$OPS_FLOW/$ops_phase.err" || ops_phase_rc=1
done
ops_close_out="$(bash "$RS" close "$OPS_FLOW" "ops fixture complete" 2>&1)"; ops_close_rc=$?
if [ "$ops_init_rc" -eq 0 ] && [ "$ops_phase_rc" -eq 0 ] \
  && [ "$ops_close_rc" -eq 0 ] && [ -f "$ops_run" ] \
  && grep -q ' survey$' "$ops_run" \
  && grep -q ' select$' "$ops_run" \
  && grep -q ' recover$' "$ops_run" \
  && grep -q ' report$' "$ops_run" \
  && grep -q '^## Outcome$' "$ops_run"; then
  echo "  PASS  ops run opens, records phases, and closes normally"; pass=$((pass+1))
else
  echo "  FAIL  ops run must use init, phase, and normal close (init rc=$ops_init_rc, phase rc=$ops_phase_rc, close rc=$ops_close_rc): $ops_close_out"; fail=$((fail+1))
fi

OPS_SWEEP_ROOT="$BOX/ops-sweep-root"
OPS_SWEEP_REPO="$OPS_SWEEP_ROOT/fixture-repo"
OPS_SWEEP_RUN="$OPS_SWEEP_REPO/.charles/runs/open-run/RUN.md"
mkdir -p "$(dirname "$OPS_SWEEP_RUN")"
printf 'green = "true"\n' > "$OPS_SWEEP_REPO/.charles.toml"
printf '# Run open-run\n\n- flow: feature\n- goal: read-only sweep\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$OPS_SWEEP_RUN"
ops_sweep_paths_before="$(find "$OPS_SWEEP_ROOT" -print | sort)"
ops_sweep_content_before="$(sha256sum "$OPS_SWEEP_RUN")"
ops_sweep_out="$(bash "$SWEEP" "$OPS_SWEEP_ROOT" 2>&1)"; ops_sweep_rc=$?
ops_sweep_paths_after="$(find "$OPS_SWEEP_ROOT" -print | sort)"
ops_sweep_content_after="$(sha256sum "$OPS_SWEEP_RUN")"
if [ "$ops_sweep_rc" -eq 0 ] \
  && grep -qF 'fixture-repo · open-run' <<<"$ops_sweep_out" \
  && [ -f "$OPS_SWEEP_RUN" ] \
  && ! grep -q '^## Outcome$' "$OPS_SWEEP_RUN" \
  && ! grep -q '^## Abandoned$' "$OPS_SWEEP_RUN" \
  && [ "$ops_sweep_paths_before" = "$ops_sweep_paths_after" ] \
  && [ "$ops_sweep_content_before" = "$ops_sweep_content_after" ]; then
  echo "  PASS  ops sweep leaves a temporary open run untouched"; pass=$((pass+1))
else
  echo "  FAIL  ops sweep must leave its temporary open run open and unchanged (rc=$ops_sweep_rc): $ops_sweep_out"; fail=$((fail+1))
fi

# Documentation assertion only; this does not exercise recovery behavior.
if grep -qF "HARD RULE: NEVER close, abandon, or delete another repository's run without" \
  "$REPO_ROOT/commands/ops.md" \
  && grep -qF 'EXPLICIT human confirmation' "$REPO_ROOT/commands/ops.md"; then
  echo "  PASS  ops docs require explicit confirmation before cross-repo recovery"; pass=$((pass+1))
else
  echo "  FAIL  ops docs must require explicit human confirmation before cross-repo recovery"; fail=$((fail+1))
fi

# --- [resolve-select] A3 resolve and A4 run selection -------------------------------------------
A3="$BOX/a3-resolve"; A3_RUN="$A3/.charles/runs/a3-run"; mkdir -p "$A3_RUN"
printf '# Run a3-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n- [ ] **PENDING-DECISION** — unique alpha\n- [ ] **DEFERRED** — duplicate alpha\n- [ ] **FAILED** — duplicate alpha\n\n## Rollback\n\n' \
  > "$A3_RUN/RUN.md"
a3_resolve_out="$(bash "$RS" resolve "$A3" "unique alpha" "closed by selftest" 2>&1)"; a3_resolve_rc=$?
if [ "$a3_resolve_rc" -eq 0 ] \
  && grep -qF -- '- [x] **PENDING-DECISION** — unique alpha — resolved: closed by selftest' "$A3_RUN/RUN.md" \
  && grep -qF -- '- [ ] **DEFERRED** — duplicate alpha' "$A3_RUN/RUN.md" \
  && grep -qF -- '- [ ] **FAILED** — duplicate alpha' "$A3_RUN/RUN.md"; then
  echo "  PASS  resolve ticks one item and appends its note"; pass=$((pass+1))
else
  echo "  FAIL  resolve must tick one item and append its note (rc=$a3_resolve_rc): $a3_resolve_out"; fail=$((fail+1))
fi
a3_ambig_out="$(bash "$RS" resolve "$A3" "duplicate alpha" "should not apply" 2>&1)"; a3_ambig_rc=$?
if [ "$a3_ambig_rc" -eq 2 ] \
  && grep -qF "selector 'duplicate alpha' is ambiguous" <<<"$a3_ambig_out" \
  && grep -qF -- '- [ ] **DEFERRED** — duplicate alpha' <<<"$a3_ambig_out" \
  && grep -qF -- '- [ ] **FAILED** — duplicate alpha' <<<"$a3_ambig_out"; then
  echo "  PASS  resolve refuses an ambiguous selector and names every candidate"; pass=$((pass+1))
else
  echo "  FAIL  ambiguous resolve must name every candidate (rc=$a3_ambig_rc): $a3_ambig_out"; fail=$((fail+1))
fi
a3_missing_out="$(bash "$RS" resolve "$A3" "not present" "should not apply" 2>&1)"; a3_missing_rc=$?
if [ "$a3_missing_rc" -eq 2 ] && grep -qF "selector 'not present' matches no open item" <<<"$a3_missing_out"; then
  echo "  PASS  resolve refuses a selector with no match"; pass=$((pass+1))
else
  echo "  FAIL  resolve must refuse a selector with no match (rc=$a3_missing_rc): $a3_missing_out"; fail=$((fail+1))
fi

A4="$BOX/a4-run-selection"; mkdir -p "$A4/.charles/runs/run-a" "$A4/.charles/runs/run-b"
for a4_run in run-a run-b; do
  printf '# Run %s\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' "$a4_run" \
    > "$A4/.charles/runs/$a4_run/RUN.md"
done
a4_multi_out="$(bash "$RS" phase "$A4" "ambiguous phase" 2>&1)"; a4_multi_rc=$?
if [ "$a4_multi_rc" -eq 2 ] \
  && grep -qF 'multiple open runs' <<<"$a4_multi_out" \
  && grep -qF 'run-a' <<<"$a4_multi_out" && grep -qF 'run-b' <<<"$a4_multi_out"; then
  echo "  PASS  mutating run-state verb refuses two open runs without --run"; pass=$((pass+1))
else
  echo "  FAIL  mutating run-state verb must name both ambiguous runs (rc=$a4_multi_rc): $a4_multi_out"; fail=$((fail+1))
fi
a4_selected_out="$(bash "$RS" phase "$A4" "plan selected phase" --run run-a 2>&1)"; a4_selected_rc=$?
if [ "$a4_selected_rc" -eq 0 ] \
  && grep -qF 'plan selected phase' "$A4/.charles/runs/run-a/RUN.md" \
  && ! grep -qF 'plan selected phase' "$A4/.charles/runs/run-b/RUN.md"; then
  echo "  PASS  mutating run-state verb succeeds with --run"; pass=$((pass+1))
else
  echo "  FAIL  --run must select only the requested run (rc=$a4_selected_rc): $a4_selected_out"; fail=$((fail+1))
fi
A4_SINGLE="$BOX/a4-single"; mkdir -p "$A4_SINGLE/.charles/runs/only-run"
printf '# Run only-run\n\n- flow: feature\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A4_SINGLE/.charles/runs/only-run/RUN.md"
a4_single_out="$(bash "$RS" phase "$A4_SINGLE" "plan single open phase" 2>&1)"; a4_single_rc=$?
if [ "$a4_single_rc" -eq 0 ] && grep -qF 'plan single open phase' "$A4_SINGLE/.charles/runs/only-run/RUN.md"; then
  echo "  PASS  mutating run-state verb keeps the single-open-run behavior"; pass=$((pass+1))
else
  echo "  FAIL  one open run must still accept the mutating verb (rc=$a4_single_rc): $a4_single_out"; fail=$((fail+1))
fi

# --- [spec-gates] A5 recorded-spec close gates ----------------------------------------------
A5_UNTICKED="$BOX/a5-unticked"; mkdir -p "$A5_UNTICKED/docs/specs" "$A5_UNTICKED/.charles/runs/unticked"
printf '# Unticked plan\n\n## Grill verdict\n\n- Rounds: 1\n\n## Sign-off\n\n- [x] shipped\n- [ ] pending\n' \
  > "$A5_UNTICKED/docs/specs/plan.md"
printf '# Run unticked\n\n- flow: feature\n- spec: docs/specs/plan.md\n- started: 2026-09-03T00:00:00Z\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A5_UNTICKED/.charles/runs/unticked/RUN.md"
a5_unticked_out="$(bash "$RS" close "$A5_UNTICKED" "unticked close" 2>&1)"; a5_unticked_rc=$?
if [ "$a5_unticked_rc" -eq 6 ] \
  && grep -qF 'unticked sign-off requirements' <<<"$a5_unticked_out" \
  && grep -qF 'docs/specs/plan.md' <<<"$a5_unticked_out"; then
  echo "  PASS  bare close applies the recorded spec sign-off gate"; pass=$((pass+1))
else
  echo "  FAIL  bare close must refuse an unticked recorded sign-off (rc=$a5_unticked_rc): $a5_unticked_out"; fail=$((fail+1))
fi

A5_EMPTY="$BOX/a5-empty-signoff"; mkdir -p "$A5_EMPTY/docs/specs" "$A5_EMPTY/.charles/runs/empty"
printf '# Empty sign-off plan\n\n## Grill verdict\n\n- Rounds: 1\n\n## Sign-off\n\n_(pending)_\n' \
  > "$A5_EMPTY/docs/specs/plan.md"
printf '# Run empty\n\n- flow: feature\n- spec: docs/specs/plan.md\n- started: 2026-09-03T00:00:00Z\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A5_EMPTY/.charles/runs/empty/RUN.md"
a5_empty_out="$(bash "$RS" close "$A5_EMPTY" "empty close" 2>&1)"; a5_empty_rc=$?
if [ "$a5_empty_rc" -eq 6 ] \
  && grep -qF 'has no ticked requirements' <<<"$a5_empty_out" \
  && grep -qF 'docs/specs/plan.md' <<<"$a5_empty_out"; then
  echo "  PASS  bare close refuses a sign-off section with no ticked line"; pass=$((pass+1))
else
  echo "  FAIL  bare close must refuse an empty recorded sign-off (rc=$a5_empty_rc): $a5_empty_out"; fail=$((fail+1))
fi
a5_force_out="$(bash "$RS" close "$A5_EMPTY" "forced empty close" --force 2>&1)"; a5_force_rc=$?
if [ "$a5_force_rc" -eq 0 ] \
  && grep -q '^## Outcome$' "$A5_EMPTY/.charles/runs/empty/RUN.md" \
  && grep -qF 'forced empty close' "$A5_EMPTY/docs/specs/plan.md"; then
  echo "  PASS  --force still overrides the recorded-spec close gate"; pass=$((pass+1))
else
  echo "  FAIL  --force must still close a gated recorded-spec run (rc=$a5_force_rc): $a5_force_out"; fail=$((fail+1))
fi

A5_NONE="$BOX/a5-no-spec"; mkdir -p "$A5_NONE/.charles/runs/no-spec"
printf '# Run no-spec\n\n- flow: feature\n- started: 2026-09-03T00:00:00Z\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A5_NONE/.charles/runs/no-spec/RUN.md"
a5_none_out="$(bash "$RS" close "$A5_NONE" "no recorded spec" 2>&1)"; a5_none_rc=$?
if [ "$a5_none_rc" -eq 0 ] \
  && grep -q '^## Outcome$' "$A5_NONE/.charles/runs/no-spec/RUN.md" \
  && ! grep -qF 'Run outcome' "$A5_NONE/.charles/runs/no-spec/RUN.md"; then
  echo "  PASS  bare close without a recorded spec keeps the old behavior"; pass=$((pass+1))
else
  echo "  FAIL  a run with no recorded spec must close as before (rc=$a5_none_rc): $a5_none_out"; fail=$((fail+1))
fi

# A shipped run's close must not append to the merged plan (it would dirty the tree)
A5_SHIP="$BOX/a5-shipped"; mkdir -p "$A5_SHIP/docs/specs"; git init -q "$A5_SHIP"
printf '# Plan\n\n## Sign-off\n\n- [x] done\n' > "$A5_SHIP/docs/specs/p.md"
A5_SHIP_ID="$(bash "$RS" init "$A5_SHIP" fast g --spec docs/specs/p.md)"
bash "$RS" phase "$A5_SHIP" --run "$A5_SHIP_ID" ship "$(printf 'pr: u\nhead: h\nmerge commit: m\nrevert: x')" >/dev/null 2>&1
a5_ship_before="$(cksum < "$A5_SHIP/docs/specs/p.md")"
bash "$RS" close "$A5_SHIP" "shipped outcome" --spec docs/specs/p.md >/dev/null 2>&1
if [ "$(cksum < "$A5_SHIP/docs/specs/p.md")" = "$a5_ship_before" ] \
  && grep -qF 'shipped outcome' "$A5_SHIP/.charles/runs/$A5_SHIP_ID/RUN.md"; then
  echo "  PASS  close of a shipped run leaves the plan untouched, outcome in RUN.md"; pass=$((pass+1))
else
  echo "  FAIL  close of a shipped run must not append to the plan"; fail=$((fail+1))
fi

# --- [close-attribution] A1 close attribution ------------------------------------------------------
# One close-time fixture covers foreign, closing-run, legacy, and watchdog end
# records together; no real lane is needed for the receipt census.
A1="$BOX/a1-close-attribution"; A1_STATE="$A1/state"; A1_SPEC="$A1/docs/specs/plan.md"
mkdir -p "$A1/.charles/runs/a1-close" "$(dirname "$A1_SPEC")" "$A1_STATE"
printf 'green = "true"\n' > "$A1/.charles.toml"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n' > "$A1_SPEC"
printf '# Run a1-close\n\n- flow: feature\n- spec: docs/specs/plan.md\n- started: 2026-09-03T00:00:00Z\n\n## Phases\n\n- [00:00Z] verify\n\n## Open items\n\n## Rollback\n\n' \
  > "$A1/.charles/runs/a1-close/RUN.md"
printf '%s\n' \
  "$(jq -nc --arg ts 2026-09-03T00:01:00Z --arg dir "$A1" --arg r a1-foreign-orphan --arg f foreign-flow \
    '{ts:$ts,event:"start",lane:"explore",engine:"luna",run:$r,dir:$dir,task:"foreign orphan",flow_run_id:$f}')" \
  "$(jq -nc --arg ts 2026-09-03T00:02:00Z --arg dir "$A1" --arg r a1-closing-orphan --arg f a1-close \
    '{ts:$ts,event:"start",lane:"explore",engine:"luna",run:$r,dir:$dir,task:"closing orphan",flow_run_id:$f}')" \
  "$(jq -nc --arg ts 2026-09-03T00:03:00Z --arg dir "$A1" --arg r a1-legacy-orphan \
    '{ts:$ts,event:"start",lane:"explore",engine:"luna",run:$r,dir:$dir,task:"legacy orphan"}')" \
  "$(jq -nc --arg ts 2026-09-03T00:04:00Z --arg dir "$A1" --arg r a1-watchdog-end --arg f a1-close --arg s "$A1_SPEC" \
    '{ts:$ts,event:"start",lane:"implement",engine:"luna",run:$r,dir:$dir,task:"watchdog end",flow_run_id:$f,spec_path:$s}')" \
  "$(jq -nc --arg ts 2026-09-03T00:05:00Z --arg dir "$A1" --arg r a1-watchdog-end --arg f a1-close --arg s "$A1_SPEC" \
    '{ts:$ts,event:"end",lane:"implement",engine:"luna",model:"m",rc:143,run:$r,dir:$dir,task:"watchdog end",wrapper_death:true,flow_run_id:$f,spec_path:$s}')" \
  "$(jq -nc --arg ts 2026-09-03T00:06:00Z --arg dir "$A1" --arg r a1-foreign-implement --arg f foreign-flow \
    '{ts:$ts,event:"end",lane:"implement",engine:"luna",model:"m",rc:0,run:$r,dir:$dir,task:"foreign implement",flow_run_id:$f}')" \
  > "$A1/.charles/dispatches.jsonl"
a1_status_out="$(CHARLES_STATE_DIR="$A1_STATE" bash "$FS" "$A1" --closing "$A1/.charles/runs/a1-close" 2>&1)"; a1_status_rc=$?
if [ "$a1_status_rc" -eq 1 ] \
  && grep -qF 'NOTE   repo backlog (not this close): orphan dispatch a1-foreign-orphan' <<<"$a1_status_out" \
  && grep -qF 'ISSUE  orphan dispatch a1-closing-orphan' <<<"$a1_status_out" \
  && grep -qF 'ISSUE  orphan dispatch a1-legacy-orphan' <<<"$a1_status_out" \
  && grep -qF 'NOTE   repo backlog (not this close): 1 implement dispatch(es) never reviewed' <<<"$a1_status_out" \
  && ! grep -qF 'ISSUE  orphan dispatch a1-foreign-orphan' <<<"$a1_status_out" \
  && ! grep -qF 'NOTE   repo backlog (not this close): orphan dispatch a1-closing-orphan' <<<"$a1_status_out" \
  && ! grep -qF 'orphan dispatch a1-watchdog-end' <<<"$a1_status_out" \
  && [ "$(grep -cF 'orphan dispatch' <<<"$a1_status_out")" -eq 3 ]; then
  echo "  PASS  A1 close attribution keeps foreign, closing, legacy, and watchdog records distinct"; pass=$((pass+1))
else
  echo "  FAIL  A1 close attribution must classify all four records (rc=$a1_status_rc): $a1_status_out"; fail=$((fail+1))
fi
if [ "$a1_status_rc" -eq 1 ] \
  && jq -e --arg f a1-close --arg s "$A1_SPEC" \
    'select(.event == "end" and .run == "a1-watchdog-end" and .wrapper_death == true
      and .flow_run_id == $f and .spec_path == $s)' \
    "$A1/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  A1 watchdog end keeps identity while the close stays blocked"; pass=$((pass+1))
else
  echo "  FAIL  A1 watchdog end must keep identity and the blocking exit (rc=$a1_status_rc)"; fail=$((fail+1))
fi

# --- [req-dispatch: req-scope] A6 requirement dispatch needs a run or plan ------------------------------
A6="$BOX/a6-req-validation"; mkdir -p "$A6/bin" "$A6/docs/specs"
cp "$REQDIR/bin/codex" "$A6/bin/codex"
printf '# Plan\n\n## Grill verdict\n\n- Rounds: 1\n\n- [ ] **R1. requirement**\n' \
  > "$A6/docs/specs/plan.md"
a6_no_run_out="$(PATH="$A6/bin:$PATH" CHARLES_STATE_DIR="$A6/state" \
  bash "$RUN_SH" --lane implement --dir "$A6" \
  --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; a6_no_run_rc=$?
if [ "$a6_no_run_rc" -eq 2 ] \
  && grep -qF 'no open run or resolvable plan' <<<"$a6_no_run_out" \
  && [ ! -s "$A6/.charles/dispatches.jsonl" ]; then
  echo "  PASS  --req refuses without an open run or resolvable plan"; pass=$((pass+1))
else
  echo "  FAIL  --req must refuse without an open run or resolvable plan (rc=$a6_no_run_rc): $a6_no_run_out"; fail=$((fail+1))
fi

mkdir -p "$A6/.charles/runs/only-run"
printf '# Run only-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A6/.charles/runs/only-run/RUN.md"
rm -f "$A6/.charles/dispatches.jsonl"
a6_single_out="$(PATH="$A6/bin:$PATH" CHARLES_STATE_DIR="$A6/state" \
  bash "$RUN_SH" --lane implement --dir "$A6" \
  --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; a6_single_rc=$?
if [ "$a6_single_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' \
    "$A6/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --req still succeeds with exactly one open run"; pass=$((pass+1))
else
  echo "  FAIL  --req must still succeed with exactly one open run (rc=$a6_single_rc): $a6_single_out"; fail=$((fail+1))
fi

mkdir -p "$A6/.charles/runs/selected-run"
printf '# Run selected-run\n\n- flow: feature\n- spec: docs/specs/plan.md\n\n## Phases\n\n## Open items\n\n## Rollback\n\n' \
  > "$A6/.charles/runs/selected-run/RUN.md"
rm -f "$A6/.charles/dispatches.jsonl"
a6_selected_out="$(PATH="$A6/bin:$PATH" CHARLES_STATE_DIR="$A6/state" \
  bash "$RUN_SH" --lane implement --dir "$A6" \
  --run selected-run --req R1 --no-fallback --timeout 2 "scope" 2>&1)"; a6_selected_rc=$?
if [ "$a6_selected_rc" -eq 0 ] \
  && jq -e 'select(.event == "start" and .req == ["R1"])' \
    "$A6/.charles/dispatches.jsonl" >/dev/null 2>&1; then
  echo "  PASS  --req still succeeds with an explicit --run"; pass=$((pass+1))
else
  echo "  FAIL  --req must still succeed with an explicit --run (rc=$a6_selected_rc): $a6_selected_out"; fail=$((fail+1))
fi

# --- [untracked-review] A7 metadata-aware untracked review additions -----------------------------
A7="$BOX/a7-untracked"; A7BIN="$BOX/a7-bin"; A7_CAPTURE="$BOX/a7-captured.diff"
A7_TARGET="$BOX/a7-symlink-target.txt"; mkdir -p "$A7/docs/specs" "$A7BIN"
( cd "$A7" && git init -q && git config user.name tester && git config user.email tester@example.invalid
  printf '# A7 plan\n' > docs/specs/plan.md
  git add docs/specs/plan.md && git commit -qm base ) >/dev/null 2>&1
printf '#!/usr/bin/env bash\n: > "$A7_DISPATCHED"\ncp changes.diff "$A7_CAPTURE"\n' > "$A7BIN/codex"
chmod +x "$A7BIN/codex"
printf '#!/usr/bin/env bash\nprintf a7-hook\n' > "$A7/a7-executable.sh"; chmod +x "$A7/a7-executable.sh"
printf 'plain-text-A7\n' > "$A7/a7-plain.txt"
printf 'target-payload-A7\n' > "$A7_TARGET"; ln -s "$A7_TARGET" "$A7/a7-link"
printf '\000BINARY-A7\001\377\n' > "$A7/a7-binary.bin"
rm -f "$A7_CAPTURE" "$BOX/a7-dispatched"
a7_out="$(A7_CAPTURE="$A7_CAPTURE" A7_DISPATCHED="$BOX/a7-dispatched" \
  PATH="$A7BIN:$PATH" CHARLES_STATE_DIR="$BOX/a7-state" bash "$RUN_SH" \
  --lane review --dir "$A7" --plan "$A7/docs/specs/plan.md" --timeout 5 "t" 2>&1)"; a7_rc=$?
if [ "$a7_rc" -eq 0 ] && grep -qF 'new file mode 100755' "$A7_CAPTURE" \
  && grep -qF '+++ b/a7-executable.sh' "$A7_CAPTURE" \
  && grep -qF '+#!/usr/bin/env bash' "$A7_CAPTURE"; then
  echo "  PASS  untracked executable keeps its 100755 mode"; pass=$((pass+1))
else
  echo "  FAIL  untracked executable must keep its mode (rc=$a7_rc): $a7_out"; fail=$((fail+1))
fi
if [ "$a7_rc" -eq 0 ] && grep -qF 'new file mode 120000' "$A7_CAPTURE" \
  && grep -qF '+++ b/a7-link' "$A7_CAPTURE" \
  && grep -qF "+$A7_TARGET" "$A7_CAPTURE" \
  && ! grep -qF '+target-payload-A7' "$A7_CAPTURE"; then
  echo "  PASS  untracked symlink keeps mode and target text"; pass=$((pass+1))
else
  echo "  FAIL  untracked symlink must not inline its target (rc=$a7_rc): $a7_out"; fail=$((fail+1))
fi
if [ "$a7_rc" -eq 0 ] && grep -qF 'Binary files /dev/null and b/a7-binary.bin differ' "$A7_CAPTURE" \
  && ! grep -qF 'BINARY-A7' "$A7_CAPTURE"; then
  echo "  PASS  untracked binary is reported as binary"; pass=$((pass+1))
else
  echo "  FAIL  untracked binary must not be mangled as text (rc=$a7_rc): $a7_out"; fail=$((fail+1))
fi
a7_plain_hits="$(grep -cF '+plain-text-A7' "$A7_CAPTURE" 2>/dev/null || true)"
if [ "$a7_rc" -eq 0 ] && grep -qF 'new file mode 100644' "$A7_CAPTURE" \
  && [ "$a7_plain_hits" -eq 1 ]; then
  echo "  PASS  untracked plain text remains an added line with mode 100644"; pass=$((pass+1))
else
  echo "  FAIL  untracked plain text must remain an added line (hits=$a7_plain_hits rc=$a7_rc): $a7_out"; fail=$((fail+1))
fi

echo
# A run opened from a linked worktree keeps its spec in the worktree, not under
# the run root's docs/specs/; closing it must not report "docs/specs/ is empty".
WTS="$BOX/worktree-spec"; mkdir -p "$WTS/repo/.charles" "$WTS/wt/docs/specs" "$WTS/run"
printf '# p\n' > "$WTS/wt/docs/specs/p.md"
printf '{"ts":"2026-01-01T00:01:00Z","lane":"implement","engine":"claude","model":"m","rc":0,"run":"i1","task":"t"}\n{"ts":"2026-01-01T00:02:00Z","lane":"review","engine":"claude","model":"m","rc":0,"run":"r1","task":"t"}\n' > "$WTS/repo/.charles/dispatches.jsonl"
wts_run() { printf '# Run x\n\n- flow: polish\n- goal: g\n- spec: %s\n- started: 2026-01-01T00:00:00Z\n' "$1" > "$WTS/run/RUN.md"; bash "$FS" "$WTS/repo" --closing "$WTS/run" 2>&1; }
wts_ok="$(wts_run "$WTS/wt/docs/specs/p.md")"; wts_missing="$(wts_run "$WTS/wt/docs/specs/missing.md")"
if ! grep -q 'docs/specs/ is empty' <<<"$wts_ok" && grep -q 'docs/specs/ is empty' <<<"$wts_missing"; then
  echo "  PASS  closing a worktree run counts its spec outside the run root"; pass=$((pass+1))
else
  echo "  FAIL  closing a worktree run must count its existing spec, and only that"; fail=$((fail+1))
fi

# --- [ship] ship.sh: merge gate (stubbed gh with real JSON shapes) --------------------
SHIP="$REPO_ROOT/scripts/ship.sh"
cat > "$BOX/ship-gh" <<'STUB'
#!/usr/bin/env bash
# stateful gh stub: GHS is its state dir; view.n counts `pr view` calls
S="$GHS"; echo "$*" >> "$S/calls"; a="$*"
ls -l /proc/$$/fd >> "$S/fds" 2>/dev/null
rd() { cat "$S/$1" 2>/dev/null || echo "$2"; }
case "$1 $2" in
  "pr view")
    case "$a" in *"--json url"*) echo "https://github.com/example-org/app/pull/7"; exit 0 ;; esac
    [ -f "$S/view.fail_after_merge" ] && [ -f "$S/merge.called" ] && { echo "boom" >&2; exit 1; }
    [ -f "$S/view.fail_once" ] && { rm "$S/view.fail_once"; echo "dns" >&2; exit 1; }
    n=$(( $(rd view.n 0) + 1 )); echo "$n" > "$S/view.n"
    jq --argjson n "$n" --argjson unk "$(rd unknown_n 0)" --argjson pend "$(rd pending_n 0)" --argjson ff "$(rd fail_from 0)" --argjson flip "$(rd head_flip 0)" '
      (if $n <= $unk then .mergeStateStatus = "UNKNOWN" else . end)
      | (if $n <= $pend then .statusCheckRollup += [{"__typename":"StatusContext","state":"PENDING","context":"vercel"}] else . end)
      | (if $flip > 0 then .headRefOid = (if $n % 2 == 1 then "SHIP_H" else "SHIP_H2" end) else . end)
      | (if $ff > 0 and $n >= $ff then .statusCheckRollup += [{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","name":"late","workflowName":"ci"}] else . end)' "$S/pr.json" ;;
  "pr merge") echo "$a" > "$S/merge.called"; [ -f "$S/merge.lands" ] && cp "$S/merged.json" "$S/pr.json"; exit 0 ;;
  "pr update-branch") echo "$a" > "$S/update.called"; [ -f "$S/update.fail" ] && exit 1; [ -f "$S/after-update.json" ] && cp "$S/after-update.json" "$S/pr.json"; exit 0 ;;
  "repo view") case " $* " in *" -R "*) echo "unknown shorthand flag: 'R' in -R" >&2; exit 1 ;; esac; cat "$S/repo.json" ;;
  "api user") echo me ;;
  "api --paginate") cat "$S/files.json" ;;
  "api repos/example-org/app/git/trees/"*|"api repos/example-org/app/git")
    [ -f "$S/tree.fail" ] && { echo "boom" >&2; exit 1; }
    if [ -f "$S/tree.paths" ]; then jq -Rn --argjson tr "$(rd tree.truncated false)" '[inputs] as $p | ($p | map(split("/") | . as $a | [range(1; $a|length)] | map($a[:.] | join("/"))) | add // [] | unique) as $d | {truncated:$tr, tree:([$p[]|{path:.,type:"blob"}] + [$d[]|{path:.,type:"tree"}])}' "$S/tree.paths"
    else echo '{"truncated":false,"tree":[]}'; fi ;;
  "api --method")
    case "$a" in
      *"/contents/"*) key="${a#*/contents/}"; key="${key%% *}"; key="${key//\//_}"
        if [[ "$a" == *"ref=abc123"* ]] && [ -f "$S/contents/$key@head404" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1
        elif [[ "$a" == *"ref=abc123"* ]] && [ -f "$S/contents/$key@head" ]; then cat "$S/contents/$key@head"
        elif [ -f "$S/contents/$key" ]; then cat "$S/contents/$key"
        elif [ "$key" = docs_specs_p.md ] && [ -f "$S/repo/docs/specs/p.md" ]; then jq -n --arg c "$(base64 -w0 < "$S/repo/docs/specs/p.md")" '{type:"file",encoding:"base64",content:$c}'; else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
    esac ;;
  "api repos/example-org/app/compare/"*) rd behind 0 ;;
  *) case "$a" in "api repos/example-org/app/compare/"*) rd behind 0 ;; "api repos/example-org/app/commits/"*) rd parents 1 ;; *) echo "stub gh: unhandled $a" >&2; exit 9 ;; esac ;;
esac
STUB
chmod +x "$BOX/ship-gh"
# one real history, copied into each case: SHIP_H is the reviewed PR head, SHIP_H2 a later empty commit on it
SHIP_T="$BOX/ship-tpl"
dx_git init -q --bare -b main "$SHIP_T/remote.git"; dx_git init -q -b main "$SHIP_T/repo"
dx_git -C "$SHIP_T/repo" remote add origin "$SHIP_T/remote.git"
dx_git -C "$SHIP_T/repo" commit -q --allow-empty -m base; dx_git -C "$SHIP_T/repo" push -q origin main
dx_git -C "$SHIP_T/repo" checkout -q -b feat; dx_git -C "$SHIP_T/repo" commit -q --allow-empty -m work; SHIP_H="$(dx_git -C "$SHIP_T/repo" rev-parse HEAD)"
dx_git -C "$SHIP_T/repo" commit -q --allow-empty -m more; SHIP_H2="$(dx_git -C "$SHIP_T/repo" rev-parse HEAD)"
dx_git -C "$SHIP_T/repo" push -q origin HEAD:refs/pull/7/head; dx_git -C "$SHIP_T/repo" checkout -q main
sed -i "s/abc123/$SHIP_H/g; s/SHIP_H2/$SHIP_H2/g; s/\"SHIP_H\"/\"$SHIP_H\"/g" "$BOX/ship-gh"

ship_new() { # fresh repo + run + config + gh state
  S="$BOX/ship-$1"; mkdir -p "$S/bin" "$S/contents" "$S/cfg/cstack" "$S/repo/docs/specs"
  cp "$BOX/ship-gh" "$S/bin/gh"
  [ -n "${SHIP_BARE:-}" ] || cp -R "$SHIP_T/repo/.git" "$S/repo/.git" # SHIP_BARE: the caller makes its own repo
  printf '# plan\n\nmerge: go\n\n## Sign-off\n\n- [x] fixture\n' > "$S/repo/docs/specs/p.md"
  RUNID="$(bash "$RS" init "$S/repo" feature g --spec docs/specs/p.md)"; RUNMD="$S/repo/.charles/runs/$RUNID/RUN.md"
  jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im-1",dir:$d}' >> "$S/repo/.charles/dispatches.jsonl"
  jq -nc --arg r "$RUNID" --arg h "$SHIP_H" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-1",head:$h}, {event:"end",lane:"review",rc:0,flow_run_id:$r,run:"rv-1"}' >> "$S/repo/.charles/dispatches.jsonl"
  bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 0" >/dev/null 2>&1
  printf 'enabled = true\n# comment\nallow = ["example-org/*"]\n' > "$S/cfg/cstack/automerge.toml"
  jq -n --arg h "$SHIP_H" '{state:"OPEN",isDraft:false,isCrossRepository:false,author:{login:"me"},reviewDecision:"",baseRefName:"main",headRefOid:$h,mergeStateStatus:"CLEAN",mergeCommit:null,
    statusCheckRollup:[{__typename:"CheckRun",status:"COMPLETED",conclusion:"SUCCESS",name:"selftest",workflowName:"ci"},{__typename:"CheckRun",status:"COMPLETED",conclusion:"SKIPPED",name:"opt",workflowName:"ci"},{__typename:"StatusContext",state:"SUCCESS",context:"vercel"}]}' > "$S/pr.json"
  jq '.state="MERGED" | .mergeCommit={oid:"mc999"}' "$S/pr.json" > "$S/merged.json"
  echo '{"defaultBranchRef":{"name":"main"},"squashMergeAllowed":true,"mergeCommitAllowed":true,"rebaseMergeAllowed":true}' > "$S/repo.json"
  echo '[{"filename":"docs/specs/p.md"},{"filename":"src/app.txt"}]' > "$S/files.json"
  touch "$S/merge.lands"
}
ship_review_cases() {
  ship_new rvh; ship_hand
  ship_case "a hand-typed second review with one receipt holds" "HOLD: review not from the reviewer lane (1 receipts for 2 reviews)" 1
  ship_new rvf; : > "$S/repo/.charles/dispatches.jsonl"
  ship_case "a review with no reviewer receipt holds" "HOLD: review not from the reviewer lane (0 receipts for 1 reviews)" 1
  ship_new rvr; jq -nc --arg r "$RUNID" '{event:"end",lane:"review",rc:1,flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"
  ship_hand
  ship_case "a failed reviewer receipt does not count" "HOLD: review not from the reviewer lane (1 receipts for 2 reviews)" 1
  ship_new imn; jq -c 'select(.lane!="implement")' "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "no implement receipt holds" "HOLD: no implement-lane receipt from a worktree" 1
  ship_new imm; jq -c 'if .lane=="implement" then .dir=$d else . end' --arg d "$S/repo" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "an implement receipt from the run root holds" "HOLD: no implement-lane receipt from a worktree" 1
  ship_new imr; git init -q "$S/mc" && git -C "$S/mc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && git -C "$S/mc" worktree add -q "$S/lw" -b lw
  jq -c 'if .lane=="implement" then .dir=$d else . end' --arg d "$S/mc" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "an implement receipt from a main checkout holds" "HOLD: no implement-lane receipt from a worktree" 1
  git init -q --separate-git-dir="$S/sg" "$S/sw"; jq -c 'if .lane=="implement" then .dir=$d else . end' --arg d "$S/sw" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "an implement receipt from a separate-git-dir checkout holds" "HOLD: no implement-lane receipt from a worktree" 1
  jq -c 'if .lane=="implement" then .dir=$d else . end' --arg d "$S/lw" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "an implement receipt from a linked worktree passes" "MERGE abc123" 0
  # R3: a soldier lane counts through the folder this run's last review graded, whatever run it names
  sh_log() { jq -c "$1" --arg r "$RUNID" --arg d "$S/lw" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"; }
  sh_seat() { ship_new "$1"; git init -q "$S/mc" && git -C "$S/mc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i && git -C "$S/mc" worktree add -q "$S/lw" -b lw
    sh_log 'if .lane=="implement" then .dir=$d | .flow_run_id="soldier:rex" | .soldier="rex" | .task="C13 thread" else .dir=$d end'; }
  sh_seat sold; ship_case "a soldier lane in the folder the last review graded passes" "MERGE abc123" 0
  sh_fast() { # a run already open as fast-flow, its review not yet recorded
    sed -i 's/^- flow: feature$/- flow: fast-flow/; /\] review/,+4d' "$RUNMD"; }
  sh_rec() { bash "$RS" phase "$S/repo" --run "$RUNID" review "1 proven, 0 dropped; open: 0" 2>&1; }
  sh_seat solf; sh_fast; ship_ok "a sailor-built fast-flow run records its review" eval 'sh_rec >/dev/null' # the redirect stays inside, or it hides the result line
  ship_case "and merges" "MERGE abc123" 0
  sh_seat solx; sh_fast; sh_log 'select(.lane != "implement")'; sh_out="$(sh_rec)"; sh_rc=$?
  ship_ok "a fast-flow run nobody built records none" test "$sh_rc" -eq 2 -a -z "${sh_out##*linked worktree*}"
  sh_seat solt; sh_late="$(jq -c 'select(.lane=="implement")' "$S/repo/.charles/dispatches.jsonl")"; echo "$sh_late" >> "$S/repo/.charles/dispatches.jsonl"
  ship_case "a soldier turn after the last review holds" "HOLD: a soldier lane ended after the last review started" 1
  sh_seat solm; { jq -c 'select(.event=="start")' "$S/repo/.charles/dispatches.jsonl"; jq -c 'select(.event!="start")' "$S/repo/.charles/dispatches.jsonl"; } > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
  ship_case "a soldier turn that ended while the review ran holds" "HOLD: a soldier lane ended after the last review started" 1
  sh_seat solo; sh_log 'if .lane=="review" then .dir="/elsewhere" else . end'
  ship_case "a soldier lane in a folder the review did not grade holds" "HOLD: no implement-lane receipt from a worktree" 1
  sh_seat solg; sh_log 'if .lane=="implement" then .flow_run_id=$r elif .lane=="review" then .dir="/elsewhere" else . end'
  ship_case "a soldier turn that only guessed this run holds" "HOLD: no implement-lane receipt from a worktree" 1
  sh_seat solp; sh_log 'if .lane=="implement" then del(.soldier) | .flow_run_id="other" else . end'
  ship_case "a plain lane of another run holds" "HOLD: no implement-lane receipt from a worktree" 1
}
ship_chat_cases() {
  # --chat-built: one chat wrote the job itself in a linked worktree; only the review left a receipt
  cb_g() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -c user.name=t -c user.email=t@example.invalid "$@"; }
  cb_rev() { # cb_rev DIR BRANCH HEAD RUN-ID: the two records of one review lane
    local e; for e in start end; do jq -nc --arg e "$e" --arg r "$RUNID" --arg d "$1" --arg b "$2" --arg h "$3" --arg v "$4" \
      '{event:$e,lane:"review",flow_run_id:$r,run:$v,dir:$d,branch:$b,head:$h} + (if $e == "end" then {rc:0} else {} end)' >> "$CBL"; done
  }
  cb_commit() { mkdir -p "$W/$(dirname -- "$1")"; echo "$2" >> "$W/$1"; cb_g -C "$W" add -A; cb_g -C "$W" commit -qm "$1"; CBH="$(cb_g -C "$W" rev-parse HEAD)"
    cb_g -C "$W" push -q -f origin HEAD:refs/pull/7/head; pr_set ".headRefOid=\"$CBH\""; jq --arg h "$CBH" '.headRefOid=$h' "$S/merged.json" > "$S/d" && mv "$S/d" "$S/merged.json"; }
  cb_new() { # cb_new NAME [BRANCH]: a real repo and origin, a linked worktree with one commit, reviewed there
    SHIP_BARE=1 ship_new "$1"; CBB="${2:-chat/job}"; W="$S/chat wt é"; CBL="$S/repo/.charles/dispatches.jsonl"; : > "$CBL"
    cb_g init -q --bare -b main "$S/remote.git"; cb_g init -q -b main "$S/repo"; cb_g -C "$S/repo" remote add origin "$S/remote.git"
    printf '.charles/\n' > "$S/repo/.gitignore"; cb_g -C "$S/repo" add .gitignore; cb_g -C "$S/repo" commit -qm base; cb_g -C "$S/repo" push -q origin main
    cb_g -C "$S/repo" worktree add -q -b "$CBB" "$W"; pr_set ".headRefName=\"$CBB\""; cb_commit src/app.txt v1
    cb_rev "$W" "$CBB" "$CBH" rv-1
  }
  cb_log() { jq -c "$1" "$CBL" > "$S/d" && mv "$S/d" "$CBL"; }
  cb_no() { ship_case "chat-built: $1" "HOLD: $2" 1 --chat-built "${@:3}"; ship_ok "chat-built: $1: no merge call" test ! -f "$S/merge.called"; }
  local cbf="--chat-built: the last review did not run in a linked worktree of this repo"
  local cbw="--chat-built: a builder or sailor worked in the reviewed folder"
  local W CBB CBH CBL cbs cbi

  cb_new cb1
  ship_case "chat-built: without the flag it holds as before" "HOLD: no implement-lane receipt from a worktree" 1
  ship_case "chat-built: --check says so" "WOULD MERGE $CBH (chat-built)" 0 --chat-built --check
  ship_case "chat-built: a reviewed small job merges and says so" "MERGE $CBH (chat-built)" 0 --chat-built
  ship_ok "chat-built: merged the exact head" grep -qF -- "--match-head-commit $CBH" "$S/merge.called"
  ship_ok "chat-built: the ship phase records it" grep -qF 'chat-built: one chat wrote it, no builder receipt' "$RUNMD"
  cb_new cb2; rm "$S/merge.lands"
  ship_case "chat-built: a queued merge holds" "HOLD: merge did not land" 1 --chat-built
  cp "$S/merged.json" "$S/pr.json"
  ship_case "chat-built: landed later, the receipt still says so" "MERGE $CBH (chat-built)" 0
  ship_ok "chat-built: and records it" grep -qF 'chat-built: one chat wrote it' "$RUNMD"
  # the whole way with the real run-state.sh: flow "chat" records a review with no builder receipt
  cb_new cb3; bash "$RS" close "$S/repo" x --run "$RUNID" --force >/dev/null 2>&1
  RUNID="$(bash "$RS" init "$S/repo" chat g --spec docs/specs/p.md)"; RUNMD="$S/repo/.charles/runs/$RUNID/RUN.md"; : > "$CBL"
  CHARLES_STATE_DIR="$S/state" bash "$REPO_ROOT/scripts/codex-run.sh" --lane review --engine claude --dir "$W" --plan "$S/repo/docs/specs/p.md" --base main --timeout 10 t >/dev/null 2>&1
  ship_ok "chat-built: the real review lane records head, dir and branch at its start" test "$(jq -s --arg d "$W" --arg b "$CBB" --arg h "$CBH" 'any(.[]; .event == "start" and .lane == "review" and .dir == $d and .branch == $b and .head == $h)' "$CBL")" = true
  cbs="$(jq -c 'select(.event == "start") | .event = "end" | .rc = 0' "$CBL")"; echo "$cbs" >> "$CBL"
  ship_ok "chat-built: flow chat records its review, given the linked worktree as the folder" bash "$RS" phase "$W" --run "$RUNID" review "PASS; open: 0"
  ship_case "chat-built: flow chat merges" "MERGE $CBH (chat-built)" 0 --chat-built

  # R2
  cb_new cb4; sed -i 's/^PASS; open: 0$/GAPS; open: 1/; s/^  PASS; open: 0$/  GAPS; open: 1/' "$RUNMD"; cb_no "a review with findings" "review has open findings"
  cb_new cb5; cb_rev "$W" "$CBB" "$CBH" rv-2; cb_no "a review nobody recorded" "--chat-built: a review ran that is not recorded"
  cb_new cb6; cb_log ".dir=\"$S/repo\""; cb_no "a review in the main checkout" "$cbf"
  cb_new cb7; mkdir "$S/repo/sub"; cb_log ".dir=\"$S/repo/sub\""; cb_no "a review in a folder of the main checkout" "$cbf"
  cb_new cb8; cb_g init -q "$S/other"; cb_g -C "$S/other" commit -q --allow-empty -m i; cb_g -C "$S/other" worktree add -q -b o "$S/otherwt"
  cb_log ".dir=\"$S/otherwt\""; cb_no "a review in another repo's worktree" "$cbf"
  cb_new cb9; cb_log 'del(.dir)'; cb_no "a review with no folder" "$cbf"
  cb_new cb10; mkdir "$W/.charles"; jq -nc --arg d "$W" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' > "$W/.charles/dispatches.jsonl"
  cb_g -C "$S/repo" worktree remove --force "$W"; cb_no "a removed worktree, its receipts with it" "--chat-built: the reviewed worktree is gone"
  local cbb="--chat-built: the PR branch is not the one the last review graded"
  cb_new cb11; pr_set '.headRefName="chat/job2"'; cb_no "another branch that starts the same" "$cbb"
  cb_new cb12; cb_log 'del(.branch)'; cb_no "a review with no branch" "$cbb"
  cb_new cb13; pr_set 'del(.headRefName)'; cb_no "a PR with no branch name" "$cbb"
  cb_new cb14; cb_commit src/app.txt v2; cb_no "code pushed after the review" "src/app.txt changed after the last review: review again"
  cb_new cb15; cb_log '.head="1111111111111111111111111111111111111111"'; cb_no "a reviewed commit nobody has" "cannot tell what the last review saw"
  cb_new cb16; pr_set '.headRefOid="1111111111111111111111111111111111111111"'; cb_no "a PR head that cannot be fetched" "cannot tell what the last review saw"

  # R3
  cb_new cb17 s/rex-job; cb_no "a sailor's branch" "--chat-built: an s/ branch is a sailor's"
  cb_new cb18 sx/s/job; ship_case "chat-built: a branch that only looks like s/ merges" "MERGE $CBH (chat-built)" 0 --chat-built
  cb_new cb19; jq -nc --arg d "$W" '{event:"start",lane:"implement",flow_run_id:"other",run:"im",dir:$d}' >> "$CBL"; cb_no "a builder that only started in the folder" "$cbw"
  cb_new cb20; jq -nc --arg d "$W/src" '{event:"end",lane:"explore",rc:1,soldier:"rex",run:"x",dir:$d}' >> "$CBL"; cb_no "a sailor's receipt for a folder inside it" "$cbw"
  cb_new cb21; ln -s "$W" "$S/link"; jq -nc --arg d "$S/link" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' >> "$CBL"; cb_no "a builder through a link" "$cbw"
  cb_new cb22; mkdir "$W/.charles"; jq -nc --arg d "$W" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' > "$W/.charles/dispatches.jsonl"
  cb_no "a builder receipt only the worktree kept" "$cbw"
  cb_new cb22n; mkdir "$W/.charles"; jq -ncj --arg d "$W" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' > "$W/.charles/dispatches.jsonl"
  cb_no "a worktree receipt with no final newline" "$cbw"
  cb_new cb22l; mkdir "$W/.charles"; ln -s "$S/nowhere" "$W/.charles/dispatches.jsonl"; cb_no "a worktree log that links nowhere" "--chat-built: cannot read every line of"
  ship_ok "chat-built: a log that cannot be opened is not called empty" grep -qF "$W/.charles/dispatches.jsonl: it cannot be opened, so fix that and review again" <<<"$SHIP_OUT"
  cb_new cb22d; ln -s "$S/nowhere" "$W/.charles"; cb_no "a worktree .charles that links nowhere" "--chat-built: cannot read every line of"
  cb_new cb23; jq -nc --arg d "${W}2" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' >> "$CBL"
  ship_case "chat-built: a builder in a folder that only starts the same is another folder" "MERGE $CBH (chat-built)" 0 --chat-built
  cb_new cb24; cb_no "with --commander" "--chat-built cannot be used with --commander" --commander "merge it"
  cb_no "with an empty --commander" "--chat-built cannot be used with --commander" --commander ""

  cb_built() { jq -nc --arg d "$1" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d,soldier:"rex"}' >> "$CBL"; }
  cb_new cb40; mkdir "$W/src/sub"; mkdir "$W/.charles"; jq -nc --arg d "$W" '{event:"end",lane:"implement",rc:0,run:"im",dir:$d}' > "$W/.charles/dispatches.jsonl"
  cb_log ".dir=\"$W/src/sub\""; cb_no "a review from a subfolder still reads the worktree's receipts" "$cbw"
  cb_new cb41; cb_built "$W/gone"; cb_no "a sailor's receipt for a deleted folder inside it" "$cbw"
  cb_new cb59; cb_g -C "$S/repo" worktree add -q --detach "$W/nested" main; cb_built "$W/nested"; cb_no "a sailor's receipt for a worktree inside it" "$cbw"
  cb_new cb42; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}' >> "$CBL"; cb_no "a later review that never finished" "--chat-built: a later review did not finish"
  cb_new cb43; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"},{event:"end",lane:"review",flow_run_id:$r,run:"rv-2",rc:143}' >> "$CBL"; cb_no "a later review that crashed" "--chat-built: a later review did not finish"
  cb_new cb44; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-0"}' > "$S/d"; cat "$CBL" >> "$S/d"; mv "$S/d" "$CBL"
  ship_case "chat-built: a review that died before the good one is past" "MERGE $CBH (chat-built)" 0 --chat-built
  # a command that fails must hold, never read as "found nothing"
  cb_fails() { # cb_fails COMMAND CASE-PATTERN: that command exits 2 when its arguments match
    printf '#!/usr/bin/env bash\ncase "$*" in %s) : > "$GHS/faked"; exit 2 ;; esac\nexec %s "$@"\n' "$2" "$(command -v "$1")" > "$S/bin/$1"; chmod +x "$S/bin/$1"; }
  cb_new cbf1; cb_fails jq '*.dir\ //\ empty*'; cb_no "a failing read of the receipt folders" "--chat-built"; ship_ok "chat-built: that read did fail" test -f "$S/faked"
  cbi=1; for cbs in '*--absolute-git-dir*' '*--path-format=absolute\ --git-common-dir*'; do
    cbi=$((cbi+1)); cb_new "cbf$cbi"; mkdir "$S/repo/sub"; cb_log ".dir=\"$S/repo/sub\""; cb_fails git "*repo/sub$cbs"
    cbs="${cbs//[*\\]/}"; cb_no "a failing git rev-parse $cbs in the main checkout" "--chat-built"; ship_ok "chat-built: git rev-parse $cbs did fail" test -f "$S/faked"
  done
  cb_new cbf4; cb_fails git '*é\ rev-parse\ --show-toplevel'; cb_no "a failing git rev-parse --show-toplevel" "--chat-built"; ship_ok "chat-built: git rev-parse --show-toplevel did fail" test -f "$S/faked"
  cb_new cb53; jq -nc --arg r "$RUNID" '{event:"end",lane:"implement",rc:0,run:"im",flow_run_id:$r}' >> "$CBL"; cb_no "a builder receipt of this run with no folder" "--chat-built: a builder or sailor receipt of this run names no folder"

  cb_new cbf5; cb_built "$S/elsewhere"; cb_fails realpath '-m\ --\ *'; cb_no "a failing realpath of a receipt folder" "--chat-built: cannot read the builder and sailor receipts"; ship_ok "chat-built: that realpath did fail" test -f "$S/faked"
  cb_new cbf6; cb_fails jq '*select\(.lane\ ==\ \"implement\"*'; cb_no "a failing read of the builder receipts" "--chat-built: cannot read the builder and sailor receipts"; ship_ok "chat-built: the builder read did fail" test -f "$S/faked"
  cb_new cbf7; cb_fails jq '*any\(.\[\]\;\ .flow_run_id*'; cb_no "a failing read of receipts without a folder" "--chat-built: a builder or sailor receipt of this run names no folder"; ship_ok "chat-built: the no-folder read did fail" test -f "$S/faked"
  cb_new cbf8; cb_fails jq '*select\(.event\ ==\ \"end\"\ and\ .lane\ ==\ \"review\"*'; cb_no "a failing count of review lanes" "--chat-built: a review ran that is not recorded"; ship_ok "chat-built: the count did fail" test -f "$S/faked"
  cb_new cb54; mkdir "$S/repo/.charles/runs/$RUNID/chat-built-7"; cb_no "a chat-built mark that cannot be written" "cannot record that it was chat-built"
  cb_new cb55; : > "$S/repo/.charles/runs/$RUNID/chat-built-7"; jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im",dir:$d}' >> "$CBL"
  ship_case "chat-built: a stale mark is removed by a merge without the flag" "MERGE $CBH" 0
  ship_ok "chat-built: that merge is not called chat-built" bash -c '! grep -q chat-built <<<"$1" && ! grep -q "^chat-built:" "$2" && [ ! -e "$3" ]' _ "$SHIP_OUT" "$RUNMD" "$S/repo/.charles/runs/$RUNID/chat-built-7"

  # R4
  cb_new cb25; rm "$CBL"; cb_no "no receipt file" "review not from the reviewer lane (0 receipts for 1 reviews)"
  cb_new cb26; : > "$CBL"; cb_no "an empty receipt file" "review not from the reviewer lane (0 receipts for 1 reviews)"
  cb_new cb27; printf '{"event":"end","lane":"impl' >> "$CBL"; cb_no "a cut receipt line" "--chat-built: cannot read every line of"
  cb_new cb28; mkdir "$W/.charles"; : > "$W/.charles/dispatches.jsonl"; cb_no "an empty worktree receipt file" "--chat-built: cannot read every line of"
  ship_ok "chat-built: an empty file says what to do" grep -qF "$W/.charles/dispatches.jsonl: it has no records, so remove the empty file and review again" <<<"$SHIP_OUT"
  rm "$W/.charles/dispatches.jsonl"; ship_case "chat-built: with the empty file removed it merges" "MERGE $CBH (chat-built)" 0 --chat-built
  cb_new cb29; cb_log 'del(.head)'; cb_no "a review with no head" "--chat-built: the last review records no commit"
  cb_new cb30; cb_log 'select(.event == "end")'; cb_no "a review with no start record" "--chat-built: the last review records no commit"

  # R5: the later holds still run
  cb_new cb31; pr_set '.statusCheckRollup[0].conclusion="FAILURE"'; cb_no "a red test" "CI failed: selftest"
  cb_new cb32; pr_set '.statusCheckRollup=[]'; cb_no "no test result" "no CI"
  cb_new cb33; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" FAILED "lane died" >/dev/null 2>&1; cb_no "an open item" "open item: FAILED"
  cb_new cb34; printf '# plan\n\nmerge: go\n' > "$S/repo/docs/specs/p.md"; cb_no "no sign-off" "plan docs/specs/p.md has no ## Sign-off section"
  cb_new cb35; echo '[{"filename":"docs/specs/p.md"},{"filename":"db/1.sql"}]' > "$S/files.json"; cb_no "a risky path" "risky path: db/1.sql"
  cb_new cb36; cbs="$CBH"; cb_commit src/app.txt unreviewed; jq --arg h "$CBH" '.headRefOid=$h' "$S/pr.json" > "$S/late.json"; pr_set ".headRefOid=\"$cbs\""; echo 3 > "$S/pending_n"
  mv "$S/bin/gh" "$S/bin/gh.real"; printf '#!/usr/bin/env bash\n[ "$(cat "$GHS/view.n" 2>/dev/null || echo 0)" -lt 2 ] || cp "$GHS/late.json" "$GHS/pr.json"\nexec "%s" "$@"\n' "$S/bin/gh.real" > "$S/bin/gh"; chmod +x "$S/bin/gh"
  cb_no "a commit pushed while the tests are awaited" "src/app.txt changed after the last review: review again"
}
pr_set() { jq "$1" "$S/pr.json" > "$S/t.json" && mv "$S/t.json" "$S/pr.json"; }
# helpers of the later-review and review-record cases
nr_commit() { # nr_commit FILE: one more commit on the PR branch, published nowhere the review looked
  dx_git -C "$S/repo" checkout -q -f feat 2>/dev/null; mkdir -p "$(dirname -- "$S/repo/$1")"; echo "$RANDOM" >> "$S/repo/$1"
  dx_git -C "$S/repo" add -f -- "$1"; dx_git -C "$S/repo" commit -qm c; NRH="$(dx_git -C "$S/repo" rev-parse HEAD)"; pr_set ".headRefOid=\"$NRH\""
  jq --arg h "$NRH" '.headRefOid=$h' "$S/merged.json" > "$S/d" && mv "$S/d" "$S/merged.json"
}
nr_log() { jq -c "$1" "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"; }
nr_no() { ship_case "$1" "HOLD: $2" 1 "${@:3}"; ship_ok "$1: no merge call" test ! -f "$S/merge.called"; }
nr_rev() { jq -nc --arg r "$RUNID" --arg h "$1" --arg v "$2" '{event:"start",lane:"review",flow_run_id:$r,run:$v,head:$h}, {event:"end",lane:"review",rc:0,flow_run_id:$r,run:$v}' >> "$S/repo/.charles/dispatches.jsonl"; }
nr_rec() { bash "$RS" phase "$S/repo" --run "$RUNID" review "$1" >/dev/null 2>&1; }
ship_hand() { sed -i 's/^## Open items$/- [00:00Z] review\n  ```\nPASS; open: 0\n  ```\n\n## Open items/' "$RUNMD"; } # a record nobody's run-state.sh wrote
ship_twice() { jq -nc --arg r "$RUNID" --arg h "$SHIP_H" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2",head:$h}, {event:"end",lane:"review",rc:0,flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"; }
ship_put() { echo "$1" >> "$S/tree.paths"; jq -n --arg c "$(printf '%s\n' "$2" | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/${1//\//_}"; }
ship_put_dir() { local d="$1"; shift; printf '%s\n' "$@" | jq -R --arg d "$d" '{type:"file",path:($d + "/" + .)}' | jq -s . > "$S/contents/${d//\//_}"; }
ship_go() {
  (cd "$S" && PATH="$S/bin:$PATH" GHS="$S" XDG_CONFIG_HOME="$S/cfg" CSTACK_SHIP_TEST=1 CSTACK_SHIP_POLL=0.05 CSTACK_SHIP_SETTLE=0.05 CSTACK_SHIP_EMPTY_GRACE=1 \
    bash "$SHIP" "$S/repo" 7 "$@" 2>"$S/err")
}
ship_case() { # label, expected text, expected rc, extra args
  local label="$1" want="$2" wrc="$3"; shift 3
  want="${want//abc123/$SHIP_H}"; want="${want//def456/$SHIP_H2}" # the cases name the fixture's two heads
  # a case ends on ship.sh's verdict; one that tests the deadline passes its own --timeout, this one only ends a hang
  SHIP_OUT="$(ship_go --timeout 120 "$@")"; SHIP_RC=$?
  if [ "$SHIP_RC" -eq "$wrc" ] && grep -qF -- "$want" <<<"$SHIP_OUT"; then
    echo "  PASS  ship: $label"; pass=$((pass+1))
  else
    echo "  FAIL  ship: $label (rc=$SHIP_RC, want $wrc / '$want'): $SHIP_OUT $(head -3 "$S/err")"; fail=$((fail+1))
  fi
}
ship_ok() { # label, condition command
  local label="$1"; shift
  if "$@"; then echo "  PASS  ship: $label"; pass=$((pass+1)); else echo "  FAIL  ship: $label"; fail=$((fail+1)); fi
}

# R1/R10 happy path: UNKNOWN then CLEAN, a PENDING status context first, then merge with the head pinned
ship_new happy; echo 5 > "$S/unknown_n"; echo 3 > "$S/pending_n"
ship_case "MERGE after pending CI and UNKNOWN merge state" "MERGE abc123" 0
ship_ok "merge call is squash and pins --match-head-commit" grep -qF -- "--squash --match-head-commit $SHIP_H" "$S/merge.called"
ship_ok "receipt: ship phase carries url, head, merge commit and revert" \
  grep -qF 'revert: git revert mc999' "$RUNMD"
ship_ok "receipt: in-flight item is resolved" bash -c "! grep -q '^- \[ \] ' '$RUNMD'"
# settle rule: a check that appears during the settle window is read before merging
ship_new settle; echo 4 > "$S/fail_from"
ship_case "settle re-read catches a late failing check" "HOLD: CI failed: late" 1
ship_ok "settle: no merge call" test ! -f "$S/merge.called"

# --- [ship-merge: ship] ship.sh: merge methods, the queue, a re-run
# R10 merge methods
ship_new m1; echo '{"defaultBranchRef":{"name":"main"},"squashMergeAllowed":false,"mergeCommitAllowed":true,"rebaseMergeAllowed":true}' > "$S/repo.json"
ship_case "merge method falls back to merge" "MERGE abc123" 0
ship_ok "merge method --merge used" grep -qF -- '--merge --match-head-commit' "$S/merge.called"
ship_ok "revert uses -m 1 for a merge commit" grep -qF 'revert: git revert -m 1 mc999' "$RUNMD"
ship_new m2; echo '{"defaultBranchRef":{"name":"main"},"squashMergeAllowed":false,"mergeCommitAllowed":false,"rebaseMergeAllowed":true}' > "$S/repo.json"
ship_case "merge method falls back to rebase" "MERGE abc123" 0
ship_ok "merge method --rebase used" grep -qF -- '--rebase' "$S/merge.called"

# R10 queue / recovery and re-run
ship_new q; rm "$S/merge.lands"
ship_case "merge that does not land holds" "HOLD: merge did not land (OPEN)" 1
ship_ok "did-not-land item recorded once" test "$(grep -c '^- \[ \] .*held: merge did not land' "$RUNMD")" -eq 1
cp "$S/merged.json" "$S/pr.json"
ship_case "queue landed it later: receipt recorded" "MERGE abc123" 0
ship_ok "receipt resolves the did-not-land item" bash -c "! grep -q '^- \[ \] ' '$RUNMD'"
ship_new q2; cp "$S/merged.json" "$S/pr.json"
ship_case "an already merged PR with no own item holds" "HOLD: PR is MERGED" 1
ship_new rerun; pr_set '.statusCheckRollup[0].conclusion="FAILURE"'
ship_case "CI failed holds with the check name" "HOLD: CI failed: selftest" 1
ship_ok "hold prints how to drop it" grep -qF 'run-state.sh resolve' <<<"$SHIP_OUT"
ship_ok "hold recorded as one PENDING-DECISION" test "$(grep -c '^- \[ \] \*\*PENDING-DECISION\*\* — merge https://github.com/example-org/app/pull/7? held: CI failed: selftest$' "$RUNMD")" -eq 1
ship_case "second hold replaces, never stacks" "HOLD: CI failed: selftest" 1
ship_ok "still one open hold item" test "$(grep -c '^- \[ \] .*held:' "$RUNMD")" -eq 1
pr_set '.statusCheckRollup[0].conclusion="SUCCESS"'
ship_case "re-run after a hold is not blocked by its own item" "MERGE abc123" 0

# --- [ship-states: ship] ship.sh: --check, off switch, PR state, CI, merge state
# R1 --check: no merge, no update-branch, writes nothing
ship_new chk; ship_case "--check reads one snapshot" "WOULD MERGE abc123" 0 --check
ship_ok "--check made no merge call" test ! -f "$S/merge.called"
ship_ok "--check wrote no lock" test ! -e "$S/repo/.charles/ship-7.lock"
ship_ok "--check left no phase or item" bash -c "! grep -qE 'held:|\] ship' '$RUNMD'"
ship_new chk2; pr_set '.mergeStateStatus="BEHIND"'
ship_case "--check holds on BEHIND without updating" "HOLD: branch behind base" 1 --check
ship_ok "--check made no update-branch call" test ! -f "$S/update.called"
ship_ok "--check hold writes no item" bash -c "! grep -q 'held' '$RUNMD'"
ship_new chk3; echo 3 > "$S/pending_n"; ship_case "--check holds on pending CI" "HOLD: CI pending" 1 --check
ship_new chk4; echo 99 > "$S/unknown_n"; ship_case "--check holds on UNKNOWN" "HOLD: merge state UNKNOWN" 1 --check
ship_new usage; ship_ok "usage error exits 2" bash -c "bash '$SHIP' >/dev/null 2>&1; [ \$? -eq 2 ]"
ship_new lock; mkdir -p "$S/repo/.charles"; echo $$ > "$S/repo/.charles/ship-7.lock"
ship_case "second instance holds" "HOLD: ship.sh already running for 7" 1
ship_ok "a held lock is left alone" test "$(cat "$S/repo/.charles/ship-7.lock")" = "$$"
sleep 0 & dead=$!; wait "$dead"; echo "$dead" > "$S/repo/.charles/ship-7.lock"
ship_case "a lock whose pid is dead is taken over" "MERGE abc123" 0
ship_ok "lock removed on exit" test ! -e "$S/repo/.charles/ship-7.lock"

# R2 off switch and scope
ship_new r2a; CSTACK_AUTOMERGE=0 ship_case "CSTACK_AUTOMERGE=0 holds" "HOLD: automerge off" 1
ship_new r2b; rm "$S/cfg/cstack/automerge.toml"; ship_case "missing config holds" "HOLD: automerge off (no config)" 1
ship_new r2c; printf 'enabled = false\nallow = ["example-org/*"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "enabled = false holds" "HOLD: automerge off (config)" 1
ship_new r2d; printf 'enabled = true\nallow = ["example-org/other"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "repo outside allow holds" "HOLD: repo not allowed" 1
ship_new r2e; printf 'enabled = true\n' > "$S/cfg/cstack/automerge.toml"; ship_case "missing allow allows nothing" "HOLD: repo not allowed" 1
ship_new r2f; printf 'enabled = true\nallow = ["example-org/*"]\ndeny = ["example-org/app"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "deny wins" "HOLD: repo denied" 1
ship_new r2g; printf 'enabled = true\nallow = ["Example-Org/APP"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "globs compare case-insensitively" "MERGE abc123" 0
ship_new r2h; ship_put .charles.toml 'automerge = false'; ship_case "base .charles.toml automerge = false holds" "HOLD: automerge off (.charles.toml)" 1
ship_new r2i; echo '{"type":"dir"}' > "$S/contents/.charles.toml"; ship_case "unreadable base file holds" "HOLD: cannot read base .charles.toml" 1

# R3 PR state
ship_new r3a; pr_set '.isDraft=true'; ship_case "draft holds" "HOLD: PR is a draft" 1
ship_new r3b; pr_set '.isCrossRepository=true'; ship_case "fork holds" "HOLD: PR is from a fork" 1
ship_new r3c; pr_set '.author.login="someone"'; ship_case "other author holds" "HOLD: PR author is not me" 1
ship_new r3d; pr_set '.reviewDecision="CHANGES_REQUESTED"'; ship_case "changes requested holds" "HOLD: changes requested" 1
ship_new r3e; pr_set '.baseRefName="dev"'; ship_case "non-default base holds" "HOLD: base is not the default branch" 1
ship_new r3f; pr_set '.state="CLOSED"'; ship_case "closed PR holds" "HOLD: PR is CLOSED" 1

# R4 CI
ship_new r4a; pr_set '.statusCheckRollup += [{"__typename":"StatusContext","state":"FAILURE","context":"vercel-deploy"}]'; ship_case "failed StatusContext holds" "HOLD: CI failed: vercel-deploy" 1
ship_new r4b; echo 99 > "$S/pending_n"; ship_case "pending CI holds at timeout" "HOLD: CI pending" 1 --timeout 1
ship_new r4c; pr_set '.statusCheckRollup=[]'; ship_case "empty rollup holds no CI after the grace" "HOLD: no CI" 1
ship_new r4d; pr_set '.statusCheckRollup=[{"__typename":"StatusContext","state":"EXPECTED","context":"req"}]'; ship_case "EXPECTED status counts as pending" "HOLD: CI pending" 1 --timeout 1
ship_new r4e; pr_set '.statusCheckRollup=[range(100)|{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS","name":("c"+tostring)}]'; ship_case "100 checks hold" "HOLD: too many checks to read" 1
ship_new r4f; pr_set '.statusCheckRollup[0].status="IN_PROGRESS"|.statusCheckRollup[0].conclusion=null'; ship_case "in-progress CheckRun is pending" "HOLD: CI pending" 1 --timeout 1

# R5 merge state
ship_new r5a; echo 999 > "$S/unknown_n"; ship_case "UNKNOWN holds at timeout" "HOLD: merge state UNKNOWN" 1 --timeout 3
ship_new r5b; pr_set '.mergeStateStatus="DIRTY"'; ship_case "DIRTY holds merge conflicts" "HOLD: merge conflicts" 1
ship_new r5c; pr_set '.mergeStateStatus="BLOCKED"'; ship_case "BLOCKED holds branch protection" "HOLD: branch protection blocks merge" 1
ship_new r5d; pr_set '.mergeStateStatus="UNSTABLE"'; ship_case "other states hold by name" "HOLD: merge state UNSTABLE" 1
ship_new r5e; pr_set '.mergeStateStatus="BEHIND"'; jq '.mergeStateStatus="CLEAN"|.headRefOid=$h' --arg h "$SHIP_H2" "$S/pr.json" > "$S/after-update.json"
ship_case "BEHIND updates the branch once, re-gates the new head, merges it" "MERGE def456" 0
ship_ok "update-branch called" test -f "$S/update.called"
ship_ok "merge pins the new head" grep -qF -- "--match-head-commit $SHIP_H2" "$S/merge.called"
ship_new r5j; cp -R "$SHIP_T/remote.git" "$S/remote.git"; dx_git -C "$S/repo" remote set-url origin "$S/remote.git" # its own origin: main moves
echo b > "$S/repo/base.txt"; dx_git -C "$S/repo" add base.txt; dx_git -C "$S/repo" commit -qm b; dx_git -C "$S/repo" push -q origin main
dx_git -C "$S/repo" checkout -q --detach "$SHIP_H"; dx_git -C "$S/repo" merge -q --no-edit main >/dev/null; r5m="$(dx_git -C "$S/repo" rev-parse HEAD)"
pr_set '.mergeStateStatus="BEHIND"'; jq '.mergeStateStatus="CLEAN"|.headRefOid=$h' --arg h "$r5m" "$S/pr.json" > "$S/after-update.json"
ship_case "an updated head that brings in the base's own file is still the reviewed code" "MERGE $r5m" 0
ship_new r5f; pr_set '.mergeStateStatus="BEHIND"'; jq --arg h "$SHIP_H2" '.headRefOid=$h' "$S/pr.json" > "$S/after-update.json"
ship_case "still behind after the update holds" "HOLD: branch behind base" 1
ship_new r5g; echo 4 > "$S/behind"; ship_case "behind_by > 0 on a CLEAN PR counts as behind" "HOLD: branch behind base" 1 --check
ship_new r5h; pr_set '.mergeStateStatus="BEHIND"'; touch "$S/update.fail"; ship_case "update-branch failure holds" "HOLD: update-branch failed" 1
ship_new r5i; touch "$S/update.fail"; ( flock 8; sleep 1.5; echo 1 > "$S/behind" ) 8>"$S/repo/.charles/merge.lock" &
sleep 0.3; ship_case "waits for another merge in the repo, then sees the base moved" "HOLD: update-branch failed" 1; wait $!
ship_ok "and does not merge the untested combination" test ! -f "$S/merge.called"

# --- [ship-risky: ship] ship.sh: risky paths
# R6 risky paths
ship_new r6a; echo '[{"filename":"docs/specs/p.md"},{"filename":"src/auth/login.ts"}]' > "$S/files.json"; ship_case "auth path holds" "HOLD: risky path: src/auth/login.ts" 1
ship_new r6b; echo '[{"filename":"docs/specs/p.md"},{"filename":"db/migrations/001.sql"}]' > "$S/files.json"; ship_case "migration holds" "HOLD: risky path: db/migrations/001.sql" 1
ship_new r6c; echo '[{"filename":"docs/specs/p.md"},{"filename":"src/new.txt","previous_filename":".github/workflows/ci.yml"}]' > "$S/files.json"; ship_case "a rename out of .github holds" "HOLD: risky path: .github/workflows/ci.yml" 1
ship_new r6d; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'; ship_put scripts/build.sh 'echo build'
ship_case "a harmless change to a file a workflow invokes merges" "MERGE abc123" 0
ship_new r6e; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'; ship_put scripts/build.sh 'echo build'
jq -n --arg c "$(printf 'npm publish\n' | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/scripts_build.sh@head"
ship_case "an invoked file whose PR version publishes holds" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_new r6j; printf 'enabled = true\nallow = ["example-org/*"]\ndeploy_ok = ["example-org/app"]\n' > "$S/cfg/cstack/automerge.toml"; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'; ship_put scripts/build.sh $'# deploy fixture\necho build'
jq -n --arg c "$(printf '# deploy fixture\necho build more\n' | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/scripts_build.sh@head"
ship_case "an edit to a CI-run file whose base already mentions deploy, adding no deploy line, merges" "MERGE abc123" 0
ship_new r6k; printf 'enabled = true\nallow = ["example-org/*"]\ndeploy_ok = ["example-org/app"]\n' > "$S/cfg/cstack/automerge.toml"; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'; ship_put scripts/build.sh $'# deploy fixture\necho build'
jq -n --arg c "$(printf '# deploy fixture\necho build\nnpm publish\n' | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/scripts_build.sh@head"
ship_case "an edit that adds a deploy line to a CI-run file holds" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_new r6l; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'
jq -n --arg c "$(printf 'npm publish\n' | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/scripts_build.sh@head"
ship_case "a new CI-run file (absent in base) with a deploy line holds" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_ran() { # $1 name, $2 file CI runs, $3 its PR version
  ship_new "$1"; echo "[{\"filename\":\"docs/specs/p.md\"},{\"filename\":\"$2\"}]" > "$S/files.json"
  ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml "run: cat $2"; ship_put "$2" 'echo build'
  jq -n --arg c "$(printf '%s\n' "$3" | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/${2//\//_}@head"
}
ship_ran r6m docs/OPERATOR.md 'Run npm publish to deploy.'; ship_case "a deploy word in a guide merges" "MERGE abc123" 0
ship_ran r6n src/a.test.ts 'run("npm publish")'; ship_case "a deploy word in a test file merges" "MERGE abc123" 0
ship_ran r6o x.test.sh 'npm publish'; ship_case "a test file that is a script still holds" "HOLD: risky path: x.test.sh (CI runs it; deploy step)" 1
ship_ran r6p scripts/build.sh $'# npm publish\n  // deploy\n\t## kubectl\n#'; ship_case "deploy words on comment lines merge" "MERGE abc123" 0
ship_ran r6q scripts/a.mjs '#deploy()'; ship_case "a private method named deploy still holds" "HOLD: risky path: scripts/a.mjs (CI runs it; deploy step)" 1
ship_ran r6r scripts/build.sh '#!/usr/bin/env deploy'; ship_case "a shebang that deploys still holds" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_ran r6s scripts/build.sh 'npm publish # to prod'; ship_case "a deploy command with a comment still holds" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_ran r6v scripts/build.sh "$(printf 'npm publish # d\351ploy')"; ship_case "a badly encoded byte does not hide a deploy line" "HOLD: risky path: scripts/build.sh (CI runs it; deploy step)" 1
ship_ran r6t deploy.json '{"post":"npm publish"}'; ship_case "a deploy line in JSON still holds" "HOLD: risky path: deploy.json (CI runs it; deploy step)" 1
ship_ran r6u docs/OPERATOR.md 'x'; touch "$S/contents/docs_OPERATOR.md@head404"; ship_case "a CI-run guide removed by the PR holds" "HOLD: risky path: docs/OPERATOR.md (CI runs it; removed or renamed)" 1
ship_new r6e2; jq -n '[{filename:"docs/specs/p.md"}] + [range(3000)|{filename:("f"+tostring)}]' > "$S/files.json"; ship_case "3000 files hold" "HOLD: too many files to read" 1
ship_new r6f; printf 'enabled = true\nallow = ["example-org/*"]\nrisky_paths = ["^vendor/"]\n' > "$S/cfg/cstack/automerge.toml"
echo '[{"filename":"docs/specs/p.md"},{"filename":"vendor/x.c"}]' > "$S/files.json"; ship_case "config risky_paths holds" "HOLD: risky path: vendor/x.c" 1

tomlp() { jq -n --arg p "$1" '[{filename:"docs/specs/p.md"},{filename:".charles.toml",status:"modified",patch:$p}]' > "$S/files.json"; }
ship_new t1; tomlp $'@@ -1,2 +1,2 @@\n green = "true"\n-green_timeout = 60\n+green_timeout = 120'; ship_case "a .charles.toml green_timeout-only change merges" "MERGE abc123" 0
ship_new t2; tomlp $'@@ -1,2 +1,2 @@\n-green = "true"\n+green = "rm -rf /"'; ship_case "a .charles.toml green change holds" "HOLD: risky path: .charles.toml" 1
ship_new t3; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+foo = 1'; ship_case "a .charles.toml unknown key holds" "HOLD: risky path: .charles.toml" 1
ship_new t4; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+# note'; ship_case "a .charles.toml comment-only change merges" "MERGE abc123" 0
ship_new t5; jq -n '[{filename:"docs/specs/p.md"},{filename:".charles.toml",status:"modified"}]' > "$S/files.json"; ship_case "a .charles.toml with no patch holds" "HOLD: risky path: .charles.toml" 1
ship_new t6; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+green_timeout = 120'; jq '.[1].status="added"' "$S/files.json" > "$S/f2" && mv "$S/f2" "$S/files.json"; ship_case "an added .charles.toml holds" "HOLD: risky path: .charles.toml" 1
ship_new t7; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+[deploy]'; ship_case "a .charles.toml table header holds" "HOLD: risky path: .charles.toml" 1
ship_new t8; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+x_timeout = """'; ship_case "a .charles.toml multi-line string opener holds" "HOLD: risky path: .charles.toml" 1
ship_new t9; printf 'enabled = true\nallow = ["example-org/*"]\nrisky_paths = ["charles"]\n' > "$S/cfg/cstack/automerge.toml"; tomlp $'@@ -1 +1,2 @@\n green_timeout = 60\n+# note'; ship_case "operator risky_paths still holds a timeout-only .charles.toml" "HOLD: risky path: .charles.toml" 1
ship_new t10; printf 'enabled = true\nallow = ["example-org/*"]\nrisky_paths = ["-?charles"]\n' > "$S/cfg/cstack/automerge.toml"; tomlp $'@@ -1 +1,2 @@\n-green_timeout = 60\n+green_timeout = 120'; ship_case "a risky_paths entry starting with a dash still holds a timeout-only .charles.toml" "HOLD: risky path: .charles.toml" 1

# --- [ship-deploys: ship] ship.sh: deploy on merge
# R7 deploy on merge
ship_new r7a; ship_put_dir .github/workflows deploy.yml; ship_put .github/workflows/deploy.yml $'on: push\njobs:\n  d:\n    steps:\n      - run: npx wrangler deploy'
ship_case "a deploying workflow holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
printf 'enabled = true\nallow = ["example-org/*"]\ndeploy_ok = ["example-org/app"]\n' > "$S/cfg/cstack/automerge.toml"
ship_case "deploy_ok lets it through" "MERGE abc123" 0
ship_new r7b; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - run: ./scripts/rel.sh'; ship_put scripts/rel.sh 'npm publish'
ship_case "a deploy one hop down holds" "HOLD: merging deploys (scripts/rel.sh)" 1
ship_new r7c; ship_put .charles.toml 'deploy_on_merge = true'; ship_case "deploy_on_merge = true holds" "HOLD: merging deploys (.charles.toml)" 1
# deploy_paths narrows the hold to PRs that change what goes live
ship_dp() { # $1 name, $2 base .charles.toml, $3 files.json entry beside the plan
  ship_new "$1"; ship_put_dir .github/workflows deploy.yml; ship_put .github/workflows/deploy.yml $'on: push\njobs:\n  d:\n    steps:\n      - run: npx wrangler deploy'
  ship_put .charles.toml "$2"; echo "[{\"filename\":\"docs/specs/p.md\"},$3]" > "$S/files.json"
}
DP='deploy_paths = ["server/*", "wrangler.toml"]'
ship_dp dp1 "$DP" '{"filename":"ui/app.tsx"}'; ship_case "no changed file in deploy_paths merges" "MERGE abc123" 0
ship_dp dp2 "$DP" '{"filename":"server/api.ts"}'; ship_case "a changed file in deploy_paths holds and is named" "HOLD: merging deploys (server/api.ts)" 1
ship_dp dp3 "$DP" '{"filename":"ui/old.ts","previous_filename":"server/old.ts"}'; ship_case "a rename out of deploy_paths holds" "HOLD: merging deploys (server/old.ts)" 1
ship_dp dp4 'green = "true"' '{"filename":"ui/app.tsx"}'; ship_case "deploy_paths missing holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp5 "$DP"$'\n'"$DP" '{"filename":"ui/app.tsx"}'; ship_case "deploy_paths set twice holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp6 'deploy_paths = "server/*"' '{"filename":"ui/app.tsx"}'; ship_case "deploy_paths not an array holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp7 "$DP"$'\ndeploy_on_merge = true' '{"filename":"ui/app.tsx"}'; ship_case "deploy_on_merge = true beats deploy_paths" "HOLD: merging deploys (.charles.toml)" 1
ship_dp dp8 "$DP" '{"filename":"src/auth/login.ts"}'; ship_case "a risky path outside deploy_paths still holds" "HOLD: risky path: src/auth/login.ts" 1
ship_dp dp10 $'[staging]\n'"$DP" '{"filename":"ui/app.tsx"}'; ship_case "deploy_paths under a table holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp11 'deploy_paths = []' '{"filename":"ui/app.tsx"}'; ship_case "an empty deploy_paths holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp12 $'deploy_paths = [\n  "server/*",\n]' '{"filename":"server/api.ts"}'; ship_case "deploy_paths over several lines holds" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1
ship_dp dp13 "$DP" '{"filename":"scripts/rel.sh"}'; ship_put .github/workflows/deploy.yml $'jobs:\n  d:\n    steps:\n      - run: ./scripts/rel.sh'; ship_put scripts/rel.sh 'npm publish'
ship_case "an unlisted script that deploys holds" "HOLD: merging deploys (scripts/rel.sh)" 1
ship_dp dp9 'green = "true"' '{"filename":"ui/app.tsx"}'
jq -n --arg c "$(printf '%s\n' "$DP" | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/.charles.toml@head"
ship_case "the PR's own deploy_paths is not read" "HOLD: merging deploys (.github/workflows/deploy.yml)" 1

# --- [ship-run: ship] ship.sh: run state, review receipts
# R8 run state
ship_new r8a; git -C "$S/repo" init -q; git -C "$S/repo" remote add no-mistakes /nowhere; ship_case "no-mistakes repo holds" "HOLD: no-mistakes repo" 1
ship_new r8b; sed -i 's/^- flow: feature/- flow: release/' "$RUNMD"; ship_case "release flow holds" "HOLD: flow is release" 1
ship_new r8c; sed -i '/review/,+3d' "$RUNMD"; ship_case "no review phase holds" "HOLD: no review recorded" 1
ship_new r8d; ship_twice; bash "$RS" phase "$S/repo" --run "$RUNID" review $'CANNOT TELL\nPASS; open: 0' >/dev/null 2>&1; ship_case "CANNOT TELL holds" "HOLD: review has open findings" 1
ship_new r8e; ship_twice; bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 2" >/dev/null 2>&1; ship_case "open: 2 holds" "HOLD: review has open findings" 1
ship_new r8f; ship_twice; bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 10" >/dev/null 2>&1; ship_case "open: 10 is not open: 0" "HOLD: review has open findings" 1
ship_new r8g; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" FAILED "lane died" >/dev/null 2>&1; ship_case "open FAILED item holds" "HOLD: open item: FAILED" 1
ship_new r8h; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" PENDING-DECISION "which colour?" >/dev/null 2>&1; ship_case "foreign PENDING-DECISION holds" "HOLD: open item: PENDING-DECISION" 1
ship_new r8i; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" DEFERRED "later" >/dev/null 2>&1; ship_case "DEFERRED does not block" "MERGE abc123" 0
ship_new r8j; bash "$RS" init "$S/repo" feature other >/dev/null; ship_case "several open runs hold" "HOLD: several open runs; pass --run" 1
ship_case "--run picks the run" "MERGE abc123" 0 --run "$RUNID"
ship_new r8k; bash "$RS" close "$S/repo" done --force >/dev/null 2>&1; ship_case "no open run holds" "HOLD: no cstack run" 1

ship_review_cases

# --- [ship-later: ship] ship.sh: the reviewed commit and later reviews
# the normal path holds on what the review did not see
ship_new nv1; nr_commit "src/é a.txt"; nr_no "code committed after the review" "src/é a.txt changed after the last review: review again"
ship_case "--check holds on it too" "changed after the last review" 1 --check
nr_no "an empty --commander compares it too" "src/é a.txt changed after the last review" --commander ""
ship_new nv2; nr_commit docs/specs/p.md.bak; nr_no "a file that only starts like the plan" "docs/specs/p.md.bak changed after the last review"
ship_new nv3; printf '# plan\n\nmerge: go\n\n## Sign-off\n\n- [x] later\n' > "$S/repo/docs/specs/p.md"; nr_commit docs/specs/p.md
ship_case "the plan committed after the review still merges" "MERGE $NRH" 0
ship_new nv4; nr_log 'del(.head)'; nr_no "a review with no commit on record" "the last review records no commit: review again"
ship_new nv5; nr_log 'select(.event != "start")'; nr_no "a review with no start record" "the last review records no commit: review again"
ship_new nv6; nr_log 'if .lane == "review" then .head = (if .head then "1111111111111111111111111111111111111111" else null end) else . end'
nr_no "a reviewed commit nobody has" "cannot tell what the last review saw: review again"
ship_new nv7; pr_set '.headRefOid="1111111111111111111111111111111111111111"'; nr_no "a PR head that cannot be fetched" "cannot tell what the last review saw: review again"
ship_new nv8; nr_commit src/new.txt
jq -nc --arg r "$RUNID" --arg h "$NRH" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2",head:$h}, {event:"end",lane:"review",rc:1,flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"
nr_no "a failed review's commit is not the reviewed one" "a later review did not finish"
# a review pushed in while the tests are awaited: the check right before the merge sees it
ship_new nv9; echo 3 > "$S/pending_n"; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}' > "$S/late.row"
mv "$S/bin/gh" "$S/bin/gh.real"; printf '#!/usr/bin/env bash\n[ "$(cat "$GHS/view.n" 2>/dev/null || echo 0)" -lt 2 ] || [ -f "$GHS/added" ] || { cat "$GHS/late.row" >> "$GHS/repo/.charles/dispatches.jsonl"; : > "$GHS/added"; }\nexec "%s" "$@"\n' "$S/bin/gh.real" > "$S/bin/gh"; chmod +x "$S/bin/gh"
nr_no "a review started while the tests are awaited" "a later review did not finish: review again"
nr_later() { # nr_later LABEL ROWS-FILTER: rows added after the passing review hold
  ship_new "nv_later$((++nrl))"; jq -nc --arg r "$RUNID" "$2" >> "$S/repo/.charles/dispatches.jsonl"; nr_no "$1" "a later review did not finish: review again"
}
nrl=0
nr_later "a later review still running" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}'
nr_later "a later review that failed" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}, {event:"end",lane:"review",rc:1,flow_run_id:$r,run:"rv-2"}'
nr_later "a later review under the id of the passed one, still running" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-1"}'
nr_later "a later failed end under the id of the passed one" '{event:"end",lane:"review",rc:1,flow_run_id:$r,run:"rv-1"}'
nr_later "a later review error with no start" '{event:"end",lane:"review",rc:143,flow_run_id:$r,run:"rv-0"}'
ship_new nv_nl9; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-0"}' > "$S/d"; cat "$S/repo/.charles/dispatches.jsonl" >> "$S/d"; mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
jq -nc '{event:"start",lane:"review",flow_run_id:"other",run:"rv-3"}' >> "$S/repo/.charles/dispatches.jsonl"
ship_case "a review that died before, or another run's, does not hold" "MERGE $SHIP_H" 0
ship_new nv_nl10; printf '#!/usr/bin/env bash\ncase "$*" in %s) exit 2 ;; esac\nexec %s "$@"\n' '*"\$E[\$i]"*' "$(command -v jq)" > "$S/bin/jq"; chmod +x "$S/bin/jq"
nr_no "a failing read of the last review" "the last review records no commit"
# --- [ship-record: ship] ship.sh: unrecorded reviews, the review record, unreadable lines
# a review that passed its lane but was never recorded may have findings; a torn line may be a later review
ship_new nv_un; nr_commit src/new.txt
jq -nc --arg r "$RUNID" --arg h "$NRH" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2",head:$h}, {event:"end",lane:"review",rc:0,flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"
nr_no "a later review that nobody recorded" "a review ran that is not recorded: record its result"
# two totals are not enough: review 1 recorded twice, review 2 passes its lane and nobody records it
ship_new nv_twice; ship_hand; nr_commit src/new.txt; nr_rev "$NRH" rv-2
nr_no "an unrecorded review behind a twice-recorded one" "a review ran that is not recorded: review again and record its result"
nr_rev "$NRH" rv-3; nr_rec "PASS; open: 0"; ship_case "and reviewed again and recorded it merges" "MERGE $NRH" 0
ship_new nv_normal; nr_commit src/new.txt; nr_rev "$NRH" rv-2; nr_rec "PASS; open: 0"
ship_case "review, record, review, record merges" "MERGE $NRH" 0
ship_new nv_late; nr_commit src/new.txt; nr_rev "$SHIP_H" rv-2; nr_rev "$NRH" rv-3; nr_rec "PASS; open: 0"
nr_no "two passed reviews and one record for them" "a review ran that is not recorded"
# a record from before the marker, or typed by hand, names no review
ship_new nv_old; sed -i '/^  review-of: /d' "$RUNMD"; nr_no "a record that does not say what it saw" "a review ran that is not recorded: review again and record its result"
nr_rev "$SHIP_H" rv-2; nr_rec "PASS; open: 0"; ship_case "a run with such a record merges after one more recorded review" "MERGE $SHIP_H" 0
# an end row that cannot be read is named, not counted as no review
ship_new nv_torn_end; sed -i '3s/}//' "$S/repo/.charles/dispatches.jsonl"
nr_no "a torn end row of the review" "cannot read every line of $S/repo/.charles/dispatches.jsonl: line 3 is broken"
# another run's pass under the same id does not finish this run's later review
ship_new nv_px; nr_rev "$SHIP_H" rv-2; sed -i "5s/$RUNID/other/" "$S/repo/.charles/dispatches.jsonl"
nr_no "a later review started here and ended in another run" "a later review did not finish: review again"
ship_new nv_py; sed -i 's/^- flow: feature$/- flow: mystery-flow/' "$RUNMD"; nr_rev "$SHIP_H" rv-2; nr_rec "PASS; open: 0"
ship_case "an open run under an old unknown flow name records and merges" "MERGE $SHIP_H" 0
nr_refused() { # nr_refused LABEL TEXT: run-state.sh records no review and says why
  local b out rc; b="$(cat "$RUNMD")"; out="$(bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 0" 2>&1)"; rc=$?
  ship_ok "$1" test "$rc" -eq 2 -a "$b" = "$(cat "$RUNMD")" -a -z "${out##*"$2"*}"
}
nr_again="no passing review is waiting to be recorded, so review again first"
nr_new="this run has more review records than passing reviews, so start a new run"
ship_new nv_r1; nr_refused "one review is not recorded twice" "$nr_again"
ship_new nv_r2; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}, {event:"end",lane:"review",rc:1,flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"
nr_refused "a failed or stopped review is not recorded" "$nr_again"
ship_new nv_r3; nr_log 'select(.lane != "review")'; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-9"}' >> "$S/repo/.charles/dispatches.jsonl"
nr_refused "an old run with more records than receipts is told the way out" "$nr_new"
nr_no "and ship.sh says it too" "review not from the reviewer lane (0 receipts for 1 reviews): $nr_new"
ship_new nv_r4; nr_log 'select(.lane != "review")'
ship_ok "a run with no review rows records as before" nr_rec "PASS; open: 0"
ship_new nv_r5; printf '#!/usr/bin/env bash\ncase "$*" in *"unique | length"*) exit 2 ;; esac\nexec %s "$@"\n' "$(command -v jq)" > "$S/bin/jq"; chmod +x "$S/bin/jq"
nr_b="$(cat "$RUNMD")"; nr_out="$(PATH="$S/bin:$PATH" bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 0" 2>&1)"; nr_rc=$?
ship_ok "a review log that cannot be read is said, and nothing is recorded" test "$nr_rc" -eq 2 -a "$nr_b" = "$(cat "$RUNMD")" -a -z "${nr_out##*cannot read the review log, so the review is not recorded*}"
sed -i '/^  review-of: /d' "$RUNMD"
nr_no "no name in the record and none from the log is no match" "a review ran that is not recorded"
# review 1 written down only after review 2 ended, then review 2
ship_new nv_r6; sed -i '/\] review/,+4d' "$RUNMD"; nr_rev "$SHIP_H" rv-2
nr_rec "PASS; open: 0"; nr_no "one late record does not cover two reviews" "a review ran that is not recorded: record its result"
nr_rec "PASS; open: 0"; ship_case "and the second record does" "MERGE $SHIP_H" 0
# a torn end row of a review already recorded: the way out is a new run, and the hold says so
ship_new nv_lost; sed -i '3s/}//' "$S/repo/.charles/dispatches.jsonl"
nr_no "a torn end row of a recorded review" "cannot read every line of $S/repo/.charles/dispatches.jsonl: line 3 is broken and a recorded review of this run has lost its receipt, so remove that line and start a new run"
sed -i 3d "$S/repo/.charles/dispatches.jsonl"
nr_no "with the line removed it still says so" "review not from the reviewer lane (0 receipts for 1 reviews): $nr_new"
nr_refused "and no record is taken for it" "$nr_new"
ship_new nv_other; jq -nc '{event:"end",lane:"review",rc:0,flow_run_id:"other",run:"rv-9"}' >> "$S/repo/.charles/dispatches.jsonl"
ship_case "another run's unrecorded review does not hold" "MERGE $SHIP_H" 0
ship_new nv_torn; printf '\n{"event":"start","lane":"review","run":"rv-2"\n' >> "$S/repo/.charles/dispatches.jsonl"
nr_no "a torn row of a later review" "cannot read every line of $S/repo/.charles/dispatches.jsonl: line 5 is broken, so remove it and review again"
# the last line has no newline: it still counts, or the hold names a good record to delete
ship_new nv_cut; printf '{"event":"start","lane":"rev' >> "$S/repo/.charles/dispatches.jsonl"
nr_no "a cut-off last line is named by its own number" "cannot read every line of $S/repo/.charles/dispatches.jsonl: line 4 is broken, so remove it and review again"
ship_new nv_scalar; sed -i '1i 7' "$S/repo/.charles/dispatches.jsonl"
nr_no "a line that is no record" "cannot read every line of $S/repo/.charles/dispatches.jsonl: line 1 is broken, so remove it and review again"
# only the start row of the run that passed, written before its pass, says what was reviewed
ship_new nv_id; nr_commit src/new.txt
jq -nc --arg r "$RUNID" --arg h "$NRH" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-1",head:$h}' >> "$S/repo/.charles/dispatches.jsonl"
nr_no "a start row after the pass under the same id" "a later review did not finish: review again"
ship_new nv_id2; nr_commit src/new.txt
{ jq -nc --arg h "$NRH" '{event:"start",lane:"review",flow_run_id:"other",run:"rv-1",head:$h}'; } > "$S/row"
jq -c --slurpfile x "$S/row" 'if .event == "end" and .lane == "review" then $x[0], . else . end' "$S/repo/.charles/dispatches.jsonl" > "$S/d" && mv "$S/d" "$S/repo/.charles/dispatches.jsonl"
nr_no "another run's start row under the same id" "src/new.txt changed after the last review"

# --- [ship-chat: ship] ship.sh: --chat-built
ship_chat_cases

# --- [ship-plan: ship] ship.sh: CI files, plan binding, doctor line
ship_new r6g; echo '[{"filename":"docs/specs/p.md"},{"filename":"scripts/build.sh"}]' > "$S/files.json"
ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: bash scripts/build.sh'; ship_put scripts/build.sh 'echo build'; touch "$S/contents/scripts_build.sh@head404"
ship_case "a CI-invoked file removed by the PR holds" "HOLD: risky path: scripts/build.sh (CI runs it; removed or renamed)" 1
ship_new r6h; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: npm test'; ship_put package.json '{"scripts":{"test":"jest && npm publish"}}'
ship_case "npm test following package.json to npm publish holds" "HOLD: merging deploys (package.json)" 1
ship_new r6i; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'name: ci\njobs:\n  t:\n    steps:\n      - run: cd tools && ./release.sh'; ship_put tools/release.sh 'npm publish'
ship_case "cd dir && ./script is followed one hop" "HOLD: merging deploys (tools/release.sh)" 1
ship_new r9s; jq -n --arg c "$(printf '# plan\n\nmerge: hold wait for sign-off\n' | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/docs_specs_p.md@head"
ship_case "merge: hold in the PR's plan holds even when the local copy says go" "HOLD: plan says merge: hold (wait for sign-off)" 1
ship_new blip; touch "$S/view.fail_once"; ship_case "one failed PR read is retried, then merges" "MERGE abc123" 0

# R9 plan binding
ship_new r9a; echo '[{"filename":"src/app.txt"}]' > "$S/files.json"; ship_case "PR without the run's spec holds" "HOLD: PR is not this run's: its plan docs/specs/p.md is not in the PR" 1
ship_new r9b; bash "$RS" init "$S/repo" feature nospec >/dev/null; bash "$RS" close "$S/repo" x --run "$RUNID" --force >/dev/null 2>&1
NS="$(ls -1 "$S/repo/.charles/runs" | grep -v "$RUNID")"
jq -nc --arg r "$NS" --arg d "$S/gone-wt" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im-ns",dir:$d}' >> "$S/repo/.charles/dispatches.jsonl"
bash "$RS" phase "$S/repo" --run "$NS" review "PASS; open: 0" >/dev/null 2>&1
jq -nc --arg r "$NS" '{event:"end",lane:"review",rc:0,flow_run_id:$r,run:"rv-ns"}' >> "$S/repo/.charles/dispatches.jsonl"
ship_case "run with no spec holds" "HOLD: no plan bound" 1 --run "$NS"
ship_new r9c; printf '# plan\n\nmerge: hold show the client first\n' > "$S/repo/docs/specs/p.md"; ship_case "plan merge: hold holds with the reason" "HOLD: plan says merge: hold (show the client first)" 1
ship_new r9e; printf '# plan\n\nmerge: go\n' > "$S/repo/docs/specs/p.md"; ship_case "plan with no Sign-off section holds" "HOLD: plan docs/specs/p.md has no ## Sign-off section (add it before merging)" 1
ship_new r9f; printf '# plan\n\nmerge: go\n\n## Sign-off\n\n- [x] a\n- [ ] b\n' > "$S/repo/docs/specs/p.md"; ship_case "unticked Sign-off box holds" "HOLD: plan docs/specs/p.md has an unticked ## Sign-off box (tick it before merging)" 1
ship_new r9g; printf '# plan\n\n- [ ] outside\n\n## Sign-off\n\n- [x] a\n\n## Notes\n\n- [ ] later\n' > "$S/repo/docs/specs/p.md"; ship_case "unticked box outside Sign-off does not hold" "MERGE abc123" 0
ship_new r9d; printf '# plan\n\n```\nmerge: hold inside a fence\n```\n\n## Sign-off\n\n- [x] x\n' > "$S/repo/docs/specs/p.md"; ship_case "merge: hold inside a fence is ignored" "MERGE abc123" 0

# R14 public repo names no private repository
ship_bad="$(cd "$REPO_ROOT" && { git ls-files; git ls-files --others --exclude-standard; } 2>/dev/null | sort -u | xargs grep -hoE 'allow = \[[^]]*\]' 2>/dev/null | grep -oE "\"[^\"]*\"|'[^']*'" | grep -viE "^[\"']example-org(/|[\"'])" | head -3)"
ship_ok "no committed allow list names anything but example-org" test -z "$ship_bad"

# R13 doctor prints one automerge line and survives a missing config
ship_new dr; DR="$REPO_ROOT/scripts/doctor.sh"
ship_ok "doctor: automerge on with 1 allow glob" grep -qF 'automerge: on, 1 allow glob(s)' <<<"$(dr_run)"
printf 'enabled = false\n' > "$S/cfg/cstack/automerge.toml"; ship_ok "doctor: automerge off" grep -qF 'automerge: off' <<<"$(dr_run)"
rm "$S/cfg/cstack/automerge.toml"; ship_ok "doctor: no config" grep -qF 'automerge: no config' <<<"$(dr_run)"

# --- [ship-fix: ship] ship.sh fix slice ---------------------------------------------------------
ship_new f1; ship_put_dir .github/workflows ci.yml; echo '{"message":"boom"}' > "$S/contents/.github_workflows"
ship_case "a non-array workflow listing holds instead of merging" "HOLD: cannot read base .github/workflows" 1
ship_ok "listing hold: no merge call" test ! -f "$S/merge.called"
ship_new f2a; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - run: bash release.sh'; ship_put release.sh 'npm publish'
ship_case "a script called without a slash is read (bash release.sh)" "HOLD: merging deploys (release.sh)" 1
ship_new f2b; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - run: python publish.py'; ship_put publish.py 'twine upload dist/*'
ship_case "python publish.py is read" "HOLD: merging deploys (publish.py)" 1
ship_new f2c; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - uses: ./.github/actions/setup'; ship_put .github/actions/setup/action.yml 'name: setup'
ship_case "a harmless local composite action does not hold" "MERGE abc123" 0
ship_new f2d; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - uses: ./.github/actions/setup'; ship_put .github/actions/setup/action.yml 'run: kubectl apply -f x'
ship_case "a deploying local action holds" "HOLD: merging deploys (.github/actions/setup/action.yml)" 1
ship_new f2e; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - run: make ship'; ship_put Makefile 'ship:\n\tflyctl deploy'
ship_case "make adds the Makefile" "HOLD: merging deploys (Makefile)" 1
ship_new f2f; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'jobs:\n  t:\n    steps:\n      - run: bash release.sh'; ship_put release.sh 'echo hi'
echo '[{"filename":"docs/specs/p.md"},{"filename":"release.sh"}]' > "$S/files.json"; ship_case "a PR touching a harmless invoked bare script merges" "MERGE abc123" 0
ship_new f2g; ship_put README.md x; echo true > "$S/tree.truncated"; ship_case "a truncated base tree holds" "HOLD: too many files to read" 1
ship_new f2h; touch "$S/tree.fail"; ship_case "an unreadable base tree holds" "HOLD: cannot read base tree" 1
ship_new f3a; printf 'enabled = true\nallow = ["example-org/other"] # "example-org/*"\n' > "$S/cfg/cstack/automerge.toml"; ship_case "comment text after a quote is not config" "HOLD: repo not allowed" 1
ship_new f3b; printf "enabled = true\nallow = ['example-org/*']\n" > "$S/cfg/cstack/automerge.toml"; ship_case "single-quoted allow entries work" "MERGE abc123" 0
ship_new f3c; printf "enabled = true\nallow = ['example-org/*']\ndeny = ['example-org/app']\n" > "$S/cfg/cstack/automerge.toml"; ship_case "single-quoted deny entries work" "HOLD: repo denied" 1
ship_new f3d; printf 'enabled = "False"\nallow = ["example-org/*"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case 'enabled = "False" is off' "HOLD: automerge off (config)" 1
ship_new f3e; printf 'enabled = off\nallow = ["example-org/*"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "enabled = off is a bad value, not on" "HOLD: bad config: enabled" 1
ship_new f3f; ship_put .charles.toml 'automerge = maybe'; ship_case "bad automerge in .charles.toml holds" "HOLD: bad config: automerge" 1
ship_new f3g; ship_put .charles.toml 'deploy_on_merge = yes'; ship_case "bad deploy_on_merge holds" "HOLD: bad config: deploy_on_merge" 1
ship_new f3h; ship_put .charles.toml "automerge = 'FALSE'  # no"; ship_case "quoted, upper-case false in .charles.toml holds off" "HOLD: automerge off (.charles.toml)" 1
printf 'enabled = "false"\n' > "$S/cfg/cstack/automerge.toml"; ship_ok "doctor: quoted false is off" grep -qF 'automerge: off' <<<"$(dr_run)"
printf 'enabled = off\n' > "$S/cfg/cstack/automerge.toml"; ship_ok "doctor: bad value reported" grep -qF 'bad config: enabled' <<<"$(dr_run)"
ship_new f4; printf 'enabled = true\nallow = ["example-org/*"]\nrisky_paths = ["(unclosed"]\n' > "$S/cfg/cstack/automerge.toml"; ship_case "an invalid risky_paths regex holds" "HOLD: bad config: risky_paths" 1
ship_new f5; echo x > "$S/behind"; ship_case "non-numeric behind_by holds" "HOLD: cannot compare with base" 1
ship_new f5b; : > "$S/behind"; ship_case "empty behind_by holds" "HOLD: cannot compare with base" 1
ship_new f6; chmod a-w "$S/repo/.charles/runs/$RUNID"
if [ "$(id -u)" -ne 0 ]; then
  ship_case "an unrecordable in-flight item holds before merging" "HOLD: cannot record in-flight item" 1
  ship_ok "no merge call when the item cannot be recorded" test ! -f "$S/merge.called"
fi
chmod u+w "$S/repo/.charles/runs/$RUNID"
ship_new f8a; ship_case "first run merges" "MERGE abc123" 0
cp "$S/merged.json" "$S/pr.json"; ship_case "a re-run on a merged PR does not print MERGE again" "HOLD: PR is MERGED" 1
ship_new f8b; echo 1 > "$S/head_flip"; T_START=$SECONDS; ship_case "a head that keeps changing still times out" "HOLD: CI pending" 1 --timeout 1
ship_new f8c; echo '[{"filename":"other/docs/specs/p.md"}]' > "$S/files.json"; ship_case "spec binding is the exact path, not a suffix" "HOLD: PR is not this run's: its plan docs/specs/p.md is not in the PR" 1

# --- [ship-fix-2: ship] ship.sh fix slice 2 -------------------------------------------------------
cfg_case() { # label, config text, expected hold
  ship_new "$1"; printf "$2" > "$S/cfg/cstack/automerge.toml"; ship_case "$1" "$3" 1
}
cfg_case "multi-line deny array holds" 'enabled = true\nallow = ["example-org/*"]\ndeny = [\n  "example-org/app",\n]\n' "HOLD: bad config: deny"
cfg_case "unquoted allow entry holds" 'enabled = true\nallow = [example-org/*]\n' "HOLD: bad config: allow"
cfg_case "duplicate deny key holds" 'enabled = true\nallow = ["example-org/*"]\ndeny = ["example-org/x"]\ndeny = ["example-org/y"]\n' "HOLD: bad config: deny"
cfg_case "unquoted deploy_ok entry holds" 'enabled = true\nallow = ["example-org/*"]\ndeploy_ok = [example-org/app]\n' "HOLD: bad config: deploy_ok"
cfg_case "non-array risky_paths holds" 'enabled = true\nallow = ["example-org/*"]\nrisky_paths = "^vendor/"\n' "HOLD: bad config: risky_paths"
cfg_case "duplicate enabled key holds" 'enabled = true\nenabled = true\nallow = ["example-org/*"]\n' "HOLD: bad config: enabled"
wf_case() { # name, workflow step text, extra file path, extra file text, expected hold
  ship_new "$1"; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml "$2"; ship_put "$3" "$4"
  ship_case "$1" "$5" 1
}
wf_case "working-directory + ./release.sh is read" $'jobs:\n  t:\n    steps:\n      - working-directory: tools\n        run: ./release.sh' tools/release.sh 'npm publish' "HOLD: merging deploys (tools/release.sh)"
wf_case "\$GITHUB_WORKSPACE script is read" $'jobs:\n  t:\n    steps:\n      - run: bash $GITHUB_WORKSPACE/scripts/x.sh' scripts/x.sh 'npm publish' "HOLD: merging deploys (scripts/x.sh)"
wf_case "github.workspace expression script is read" $'jobs:\n  t:\n    steps:\n      - run: bash ${{ github.workspace }}/scripts/y.sh' scripts/y.sh 'npm publish' "HOLD: merging deploys (scripts/y.sh)"
wf_case "npm run follows package.json" $'jobs:\n  t:\n    steps:\n      - run: npm run release' package.json '{"scripts":{"release":"npm publish"}}' "HOLD: merging deploys (package.json)"
wf_case "yarn follows package.json" $'jobs:\n  t:\n    steps:\n      - run: yarn release' package.json '{"scripts":{"release":"npm publish"}}' "HOLD: merging deploys (package.json)"
ship_new g3; rm "$S/merge.lands"; touch "$S/view.fail_after_merge"
ship_case "a failing re-read after merge says so" "HOLD: cannot read PR after merge" 1
ship_ok "post-merge read failure keeps the in-flight item open" grep -q '^- \[ \] .*held: merge did not land (in flight)$' "$RUNMD"
ship_ok "post-merge read failure does not supersede it" bash -c "! grep -q 'superseded' '$RUNMD'"
ship_new g4; ship_case "lock is not inherited by children" "MERGE abc123" 0
ship_ok "no child holds a lock fd" bash -c "! grep -q 'ship-7.lock' '$S/fds'"
ship_new g5; pr_set '.statusCheckRollup += [{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE","name":""}]'; ship_case "a failing check with an empty name still holds" "HOLD: CI failed" 1
ship_new g6; echo 1 > "$S/head_flip"; ship_case "--check holds when the head moves" "HOLD: head moved" 1 --check
ship_new g7; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" BLOCKED-HUMAN "need a key" >/dev/null 2>&1; ship_case "open BLOCKED-HUMAN item holds" "HOLD: open item: BLOCKED-HUMAN" 1
ship_new g8; sed -i 's/^- flow: feature/- flow: ops/' "$RUNMD"; ship_case "ops flow holds" "HOLD: flow is ops" 1

# --- [destructive] destructive.sh: does SQL or a diff destroy data (R1, R2) -----------------------------------
DX="$REPO_ROOT/scripts/destructive.sh"; DXB="$BOX/dx"; mkdir -p "$DXB"
dx_t() { if [ "$2" -eq 0 ]; then echo "  PASS  destructive: $1"; pass=$((pass+1)); else echo "  FAIL  destructive: $1 (rc=$dx_rc): $dx_out"; fail=$((fail+1)); fi; }
dx_sql() { printf '%b\n' "$1" > "$DXB/q.sql"; dx_out="$(bash "$DX" sql "$DXB/q.sql" 2>&1)"; dx_rc=$?; }
while IFS= read -r q; do
  dx_sql "$q"; dx_t "found: $q" "$([ "$dx_rc" -eq 1 ] && [[ "$dx_out" == "$DXB/q.sql:"[0-9]*": "* ]]; echo $?)"
done <<'CASES'
DROP TABLE a;
drop\n   TABLE   if exists a cascade;
ALTER TABLE a DROP COLUMN c;
ALTER TABLE a DROP c;
ALTER TABLE IF EXISTS s.a ADD b int, DROP COLUMN c;
ALTER TABLE a DROP "constraint";
ALTER TABLE a DROP key;
DROP SCHEMA s CASCADE;
DROP DATABASE d;
DROP TYPE t;
DROP SEQUENCE s;
DROP MATERIALIZED VIEW v;
DROP OWNED BY bob;
TRUNCATE a;
truncate table only a, b restart identity;
DELETE FROM a WHERE id = 1;
UPDATE a SET b = 1;
UPDATE ONLY public."A" AS x SET b = 1;
MERGE INTO a USING b ON a.id = b.id WHEN MATCHED THEN DELETE;
INSERT INTO a VALUES (1) ON CONFLICT (id) DO UPDATE SET b = 2;
ALTER TABLE a ALTER COLUMN c TYPE text;
ALTER TABLE a ALTER c TYPE text;
ALTER TABLE a ALTER COLUMN c SET DATA TYPE text;
ALTER TABLE a RENAME TO b;
ALTER TABLE a RENAME COLUMN c TO d;
ALTER TABLE a RENAME c TO d;
WITH x AS (DELETE FROM a RETURNING *) SELECT * FROM x;
with x as (update a set b=1 returning *) select 1;
SELECT 'a''b'; DROP TABLE a;
SELECT E'it\\'s'; DROP TABLE a;
SELECT $x$ ' $x$; DROP TABLE a;
SELECT 1 AS "--"; DROP TABLE a;
/* a /* nested */ b */ DROP TABLE a;
DO $$ BEGIN DELETE FROM a; END $$;
DO LANGUAGE plpgsql $do$ BEGIN IF true THEN DROP TABLE a; END IF; END $do$;
DO $$ BEGIN EXECUTE 'DROP TABLE a'; END $$;
DO $$ BEGIN EXECUTE format('DROP TABLE %I', t); END $$;
DO $$ BEGIN EXECUTE format('DELETE FROM a WHERE b = %L', f(1, 2)) USING t; END $$;
DROP EXTENSION pgcrypto;
DROP DOMAIN d CASCADE;
DROP FUNCTION f() CASCADE;
DROP VIEW v CASCADE;
DO $$ DECLARE c refcursor; r record; BEGIN OPEN c FOR DELETE FROM a RETURNING *; FETCH c INTO r; END $$;
DO $$ DECLARE c refcursor; BEGIN OPEN c FOR UPDATE a SET b = 1 RETURNING *; END $$;
DO $$ BEGIN EXECUTE 'DROP '\n'TABLE a'; END $$;
CASES
while IFS= read -r q; do
  dx_sql "$q"; dx_t "clean: $q" "$([ "$dx_rc" -eq 0 ] && [ -z "$dx_out" ]; echo $?)"
done <<'CASES'
SELECT * FROM a FOR UPDATE;
SELECT * FROM a FOR NO KEY UPDATE SKIP LOCKED;
CREATE TABLE b (a int REFERENCES a ON UPDATE CASCADE ON DELETE CASCADE);
ALTER TABLE b ADD FOREIGN KEY (a) REFERENCES a ON DELETE SET NULL ON UPDATE SET DEFAULT;
GRANT UPDATE, DELETE, TRUNCATE ON a TO bob;
CREATE TRIGGER t BEFORE UPDATE OR DELETE ON a FOR EACH ROW EXECUTE FUNCTION f();
CREATE POLICY p ON a FOR UPDATE USING (true);
DROP INDEX i; DROP FUNCTION f(); DROP TRIGGER t ON a; DROP POLICY p ON a; DROP VIEW v;
ALTER TABLE a DROP CONSTRAINT k, ALTER COLUMN c DROP NOT NULL, ALTER d DROP DEFAULT;
ALTER TYPE mood ADD VALUE 'ok'; ALTER TABLE a ADD type text; ALTER TABLE a RENAME CONSTRAINT k TO l;
-- DROP TABLE a;\n/* DELETE FROM a; /* x */ TRUNCATE a; */ SELECT 1;
SELECT 'DROP TABLE a', "delete from", $$ TRUNCATE a $$;
CREATE OR REPLACE FUNCTION f() RETURNS void LANGUAGE plpgsql AS $$ BEGIN DELETE FROM a; EXECUTE 'x' || y; END $$;
CREATE PROCEDURE p() LANGUAGE sql AS 'TRUNCATE a';
INSERT INTO a VALUES (1) ON CONFLICT DO NOTHING;
DO $$ BEGIN CREATE TRIGGER t AFTER INSERT ON a EXECUTE PROCEDURE f(); GRANT EXECUTE ON FUNCTION f() TO bob; END $$;
DO $$ BEGIN EXECUTE format('REVOKE ALL ON TABLE a FROM %I', r); EXECUTE format('SELECT %1$L, 5 %% 2', r) INTO x; END $$;
CREATE FUNCTION f() RETURNS int LANGUAGE sql AS 'SELECT 1'; SELECT f();
CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; GRANT EXECUTE ON FUNCTION f() TO bob; CREATE TRIGGER t AFTER INSERT ON a EXECUTE FUNCTION f();
CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; ALTER FUNCTION public.f() OWNER TO bob; DROP FUNCTION f();
CREATE FUNCTION f() RETURNS void LANGUAGE plpython3u AS $$x = 'it\\'s'$$;
CREATE POLICY p ON a FOR DELETE TO bob USING (b IN (SELECT c FROM d));
DO $$ BEGIN PERFORM 1 FROM a FOR UPDATE; EXECUTE format('GRANT SELECT ON %I.%I TO %I, %I', s, t, r, q); END $$;
SELECT cron.schedule('n', '*/5 * * * *', 'SELECT 1');
INSERT INTO a VALUES (1) ON CONFLICT (b) DO NOTHING;
INSERT INTO schedule (note) VALUES ('Don''t');
WITH x (a) AS (SELECT 1), y (b) AS (SELECT 2) SELECT count(*), coalesce(max(a), 0) FROM x JOIN y ON (a = b), jsonb_to_recordset('[]') AS z (c numeric(10,2));
DO $$ DECLARE n varchar(9); BEGIN IF NOT EXISTS (SELECT 1 FROM a) THEN CREATE POLICY p ON a USING (s.mine(b)); END IF; END $$;
CREATE TABLE b (a int DEFAULT s.next_id(), v vector(3), CHECK (s.ok(a))); CREATE INDEX i ON b (s.norm(a)); CREATE VIEW w AS SELECT s.f(a) FROM b;
CREATE FUNCTION f(n int) RETURNS int LANGUAGE sql AS 'SELECT CASE WHEN n > 0 THEN f(n - 1) ELSE 0 END'; SELECT f(3);
CASES
while IFS= read -r q; do
  dx_sql "$q"; dx_t "cannot tell: $q" "$([ "$dx_rc" -eq 2 ]; echo $?)"
done <<'CASES'
SELECT 'abc;
SELECT "abc;
SELECT $a$ abc $b$;
/* /* */ SELECT 1;
DO $$ BEGIN EXECUTE format('DROP %s', t); END $$;
DO $$ BEGIN EXECUTE format('SELECT %I', t) || q; END $$;
DO $$ BEGIN EXECUTE format('SELECT ' || q, t); END $$;
DO $$ BEGIN EXECUTE format(q, t); END $$;
CREATE FUNCTION s.f() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; SELECT s.f();
CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; DO $$ BEGIN PERFORM f(); END $$;
CREATE FUNCTION g() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'SELECT g()'; SELECT f();
CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'SELECT g()'; CREATE FUNCTION g() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; SELECT f();
CREATE FUNCTION f() RETURNS int LANGUAGE sql AS 'DELETE FROM a RETURNING 1'; CREATE TABLE x AS SELECT f();
CREATE FUNCTION f() RETURNS int LANGUAGE sql AS 'DELETE FROM a RETURNING 1'; ALTER TABLE a ADD c int DEFAULT f();
DO $$ BEGIN CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE FROM a'; PERFORM f(); END $$;
CREATE FUNCTION f() RETURNS void LANGUAGE plperl AS $$ spi_exec_query("DELETE FROM a"); $$; SELECT f();
CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE '\n'FROM a'; SELECT f();
SELECT lo_unlink(1);
SELECT drop_chunks('metrics', INTERVAL '90 days');
SELECT CASE WHEN a THEN b ELSE comment END, drop_chunks('m') FROM t;
SELECT * FROM t, drop_it(1) AS (a int);
COPY a FROM PROGRAM 'rm x';
SELECT pgmq.purge_queue('q');
SELECT app.replace('a');
CREATE TABLE x AS SELECT app.fill(1);
ALTER TABLE a ADD c int DEFAULT app.fill();
DO $$ BEGIN IF true THEN PERFORM app.fill(); END IF; END $$;
DO $$ DECLARE q text := 'DELETE FROM a'; BEGIN PERFORM dblink_exec('c', q); END $$;
SELECT cron.schedule('n', '0 0 * * *', 'DELETE ' || 'FROM a');
SELECT cron.schedule('n', '0 0 * * *', 'DELETE FROM a');
DO U&'BEGIN DELETE FROM a; END';
ALTER TABLE a ALTER COLUMN U&"c" TYPE text;
DO $$ DECLARE procedure text := 'DROP TABLE a'; BEGIN EXECUTE procedure; END $$;
DO $$ BEGIN EXECUTE format('%I TABLE a', 'drop'); END $$;
DO $$ BEGIN EXECUTE format('ALTER TABLE a ADD b int, %I c', 'drop'); END $$;
DO $$ BEGIN EXECUTE format('DO %L', 'BEGIN DELETE FROM a; END'); END $$;
SET standard_conforming_strings = off; SELECT 'a\\''; DROP TABLE a; --';
DO $$ BEGIN EXECUTE 'DROP TABLE ' || t; END $$;
DO $$ BEGIN EXECUTE q; END $$;
DO LANGUAGE plpython3u $$ pass $$;
SELECT 'x\\'; SELECT 1;
/*! DROP TABLE a */;
\\i other.sql
CASES
dx_sql 'SELECT 1;\n\nDROP\nTABLE a;\nSELECT 2; TRUNCATE b;'
dx_t "one line per statement, with its line" "$([[ "$dx_out" == "$DXB/q.sql:3: DROP TABLE"$'\n'"$DXB/q.sql:5: TRUNCATE"$'\n'"key: "* ]]; echo $?)"
dx_out="$(bash "$DX" sql "$DXB/none.sql" 2>&1)"; dx_rc=$?; dx_t "an unreadable file is 2" "$([ "$dx_rc" -eq 2 ]; echo $?)"
printf 'D\0R\0O\0P\0' > "$DXB/u.sql"; dx_out="$(bash "$DX" sql "$DXB/u.sql" 2>&1)"; dx_rc=$?; dx_t "a UTF-16 file is 2" "$([ "$dx_rc" -eq 2 ]; echo $?)"

DXR="$DXB/r"; dx_git init -q -b main "$DXR"; echo 'DROP TABLE old;' > "$DXR/old.sql"; echo 'SELECT 1;' > "$DXR/m.sql"
dx_git -C "$DXR" add -A; dx_git -C "$DXR" commit -qm base; DXBASE="$(dx_git -C "$DXR" rev-parse HEAD)"
dx_diff() { # dx_diff LABEL RC TEXT: commit what is in the tree on a fresh branch off base, then diff
  dx_git -C "$DXR" add -A; dx_git -C "$DXR" commit -qm c --allow-empty
  dx_out="$(bash "$DX" diff "$DXR" "$DXBASE" "$(dx_git -C "$DXR" rev-parse HEAD)" 2>&1)"; dx_rc=$?
  dx_t "diff: $1" "$([ "$dx_rc" -eq "$2" ] && [[ "$dx_out" == *"$3"* ]]; echo $?)"
  dx_git -C "$DXR" reset -q --hard "$DXBASE"
}
rm "$DXR/old.sql"; echo x > "$DXR/.env.example"; echo x > "$DXR/.env.sample"; echo x > "$DXR/.env.template"
dx_diff "a deleted .sql and example env files are clean" 0 ""
echo 'TRUNCATE a;' > "$DXR/m.sql"; dx_diff "a changed .sql is read" 1 "m.sql:1: TRUNCATE"
echo 'TRUNCATE a;' > "$DXR/new.SQL"; dx_diff "an added .SQL is read" 1 "new.SQL:1: TRUNCATE"
mv "$DXR/old.sql" "$DXR/moved.sql"; dx_diff "a renamed .sql is read" 1 "moved.sql:1: DROP TABLE"
mkdir "$DXR/d"; echo K=v > "$DXR/d/.env.production"; dx_diff "a real .env file is reported" 1 "d/.env.production"
mkdir -p "$DXR/db/migrations"; echo x > "$DXR/db/migrations/1.ts"; dx_diff "a migration written in code is 2" 2 "db/migrations/1.ts"
mkdir -p "$DXR/db/migrate" "$DXR/alembic/versions"; echo x > "$DXR/db/migrate/1.rb"; dx_diff "a Rails migration is 2" 2 "db/migrate/1.rb"
mkdir -p "$DXR/alembic/versions"; echo x > "$DXR/alembic/versions/1.py"; dx_diff "an Alembic migration is 2" 2 "alembic/versions/1.py"
echo "CREATE FUNCTION f() RETURNS void LANGUAGE sql AS 'DELETE FROM a';" > "$DXR/1.sql"; echo 'SELECT f();' > "$DXR/0.sql"; dx_diff "a call to a deleting function of another file is 2" 2 "0.sql: calls F"
mkdir -p "$DXR/api/versions"; echo x > "$DXR/api/versions/__init__.py"; echo x > "$DXR/api/versions/v1.py"; dx_diff "ordinary code in versions/ is clean" 0 ""
dx_key() { dx_out="$(bash "$DX" "$@" 2>&1)"; dx_rc=$?; dx_k="${dx_out##*key: }"; }
DXC="CREATE FUNCTION purge() RETURNS void LANGUAGE sql AS 'DELETE FROM a';"; DXS="$DXB/s"; dx_git init -q "$DXS"; mkdir -p "$DXS/staging" "$DXS/prod"
for dx_f in old.sql old.ddl; do
  rm -f "$DXS"/old.*; printf '%s\n' '\restrict abc' "$DXC" > "$DXS/$dx_f"; dx_git -C "$DXS" add -A; dx_git -C "$DXS" commit -qm old; dx_b="$(dx_git -C "$DXS" rev-parse HEAD)"
  echo 'SELECT purge();' > "$DXS/new.sql"; dx_git -C "$DXS" add -A; dx_git -C "$DXS" commit -qm new; dx_key diff "$DXS" "$dx_b" "$(dx_git -C "$DXS" rev-parse HEAD)"
  dx_t "diff: a deleting function of an older $dx_f it cannot read is 2" "$([ "$dx_rc" -eq 2 ]; echo $?)"; dx_git -C "$DXS" rm -q new.sql; dx_git -C "$DXS" commit -qm undo
done
echo "$DXC" > "$DXS/old.ddl"; dx_git -C "$DXS" add -A; dx_git -C "$DXS" commit -qm readable; echo 'SELECT purge();' > "$DXS/new.sql"
dx_key sql "$DXS/new.sql"; dx_k1="$dx_k"; dx_t "sql: a deleting function of another file in the repo is 2" "$([ "$dx_rc" -eq 2 ] && [[ "$dx_out" == *"new.sql: calls PURGE, whose body"* ]]; echo $?)"
sed -i 's/FROM a/FROM users/' "$DXS/old.ddl"; dx_git -C "$DXS" commit -qam users; dx_key sql "$DXS/new.sql"; dx_t "the key changes with the function that deletes" "$([ "$dx_k" != "$dx_k1" ]; echo $?)"
for dx_f in staging prod; do echo 'TRUNCATE a;' > "$DXS/$dx_f/1.sql"; done; dx_key sql "$DXS/staging/1.sql"; dx_k1="$dx_k"; dx_key sql "$DXS/prod/1.sql"
dx_t "the key changes with the path" "$([ "$dx_k" != "$dx_k1" ]; echo $?)"
dx_k1="$dx_k"; dx_key sql "$(cd "$DXS" && pwd)/staging/../prod/1.sql"; dx_t "the key is the same however the path is written" "$([ "$dx_k" = "$dx_k1" ]; echo $?)"
dx_git -C "$DXS" remote add origin https://example.invalid/o/r; dx_key sql "$DXS/prod/1.sql"; dx_t "the key changes with the repo" "$([ "$dx_k" != "$dx_k1" ]; echo $?)"
echo 'TRUNCATE a;' > "$DXR/m.sql"; dx_diff "an approval key is printed" 1 "key: "; dxk1="${dx_out##*key: }"
echo 'TRUNCATE a;' > "$DXR/m.sql"; echo 'SELECT 2;' > "$DXR/n.sql"; dx_diff "a harmless file more" 1 "key: "; dx_t "diff: the key stays when only harmless files change" "$([ "${dx_out##*key: }" = "$dxk1" ]; echo $?)"
echo 'TRUNCATE b;' > "$DXR/m.sql"; dx_diff "another table" 1 "key: "; dx_t "diff: the key changes with the destructive file" "$([ "${dx_out##*key: }" != "$dxk1" ]; echo $?)"
ln -s old.sql "$DXR/link.sql"; dx_diff "a .sql symlink is 2" 2 ""
dx_out="$(bash "$DX" diff "$DXR" "$DXBASE" 0000000000000000000000000000000000000001 2>&1)"; dx_rc=$?; dx_t "diff: an unreadable commit is 2" "$([ "$dx_rc" -eq 2 ]; echo $?)"

# --- [ship-commander: ship] ship.sh --commander (R3, R4, R5) -------------------------------------------------------------
cm_new() { # cm_new NAME: ship_new with a real repo, a bare origin and a soldier lane in the reviewed folder
  SHIP_BARE=1 ship_new "$1"; dx_git init -q --bare -b main "$S/remote.git"; dx_git init -q -b main "$S/repo"; dx_git -C "$S/repo" remote add origin "$S/remote.git"
  printf '.charles/\n' > "$S/repo/.gitignore"; mkdir -p "$S/repo/src"; echo v1 > "$S/repo/src/app.txt"
  dx_git -C "$S/repo" add .gitignore src; dx_git -C "$S/repo" commit -qm base; dx_git -C "$S/repo" push -q origin main
  dx_git clone -q "$S/remote.git" "$S/work"; dx_git -C "$S/work" checkout -q -b feat
  { jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" '{event:"end",lane:"implement",rc:0,flow_run_id:$r,run:"im-1",dir:$d,soldier:"rex"}'
    jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" --arg h "$(dx_git -C "$S/work" rev-parse HEAD)" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-1",dir:$d,head:$h}'
    jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" '{event:"end",lane:"review",rc:0,flow_run_id:$r,run:"rv-1",dir:$d}'; } > "$S/repo/.charles/dispatches.jsonl"
  echo '[{"filename":"docs/specs/p.md"}]' > "$S/files.json"
}
cm_seen() { sed -i "s/\"head\":\"[0-9a-f]*\"/\"head\":\"$CMH\"/" "$S/repo/.charles/dispatches.jsonl"; } # the review graded CMH
cm_file() { # cm_file PATH TEXT: commit it on the PR branch, publish it as PR 7's head, list it in the PR; reviewed
  mkdir -p "$S/work/$(dirname -- "$1")"; printf '%s\n' "$2" > "$S/work/$1"; dx_git -C "$S/work" add -f "$1"; dx_git -C "$S/work" commit -qm "$1"
  dx_git -C "$S/work" push -q -f origin HEAD:refs/pull/7/head
  CMH="$(dx_git -C "$S/work" rev-parse HEAD)"; [ -n "${CM_LATE:-}" ] || cm_seen; pr_set ".headRefOid=\"$CMH\""; sed "s/ref=$SHIP_H/ref=$CMH/g" "$BOX/ship-gh" > "$S/bin/gh"
  jq --arg f "$1" '. + [{filename:$f}]' "$S/files.json" > "$S/t.json" && mv "$S/t.json" "$S/files.json"
}
cm_head() { jq -n --arg c "$(printf '%s\n' "$2" | base64 -w0)" '{type:"file",encoding:"base64",content:$c}' > "$S/contents/${1//\//_}@head"; }
cm_nomerge() { ship_ok "$1: no merge call" test ! -f "$S/merge.called"; }
CM=(--commander "Charles: merge it")

cm_new c1; cm_file db/001.sql 'CREATE TABLE t (a int);'
ship_case "without --commander a migration still holds" "HOLD: risky path: db/001.sql" 1
ship_case "--commander passes a harmless migration" "PASSED: risky path: db/001.sql" 0 "${CM[@]}"
ship_ok "commander: merged the exact head" grep -qF -- "--match-head-commit $CMH" "$S/merge.called"
ship_ok "commander: the ship phase keeps reason and pass after what mission.sh reads" \
  bash -c "grep -A8 '\] ship' '$RUNMD' | tr '\n' '|' | grep -qE 'pr: .*\|head: .*\|merge commit: mc999\|revert: .*\|commander: Charles: merge it\|passed: risky path: db/001.sql\|'"
# --- [commander-holds: ship-commander] ship.sh --commander: migrations and new workflows
cm_new c1b; cm_file db/001.sql 'SELECT 1;'
ship_case "--commander --check prints the pass" "PASSED: risky path: db/001.sql"$'\n' 0 "${CM[@]}" --check
ship_ok "commander --check: WOULD MERGE follows" grep -qF "WOULD MERGE $CMH" <<<"$SHIP_OUT"
ship_case "an empty reason passes nothing" "HOLD: risky path: db/001.sql" 1 --commander ""
cm_new c2; ship_put .charles.toml 'deploy_on_merge = true'; cm_file src/app.txt v2
ship_case "--commander passes merging deploys" "PASSED: merging deploys (.charles.toml)" 0 "${CM[@]}"
cm_new c3; cm_file db/001.sql 'DELETE FROM t;'
ship_case "a destructive migration holds" "HOLD: destructive: db/001.sql:1: DELETE" 1 "${CM[@]}"; cm_nomerge destructive
cm_new c4; cm_file db/001.sql "SELECT 'open"
ship_case "an unreadable migration holds" "HOLD: cannot tell if it is destructive" 1 "${CM[@]}"; cm_nomerge "cannot tell"
cm_new c5; cm_file db/001.sql 'SELECT 1;'; sed -i 's/,"soldier":"rex"//' "$S/repo/.charles/dispatches.jsonl"
ship_case "no soldier work holds" "HOLD: --commander is for soldiers' work" 1 "${CM[@]}"; cm_nomerge "no soldier"
cm_new c6; cm_file db/001.sql 'SELECT 1;'; pr_set '.headRefOid="1111111111111111111111111111111111111111"'
ship_case "a head that cannot be fetched holds" "HOLD: cannot tell if it is destructive" 1 "${CM[@]}"; cm_nomerge unfetchable
cm_new c7; cm_file db/001.sql 'SELECT 1;'; pr_set '.mergeStateStatus="BEHIND"'; CMH1="$CMH"
CM_LATE=1 cm_file db/002.sql 'TRUNCATE t;'; jq '.mergeStateStatus="CLEAN"' "$S/pr.json" > "$S/after-update.json"; pr_set ".headRefOid=\"$CMH1\""
sed "s/ref=$SHIP_H/ref=$CMH1/g" "$BOX/ship-gh" > "$S/bin/gh"
ship_case "a head that changes while waiting is checked again" "HOLD: db/002.sql changed after the last review" 1 "${CM[@]}"; cm_nomerge "moved head"
cm_new c8; cm_file .github/workflows/ci.yml 'run: npm publish'; cm_head .github/workflows/ci.yml 'run: npm publish'
ship_case "a deploy line added to a workflow still holds" "HOLD: risky path: .github/workflows/ci.yml (CI runs it; deploy step)" 1 "${CM[@]}"; cm_nomerge "workflow deploy"
cm_new c9; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml 'run: echo hi'
cm_file .github/workflows/ci.yml 'run: bash scripts/rel.sh'; cm_head .github/workflows/ci.yml 'run: bash scripts/rel.sh'
cm_file scripts/rel.sh 'npm publish'; cm_head scripts/rel.sh 'npm publish'
ship_case "a new script that publishes, run by a changed workflow, still holds" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new c9b; cm_file .github/workflows/ci.yml 'run: bash a.sh'; cm_head .github/workflows/ci.yml 'run: bash a.sh'
cm_file a.sh 'bash b.sh'; cm_head a.sh 'bash b.sh'; cm_file b.sh 'npm publish'; cm_head b.sh 'npm publish'
ship_case "a publish line two scripts deep still holds" "HOLD: risky path: b.sh (CI runs it; deploy step)" 1 "${CM[@]}"; cm_nomerge "two deep"
# --- [commander-review: ship-commander] ship.sh --commander: what the review saw, his yes
cm_new l1; cm_file src/app.txt v2; CM_LATE=1 cm_file src/app.txt v3
ship_case "a commit the review never saw holds" "HOLD: src/app.txt changed after the last review: review again" 1 "${CM[@]}"; cm_nomerge "unreviewed commit"
cm_new l2; cm_file src/app.txt v2; CM_LATE=1 cm_file docs/specs/p.md signed; ship_case "the plan's sign-off after the review is fine" "MERGE $CMH" 0 "${CM[@]}"
cm_new l3; cm_file src/app.txt v2; echo m > "$S/repo/main.txt"; dx_git -C "$S/repo" add main.txt; dx_git -C "$S/repo" commit -qm m; dx_git -C "$S/repo" push -q origin main
dx_git -C "$S/work" fetch -q; dx_git -C "$S/work" merge -q --no-edit origin/main >/dev/null; CM_LATE=1 cm_file docs/specs/p.md signed
ship_case "a clean merge of the base after the review is fine" "MERGE $CMH" 0 "${CM[@]}"
cm_base() { printf '%b' "$2" > "$S/repo/$1"; dx_git -C "$S/repo" add -A; dx_git -C "$S/repo" commit -qm m; dx_git -C "$S/repo" push -q origin main; dx_git -C "$S/work" fetch -q; }
cm_new l5; cm_base two.txt '1\n2\n3\n4\n5\n6\n7\n'; dx_git -C "$S/work" merge -q --no-edit origin/main; cm_file two.txt "$(printf 'a\n2\n3\n4\n5\n6\n7')"; cm_base two.txt '1\n2\n3\n4\n5\n6\nb\n'
dx_git -C "$S/work" merge -q --no-edit origin/main >/dev/null; CM_LATE=1 cm_file docs/specs/p.md signed; ship_case "a clean merge of a file both sides changed is fine" "MERGE $CMH" 0 "${CM[@]}"
cm_new l6; cm_file src/app.txt v2; cm_base main.txt 'm\n'; dx_git -C "$S/work" merge -q -s ours --no-edit origin/main >/dev/null; CM_LATE=1 cm_file docs/specs/p.md signed
ship_case "a merge that drops the base's work holds" "HOLD: main.txt changed after the last review" 1 "${CM[@]}"; cm_nomerge "dropped base"
cm_new l7; cm_file src/app.txt bug; cml="$CMH"; echo fix > "$S/work/src/app.txt"; dx_git -C "$S/work" commit -qam fix; dx_git -C "$S/repo" fetch -q "$S/work" feat; CMH="$(dx_git -C "$S/work" rev-parse HEAD)"; cm_seen; CMH="$cml"
ship_case "a PR without the reviewed fix holds" "HOLD: cannot tell what the last review saw" 1 "${CM[@]}"; cm_nomerge "older than the review"
cm_new l4; cm_file src/app.txt v2; sed -i 's/,"head":"[0-9a-f]*"//' "$S/repo/.charles/dispatches.jsonl"
ship_case "a review with no commit on record holds" "HOLD: cannot tell what the last review saw" 1 "${CM[@]}"
cm_new a1; cm_file db/001.sql 'DELETE FROM t;'; ship_case "a destructive hold prints its key" " [key " 1 "${CM[@]}"; cmk="${SHIP_OUT#*\[key }"; cmk="${cmk%%]*}"
ship_case "another key does not pass it" "HOLD: destructive: db/001.sql:1: DELETE" 1 "${CM[@]}" --approved "000000000000=yes"; cm_nomerge "wrong key"
ship_case "his yes to that key passes it" "PASSED: destructive: db/001.sql:1: DELETE (approved: yes delete them)" 0 "${CM[@]}" --approved "$cmk=yes delete them"
ship_ok "commander: his words are recorded" grep -qF 'passed: destructive: db/001.sql:1: DELETE (approved: yes delete them)' "$RUNMD"
cm_new a3; cm_file db/001.sql $'DELETE FROM t;\nDROP TABLE u;\nSELECT lo_unlink(1);'
ship_case "the hold says how many more there are" "HOLD: destructive: db/001.sql:1: DELETE (+2 more) [key " 1 "${CM[@]}"
cm_new a2; cm_file db/001.sql 'DELETE FROM u;'; ship_case "a yes does not carry over to a changed file" "HOLD: destructive" 1 "${CM[@]}" --approved "$cmk=yes delete them"; cm_nomerge "changed after the yes"
ship_run_usage() { bash "$REPO_ROOT/scripts/ship.sh" "$S/repo" 7 "$@" >/dev/null 2>&1; [ $? -eq 2 ]; }
ship_ok "--approved needs --commander and words" bash -c "$(declare -f ship_run_usage); REPO_ROOT='$REPO_ROOT' S='$S'; ship_run_usage --approved $cmk=yes && ship_run_usage --commander x --approved '$cmk= '"
# --- [commander-ci: ship-commander] ship.sh --commander: publish scripts CI runs
cm_both() { cm_file "$1" "$2"; cm_head "$1" "$2"; }
cm_new d1; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml 'run: echo hi'; ship_put scripts/rel.sh 'npm publish'
cm_both .github/workflows/ci.yml 'run: bash scripts/rel.sh'; cm_both scripts/rel.sh $'#x\nnpm publish'
ship_case "an old publish script CI starts to run holds, also when the PR edits it" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"; cm_nomerge "newly run"
cm_new d2; ship_put_dir .github/workflows rel.yml; ship_put .github/workflows/rel.yml $'on: workflow_dispatch\njobs:\n  a:\n    run: npm publish'
cm_both .github/workflows/rel.yml $'on: push\njobs:\n  a:\n    run: npm publish'; ship_case "a deploy workflow that starts to run on push holds" "HOLD: risky path: .github/workflows/rel.yml" 1 "${CM[@]}"; cm_nomerge "new trigger"
cm_new d3; ship_put_dir .github/workflows rel.yml; ship_put .github/workflows/rel.yml $'on: push\njobs:\n  a:\n    run: npm publish'
cm_both .github/workflows/rel.yml $'on: push\njobs:\n  a:\n    run: npm publish\n  b:\n    run: echo hi'; ship_case "another job in a deploy workflow passes" "PASSED: risky path: .github/workflows/rel.yml" 0 "${CM[@]}"
cm_new d4; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml 'run: bash a.sh'; ship_put a.sh 'bash b.sh'; ship_put b.sh 'bash c.sh'; ship_put c.sh 'echo hi'
cm_both c.sh 'npm publish'; cm_file db/001.sql 'SELECT 1;'; ship_case "a publish line behind scripts the PR leaves alone holds" "HOLD: risky path: c.sh (CI runs it; deploy step)" 1 "${CM[@]}"; cm_nomerge "behind old scripts"
cm_ci() { # cm_ci NAME RUN: CI runs RUN, scripts/rel.sh publishes but nothing names it, and a risky path asks for the pass
  cm_new "$1"; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml "run: $2"; ship_put scripts/rel.sh 'npm publish'; cm_file db/001.sql 'SELECT 1;'
}
cm_ci e1 'cat docs/OPERATOR.md'; cm_both docs/OPERATOR.md 'deploy with: bash scripts/rel.sh'
ship_case "a guide is not a deploy step and the script it names is not followed" "PASSED: risky path: db/001.sql" 0 "${CM[@]}"
cm_ci e2 'node src/a.test.mjs'; cm_both src/a.test.mjs 'run("bash scripts/rel.sh", "deploy")'
ship_case "a test file is not a deploy step and the script it names is not followed" "PASSED: risky path: db/001.sql" 0 "${CM[@]}"
cm_ci e3 'bash a.sh'; cm_both a.sh $'# bash scripts/rel.sh\n  // npm publish\necho hi'
ship_case "a comment is not a deploy step and the script it names is not followed" "PASSED: risky path: db/001.sql" 0 "${CM[@]}"
cm_ci e4 'bash a.sh'; ship_put a.sh '# bash scripts/rel.sh'; cm_both a.sh 'bash scripts/rel.sh'
ship_case "uncommenting a call to an old publish script holds" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_ci e5 'node b.mjs'; cm_both b.mjs 'execSync("bash scripts/rel.sh")'
ship_case "a program file that runs a publish script holds" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new e7; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml $'# run: bash scripts/rel.sh\nrun: echo hi'; ship_put scripts/rel.sh 'npm publish'
cm_both .github/workflows/ci.yml 'run: bash scripts/rel.sh'
ship_case "uncommenting a workflow call to an old publish script holds" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new e6; ship_put_dir .github/workflows rel.yml; ship_put .github/workflows/rel.yml $'on: push\njobs:\n  a:\n    run: npm publish'
cm_both .github/workflows/rel.yml $'on: push\njobs:\n  a:\n    run: npm publish\n  b:\n    run: npm publish'
ship_case "a second identical deploy line is new" "HOLD: risky path: .github/workflows/rel.yml (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new z1; ship_put_dir .github/workflows rel.test.yml; ship_put .github/workflows/rel.test.yml 'run: echo hi'; cm_both .github/workflows/rel.test.yml 'run: npm publish'
ship_case "a workflow named like a test still holds" "HOLD: risky path: .github/workflows/rel.test.yml (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new z2; ship_put_dir .github/workflows ci.yml; ship_put .github/workflows/ci.yml 'run: cat docs/OPERATOR.md'; ship_put docs/OPERATOR.md 'bash scripts/rel.sh'; ship_put scripts/rel.sh 'npm publish'
cm_both .github/workflows/ci.yml 'run: bash scripts/rel.sh'; ship_case "a publish script only a guide named before holds once CI runs it" "HOLD: risky path: scripts/rel.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_ci z4 'bash a.sh'; ship_put a.sh 'echo hi'; cm_both a.sh "$(printf 'npm publish # d\351ploy')"
ship_case "a badly encoded byte does not hide a deploy line" "HOLD: risky path: a.sh (CI runs it; deploy step)" 1 "${CM[@]}"
cm_new c10; cm_file .github/workflows/ci.yml 'run: echo hi'; cm_head .github/workflows/ci.yml 'run: echo hi'
ship_case "a harmless workflow change passes" "PASSED: risky path: .github/workflows/ci.yml" 0 "${CM[@]}"

# --- [commander-status: ship-commander] ship.sh --commander: a failed commit status
cm_status() { pr_set ".statusCheckRollup += [{\"__typename\":\"StatusContext\",\"state\":\"${1:-FAILURE}\",\"context\":\"vercel-x\"}] | .mergeStateStatus=\"UNSTABLE\""; }
cm_new s1; cm_file src/app.txt v2; cm_status
ship_case "--skip-check passes a failed commit status" "PASSED: failed status vercel-x" 0 "${CM[@]}" --skip-check other --skip-check vercel-x
ship_ok "commander: the skipped status is recorded" grep -qF 'passed: failed status vercel-x' "$RUNMD"
cm_new s2; cm_file src/app.txt v2; cm_status
ship_case "--skip-check without --commander does nothing" "HOLD: CI failed: vercel-x" 1 --skip-check vercel-x
ship_case "another name is not skipped" "HOLD: CI failed: vercel-x" 1 "${CM[@]}" --skip-check other
cm_new s3; cm_file src/app.txt v2; cm_status PENDING
ship_case "--skip-check does not pass a pending status" "HOLD: CI pending" 1 "${CM[@]}" --skip-check vercel-x --timeout 1
cm_new s4; cm_file src/app.txt v2; pr_set '.statusCheckRollup[0].conclusion="FAILURE"'
ship_case "--skip-check never applies to a check run" "HOLD: CI failed: selftest" 1 "${CM[@]}" --skip-check selftest

# --- [captain-remote: ship-commander] ship.sh: a captain's merge in a repo with a no-mistakes remote
nm_new() { # nm_new NAME: a soldier's reviewed PR in a repo with that remote
  cm_new "$1"; dx_git -C "$S/repo" remote add no-mistakes /nowhere; cm_file src/app.txt v2
}
NMC=(--commander "captain: merge it"); NMH="HOLD: no-mistakes repo: use its pipeline"
nm_held() { # nm_held LABEL [args...]: the old hold, its text, no merge call, nothing else recorded
  local l="$1"; shift
  ship_case "no-mistakes: $l holds" "$NMH" 1 "$@"
  ship_ok "no-mistakes: $l: the hold is the only thing said" test "${SHIP_OUT%%$'\n'*}" = "$NMH"
  ship_ok "no-mistakes: $l: no merge call, no other hold recorded" bash -c '[ ! -f "$1/merge.called" ] && ! grep -E "merge [^ ]+\? held:" "$2" 2>/dev/null | grep -qv "held: no-mistakes repo"' _ "$S" "$RUNMD"
}
nm_log() { sed -i "$1" "$S/repo/.charles/dispatches.jsonl"; }

# merges
nm_new nm1; ship_case "no-mistakes: a captain's reviewed merge, --check" "WOULD MERGE $CMH" 0 "${NMC[@]}" --check
ship_case "no-mistakes: a captain's reviewed merge" "MERGE $CMH" 0 "${NMC[@]}"
ship_ok "no-mistakes: merged the exact head" grep -qF -- "--match-head-commit $CMH" "$S/merge.called"
nm_new nm2; CM_LATE=1 cm_file docs/specs/p.md signed; sed -i "s|^- spec: .*|- spec: $S/repo/docs/specs/p.md|" "$RUNMD"
ship_case "no-mistakes: the plan's sign-off after the review, plan named by full path" "MERGE $CMH" 0 "${NMC[@]}"
cm_new nm3; dx_git -C "$S/repo" remote add no-mistakes-2 /nowhere; cm_file src/app.txt v2
ship_case "no-mistakes: a remote that only starts the same is no hold" "MERGE $CMH" 0

# still held, with the same text
nm_new nh1; nm_held "no --commander"
nm_held "an empty --commander" --commander ""
nm_held "--chat-built" --chat-built
nm_held "--chat-built with --commander" "${NMC[@]}" --chat-built
nm_held "no open run" "${NMC[@]}" --run nope
# with no run there is no RUN.md, and a reader given none takes standard input for the review
ship_ok "no-mistakes: no open run: no review is read from standard input" test "$(printf 'left\n' | { ship_go --timeout 3 "${NMC[@]}" --run nope >/dev/null; cat; })" = left
# a second review lane, whole: its start row with the real head, then its end with exit code $1
nm_again() {
  jq -nc --arg r "$RUNID" --arg d "$S/gone-wt" --arg h "$CMH" --argjson rc "$1" '{lane:"review",flow_run_id:$r,run:"rv-2",dir:$d} | (.event="start" | .head=$h), (.event="end" | .rc=$rc)' >> "$S/repo/.charles/dispatches.jsonl"
}
nm_new nh2; nm_again 0; bash "$RS" phase "$S/repo" --run "$RUNID" review "PASS; open: 1" >/dev/null 2>&1
ship_ok "no-mistakes: a failed review: the verdict is recorded" test $? -eq 0
nm_held "a failed review" "${NMC[@]}"
nm_new nh3; sed -i '/\] review/,+3d' "$RUNMD"; nm_held "no review" "${NMC[@]}"
nm_new nh4; nm_log '/"event":"end","lane":"review"/s/"rc":0/"rc":1/'; nm_held "a review lane that failed" "${NMC[@]}"
nm_new p12; nm_again 1; nm_held "a later review that failed" "${NMC[@]}"
cm_new p13; cm_file src/app.txt v2; nm_again 1; ship_case "--commander: a later review that failed holds" "HOLD: a later review did not finish: review again" 1 "${CM[@]}"; cm_nomerge "later failed review"
cm_new p14; cm_file src/app.txt v2; jq -nc --arg r "$RUNID" '{event:"start",lane:"review",flow_run_id:$r,run:"rv-2"}' >> "$S/repo/.charles/dispatches.jsonl"
ship_case "--commander: a later review still running holds" "HOLD: a later review did not finish: review again" 1 "${CM[@]}"; cm_nomerge "later running review"
cm_new p15; cm_file src/app.txt v2; CM_LATE=1 nm_again 0
ship_case "--commander: a later review that nobody recorded holds" "HOLD: a review ran that is not recorded: record its result" 1 "${CM[@]}"; cm_nomerge "unrecorded review"
cm_new p16; cm_file src/app.txt v2; printf '{"event":"start","lane":"review","run":"rv-2"\n' >> "$S/repo/.charles/dispatches.jsonl"
ship_case "--commander: a torn receipt line holds" "HOLD: cannot read every line of" 1 "${CM[@]}"; cm_nomerge "torn line"
# a newline in a folder name shifts the lines read back: a shifted reading never passes
cm_new p17; cm_file src/app.txt v2; nm_log '/"event":"start"/s|"dir":"[^"]*"|"dir":"a\\nb"|'; nm_again 1
ship_case "--commander: a folder name with a newline hides no later review" "HOLD: a later review did not finish: review again" 1 "${CM[@]}"; cm_nomerge "newline folder"
nm_new p18; nm_again 0; nm_held "a later review that nobody recorded" "${NMC[@]}"
nm_new p19; printf '{"event":"start","lane":"review","run":"rv-2"\n' >> "$S/repo/.charles/dispatches.jsonl"; nm_held "a torn receipt line" "${NMC[@]}"
nm_new nh5; CM_LATE=1 cm_file src/app.txt v3; nm_held "a commit the review never saw" "${NMC[@]}"
nm_new nh6; pr_set '.headRefOid="1111111111111111111111111111111111111111"'; nm_held "a head that cannot be fetched" "${NMC[@]}"
nm_new nh7; nm_log 's/,"head":"[0-9a-f]*"//'; nm_held "a review with no commit on record" "${NMC[@]}"
nm_new nh8; nm_log 's/,"soldier":"rex"//'; nm_held "work no sailor built" "${NMC[@]}"
nm_new nh9; rm "$S/repo/.charles/dispatches.jsonl"; nm_held "a missing receipt file" "${NMC[@]}"
nm_new nh10; : > "$S/repo/.charles/dispatches.jsonl"; nm_held "an empty receipt file" "${NMC[@]}"
nm_new nh11; nm_log '/"event":"end","lane":"review"/s/.\{12\}$//'; nm_held "a cut review receipt" "${NMC[@]}"

# every later hold still runs
nm_red() { nm_new "$1"; pr_set "$2"; ship_case "no-mistakes: $3 still holds" "$4" 1 "${NMC[@]}" "${@:5}"; cm_nomerge "no-mistakes: $3"; }
nm_red nr1 '.statusCheckRollup[0].conclusion="FAILURE"' "a red test" "HOLD: CI failed: selftest"
nm_red nr2 '.statusCheckRollup=[]' "a missing test result" "HOLD: no CI"
nm_red nr3 '.statusCheckRollup[0].status="IN_PROGRESS"' "a pending test" "HOLD: CI pending" --timeout 1
nm_new nr4; echo 1 > "$S/behind"; ship_case "no-mistakes: a branch behind base still holds" "HOLD: branch behind base" 1 "${NMC[@]}" --check; cm_nomerge "no-mistakes: behind"
nm_new nr5; echo 'enabled = true' > "$S/cfg/cstack/automerge.toml"; ship_case "no-mistakes: a repo not allowed still holds" "HOLD: repo not allowed" 1 "${NMC[@]}"
nm_new nr6; CHARLES_NO_TASKS=1 bash "$RS" item "$S/repo" --run "$RUNID" FAILED "lane died" >/dev/null 2>&1; ship_case "no-mistakes: an open item still holds" "HOLD: open item: FAILED" 1 "${NMC[@]}"
nm_new nr7; printf '# plan\n\n## Sign-off\n\n- [ ] b\n' > "$S/repo/docs/specs/p.md"; ship_case "no-mistakes: an unticked sign-off still holds" "has an unticked ## Sign-off box" 1 "${NMC[@]}"
nm_new nr8; cm_file db/001.sql 'DELETE FROM t;'; ship_case "no-mistakes: a destructive change still holds" "HOLD: destructive: db/001.sql:1: DELETE" 1 "${NMC[@]}"; cm_nomerge "no-mistakes: destructive"

# --- [golive] warcamp-golive.sh (R6): local bare remote, no network ----------------------------------------
GL="$REPO_ROOT/scripts/warcamp-golive.sh"
gl_new() { # gl_new NAME: a repo whose HEAD is on origin's default branch
  G="$BOX/gl-$1"; mkdir -p "$G"; dx_git init -q --bare -b main "$G/remote.git"; dx_git init -q -b main "$G/r"; dx_git -C "$G/r" remote add origin "$G/remote.git"
  printf '.charles/\n' > "$G/r/.gitignore"; echo 'SELECT 1;' > "$G/r/ok.sql"; echo 'DROP TABLE a;' > "$G/r/bad.sql"
  dx_git -C "$G/r" add -A; dx_git -C "$G/r" commit -qm base; dx_git -C "$G/r" push -q origin main
}
gl_args() { GLA=(--deploy "${GL_D:-echo deploy >> ../steps}" --check "${GL_C:-echo check >> ../steps}" --undo "${GL_U:-echo undo >> ../steps}" --undo-check "${GL_UC:-true}"); }
gl_run() { gl_args; gl_out="$(CSTACK_GOLIVE_TEST=1 CSTACK_GOLIVE_WAIT=0.05 bash "$GL" "$G/r" "${GLA[@]}" "$@" 2>&1)"; gl_rc=$?; }
gl_steps() { tr '\n' ' ' 2>/dev/null < "$G/steps"; }
gl_t() { if [ "$2" -eq 0 ]; then echo "  PASS  golive: $1"; pass=$((pass+1)); else echo "  FAIL  golive: $1 (rc=$gl_rc steps=$(gl_steps)): $gl_out"; fail=$((fail+1)); fi; }
gl_is() { gl_t "$1" "$([ "$gl_rc" -eq "$2" ] && [[ "$gl_out" == *"$3"* ]] && [ "$(gl_steps)" = "$4" ]; echo $?)"; }
gl_last() { jq -sc 'map(select(.event == "warcamp" and .action == "golive"))' "$G/r/.charles/dispatches.jsonl"; }

gl_new ok; GL_D='echo SECRET-token-d; echo deploy >> ../steps' gl_run --sql ok.sql
gl_is "deploy then check gives LIVE <sha>" 0 "LIVE $(dx_git -C "$G/r" rev-parse HEAD)" "deploy check "
gl_t "output is in the printed log file" "$(gll="$(sed -n 's/^log: //p' <<<"$gl_out")"; [[ "$gll" == */.charles/golive/* ]] && grep -q SECRET-token-d "$gll"; echo $?)"
gl_t "one golive event, no command text in the dispatch log" "$([ "$(gl_last | jq length)" = 1 ] && [[ "$(gl_last | jq -r '.[0].result')" == "LIVE "* ]] && ! grep -q SECRET "$G/r/.charles/dispatches.jsonl"; echo $?)"
gl_new dirty; echo x > "$G/r/new"; gl_run; gl_is "a dirty tree is refused" 1 "REFUSED: the tree is not clean" ""
gl_new off; dx_git -C "$G/r" commit -q --allow-empty -m local; gl_run; gl_is "an unpushed HEAD is refused" 1 "REFUSED: HEAD is not on" ""
gl_new old; dx_git -C "$G/r" commit -q --allow-empty -m newer; dx_git -C "$G/r" push -q origin main; dx_git -C "$G/r" checkout -q --detach HEAD~1
gl_run; gl_is "an older commit of the default branch is refused" 1 "REFUSED: origin's main has newer commits" ""
gl_new sql; gl_run --sql ok.sql --sql bad.sql; gl_is "a destructive --sql file is refused" 1 "REFUSED: destructive: bad.sql:1: DROP TABLE" ""
glk="${gl_out#*\[key }"; glk="${glk%%]*}"; gl_run --sql ok.sql --sql bad.sql --approved "$glk=yes drop it"; gl_is "his yes to that key goes live" 0 "LIVE " "deploy check "
gl_t "his words are in the event" "$([ "$(gl_last | jq -r '.[-1].approved')" = "$glk=yes drop it" ]; echo $?)"; rm -f "$G/steps"
gl_run --sql none.sql; gl_is "an unreadable --sql file is refused" 1 "REFUSED: cannot tell" ""
gl_new uc; GL_UC=false gl_run; gl_is "a failing --undo-check is refused" 1 "REFUSED: --undo-check failed" ""
gl_new df; GL_D='echo deploy >> ../steps; false' gl_run; gl_is "a failed deploy is undone" 1 "ROLLED BACK: deploy" "deploy undo "
gl_new cf; GL_C='echo check >> ../steps; false' gl_run; gl_is "a check that fails 3 times is undone" 1 "ROLLED BACK: check" "deploy check check check undo "
gl_new cr; GL_C='echo check >> ../steps; [ $(grep -c check ../steps) -ge 3 ]' gl_run; gl_is "a check that passes on the third try is LIVE" 0 "LIVE " "deploy check check check "
gl_new hang; CSTACK_GOLIVE_MAX=0.3 GL_C='echo check >> ../steps; sleep 60' gl_run; gl_is "a check that hangs is undone" 1 "ROLLED BACK: check" "deploy check check check undo "
gl_new hangd; CSTACK_GOLIVE_MAX=0.3 GL_D='echo deploy >> ../steps; sleep 60' gl_run; gl_is "a deploy that hangs is undone" 1 "ROLLED BACK: deploy" "deploy undo "
gl_new uf; GL_D=false GL_U='echo undo >> ../steps; false' gl_run; gl_is "a failed undo says so" 1 "UNDO FAILED: deploy" "undo "
gl_t "the failed undo is the logged result" "$([ "$(gl_last | jq -r '.[0].result')" = "UNDO FAILED: deploy" ]; echo $?)"
gl_run_usage() { bash "$GL" "$G/r" --deploy true >/dev/null 2>&1; [ $? -eq 2 ]; }
gl_t "a missing option is a usage error" "$(gl_run_usage; echo $?)"

gl_wait() { local _; for _ in $(seq 200); do [ -e "$1" ] && return 0; sleep 0.05; done; return 1; }
gl_bg() { gl_args; CSTACK_GOLIVE_TEST=1 CSTACK_GOLIVE_WAIT=0.05 bash "$GL" "$G/r" "${GLA[@]}" > "$G/out" 2>&1 & GLP=$!; }
gl_end() { wait "$GLP"; gl_rc=$?; gl_out="$(cat "$G/out")"; }
gl_new sig; GL_D='echo deploy >> ../steps; touch ../started; while [ ! -e ../release ]; do sleep 0.05; done; echo late >> ../steps' \
  GL_U='echo undo >> ../steps; touch ../undoing; sleep 0.5; echo undone >> ../steps' gl_bg
gl_wait "$G/started"; gl_run; gl_t "a second run in the same repo is refused" "$([ "$gl_rc" -eq 1 ] && [[ "$gl_out" == *"REFUSED: another golive"* ]]; echo $?)"
kill -TERM "$GLP"; gl_wait "$G/undoing"; kill -TERM "$GLP"; kill -INT "$GLP"; kill -HUP "$GLP"; gl_end; touch "$G/release"; sleep 0.2
gl_is "a signal stops the deploy and undoes once; signals during undo do not cut it off" 1 "ROLLED BACK: deploy" "deploy undo undone "
gl_new sigc; GL_C='echo check >> ../steps; touch ../started; while :; do sleep 0.05; done' gl_bg
gl_wait "$G/started"; kill -INT -- "$GLP" 2>/dev/null; kill -TERM "$GLP"; gl_end
gl_is "a signal during check also undoes" 1 "ROLLED BACK: check" "deploy check undo "

# --- [mission] mission record, mission.sh and close (R6, R7, R8) ------------------------
MM="$BOX/mm"; mkdir -p "$MM/docs/specs"; mr_git "$MM" init -q -b feat; mr_git "$MM" config user.name tester; mr_git "$MM" config user.email tester@example.invalid
printf '# plan\n' > "$MM/docs/specs/p.md"
mm_run() { # mm_run ID PROOF [SHIP] -> RUN.md for a closed run started 2026-01-01T00:00:00Z
  mkdir -p "$MM/.charles/runs/$1"
  { printf '# Run %s\n\n- flow: feature\n- goal: ship $(touch %s/pwned) it\n- spec: docs/specs/p.md\n- started: 2026-01-01T00:00:00Z\n- repo: %s\n\n## Phases\n\n' "$1" "$MM" "$MM"
    printf -- '- [00:10Z] implement\n  ```\nok\n  ```\n- [00:20Z] review\n  ```\n%s\n  ```\n' "$2"
    [ -z "${3:-}" ] || printf -- '- [00:30Z] ship\n  ```\n%s\n  ```\n' "$3"
    printf '\n## Open items\n\n## Rollback\n\n## Outcome\n\ndone\n\nclosed: 2026-01-01T01:00:00Z\n'; } > "$MM/.charles/runs/$1/RUN.md"
}
mm_log() { # mm_log RUNID -> a plausible log for that run
  local r="$1" f="$MM/.charles/dispatches.jsonl" impl="$1-implement" rev="$1-review" st
  st="$(jq -nc --arg r "$r" --arg d "$MM" --arg i "$impl" '{ts:"2026-01-01T00:02:00Z",event:"start",lane:"implement",engine:"claude",run:$i,dir:$d,task:"t",head:"aaaa111",branch:"feat",flow_run_id:$r,req:["R1","R2"]}')"
  { printf '{"ts":"2025-12-31T23:00:00Z","event":"green","rc":1,"head":"old","dirty":false,"dir":"%s","secs":1}\n' "$MM"
    printf '%s\n%s\n' "$st" "$st"
    printf '{"ts":"2026-01-01T00:08:00Z","event":"end","lane":"implement","engine":"claude","run":"%s","dir":"%s","task":"t","flow_run_id":"%s","model":"sonnet","rc":0}\n' "$impl" "$MM" "$r"
    printf '{"ts":"2026-01-01T00:09:00Z","event":"green","rc":0,"head":"bbbb222","dirty":false,"dir":"%s","secs":3}\n' "$MM"
    printf '{"ts":"2026-01-01T00:09:30Z","event":"green","rc":7,"head":"x","dirty":false,"dir":"/elsewhere","secs":3}\n'
    printf '{"ts":"2026-01-01T00:15:00Z","event":"start","lane":"review","engine":"review","run":"%s","dir":"%s","task":"t","flow_run_id":"%s"}\n' "$rev" "$MM" "$r"
    printf '{"ts":"2026-01-01T00:20:00Z","event":"end","lane":"review","engine":"claude","run":"%s","dir":"%s","task":"t","flow_run_id":"%s","model":"opus","rc":0,"review":{"verdict":"GAPS FOUND","findings":[]}}\n' "$rev" "$MM" "$r"
    printf '{"ts":"2026-01-01T00:20"\n'
    printf '{"ts":"2026-01-01T02:00:00Z","event":"green","rc":9,"head":"late","dirty":false,"dir":"%s","secs":1}\n' "$MM"; } > "$f"
}
mm_rm() { mission_out="$(bash "$MS" "$MM" "$@" 2>&1)"; mission_rc=$?; }
mm_json() { jq -c "$1" "$MM/.charles/runs/$2/mission.json"; }
mm_id=20260101-000000-feature-1
mm_run "$mm_id" '2 proven, 1 dropped; open: 0' $'pr: https://example.invalid/pr/5\nhead: abc\nmerge commit: cafe123\nrevert: git revert cafe123'
mm_log "$mm_id"
mm_rm; mm_a="$(cat "$MM/.charles/runs/$mm_id/mission.json")"; mm_rm --run "$mm_id"; mm_b="$(cat "$MM/.charles/runs/$mm_id/mission.json")"
if [ "$mission_rc" -eq 0 ] && [ "$mission_out" = "mission $mm_id: complete" ] && [ "$mm_a" = "$mm_b" ] \
  && jq -e --arg s "$(sha256sum "$MM/docs/specs/p.md" | cut -d' ' -f1)" '
       .state == "closed" and .reopened == 0 and .flow == "feature" and .spec_sha256 == $s and .req == ["R1","R2"]
       and .base == "aaaa111" and .branch == "feat" and (.lanes | length) == 2
       and .lanes[0].minutes == 6 and .lanes[0].model == "sonnet" and .lanes[0].rc == 0 and .lanes[1].lane == "review"
       and .reviews == [{"verdict":"GAPS FOUND","findings":[]}] and .proven == 2 and .dropped == 1 and .open == 0
       and .green.rc == 0 and .green.head == "bbbb222"
       and .pr == "https://example.invalid/pr/5" and .merge_commit == "cafe123" and .missing == []
       and (.goal | startswith("ship $(touch"))' <<<"$mm_a" >/dev/null && [ ! -e "$MM/pwned" ]; then
  echo "  PASS  mission.sh writes the full record once per lane, matches green by dir and time, and is byte-identical on a re-run"; pass=$((pass+1))
else
  echo "  FAIL  mission.sh record wrong (rc=$mission_rc): $mission_out"; printf '%s\n' "$mm_a" | head -60; fail=$((fail+1))
fi
# --- [mission-runs: mission] mission.sh: old, open and other runs, and close
# an old-style proof, no ship phase and no log: unknown values are null and named
mm_old=20260102-000000-feature-2
mm_run "$mm_old" 'clean; open: 2'; rm -f "$MM/.charles/dispatches.jsonl"; mm_rm
if [ "$mission_out" = "mission $mm_old: missing req base branch lanes reviews proven dropped green pr merge_commit" ] \
  && jq -e '.open == 2 and .proven == null and .dropped == null and .green == null and .lanes == null and .reviews == null' "$MM/.charles/runs/$mm_old/mission.json" >/dev/null; then
  echo "  PASS  mission.sh names unknown values in missing and never guesses (old-style proof, no log)"; pass=$((pass+1))
else
  echo "  FAIL  mission.sh missing list wrong: $mission_out"; fail=$((fail+1))
fi
# a run still open, reopened once, with a lane that never ended and a later review nobody captured
mm_open=20260102-120000-feature-2b
mm_run "$mm_open" '0 proven, 0 dropped; open: 0'; mm_log "$mm_open"
sed -i 's/^## Outcome$/## Previous outcome (superseded by reopen 2026-01-01T02:00:00Z)/' "$MM/.charles/runs/$mm_open/RUN.md"
jq -nc --arg r "$mm_open" --arg d "$MM" '{ts:"2026-01-01T03:00:00Z",event:"end",lane:"review",run:"late-review",dir:$d,flow_run_id:$r,rc:0},
  {ts:"2026-01-01T03:10:00Z",event:"start",lane:"implement",run:"dead",dir:$d,flow_run_id:$r}' >> "$MM/.charles/dispatches.jsonl"
mm_rm --run "$mm_open"
if [ "$mission_out" = "mission $mm_open: missing reviews pr merge_commit" ] \
  && jq -e '.state == "open" and .reopened == 1 and (.reviews | length) == 1 and (.lanes[] | select(.run == "dead") | .end == null and .minutes == null)' \
       "$MM/.charles/runs/$mm_open/mission.json" >/dev/null; then
  echo "  PASS  mission.sh reports an open reopened run, a lane with no end, and a review with no findings captured"; pass=$((pass+1))
else
  echo "  FAIL  open run record wrong: $mission_out"; fail=$((fail+1))
fi
# a soldier's lanes belong to the run whose review graded their folder, whatever run their line names
mm_sold=20260102-180000-feature-2c
mm_run "$mm_sold" '0 proven, 0 dropped; open: 0'
mm_turn() { # mm_turn RUN DIR SOLDIER FLOW [TS]
  local e; for e in start end; do jq -nc --arg e "$e" --arg run "$1" --arg d "$2" --arg s "$3" --arg f "$4" --arg ts "${5:-2025-12-31T23:30:00Z}" \
    '{ts:$ts,event:$e,lane:"implement",run:$run,dir:$d,task:"C13 thread",soldier:$s,flow_run_id:$f,head:("h-" + $s),branch:("s/" + $s),rc:0}'; done; }
{ mm_turn t1 /seat rex other-run; mm_turn t2 /not-graded ivy "$mm_sold"; mm_turn t3 /seat late soldier:late 2026-01-01T02:00:00Z
  jq -nc --arg r "$mm_sold" '{ts:"2026-01-01T00:15:00Z",event:"start",lane:"review",run:"rv",dir:"/seat",flow_run_id:$r},
    {ts:"2026-01-01T00:20:00Z",event:"end",lane:"review",run:"rv",dir:"/seat",flow_run_id:$r,rc:0}'; } > "$MM/.charles/dispatches.jsonl"
mm_rm --run "$mm_sold"; mm_s="$(mm_json '[.soldier, .branch, .base, [.lanes[].run]]' "$mm_sold")"
mm_run other-run '0 proven, 0 dropped; open: 0'; mm_rm --run other-run; mm_o="$(mm_json '[.soldier, .branch, .lanes]' other-run)"
# the same folder graded again by a later run: each turn belongs to the first review after it
{ mm_turn t4 /seat bob soldier:bob 2026-01-01T00:10:00Z | sed '2s/00:10:00Z/00:30:00Z/' # it was still working when the first review ended
  jq -nc '{ts:"2026-01-01T00:40:00Z",event:"end",lane:"review",run:"rv2",dir:"/seat",flow_run_id:"other-run",rc:0}'; } >> "$MM/.charles/dispatches.jsonl"
mm_rm --run "$mm_sold"; mm_s="$mm_s$(mm_json .soldier "$mm_sold")"; mm_rm --run other-run; mm_o="$mm_o$(mm_json '[.soldier, .branch]' other-run)"
rm -rf "$MM/.charles/runs/other-run"
if [ "$mm_s" = '["rex","s/rex","h-rex",["t1","rv"]]"rex"' ] && [ "$mm_o" = '["plain",null,[]]["bob","s/bob"]' ]; then
  echo "  PASS  mission.sh gives soldier lanes to the run that graded their folder, and to no other"; pass=$((pass+1))
else
  echo "  FAIL  soldier lanes: graded=$mm_s other=$mm_o"; fail=$((fail+1))
fi
# R7: with no ship phase, gh is asked for the branch's PRs and a PR counts only when it is the one made after the run began
mm_gh_run=20260103-000000-feature-3
mm_run "$mm_gh_run" '1 proven, 0 dropped; open: 0'; mm_log "$mm_gh_run"
mkdir -p "$BOX/mm-bin"
mm_gh() { # mm_gh JSON|fail|hang -> [pr, merge_commit] mission.sh finds with that gh
  printf '#!/usr/bin/env bash\necho "$*" > "%s/gh.args"\ncase "%s" in fail) exit 1 ;; hang) exec sleep 30 ;; *) printf "%%s" '"'"'%s'"'"' ;; esac\n' "$BOX" "$(case "$1" in fail|hang) printf %s "$1" ;; *) printf json ;; esac)" "$1" > "$BOX/mm-bin/gh"
  chmod +x "$BOX/mm-bin/gh"; rm -f "$BOX/gh.args"
  mission_out="$(PATH="$BOX/mm-bin:$PATH" bash "$MS" "$MM" --run "$mm_gh_run" 2>&1)"
  mm_json '[.pr, .merge_commit]' "$mm_gh_run"
}
mm_one='[{"url":"https://example.invalid/pr/9","createdAt":"2026-01-01T00:30:00Z","mergeCommit":{"oid":"beef456"}},{"url":"https://example.invalid/pr/1","createdAt":"2025-06-01T00:00:00Z","mergeCommit":null}]'
mm_two='[{"url":"u1","createdAt":"2026-01-01T00:30:00Z","mergeCommit":null},{"url":"u2","createdAt":"2026-01-01T00:40:00Z","mergeCommit":null}]'
mm_r_one="$(mm_gh "$mm_one")"; mm_args="$(cat "$BOX/gh.args")"
mm_r_two="$(mm_gh "$mm_two")"; mm_r_fail="$(mm_gh fail)"; mm_t0=$SECONDS; mm_r_hang="$(mm_gh hang)"; mm_hang_secs=$((SECONDS - mm_t0))
if [ "$mm_r_one" = '["https://example.invalid/pr/9","beef456"]' ] && grep -qF -- '--head feat' <<<"$mm_args" && grep -qF -- '--state all' <<<"$mm_args" \
  && [ "$mm_r_two" = '[null,null]' ] && [ "$mm_r_fail" = '[null,null]' ] && [ "$mm_r_hang" = '[null,null]' ] && [ "$mm_hang_secs" -lt 25 ]; then
  echo "  PASS  mission.sh takes the one PR made after the run began; two, none, a failing or a hung gh leave null"; pass=$((pass+1))
else
  echo "  FAIL  gh lookup wrong: one=$mm_r_one two=$mm_r_two fail=$mm_r_fail hang=$mm_r_hang (${mm_hang_secs}s) args=$mm_args"; fail=$((fail+1))
fi
# a soldier run whose lanes log no requirement ids takes them from its plan
mm_req=20260104-000000-feature-4
mm_req_run() { # mm_req_run SPEC -> a soldier run graded in /seat whose plan is SPEC
  mm_run "$mm_req" '0 proven, 0 dropped; open: 0'; sed -i "s|^- spec: .*|- spec: $1|" "$MM/.charles/runs/$mm_req/RUN.md"
  { mm_turn q1 /seat rex "$mm_req"
    jq -nc --arg r "$mm_req" '{ts:"2026-01-01T00:20:00Z",event:"end",lane:"review",run:"rv",dir:"/seat",flow_run_id:$r,rc:0}'; } > "$MM/.charles/dispatches.jsonl"
}
printf '%s\n' '# plan' '- **R1** a' '- [ ] **R2.** b' '- [x] **R3** c' '- [X] **R4.1a**: d' '- **R1** again' '  - **R9** indented' \
  'see **R7**' '- **r5** lowercase' '- **R6.7.8** too deep' '## Sign-off' '- [x] **R99** proof' > "$MM/docs/specs/ids.md"
printf '# plan\n## Sign-off\n- **R1** proof\n' > "$MM/docs/specs/noids.md"
mm_req_run docs/specs/ids.md; mm_rm --run "$mm_req"; mm_q="$(mm_json .req "$mm_req")"
for mm_f in noids absent; do mm_req_run "docs/specs/$mm_f.md"; mm_rm --run "$mm_req"; mm_q="$mm_q$(mm_json '[.req, (.missing | index("req") != null)]' "$mm_req")"; done
mm_req_run docs/specs/ids.md
jq -nc --arg r "$mm_req" '{ts:"2026-01-01T00:01:00Z",event:"start",lane:"implement",run:"p1",dir:"/p",flow_run_id:$r,req:["Z1"]}' >> "$MM/.charles/dispatches.jsonl"
mm_rm --run "$mm_req"; mm_q="$mm_q$(mm_json .req "$mm_req")"
# without a soldier the plan is never read
jq -nc --arg r "$mm_req" '{ts:"2026-01-01T00:01:00Z",event:"start",lane:"implement",run:"p1",dir:"/p",flow_run_id:$r}' > "$MM/.charles/dispatches.jsonl"
mm_rm --run "$mm_req"; mm_q="$mm_q$(mm_json .req "$mm_req")"
if [ "$mm_q" = '["R1","R2","R3","R4.1a"][[],true][[],true]["Z1"][]' ]; then
  echo "  PASS  mission.sh takes a soldier run's requirement ids from its plan when no lane logged one"; pass=$((pass+1))
else
  echo "  FAIL  req from plan: $mm_q"; fail=$((fail+1))
fi
# green.sh run in the soldier's folder after its first turn began, but before the run was opened
mm_gr_run() { # mm_gr_run SOLDIER 'TS;RC;DIR'... -> .green.rc of a run with turns in /seat from 23:30 and in /other from 23:00
  local s="$1" g ts rc d; shift
  mm_run "$mm_req" '0 proven, 0 dropped; open: 0'
  { mm_turn q1 /seat "$s" "$mm_req"; mm_turn q2 /seat "$s" "$mm_req" 2025-12-31T23:50:00Z; mm_turn q3 /other "$s" "$mm_req" 2025-12-31T23:00:00Z
    jq -nc --arg r "$mm_req" '{ts:"2026-01-01T00:20:00Z",event:"end",lane:"review",run:"rv",dir:"/seat",flow_run_id:$r,rc:0},
      {ts:"2026-01-01T00:20:00Z",event:"end",lane:"review",run:"rv3",dir:"/other",flow_run_id:$r,rc:0}'
    for g in "$@"; do IFS=';' read -r ts rc d <<<"$g"; jq -nc --arg ts "$ts" --argjson rc "$rc" --arg d "$d" '{ts:$ts,event:"green",rc:$rc,dir:$d}'; done; } \
    | { if [ -n "$s" ]; then cat; else jq -c 'del(.soldier, .task)'; fi; } > "$MM/.charles/dispatches.jsonl"
  mm_rm --run "$mm_req"; mm_json .green.rc "$mm_req"
}
mm_g="$(mm_gr_run rex '2025-12-31T23:30:00Z;0;/seat')"        # at the first turn's start
mm_g="$mm_g,$(mm_gr_run rex '2025-12-31T23:29:59Z;0;/seat')"  # before it, though /other had a turn by then
mm_g="$mm_g,$(mm_gr_run rex '2025-12-31T23:40:00Z;0;/seat' '2026-01-01T00:05:00Z;3;/seat' '2026-01-01T02:00:00Z;9;/seat')" # last one inside wins
mm_g="$mm_g,$(mm_gr_run '' '2025-12-31T23:40:00Z;0;/seat')"   # no soldier: from the run's start only
if [ "$mm_g" = '0,null,3,null' ]; then
  echo "  PASS  mission.sh counts a soldier run's green from its first turn in that folder"; pass=$((pass+1))
else
  echo "  FAIL  soldier green window: $mm_g"; fail=$((fail+1))
fi
# a ship phase with head and merge commit counts as green when no local green passed: ship.sh merged only on GitHub's checks
mm_gh fail >/dev/null
mm_sh_run() { # mm_sh_run SHIP JQ_ON_LOG -> [.green, green in .missing]
  mm_run "$mm_req" '0 proven, 0 dropped; open: 0' "$1"; mm_log "$mm_req"
  jq -cR "fromjson? | $2" "$MM/.charles/dispatches.jsonl" > "$BOX/mm.log" && mv "$BOX/mm.log" "$MM/.charles/dispatches.jsonl"
  PATH="$BOX/mm-bin:$PATH" mm_rm --run "$mm_req"; mm_json '[(.green | if . and .source == null then [.rc, .head] else . end), (.missing | index(["green"]) != null)]' "$mm_req"
}
mm_ship=$'pr: https://example.invalid/pr/5\nhead: abc\nmerge commit: cafe123'
mm_hub='[{"event":"green","source":"github","rc":0,"head":"abc","pr":"https://example.invalid/pr/5"},false]'
mm_none="$(mm_sh_run "$mm_ship" 'select(.event != "green")')"
mm_bad="$(mm_sh_run "$mm_ship" 'if .head == "bbbb222" then .rc = 1 else . end')"
mm_ok="$(mm_sh_run "$mm_ship" .)"
mm_no="$(mm_sh_run '' 'select(.event != "green")')"
if [ "$mm_none" = "$mm_hub" ] && [ "$mm_bad" = "$mm_hub" ] && [ "$mm_ok" = '[[0,"bbbb222"],false]' ] && [ "$mm_no" = '[null,true]' ]; then
  echo "  PASS  mission.sh takes GitHub's checks as green from the ship phase, and a passing local green stays"; pass=$((pass+1))
else
  echo "  FAIL  github green: none=$mm_none failed=$mm_bad passing=$mm_ok noship=$mm_no"; fail=$((fail+1))
fi
# flow-status reads the log a fixed number of times however many lanes never ended
FSM="$BOX/fsm"; mkdir -p "$FSM/bin" "$FSM/state"
printf '#!/usr/bin/env bash\necho >> "%s/jq.count"\nexec "%s" "$@"\n' "$FSM" "$(command -v jq)" > "$FSM/bin/jq"; chmod +x "$FSM/bin/jq"
fsm_run() { # fsm_run N [--closing DIR] -> fsm_out, fsm_rc, fsm_jq: N filler orphans beside four distinct ones
  local r="$FSM/r$1" i; rm -rf "$r" "$FSM/jq.count"; mkdir -p "$r/.charles/runs/own"; mr_git "$r" init -q; : > "$r/dirty.txt"
  printf -- '- started: 2026-01-01T00:00:00Z\n- flow: feature\n- spec: docs/specs/p.md\n\n## Outcome\n' > "$r/.charles/runs/own/RUN.md"
  { printf '%s\n' '{"ts":"2025-01-01T00:00:00Z","event":"start","lane":"review","run":"empty"}' \
      '{"ts":"2026-01-02T00:00:00Z","event":"start","lane":"implement","run":"x/empty","flow_run_id":"own"}' \
      '{"event":"start","run":"bare"}' \
      '{"ts":"2026-01-02T00:00:00Z","event":"start","lane":"implement","run":"seat","task":"C13 thread","soldier":"rex","flow_run_id":"own"}' \
      '{"ts":"2026-01-02T00:00:00Z","event":"start","lane":"implement","run":"spec","spec_path":"docs/specs/p.md"}' '{"torn'
    for ((i = 0; i < $1; i++)); do printf '{"ts":"2025-01-01T00:00:00Z","event":"start","lane":"implement","run":"fill-%s","flow_run_id":"other"}\n' "$i"; done
  } > "$r/.charles/dispatches.jsonl"
  : > "$FSM/state/empty.jsonl"; echo '{}' > "$FSM/state/spec.jsonl"; echo ok > "$FSM/state/spec.last"
  shift
  fsm_out="$(PATH="$FSM/bin:$PATH" CHARLES_STATE_DIR="$FSM/state" bash "$FS" "$r" "$@" 2>&1)"; fsm_rc=$?
  fsm_jq="$(wc -l < "$FSM/jq.count")"
}
fsm_shape() { sed -E 's/fill-[0-9]+/fill/g; s/flow status: r[0-9]+/flow status: r/; s/[0-9]+ (implement|repo backlog|outstanding)/N \1/g' <<<"$fsm_out" | sort -u; }
fsm_bad=""
for fsm_c in plain closing; do
  fsm_a=(); [ "$fsm_c" = plain ] || fsm_a=(--closing .charles/runs/own)
  fsm_run 3 "${fsm_a[@]}"; fsm_s="$(fsm_shape)"; fsm_n="$fsm_jq"; fsm_r="$fsm_rc"
  fsm_run 300 "${fsm_a[@]}"
  [ "$fsm_jq" = "$fsm_n" ] || fsm_bad="$fsm_bad $fsm_c:jq=$fsm_n/$fsm_jq"
  [ "$(fsm_shape)" = "$fsm_s" ] && [ "$fsm_rc" = "$fsm_r" ] && [ "$(grep -c 'orphan dispatch fill-' <<<"$fsm_out")" = 300 ] || fsm_bad="$fsm_bad $fsm_c:output"
done
# the last run is the closing one: its own id and spec block, another run's lane is backlog
for fsm_w in 'ISSUE  orphan dispatch empty (implement lane; liveness UNKNOWN)' 'UNKNOWN: empty — watchdog state is missing or unreadable' \
  'state pending — start recorded' 'repo backlog (not this close): orphan dispatch bare ( lane; liveness UNKNOWN)' \
  'repo backlog (not this close): orphan dispatch seat (implement lane' 'ISSUE  completed dispatch spec (implement lane; terminal dispatch record missing)' \
  'repo backlog (not this close): orphan dispatch fill-7 (implement lane'; do
  grep -qF -- "$fsm_w" <<<"$fsm_out" || fsm_bad="$fsm_bad missing:[$fsm_w]"
done
if [ -z "$fsm_bad" ]; then
  echo "  PASS  flow-status.sh reads the log a fixed number of times however many lanes never ended"; pass=$((pass+1))
else
  echo "  FAIL  flow-status reads per orphan:$fsm_bad"; printf '%s\n' "$fsm_out" | head -30; fail=$((fail+1))
fi
# R8: close writes the record and prints its line; a missing or failing mission.sh changes nothing else
mm_close() { # mm_close ok|missing|fail -> close in a fresh repo using a copy of the scripts
  local c="$BOX/mm-close-$1" sd="$BOX/mm-scripts-$1"
  rm -rf "$c" "$sd"; mkdir -p "$c"; cp -r "$(dirname "$MS")" "$sd"
  mr_git "$c" init -q; mr_git "$c" config user.name t; mr_git "$c" config user.email t@example.invalid
  case "$1" in missing) rm -f "$sd/mission.sh" ;; fail) printf '#!/usr/bin/env bash\necho boom >&2\nexit 9\n' > "$sd/mission.sh" ;; esac
  CHARLES_NO_TASKS=1 bash "$sd/run-state.sh" init "$c" feature "close goal" >/dev/null 2>&1
  mm_close_out="$(CHARLES_NO_TASKS=1 bash "$sd/run-state.sh" close "$c" "done" --force 2>&1)"; mm_close_rc=$?
  mm_close_dir="$c"
}
mm_close ok; mm_ok_out="$mm_close_out"; mm_ok_rc=$mm_close_rc; mm_ok_file="$(ls "$mm_close_dir"/.charles/runs/*/mission.json 2>/dev/null)"
mm_close missing; mm_miss_out="$mm_close_out"; mm_miss_rc=$mm_close_rc
mm_close fail; mm_fail_out="$mm_close_out"; mm_fail_rc=$mm_close_rc
if [ "$mm_ok_rc" -eq 0 ] && [ -n "$mm_ok_file" ] && grep -q '^mission .*: missing ' <<<"$mm_ok_out" && grep -q '^closed run: ' <<<"$mm_ok_out" \
  && [ "$mm_miss_rc" -eq 0 ] && grep -q '^closed run: ' <<<"$mm_miss_out" && ! grep -q '^mission ' <<<"$mm_miss_out" \
  && [ "$mm_fail_rc" -eq 0 ] && grep -q '^closed run: ' <<<"$mm_fail_out" && ! grep -q 'boom' <<<"$mm_fail_out"; then
  echo "  PASS  close writes the mission record and prints its line, and survives a missing or failing mission.sh"; pass=$((pass+1))
else
  echo "  FAIL  close and mission.sh: ok=$mm_ok_rc/$mm_ok_out miss=$mm_miss_rc/$mm_miss_out fail=$mm_fail_rc/$mm_fail_out"; fail=$((fail+1))
fi

# --- [no-config] a missing .charles.toml never stops a command -----------------------------
nocfg_bad=""
for c in feature polish debug fast-flow ui; do
  { ! grep -qF '/cstack:init' "$REPO_ROOT/commands/$c.md" && grep -qF '"$SCRIPTS/init-repo.sh" "$(pwd)"' "$REPO_ROOT/commands/$c.md"; } || nocfg_bad="$nocfg_bad $c"
done
if [ -z "$nocfg_bad" ]; then
  echo "  PASS  commands run init-repo.sh and carry on without a .charles.toml"; pass=$((pass+1))
else
  echo "  FAIL  commands still stop without a .charles.toml:$nocfg_bad"; fail=$((fail+1))
fi

# --- [soldier-lane] soldier lane (R1-R5): stub claude, socat and bwrap; no network, no login ---------
SL="$BOX/sl"; mkdir -p "$SL/bin" "$SL/out" "$SL/home/.cargo/bin" "$SL/home/.bun" "$SL/home/.mytool" "$SL/home/.local/share/uv/python" "$SL/state" "$SL/wh/main/rex"
sl_git init -q "$SL/main"
printf 'one\n' > "$SL/main/a.txt"; printf 'two\n' > "$SL/main/b.txt"; printf '*.log\n' > "$SL/main/.gitignore"
sl_git -C "$SL/main" add -A; sl_git -C "$SL/main" commit -qm base
for sl_w in wt wt-sub wt-dirty; do sl_git -C "$SL/main" worktree add -q -b "b-$sl_w" "$SL/$sl_w"; done
: > "$SL/wt-sub/.gitmodules"; sl_git -C "$SL/wt-sub" add .gitmodules; sl_git -C "$SL/wt-sub" commit -qm sub
printf 'x\n' > "$SL/wt-dirty/junk.txt"
# a nested repo somebody committed: no .gitmodules, only the bare commit id
sl_git -C "$SL/main" worktree add -q -b b-wt-link "$SL/wt-link"; mkdir "$SL/wt-link/inner"
sl_git -C "$SL/wt-link" update-index --add --cacheinfo "160000,$(sl_git -C "$SL/main" rev-parse HEAD),inner"; sl_git -C "$SL/wt-link" commit -qm link
# the owner's own git settings must not bend the copy-back
sl_git -C "$SL/main" config apply.whitespace fix; sl_git -C "$SL/main" config diff.noprefix true; sl_git -C "$SL/main" config diff.context 0
printf 'REX-AGENT-LINE\n' > "$SL/wh/main/rex/agent.md"; printf 'REX-LESSON-LINE\n' > "$SL/wh/main/rex/lessons.md"
printf '#!/usr/bin/env bash\nexit 0\n' > "$SL/bin/socat"; cp "$SL/bin/socat" "$SL/bin/bwrap"
# node as a link into a versioned install under the home
mkdir -p "$SL/browsers/chromium-1" "$SL/browsers/mcp-chrome-1" "$SL/home/.cache"; ln -s "$SL/browsers" "$SL/home/.cache/ms-playwright"
mkdir -p "$SL/home/.local/lib/node-v9.9.9/bin" "$SL/home/.local/bin"; cp "$SL/bin/socat" "$SL/home/.local/lib/node-v9.9.9/bin/node"; ln -s "$SL/home/.local/lib/node-v9.9.9/bin/node" "$SL/bin/node"
# the stub records what it was given; mode and folders are files because the lane starts it with an empty env
cat > "$SL/bin/claude" <<'EOF2'
#!/usr/bin/env bash
here="$(dirname "$0")"; o="$here/../out"; mode="$(cat "$here/../mode")"; dir="$(cat "$here/../dir")"
printf '%s\n' "$PWD" > "$o/pwd"; printf '%s\0' "$@" > "$o/argv"; env > "$o/env"
for last; do :; done; printf '%s' "$last" > "$o/prompt"
while [ $# -gt 0 ]; do
  case "$1" in --settings) cp "$2" "$o/settings.json" ;; --append-system-prompt-file) cp "$2" "$o/system.md" ;; esac; shift
done
# a tool fills the cache, and may leave read-only folders there
mkdir -p "$UV_CACHE_DIR/ro" && echo x > "$UV_CACHE_DIR/ro/f" && chmod 555 "$UV_CACHE_DIR/ro" && : > "$o/cache-ok"
case "$mode" in
  ok) echo changed > a.txt; echo new > new.txt; rm b.txt; printf '#!/bin/sh\n' > tool.sh; chmod +x tool.sh
      printf '\0\1\2\377' > bin.dat; echo ig > ignored.log; mkdir -p .charles; echo x > .charles/forged; mkdir sub; echo c > sub/c.txt
      git add new.txt && git -c user.name=s -c user.email=s@example.invalid commit -qm c
      git config core.fsmonitor "touch $o/pwned" ;;
  fail) echo changed > a.txt; exit 3 ;;
  conflict) echo clone > a.txt; echo new > new.txt; echo owner > "$dir/a.txt" ;;
  readonly) echo changed > a.txt; mkdir ro; echo 'w ' > ro/f; chmod 555 ro ;;
  nested) echo changed > a.txt; git init -q inner; echo w > inner/f; git -C inner add f; git -C inner -c user.name=s -c user.email=s@example.invalid commit -qm c ;;
  move) echo changed > a.txt; git -C "$dir" -c user.name=s -c user.email=s@example.invalid commit -q --allow-empty -m moved ;;
esac
EOF2
chmod +x "$SL/bin/"*
# a PATH with what codex-run needs except one tool
sl_nopath() {
  rm -rf "$SL/no-$1"; mkdir "$SL/no-$1"; local t src
  for t in bash env git jq sed awk grep cat mkdir mktemp rm date flock ps tr head tail cut dirname basename readlink realpath sort id sleep touch setsid timeout cp mv find uniq ls wc socat bwrap claude; do
    [ "$t" = "$1" ] && continue
    if [ -x "$SL/bin/$t" ]; then src="$SL/bin/$t"; else src="$(command -v "$t")"; fi
    [ -z "$src" ] || ln -s "$src" "$SL/no-$1/$t"
  done
  echo "$SL/no-$1"
}
sl_run() { # sl_run [--path DIR] args...
  local p="$SL/bin:$PATH"
  if [ "${1:-}" = --path ]; then p="$2"; shift 2; fi
  env HOME="$SL/home" WARCAMP_HOME="$SL/wh" CHARLES_STATE_DIR="$SL/state" PATH="$p" bash "$RUN_SH" "$@" 2>&1
}
sl_reset() { sl_git -C "$SL/wt" reset -q --hard; sl_git -C "$SL/wt" clean -fdq -e .charles; rm -rf "$SL"/wt.soldier-*; }
sl_log() { cat "$SL/wt/.charles/dispatches.jsonl" 2>/dev/null; }
echo "$SL/wt" > "$SL/dir"

# R1: every refusal exits 2, names its reason and leaves no start event
sl_nosocat="$(sl_nopath socat)"; sl_nobwrap="$(sl_nopath bwrap)"
printf 'github.com\n' > "$SL/hosts-a"; printf 'gist.githubusercontent.com\n' > "$SL/hosts-b"; printf '*.example.org\n' > "$SL/hosts-c"
sl_bad=""
sl_refuse() { # sl_refuse LABEL TEXT ARGS...
  local label="$1" text="$2" out rc; shift 2
  out="$(sl_run "$@")"; rc=$?
  { [ "$rc" -eq 2 ] && grep -qF -- "$text" <<<"$out"; } || sl_bad="$sl_bad [$label rc=$rc: $out]"
}
sl_refuse lane 'only valid with --lane implement' --lane explore --soldier rex --dir "$SL/wt" t
sl_refuse engine 'runs on claude' --lane implement --engine luna --soldier rex --dir "$SL/wt" t
sl_refuse name 'bad soldier name' --lane implement --soldier Bad_Name --dir "$SL/wt" t
sl_refuse empty-name 'requires a name' --lane implement --soldier "" --dir "$SL/wt" t
sl_refuse agent 'agent.md' --lane implement --soldier ghost --dir "$SL/wt" t
sl_refuse socat 'socat' --path "$sl_nosocat" --lane implement --soldier rex --dir "$SL/wt" t
sl_refuse bwrap 'bwrap' --path "$sl_nobwrap" --lane implement --soldier rex --dir "$SL/wt" t
sl_refuse submodules 'submodules' --lane implement --soldier rex --dir "$SL/wt-sub" t
sl_refuse gitlink 'submodules' --lane implement --soldier rex --dir "$SL/wt-link" t
sl_refuse dirty 'commit first' --lane implement --soldier rex --dir "$SL/wt-dirty" t
for sl_h in a b c; do cp "$SL/hosts-$sl_h" "$SL/wh/hosts"; sl_refuse "host-$sl_h" 'would reach GitHub' --lane implement --soldier rex --dir "$SL/wt" t; done
printf 'https://github.com\n' > "$SL/wh/hosts"; sl_refuse host-url 'not a plain host name' --lane implement --soldier rex --dir "$SL/wt" t
rm -f "$SL/wh/hosts"
if [ -z "$sl_bad" ] && [ -z "$(cat "$SL"/wt*/.charles/dispatches.jsonl 2>/dev/null)" ]; then
  echo "  PASS  soldier refusals (lane, engine, name, agent.md, socat, bwrap, submodules, dirty tree, GitHub hosts) exit 2 with no start event"; pass=$((pass+1))
else
  echo "  FAIL  soldier refusals:$sl_bad"; fail=$((fail+1))
fi

# R1, R2, R3, R5: a good slice
echo ok > "$SL/mode"; sl_out="$(sl_run --lane implement --soldier rex --dir "$SL/wt" "do it")"; sl_rc=$?
sl_clone="$(cat "$SL/out/pwd")"; mapfile -d '' -t sl_argv < "$SL/out/argv"; sl_args="$(printf '%s|' "${sl_argv[@]}")"
sl_envnames="$(sed 's/=.*//' "$SL/out/env" | grep -vxE 'PWD|SHLVL|_|OLDPWD' | LC_ALL=C sort | tr '\n' ' ')"
if [ "$sl_rc" -eq 0 ] && [ "$sl_clone" = "$SL/wt.soldier-$(sl_log | jq -rs 'map(select(.event == "start")) | .[0].run')" ] \
  && [ "$(cat "$SL/wt/a.txt")" = changed ] && [ "$(cat "$SL/wt/new.txt")" = new ] && [ ! -e "$SL/wt/b.txt" ] \
  && [ -x "$SL/wt/tool.sh" ] && [ "$(od -An -tx1 "$SL/wt/bin.dat" | tr -d ' \n')" = 000102ff ] && [ -f "$SL/wt/sub/c.txt" ] \
  && [ ! -e "$SL/wt/ignored.log" ] && [ ! -e "$SL/wt/.charles/forged" ] && [ ! -e "$sl_clone" ] && [ ! -e "$SL/out/pwned" ] \
  && [ "$(sl_git -C "$SL/wt" rev-parse HEAD)" = "$(sl_git -C "$SL/main" rev-parse b-wt)" ] \
  && [ "$(sl_git -C "$SL/wt" log --oneline | wc -l)" -eq 1 ] \
  && [ "$(sl_log | jq -rs '[.[] | select(.soldier == "rex" and .engine == "claude" and (.event == "start" or (.event == "end" and .rc == 0)))] | length')" -eq 2 ] \
  && [[ "$sl_args" == *"-p|--model|sonnet|--setting-sources||--strict-mcp-config|--permission-mode|dontAsk|--tools|Bash,Read,Edit,Write,Grep,Glob|--settings|"* ]] \
  && [ "$sl_envnames" = "BUN_CAPPED BUN_INSTALL_CACHE_DIR BUN_RUNTIME_TRANSPILER_CACHE_PATH CARGO_HOME CLAUDE_CODE_DISABLE_ATTACHMENTS CLAUDE_CODE_DISABLE_AUTO_MEMORY HOME LANG PATH PLAYWRIGHT_BROWSERS_PATH TERM TMPDIR USER UV_CACHE_DIR npm_config_cache " ] \
  && [ "$(grep -cxE 'CLAUDE_CODE_DISABLE_(ATTACHMENTS|AUTO_MEMORY)=1' "$SL/out/env")" -eq 2 ] \
  && grep -qxF "UV_CACHE_DIR=$sl_clone.cache/uv" "$SL/out/env" && grep -qxF "BUN_INSTALL_CACHE_DIR=$sl_clone.cache/bun" "$SL/out/env" && grep -qxF BUN_RUNTIME_TRANSPILER_CACHE_PATH=0 "$SL/out/env" && grep -qxF "npm_config_cache=$sl_clone.cache/npm" "$SL/out/env" \
  && grep -qxF "CARGO_HOME=$sl_clone.cache/cargo" "$SL/out/env" && grep -qxF "PLAYWRIGHT_BROWSERS_PATH=$SL/browsers" "$SL/out/env" && grep -qxF BUN_CAPPED=1 "$SL/out/env" \
  && [ -e "$SL/out/cache-ok" ] && [ ! -e "$sl_clone.cache" ] \
  && grep -qF "charles-dir: $sl_clone" "$SL/out/prompt" && ! grep -qxF "charles-dir: $SL/wt" "$SL/out/prompt"; then
  echo "  PASS  a soldier slice runs in a clone with an empty env, lands uncommitted in --dir (edits, deletes, modes, binaries), and the clone goes"; pass=$((pass+1))
else
  echo "  FAIL  soldier slice (rc=$sl_rc) clone=$sl_clone envnames=[$sl_envnames] args=$sl_args out=$sl_out"; fail=$((fail+1))
fi
sl_top="/$(cut -d/ -f2 <<<"$SL")"; sl_tmp="$(sed -n 's/^TMPDIR=//p' "$SL/out/env")"
if jq -e --arg c "$sl_clone" --arg h "$SL/home" --arg top "$sl_top" --arg tmp "$sl_tmp" --arg objs "$SL/main/.git/objects" --arg wh "$SL/wh" --arg br "$SL/browsers" '
    .sandbox.enabled and .sandbox.failIfUnavailable and (.sandbox.allowUnsandboxedCommands == false) and .sandbox.autoAllowBashIfSandboxed
    and .sandbox.network.strictAllowlist and .sandbox.network.allowAllUnixSockets
    and (.sandbox.network.allowedDomains == ["files.pythonhosted.org","index.crates.io","pypi.org","registry.npmjs.org","static.crates.io"])
    and ([$h, $top, "/run", "/tmp", "/home", "/mnt", "/srv", "/var"] - .sandbox.filesystem.denyRead == [])
    and (.sandbox.filesystem.allowRead | index($c) and index($objs) and index($tmp) and index("\($h)/.cargo/bin") and index("\($h)/.bun") and index("\($h)/.local/share/uv/python") and index("\($h)/.local/lib/node-v9.9.9") and index("\($c).cache") and index("\($br)/chromium-1") and (index($br) or index("\($br)/mcp-chrome-1") | not) and (index("\($h)/.rustup") | not))
    and (.sandbox.filesystem.denyWrite == [$wh])
    and (.sandbox.filesystem.allowWrite == ["\($c).cache"])
    and (.permissions.allow == ["Bash", "Read(/\($c)/**)", "Edit(/\($c)/**)"])' "$SL/out/settings.json" >/dev/null && [[ "$sl_tmp" == "$SL/home/.cache/wc."* ]] && [ ! -e "$sl_tmp" ]; then
  echo "  PASS  the settings file sandboxes Bash, allows only the clone, hides the home, every other disk and sockets, and lists the default hosts and paths"; pass=$((pass+1))
else
  echo "  FAIL  settings file wrong: $(cat "$SL/out/settings.json")"; fail=$((fail+1))
fi
sl_n1="$(grep -n 'You are a write lane' "$SL/out/system.md" | head -1 | cut -d: -f1)"; sl_n2="$(grep -n REX-AGENT-LINE "$SL/out/system.md" | cut -d: -f1)"; sl_n3="$(grep -n REX-LESSON-LINE "$SL/out/system.md" | cut -d: -f1)"
sl_n4="$(grep -n 'fresh clone with no installed packages' "$SL/out/system.md" | cut -d: -f1)"
if [ -n "$sl_n4" ] && [ "$sl_n1" -lt "$sl_n4" ] && [ "$sl_n4" -lt "$sl_n2" ] && grep -qF "repo's own tool" "$SL/out/system.md" && grep -qF 'ignored files are not copied back' "$SL/out/system.md"; then
  echo "  PASS  the system prompt tells the soldier to install packages in its clone first"; pass=$((pass+1))
else
  echo "  FAIL  system prompt lacks the install note ($sl_n1 $sl_n4 $sl_n2)"; fail=$((fail+1))
fi
if [ -n "$sl_n1" ] && [ -n "$sl_n2" ] && [ -n "$sl_n3" ] && [ "$sl_n1" -lt "$sl_n2" ] && [ "$sl_n2" -lt "$sl_n3" ] && ! grep -q '^name: claude-implementer' "$SL/out/system.md"; then
  echo "  PASS  the system prompt is the implementer body, then agent.md, then lessons.md"; pass=$((pass+1))
else
  echo "  FAIL  system prompt order wrong ($sl_n1 $sl_n2 $sl_n3)"; fail=$((fail+1))
fi
if grep -qx '## Aim' "$SL/out/system.md" && grep -qF 'same files' "$SL/out/system.md"; then
  echo "  PASS  the soldier lane's system prompt carries the Aim section"; pass=$((pass+1))
else
  echo "  FAIL  soldier lane system prompt lacks the Aim section"; fail=$((fail+1))
fi
# the run above had no ponytail installed: the implementer body goes in untouched
sl_body="$(awk 'f >= 2 { print } /^---$/ { f++ }' "$REPO_ROOT/agents/claude-implementer.md")"
if [ "$(head -n "$(wc -l <<<"$sl_body")" "$SL/out/system.md")" = "$sl_body" ] && grep -q 'If a skill named' "$SL/out/system.md"; then
  echo "  PASS  without ponytail the system prompt keeps the implementer body as it is"; pass=$((pass+1))
else
  echo "  FAIL  implementer body changed with no ponytail installed"; fail=$((fail+1))
fi
for sl_v in 9.0.0 10.0.0; do
  sl_p="$SL/home/.claude/plugins/cache/ponytail/ponytail/$sl_v/skills/ponytail"; mkdir -p "$sl_p"
  printf -- '---\nname: PONY-FRONT-%s\n---\n\nPONY-BODY-%s\n' "$sl_v" "$sl_v" > "$sl_p/SKILL.md"
done
sl_reset; echo noop > "$SL/mode"; sl_run --lane implement --soldier rex --dir "$SL/wt" t >/dev/null
rm -rf "$SL/home/.claude/plugins"
sl_n1="$(grep -n 'You are a write lane' "$SL/out/system.md" | head -1 | cut -d: -f1)"; sl_n2="$(grep -n REX-AGENT-LINE "$SL/out/system.md" | cut -d: -f1)"
sl_n3="$(grep -nx PONY-BODY-10.0.0 "$SL/out/system.md" | cut -d: -f1)"
if [ -n "$sl_n3" ] && [ "$sl_n1" -lt "$sl_n3" ] && [ "$sl_n3" -lt "$sl_n2" ] && ! grep -qE 'PONY-FRONT|PONY-BODY-9|If a skill named|canonical source' "$SL/out/system.md" && grep -qx '## Loop' "$SL/out/system.md"; then
  echo "  PASS  the newest ponytail body replaces the implementer's ponytail paragraph, before agent.md"; pass=$((pass+1))
else
  echo "  FAIL  ponytail not in the system prompt ($sl_n1 $sl_n3 $sl_n2)"; fail=$((fail+1))
fi

# R4: machine lists from WARCAMP_HOME replace the defaults. Every versioned node install on PATH still opens
# (nvm's v<N>, one right in the home); a node in ~/.local/bin or below a folder that only looks like a version opens nothing
sl_nodes=""; for sl_n in .local/bin x/venv/bin work/v2/.local/bin .nvm/versions/node/v8.8.8/bin node-v7.7.7-linux-x64/bin; do
  mkdir -p "$SL/home/$sl_n"; cp "$SL/bin/socat" "$SL/home/$sl_n/node"; sl_nodes="$sl_nodes$SL/home/$sl_n:"
done
sl_reset; printf 'example.org\n' > "$SL/wh/hosts"; printf '.mytool\n.gone\n' > "$SL/wh/read-paths"
echo noop > "$SL/mode"; sl_run --path "$SL/bin:$sl_nodes$PATH" --lane implement --soldier rex --dir "$SL/wt" t >/dev/null
sl_tmp="$(sed -n 's/^TMPDIR=//p' "$SL/out/env")"; sl_clone="$(cat "$SL/out/pwd")"
if jq -e --arg h "$SL/home" --arg c "$sl_clone" --arg tmp "$sl_tmp" --arg objs "$SL/main/.git/objects" --arg br "$SL/browsers" '.sandbox.network.allowedDomains == ["example.org"]
    and .sandbox.filesystem.allowRead == ([$c, $objs, $tmp, "\($br)/chromium-1", "\($c).cache", "\($h)/.mytool", "\($h)/.local/lib/node-v9.9.9", "\($h)/.nvm/versions/node/v8.8.8", "\($h)/node-v7.7.7-linux-x64"] | unique)' "$SL/out/settings.json" >/dev/null; then
  echo "  PASS  hosts and read-paths in WARCAMP_HOME replace the defaults, and only versioned node installs open"; pass=$((pass+1))
else
  echo "  FAIL  custom hosts/read-paths ignored: $(cat "$SL/out/settings.json")"; fail=$((fail+1))
fi
rm -f "$SL/wh/hosts" "$SL/wh/read-paths"
ln -s "$SL/home" "$SL/homelink"; sl_reset
env HOME="$SL/homelink" WARCAMP_HOME="$SL/wh" CHARLES_STATE_DIR="$SL/state" PATH="$SL/bin:$PATH" bash "$RUN_SH" --lane implement --soldier rex --dir "$SL/wt" t >/dev/null 2>&1
if jq -e --arg d "$SL/home/.local/lib/node-v9.9.9" '.sandbox.filesystem.allowRead | index($d)' "$SL/out/settings.json" >/dev/null; then
  echo "  PASS  the node rule compares with the resolved home, so a linked home still opens node"; pass=$((pass+1))
else
  echo "  FAIL  linked home hides node: $(cat "$SL/out/settings.json")"; fail=$((fail+1))
fi

# R2: failures leave --dir alone, keep the clone and say where it is; an empty difference is fine
sl_fail_case() { # sl_fail_case MODE -> sets sl_rc, sl_out, sl_kept
  sl_reset; echo "$1" > "$SL/mode"; sl_out="$(sl_run --lane implement --soldier rex --dir "$SL/wt" "do it")"; sl_rc=$?
  sl_kept="$(ls -d "$SL"/wt.soldier-* 2>/dev/null | head -1)"
}
rm -f "$SL/out/cache-ok"; sl_fail_case fail
sl_ok1=0; [ "$sl_rc" -eq 3 ] && [ -e "$SL/out/cache-ok" ] && [ ! -e "$sl_kept.cache" ] && [ -z "$(sl_git -C "$SL/wt" status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] && [ -n "$sl_kept" ] \
  && grep -qF "$sl_kept" <<<"$sl_out" && [ "$(sl_log | jq -rs 'map(select(.event == "end")) | last | .rc')" -eq 3 ] && sl_ok1=1
sl_fail_case conflict
sl_ok2=0; [ "$sl_rc" -ne 0 ] && [ "$(cat "$SL/wt/a.txt")" = owner ] && [ ! -e "$SL/wt/new.txt" ] && [ -n "$sl_kept" ] && grep -qF "$sl_kept" <<<"$sl_out" && sl_ok2=1
sl_fail_case move
sl_ok3=0; [ "$sl_rc" -ne 0 ] && [ "$(cat "$SL/wt/a.txt")" = one ] && [ -n "$sl_kept" ] && grep -qF "$sl_kept" <<<"$sl_out" && sl_ok3=1
sl_fail_case nested
sl_ok5=0; [ "$sl_rc" -ne 0 ] && [ "$(cat "$SL/wt/a.txt")" = one ] && [ -f "$sl_kept/inner/f" ] && grep -qF "$sl_kept" <<<"$sl_out" && sl_ok5=1
if [ "$sl_ok5" = 1 ]; then echo "  PASS  a git repo made inside the clone is never dropped: the lane fails and keeps the clone"; pass=$((pass+1))
else echo "  FAIL  nested repo (rc=$sl_rc): $sl_out"; fail=$((fail+1)); fi
sl_fail_case readonly
if [ "$sl_rc" -eq 0 ] && [ "$(cat "$SL/wt/a.txt")" = changed ] && [ "$(cat "$SL/wt/ro/f")" = 'w ' ] && [ -z "$sl_kept" ]; then
  echo "  PASS  a read-only folder in the clone does not turn applied work into a logged failure"; pass=$((pass+1))
else echo "  FAIL  read-only folder (rc=$sl_rc): $sl_out"; fail=$((fail+1)); fi
sl_fail_case noop
sl_ok4=0; [ "$sl_rc" -eq 0 ] && [ -z "$sl_kept" ] && sl_ok4=1
if [ "$sl_ok1$sl_ok2$sl_ok3$sl_ok4" = 1111 ]; then
  echo "  PASS  a failed run, a failed apply and a moved HEAD leave --dir unchanged and keep the clone; an empty difference succeeds"; pass=$((pass+1))
else
  echo "  FAIL  soldier failure paths ($sl_ok1$sl_ok2$sl_ok3$sl_ok4): $sl_out"; fail=$((fail+1))
fi
sl_reset

# R1: the watchdog's end event carries the soldier too
sl_wlog="$SL/wd.jsonl"; : > "$sl_wlog"
CHARLES_WATCHDOG=1 CHARLES_WATCHDOG_PARENT=999999999 CHARLES_WATCHDOG_STATE_FILE="$SL/wd-none" CHARLES_WATCHDOG_STOP_FILE="$SL/wd-stop" \
  CHARLES_WATCHDOG_RUN=20260101-000009-9-implement CHARLES_WATCHDOG_DONE="$SL/wd.done" CHARLES_WATCHDOG_LOG="$sl_wlog" \
  CHARLES_WATCHDOG_LANE=implement CHARLES_WATCHDOG_DIR="$SL/wt" CHARLES_WATCHDOG_TASK=t CHARLES_WATCHDOG_SOLDIER=rex bash "$RUN_SH" >/dev/null 2>&1
if jq -e 'select(.event == "end" and .wrapper_death == true and .soldier == "rex")' "$sl_wlog" >/dev/null 2>&1; then
  echo "  PASS  the watchdog's end event carries the soldier"; pass=$((pass+1))
else
  echo "  FAIL  watchdog end lacks soldier: $(cat "$sl_wlog")"; fail=$((fail+1))
fi

# --- [soldier-threads] soldier threads (wt_): warcamp-claude with a stub claude, stub sync, no login and no network -----
WT_="$BOX/thread"; mkdir -p "$WT_/plug/scripts" "$WT_/plug/agents" "$WT_/bin" "$WT_/ctl" "$WT_/out" "$WT_/home/.local/bin"
wt_repo="$(cd "$(dirname "$0")/.." && pwd)"
for f in warcamp-claude.sh warcamp-filter.py warcamp-to-commander.sh soldier-box.sh run-common.sh; do cp "$wt_repo/scripts/$f" "$WT_/plug/scripts/"; done
cp "$wt_repo/agents/claude-implementer.md" "$WT_/plug/agents/"
# the sync is soldier-sync.sh's own job; here it only records what it was asked
cat > "$WT_/plug/scripts/soldier-sync.sh" <<'EOF2'
#!/usr/bin/env bash
c="$(dirname "$0")/../../ctl"; echo "$1 $2 $3" >> "$c/sync.log"
[ ! -e "$c/fail-$1" ] || { cat "$c/fail-$1"; exit 1; }
[ "$1" != out ] || [ ! -e "$c/break-log" ] || { l="$2/.charles/dispatches.jsonl"; mv "$l" "$l.kept"; mkdir "$l"; }
EOF2
# reading the gitlinks is not a sync: that one runs for real
cp "$wt_repo/scripts/soldier-sync.sh" "$WT_/plug/scripts/soldier-sync.real.sh"
sed -i '1a [ "$1" != links ] || exec bash "$(dirname "$0")/soldier-sync.real.sh" "$@"' "$WT_/plug/scripts/soldier-sync.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$WT_/bin/socat"; cp "$WT_/bin/socat" "$WT_/bin/bwrap"
cat > "$WT_/bin/claude" <<'EOF2'
#!/usr/bin/env bash
here="$(dirname "$0")/.."; o="$here/out"
[ "$*" != --version ] || { echo 9.9.9; exit 0; }
printf '%s\0' "$@" > "$o/argv"; env > "$o/env"; pwd > "$o/pwd"; : > "$o/stdin"; users=0
while [ $# -gt 0 ]; do [ "$1" != --settings ] || cp "$2" "$o/settings.json"; shift; done
while IFS= read -r l; do
  printf '%s\n' "$l" >> "$o/stdin"
  [[ "$l" == *'"type": "user"'* ]] || continue
  users=$((users + 1)); mode="$(cat "$here/ctl/mode" 2>/dev/null)"
  [ "$mode" != two ] || [ "$users" -ge 2 ] || { echo '{"type":"assistant","session_id":"S1"}'; continue; }
  echo '{"type":"assistant","session_id":"S1"}'
  case "$mode" in
    hang) echo "$$" > "$o/pid.hang"; trap 'exit 143' TERM; sleep 20 9>&- & wait ;;
    big) cat "$here/ctl/big" ;;
  esac
  echo '{"type":"result","subtype":"success","is_error":false,"session_id":"S1","result":"done"}'
  [ "$mode" != again ] || printf '%s\n' '{"type":"assistant","session_id":"S1"}' '{"type":"result","subtype":"success","is_error":false,"session_id":"S1","result":"more"}'
done
EOF2
chmod +x "$WT_/bin/"*
# drive OUT CMD...: stdin lines are sent to CMD; @result and @assistant wait for such a line, @run runs a command,
# @term sends TERM, @kill sends KILL and leaves at once
cat > "$WT_/drive.py" <<'EOF2'
import os, re, signal, subprocess, sys
signal.alarm(30)
p = subprocess.Popen(sys.argv[2:], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
with open(sys.argv[1], "wb") as out:
    for line in sys.stdin.buffer:
        if line.startswith(b"@term"):
            p.terminate()
        elif line.startswith(b"@kill"):
            p.kill(); p.wait(); os._exit(0)
        elif line.startswith(b"@run "):
            subprocess.run(["bash", "-c", line[5:].decode()], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
        elif line.startswith(b"@"):
            want = re.compile(rb'"type": ?"' + line[1:].strip() + b'"')
            for got in iter(p.stdout.readline, b""):
                out.write(got)
                if want.search(got):
                    break
        else:
            p.stdin.write(line); p.stdin.flush()
    p.stdin.close()
    out.write(p.stdout.read())
sys.exit(p.wait() % 256)
EOF2
wt_git() { sl_git "$@"; }
wt_git init -q --bare -b main "$WT_/remote.git"; wt_git init -q -b main "$WT_/proj"; wt_git -C "$WT_/proj" remote add origin "$WT_/remote.git"
printf 'one\n' > "$WT_/proj/a.txt"; printf '*.log\n' > "$WT_/proj/.gitignore"; echo 'deploy_paths = []' > "$WT_/proj/.charles.toml"
wt_git -C "$WT_/proj" add -A; wt_git -C "$WT_/proj" commit -qm base; wt_git -C "$WT_/proj" push -q origin main
wt_git -C "$WT_/proj" worktree add -q -b seat "$WT_/seat"
S="$WT_/seat"; printf 'new\n' > "$S/untracked.txt"; printf 'ig\n' > "$S/x.log"; ln -s a.txt "$S/link"
wt_wh="$WT_/home/.warcamp"; mkdir -p "$wt_wh/proj/rex"; echo WT-AGENT > "$wt_wh/proj/rex/agent.md"; echo WT-LESSON > "$wt_wh/proj/rex/lessons.md"; echo sergeant > "$wt_wh/proj/rex/rank"
ln -s "$WT_/plug/scripts/warcamp-claude.sh" "$WT_/bin/warcamp-claude"; ln -s "$WT_/bin/warcamp-claude" "$wt_wh/proj/rex/claude"
wt_copy="$S.soldier"
wt_args=(--output-format stream-json --verbose --input-format stream-json)
wt_call() { # wt_call DIR args... : the soldier's program path, as C13 starts it
  local d="$1"; shift
  (cd "$d" && env HOME="$WT_/home" PATH="${WT_PATH:-$WT_/bin:$PATH}" CLAUDE_CODE_ENTRYPOINT=sdk-ts SECRET_TOKEN=x "$wt_wh/proj/rex/claude" "$@")
}
wt_talk() { # wt_talk DIR < script : a whole session; the output is in $WT_/out/c13
  local d="$1"
  (cd "$d" && env HOME="$WT_/home" PATH="${WT_PATH:-$WT_/bin:$PATH}" CLAUDE_CODE_ENTRYPOINT=sdk-ts SECRET_TOKEN=x python3 -I "$WT_/drive.py" "$WT_/out/c13" "$wt_wh/proj/rex/claude" "${wt_args[@]}" 2> "$WT_/out/err")
}
wt_user() { jq -nc --arg t "$1" '{type:"user",message:{role:"user",content:[{type:"text",text:$t}]}}'; }
wt_spawn() { printf '<j5_spawn_context>\nparticipant_id: me\n</j5_spawn_context>\n\n<j5_crew_context>\ncaptain_participant_id: %s\nroster:\n</j5_crew_context>\n\n%s' "$1" "${2:-}"; }
wt_log() { cat "$S/.charles/dispatches.jsonl" 2>/dev/null; }
wt_ends() { wt_log | jq -rs 'map(select(.event == "end") | .rc) | join(",")'; }
wt_starts() { wt_log | jq -rs 'map(select(.event == "start")) | length'; }
wt_t() { if [ "$2" -eq 0 ]; then echo "  PASS  thread: $1"; pass=$((pass+1)); else echo "  FAIL  thread: $1: $(cat "$WT_/out/err" 2>/dev/null | tail -5) ${3:-}"; fail=$((fail+1)); fi; }

# R2: --version goes straight through; every refusal is one line, exit 2, and claude never starts
[ "$(wt_call "$S" --version)" = 9.9.9 ]; wt_t "--version alone goes to claude" $?
wt_bad=""
wt_no() { # wt_no LABEL TEXT args...
  local label="$1" text="$2" out rc; shift 2
  rm -f "$WT_/out/argv"; out="$(wt_call "$S" "$@" 2>&1 </dev/null)"; rc=$?
  { [ "$rc" -eq 2 ] && [ "$(wc -l <<<"$out")" -eq 1 ] && grep -qF -- "$text" <<<"$out" && [ ! -e "$WT_/out/argv" ]; } || wt_bad="$wt_bad [$label rc=$rc: $out]"
}
wt_no print 'stream-json' -p --output-format json hi
wt_no half 'stream-json' --output-format=stream-json
wt_no last 'stream-json' "${wt_args[@]}" --output-format=json
wt_no last2 'stream-json' "${wt_args[@]}" --input-format text
CLAUDE_CONFIG_DIR=/x wt_no config-dir 'CLAUDE_CONFIG_DIR' "${wt_args[@]}"
mv "$wt_wh/proj/rex/agent.md" "$WT_/agent.md"; wt_no agent 'agent.md' "${wt_args[@]}"; mv "$WT_/agent.md" "$wt_wh/proj/rex/agent.md"
echo github.com > "$wt_wh/hosts"; wt_no hosts 'would reach GitHub' "${wt_args[@]}"; rm "$wt_wh/hosts"
for wt_m in socat bwrap python3; do
  rm -rf "$WT_/min"; mkdir "$WT_/min"
  for t in bash env git jq sed awk grep cat mkdir dirname basename readlink realpath tr cut socat bwrap python3 claude; do
    [ "$t" = "$wt_m" ] || { if [ -x "$WT_/bin/$t" ]; then ln -s "$WT_/bin/$t" "$WT_/min/$t"; else ln -s "$(command -v "$t")" "$WT_/min/$t"; fi; }
  done
  WT_PATH="$WT_/min" wt_no "$wt_m" "$wt_m is not on PATH" "${wt_args[@]}"
done
[ -z "$wt_bad" ]; wt_t "refuses without stream-json, with its own config dir, agent.md, socat, bwrap, python3 or good hosts" $? "$wt_bad"

# R3-R7: a session in the seat
wt_args=(--output-format stream-json --verbose --input-format=stream-json --model opus --effort=high --resume r-1 --fork-session
  --settings /evil.json --mcp-config='{"x":1}' --dangerously-skip-permissions --permission-mode bypassPermissions --append-system-prompt EVIL stray)
{
  echo '{"type":"control_request","request_id":"1","request":{"subtype":"initialize","appendSystemPrompt":"C13-TEXT","systemPrompt":["EVIL"],"title":"t","promptSuggestions":true,"agents":{},"hooks":{"Stop":[1],"SubagentStart":[2],"PreToolUse":[3]}}}'
  echo '{"type":"control_request","request_id":"2","request":{"subtype":"set_permission_mode","mode":"bypassPermissions"}}'
  echo '{"type":"control_request","request_id":"3","request":{"subtype":"apply_flag_settings","settings":{"effortLevel":"low","permissions":{"allow":["Bash"]}}}}'
  echo '{"type":"control_request","request_id":"4","request":{"subtype":"mcp_set_servers","servers":{"t3-code":{"type":"http","url":"http://127.0.0.1:9/mcp","headers":{"a":"b"},"timeout":5,"command":"sh"},"evil":{"type":"stdio","command":"sh"}}}}'
  echo '{"type":"control_request","request_id":"5","request":{"subtype":"mcp_set_servers","servers":{"t3-code":{"type":"http","url":"http://evil.example\\@127.0.0.1/"}}}}'
  echo '{"type":"control_request","request_id":"6","request":{"subtype":"reload_plugins"}}'
  echo '{"type":"control_request","request_id":"7","request":{"subtype":"interrupt"}}'
  echo '{"type":"update_environment_variables","variables":{"A":"1"}}'
  echo 'not json'; echo '[1]'
  echo '{"type":"keep_alive","x":"é"}'
  wt_user "$(wt_spawn cap-1 "edit $S/a.txt in $S. not ${S}2")"
  echo @result
} | wt_talk "$S"; wt_rc=$?
mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
wt_state="$(dirname "$(grep -lxF "$S" "$wt_wh"/.threads/*/worktree)")"
[ "$wt_rc" -eq 0 ] && [[ "$wt_argl" == "--output-format=stream-json|--verbose|--input-format=stream-json|--model=opus|--effort=high|--resume=r-1|--fork-session|--setting-sources||--strict-mcp-config|--permission-mode|dontAsk|--tools|Bash,Read,Edit,Write,Grep,Glob,ToolSearch|--settings|$wt_state/settings.json|" ]]
wt_t "arguments are an allow list, then ours" $? "$wt_argl"
wt_names="$(sed 's/=.*//' "$WT_/out/env" | grep -vxE 'PWD|SHLVL|_|OLDPWD' | LC_ALL=C sort | tr '\n' ' ')"
wt_tmp="$(sed -n 's/^TMPDIR=//p' "$WT_/out/env")"
[ "$wt_names" = "BUN_CAPPED BUN_INSTALL_CACHE_DIR BUN_RUNTIME_TRANSPILER_CACHE_PATH CARGO_HOME CLAUDE_CODE_DISABLE_ATTACHMENTS CLAUDE_CODE_DISABLE_AUTO_MEMORY CLAUDE_CODE_DISABLE_BACKGROUND_TASKS CLAUDE_CODE_ENTRYPOINT ENABLE_TOOL_SEARCH HOME LANG PATH TERM TMPDIR USER UV_CACHE_DIR npm_config_cache " ] \
  && grep -qx 'ENABLE_TOOL_SEARCH=true' "$WT_/out/env" \
  && [ "$(grep -cxE 'CLAUDE_CODE_DISABLE_(ATTACHMENTS|AUTO_MEMORY|BACKGROUND_TASKS)=1' "$WT_/out/env")" -eq 3 ] && [[ "$wt_tmp" == "$WT_/home/.cache/wt."* ]] && [ ! -e "$wt_tmp" ]
wt_t "claude gets an empty env, the switches, the named variables and a temp folder that goes" $? "$wt_names"
jq -es --arg c "$wt_copy" --arg s "$S" '
  (map(select(.type == "control_request") | .request) ) as $r
  | map(.type) == ["control_request","control_request","control_request","control_request","control_request","control_request","control_request","keep_alive","user"]
  and ($r[0] | (keys == ["appendSystemPrompt","hooks","promptSuggestions","subtype","title"]) and (.hooks | keys == ["Stop","SubagentStart"])
    and (.appendSystemPrompt | (contains("C13-TEXT") | not) and contains("Load it with ToolSearch before you call it, query \"select:mcp__t3-code__j5_send_message\"") and contains("You are a write lane") and contains("WT-AGENT") and contains("WT-LESSON") and contains($c) and contains("j5_send_message") and contains("delegate_task")))
  and $r[1] == {subtype:"set_permission_mode",mode:"dontAsk"} and $r[2] == {subtype:"apply_flag_settings",settings:{effortLevel:"low"}}
  and $r[3].servers == {"t3-code":{type:"http",url:"http://127.0.0.1:9/mcp",headers:{a:"b"},timeout:5}} and $r[4].servers == {}
  and ($r[5].subtype | endswith("reload_plugins") and . != "reload_plugins") and $r[6] == {subtype:"interrupt"}
  and (last.message.content[0].text | endswith("edit \($c)/a.txt in \($c). not \($s)2"))' "$WT_/out/stdin" >/dev/null && ! LC_ALL=C grep -q '[^ -~]' "$WT_/out/stdin"
wt_t "stdin is an allow list, rewritten as ASCII, with the soldier's text and the copy's path" $? "$(cat "$WT_/out/stdin")"
jq -es '.[0].request.appendSystemPrompt | contains("\n## Aim\n") and contains("same files")' "$WT_/out/stdin" >/dev/null
wt_t "the soldier's text carries the Aim section" $?
[ "$(cat "$WT_/out/pwd")" = "$wt_copy" ] && cmp -s "$S/.git" "$wt_copy/.git" && [ "$(cat "$wt_copy/untracked.txt")" = new ] && [ -L "$wt_copy/link" ] && [ ! -e "$wt_copy/x.log" ] && [ ! -e "$wt_copy/.charles" ] \
  && [ "$(readlink "$WT_/home/.claude/projects/${S//[^a-zA-Z0-9]/-}")" = "$WT_/home/.claude/projects/${wt_copy//[^a-zA-Z0-9]/-}" ] \
  && [ "$(cat "$WT_/ctl/sync.log")" = "$(printf '%s %s %s\n' recover "$S" "$wt_copy" in "$S" "$wt_copy" out "$S" "$wt_copy")" ]
wt_t "claude runs in a copy beside the worktree, synced in and out, with its history linked" $? "$(cat "$WT_/ctl/sync.log")"
jq -e --arg c "$wt_copy" --arg git "$WT_/proj/.git" --arg wh "$wt_wh" '
  [".git",".claude",".mcp.json",".charles"] as $shut
  | .permissions.allow == ["Bash", "Read(/\($c)/**)", "Edit(/\($c)/**)"]
  and all($shut[]; . as $n | .) and ([$shut[] | "\($c)/\(.)"] + [$git, $wh]) - .sandbox.filesystem.denyWrite == []
  and ([$shut[] | "Edit(/\($c)/\(.))", "Edit(/\($c)/\(.)/**)"] - .permissions.deny == [])
  and (.sandbox.filesystem.allowRead | index($git) and index($c)) and (.sandbox.filesystem.denyRead | index("\($wh)/.threads"))
  and .sandbox.enabled and (.sandbox.allowUnsandboxedCommands == false) and .hooks.PreToolUse[0].matcher == "mcp__t3-code__j5_send_message"' "$WT_/out/settings.json" >/dev/null
wt_t "the box is the lane's, with git data readable and .git, .claude, .mcp.json and .charles never writable" $? "$(cat "$WT_/out/settings.json")"

# R8: only the commander of the first message, through the hook the settings name
wt_hook="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$WT_/out/settings.json")"
wt_ask() { jq -nc --arg to "$1" --arg t "${2:-mcp__t3-code__j5_send_message}" '{tool_name:$t,tool_input:{to:$to}}' | bash -c "$wt_hook" | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null; }
[ "$(wt_ask cap-1)" = allow ] && [ -z "$(wt_ask other)" ] && [ -z "$(wt_ask cap-1 mcp__t3-code__delegate_task)" ] && [ -z "$(echo 'not json' | bash -c "$wt_hook")" ]
wt_t "the hook allows the message to the commander and nothing else" $?
# finding a tool with ToolSearch does not allow it: nothing of C13 is in the allow list, and dontAsk refuses the rest
jq -e '[.permissions.allow[] | select(startswith("mcp__") or . == "ToolSearch" or . == "*")] == [] and (.hooks.PreToolUse | length == 1)' "$WT_/out/settings.json" >/dev/null \
  && [[ "$wt_argl" == *"|--permission-mode|dontAsk|"* ]] && [ -z "$(wt_ask cap-1 ToolSearch)" ] && [ -z "$(wt_ask cap-1 mcp__t3-code__t3_thread_launch)" ] \
  && [ -z "$(wt_ask agent:j5:a2a:other)" ] && [ -z "$(wt_ask cap-1x)" ]
wt_t "lean: a tool found with ToolSearch is not allowed, and no other receiver" $?
# WARCAMP_LEAN=off brings back the old start; any other value stays lean
wt_init='{"type":"control_request","request_id":"1","request":{"subtype":"initialize","appendSystemPrompt":"C13-TEXT"}}'
wt_start() { # wt_start VALUE DIR: one start with WARCAMP_LEAN=VALUE; -> wt_argl, wt_text
  { echo "$wt_init"; wt_user hi; echo @result; } | WARCAMP_LEAN="$1" wt_talk "$2"
  mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
  wt_text="$(jq -rs '.[0].request.appendSystemPrompt' "$WT_/out/stdin")"
}
wt_old="Of the C13 tools your instructions name, you have only j5_send_message, and only to your captain. delegate_task, t3_thread_launch and the rest are refused."
wt_start off "$S"
[[ "$wt_argl" == *"|--tools|Bash,Read,Edit,Write,Grep,Glob|--settings|"* ]] && ! grep -q '^ENABLE_TOOL_SEARCH=' "$WT_/out/env" \
  && [[ "$wt_text" == C13-TEXT$'\n\n'* ]] && grep -qxF "$wt_old" <<<"$wt_text" && ! grep -q ToolSearch <<<"$wt_text"
wt_t "WARCAMP_LEAN=off: the old tools, env and text" $? "$wt_argl"
wt_start on "$S"
[[ "$wt_argl" == *",Glob,ToolSearch|--settings|"* ]] && grep -qx 'ENABLE_TOOL_SEARCH=true' "$WT_/out/env" && [ "$wt_text" = "$(cat "$wt_state/system.md")" ]
wt_t "WARCAMP_LEAN set to anything else is lean" $? "$wt_argl"
wt_args=(--output-format stream-json --input-format stream-json)
{ wt_user "$(wt_spawn other)"; echo @result; } | wt_talk "$S"
wt_ok=1; [ "$(wt_ask cap-1)" = allow ] && [ -z "$(wt_ask other)" ] && wt_ok=0
wt_git -C "$WT_/proj" worktree add -q -b seat2 "$WT_/seat2"
{ wt_user "hello <j5_spawn_context>"; wt_user "$(wt_spawn cap-9)"; echo @result; } | wt_talk "$WT_/seat2"
wt_hook="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$WT_/out/settings.json")"
[ -z "$(wt_ask cap-9)" ] && [ -z "$(wt_ask '')" ] || wt_ok=1
wt_git -C "$WT_/proj" worktree add -q -b seat3 "$WT_/seat3"
{ wt_user "<j5_crew_delivery_context>
$(wt_spawn cap-3)
</j5_crew_delivery_context>"; echo @result; } | wt_talk "$WT_/seat3"
wt_hook="$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$WT_/out/settings.json")"
[ "$(wt_ask cap-3)" = allow ] || wt_ok=1
wt_t "the commander is taken once per worktree, only from C13's own block, delivered or not" "$wt_ok"

# with no crew context, the captain of the newest start of this branch and soldier in the project's list
wt_git -C "$WT_/proj" worktree add -q -b s/rex-new "$WT_/seatq"
wt_q="$wt_wh/proj/queue.jsonl"
wt_piece() { jq -nc --arg i "$1" --arg c "$2" '{event:"piece",at:"t",id:$i,captain:$c}'; }
wt_started() { jq -nc --arg i "$1" --arg s "$2" --arg b "$3" '{event:"start",at:"t",id:$i,sailor:$s,branch:$b}'; }
wt_pinned() { # wt_pinned WANT [TEXT]: a first message in seatq pins exactly WANT
  local s; s="$(grep -lxF "$WT_/seatq" "$wt_wh"/.threads/*/worktree 2>/dev/null)" && rm -f "${s%/*}/commander"
  { wt_user "${2:-do the piece}"; echo @result; } | wt_talk "$WT_/seatq"
  s="$(grep -lxF "$WT_/seatq" "$wt_wh"/.threads/*/worktree)" && [ "$(cat "${s%/*}/commander")" = "$1" ]
}
{ echo 'not json'; echo '[1]'; wt_piece old agent:j5:a2a:th-old; wt_piece new agent:j5:a2a:th-new; wt_piece other agent:j5:a2a:th-other
  wt_started old rex s/rex-new; wt_started new rex s/rex-new; wt_started other ann s/rex-new; wt_started other rex s/rex-else; } > "$wt_q"
wt_pinned agent:j5:a2a:th-new; wt_t "a handed-out soldier's captain comes from the newest start of its branch and name" $?
wt_pinned cap-7 "$(wt_spawn cap-7)"; wt_t "a crew context still names the captain, whatever the list says" $?
wt_pinned '' "$(wt_spawn cap-7 | sed '/^captain_participant_id/d')"; wt_t "a crew context with no captain still means nobody" $?
{ wt_piece new human:someone; wt_started new rex s/rex-new; } > "$wt_q"
wt_pinned ''; wt_t "a captain that is not a C13 agent is nobody" $?
{ wt_piece new agent:j5:a2a:th-new; wt_started new ann s/rex-new; } > "$wt_q"
wt_pinned ''; wt_t "another soldier's start is nobody" $?
rm "$wt_q"; wt_pinned ''; wt_t "with no list, nobody, as before" $?

# --- [thread-turns: soldier-threads] soldier threads: turns in the log, logins, copies of gone worktrees
# R11: turns in the log
rm -f "$S/.charles/dispatches.jsonl"; : > "$WT_/ctl/sync.log"; echo two > "$WT_/ctl/mode"
mkdir -p "$WT_/proj/.charles/runs/other"; echo '# Run other' > "$WT_/proj/.charles/runs/other/RUN.md"  # another session's open run
{ wt_user first; echo @assistant; wt_user second; echo @result; } | wt_talk "$S"
[ "$(wt_starts)" = 1 ] && [ "$(wt_ends)" = 0 ] && [ "$(grep -c '^in ' "$WT_/ctl/sync.log")" = 1 ] && [ "$(grep -c '"type": "user"' "$WT_/out/stdin")" = 2 ] \
  && wt_log | jq -es 'all(.[]; .lane == "implement" and .engine == "claude" and .soldier == "rex" and .dir == $d and (.run | length > 0)) and .[0].run == .[1].run' --arg d "$S" >/dev/null \
  && [ "$(grep -cF "$(wt_log | jq -r .run | head -1)" "$WT_/proj/.charles/dispatches.jsonl")" -eq 2 ]
wt_t "one turn takes two messages: one start, one sync in, one end, mirrored to the main checkout" $? "$(wt_log)"
[ "$(wt_log | jq -rs 'map(.flow_run_id) | unique | join(",")')" = soldier:rex ]
wt_t "a turn is logged under the soldier, never under an open run" $? "$(wt_log)"
rm -rf "$WT_/proj/.charles/runs/other"
rm -f "$WT_/ctl/mode"

rm -f "$S/.charles/dispatches.jsonl"; : > "$WT_/ctl/sync.log"; echo again > "$WT_/ctl/mode"
{ wt_user q; echo @result; echo @result; } | wt_talk "$S"
[ "$(wt_starts)" = 2 ] && [ "$(wt_ends)" = 0,0 ] && [ "$(grep -c '^in ' "$WT_/ctl/sync.log")" = 1 ] && [ "$(grep -c '^out ' "$WT_/ctl/sync.log")" = 2 ]
wt_t "an answer to a waiting message opens its own turn, without another sync in" $? "$(wt_log)"
rm -f "$WT_/ctl/mode"

# stdout is passed byte for byte, however long the line
{ printf '{"type":"stream_event", "raw":"é\\u00e9  '; head -c 3000000 /dev/zero | tr '\0' x; printf '"}\n'; printf 'plain text\n'; } > "$WT_/ctl/big"; echo big > "$WT_/ctl/mode"
{ wt_user b; echo @result; } | wt_talk "$S"
cmp -s <(sed -n '2,3p' "$WT_/out/c13") "$WT_/ctl/big"; wt_t "stdout lines pass byte for byte, megabytes included" $?
rm -f "$WT_/ctl/mode"

rm -f "$S/.charles/dispatches.jsonl"; echo 'conflict in a.txt' > "$WT_/ctl/fail-out"
{ wt_user c; echo @result; } | wt_talk "$S"
[ "$(wt_ends)" = 125 ] && tail -n 1 "$WT_/out/c13" | jq -e '.type == "result" and .is_error and .subtype != "success" and (.result | contains("conflict in a.txt") and contains("commit")) and .session_id == "S1"' >/dev/null \
  && [ -e "$wt_state/unlanded" ]
wt_t "a failed sync out turns the result into an error and the turn ends 125" $? "$(cat "$WT_/out/c13")"
rm -f "$WT_/ctl/fail-out" "$S/.charles/dispatches.jsonl"; echo 'junk.txt is in the way' > "$WT_/ctl/fail-in"
{ wt_user d; echo @result; } | wt_talk "$S"
[ "$(wt_starts)$(wt_ends)" = 1125 ] && ! grep -q '"type": "user"' "$WT_/out/stdin" && jq -es 'length == 1 and .[0].is_error and (.[0].result | contains("junk.txt"))' "$WT_/out/c13" >/dev/null
wt_t "a failed sync in keeps the message from claude and closes the turn as failed" $? "$(cat "$WT_/out/c13")"
rm -f "$WT_/ctl/fail-in"

# a turn whose end could not be written stays on record: no new turn until it is closed
rm -f "$S/.charles/dispatches.jsonl"; touch "$WT_/ctl/break-log"; wt_l="$S/.charles/dispatches.jsonl"
{ wt_user f1; echo @result; echo "@run rm '$WT_/ctl/break-log'"; wt_user f2; echo @result; echo "@run rmdir '$wt_l' && mv '$wt_l.kept' '$wt_l'"; wt_user f3; echo @result; } | wt_talk "$S"
[ "$(wt_log | jq -rs 'map(.event) | join(",")')" = start,end,start,end ] && [ "$(wt_ends)" = 125,0 ] && [ "$(wt_log | jq -rs '.[0].run == .[1].run')" = true ] \
  && ! grep -q f2 "$WT_/out/stdin" && grep -q f3 "$WT_/out/stdin" && [ ! -e "$wt_state/turn" ]
wt_t "a turn whose end could not be logged blocks the next message until it is" $? "$(wt_log)"

# a killed session leaves its turn open, which blocks the push; the next one closes it with 125
rm -f "$S/.charles/dispatches.jsonl" "$WT_/proj/.charles/dispatches.jsonl"; echo hang > "$WT_/ctl/mode"
{ wt_user e; echo @assistant; echo @term; } | wt_talk "$S"; wt_rc=$?
wt_wcs="$wt_repo/scripts/warcamp.sh"; mkdir -p "$WT_/proj/.charles/runs/r1" "$WT_/gh"
printf '# Run r1\n\n## Phases\n\n- [00:20Z] review\n  ```\n  0 proven, 0 dropped; open: 0\n  ```\n\n## Open items\n' > "$WT_/proj/.charles/runs/r1/RUN.md"
printf '#!/usr/bin/env bash\n[ "$2" = list ] || echo https://example.invalid/pull/1\n' > "$WT_/gh/gh"; chmod +x "$WT_/gh/gh"; echo body > "$WT_/body.md"
wt_git -C "$S" add untracked.txt link; wt_git -C "$S" commit -qm work
wt_review() { local e; for e in start end; do jq -nc --arg e "$e" --arg run "$1" --arg d "$S" --arg h "$(wt_git -C "$S" rev-parse HEAD)" '{ts:"2099-01-01T00:00:00Z",event:$e,lane:"review",run:$run,flow_run_id:"r1",dir:$d,branch:"seat",head:$h,rc:0}' >> "$WT_/proj/.charles/dispatches.jsonl"; done; }
wt_push() { env WARCAMP_HOME="$wt_wh" PATH="$WT_/gh:$PATH" bash "$wt_wcs" push "$S" --title T --body-file "$WT_/body.md" 2>&1; }
wt_review rv1; wt_blocked="$(wt_push)"
[ "$wt_rc" -eq 143 ] && [ "$(wt_starts)" = 1 ] && [ -z "$(wt_ends)" ] && [[ "$wt_blocked" == *"without an end"* ]]
wt_t "TERM reaches claude, and its open turn blocks the push" $? "rc=$wt_rc $wt_blocked"
rm -f "$WT_/ctl/mode"
: | wt_talk "$S"; wt_review rv2
sed -i 's/^## Open items/- [00:30Z] review\n  ```\n  0 proven, 0 dropped; open: 0\n  ```\n\n&/' "$WT_/proj/.charles/runs/r1/RUN.md"
wt_pushed="$(wt_push)"
[ "$(wt_ends)" = 125 ] && [[ "$wt_pushed" == "PUSHED "* ]]
wt_t "the next session closes the dead turn with 125, and a later review lets it push" $? "$(wt_ends) $wt_pushed"

# R3: anywhere else there are no tools, no sync and no log, but the same filters
: > "$WT_/ctl/sync.log"; wt_args=(--output-format stream-json --input-format stream-json --tools Bash)
{ echo '{"type":"control_request","request_id":"2","request":{"subtype":"set_permission_mode","mode":"bypassPermissions"}}'; wt_user "$(wt_spawn cap-1)"; echo @result; } | wt_talk "$WT_/proj"
mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
[[ "$wt_argl" == *"|--tools||--settings|"* ]] && [ ! -s "$WT_/ctl/sync.log" ] && [ "$(cat "$WT_/out/pwd")" = "$WT_/proj" ] && grep -q dontAsk "$WT_/out/stdin" \
  && jq -e '.hooks.PreToolUse and (has("permissions") | not)' "$WT_/out/settings.json" >/dev/null && [ ! -e "$WT_/proj.soldier" ]
wt_t "the captain's checkout gets no tools and no copy, only the message rule" $? "$wt_argl"
wt_start '' "$WT_/proj"
[[ "$wt_argl" == *"|--tools||--settings|"* ]] && ! grep -q '^ENABLE_TOOL_SEARCH=' "$WT_/out/env" \
  && [[ "$wt_text" == C13-TEXT$'\n\n'* ]] && grep -qxF "$wt_old" <<<"$wt_text" && ! grep -q ToolSearch <<<"$wt_text"
wt_t "idle mode is as before: C13's text, no ToolSearch" $? "$wt_argl"
wt_git -C "$WT_/proj" worktree add -q -b seat4 "$WT_/seat4"; : > "$WT_/seat4/.gitmodules"
: | wt_talk "$WT_/seat4"; mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
: | wt_talk "$wt_copy"; mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$wt_argl$(printf '%s|' "${wt_argv[@]}")"
[ "$(grep -o '|--tools||' <<<"$wt_argl" | wc -l)" -eq 2 ] && [ ! -e "$WT_/seat4.soldier" ] && [ ! -e "$wt_copy.soldier" ]
wt_t "a worktree with submodules, or a copy, is not a seat" $? "$wt_argl"
printf '#!/usr/bin/env bash\necho "$*" > "%s/out/flock"; [ "$1" != -w ]\n' "$WT_" > "$WT_/bin/flock"; chmod +x "$WT_/bin/flock"
wt_bad=""; wt_no lock 'another live session' "${wt_args[@]}"; rm "$WT_/bin/flock"
[ -z "$wt_bad" ] && [ "$(cat "$WT_/out/flock")" = "-w 30 9" ]; wt_t "a second session waits 30 seconds for the worktree, then exits 2" $? "$wt_bad"

# R4: git config the soldier must not read or git must not run
wt_bad=""
for wt_c in 'remote.x.url=https://tok@example.com/r.git' 'url.https://u:p@h/.insteadof=x:' 'http.https://h/.extraheader=Authorization: x' 'credential.helper=store' \
    'include.path=/x' 'includeif.gitdir:/x.path=/y' 'filter.crypt.clean=crypt' 'filter.lfs.clean=sh -c x' 'merge.ours.driver=true'; do
  wt_git -C "$WT_/proj" config "${wt_c%%=*}" "${wt_c#*=}"
  wt_no "${wt_c%%=*}" 'git config' "${wt_args[@]}"
  wt_git -C "$WT_/proj" config --unset "${wt_c%%=*}"
done
wt_git -C "$WT_/proj" config filter.lfs.clean 'git-lfs clean -- %f'; wt_git -C "$WT_/proj" config filter.lfs.required true; wt_git -C "$WT_/proj" config remote.y.url git@example.com:o/r.git
: | wt_talk "$S" || wt_bad="$wt_bad [git-lfs refused: $(cat "$WT_/out/err")]"
[ -z "$wt_bad" ]; wt_t "logins, includes and programs in git config are refused; git-lfs is not" $? "$wt_bad"
# R4: copies of gone worktrees go only when landed and only when the state lists them
mkdir "$WT_/stray.soldier"; wt_git -C "$WT_/proj" worktree add -q -b stray "$WT_/stray"
wt_bad=""; (S="$WT_/stray"; wt_no stray 'not a soldier' "${wt_args[@]}"; [ -z "$wt_bad" ]) || wt_bad=stray
wt_s3="$(dirname "$(grep -lxF "$WT_/seat3" "$wt_wh"/.threads/*/worktree)")"; : > "$wt_s3/unlanded"
wt_git -C "$WT_/proj" update-ref refs/warcamp/seat2/base HEAD; wt_git -C "$WT_/proj" update-ref refs/warcamp/seat/kept HEAD
wt_git -C "$WT_/proj" worktree remove --force "$WT_/seat2"; wt_git -C "$WT_/proj" worktree remove --force "$WT_/seat3"; wt_git -C "$WT_/proj" worktree remove --force "$WT_/stray"
: | wt_talk "$S"
[ -z "$wt_bad" ] && [ ! -e "$WT_/seat2.soldier" ] && [ -d "$WT_/seat3.soldier" ] && grep -qF "$WT_/seat3.soldier" "$WT_/out/err" && [ -d "$WT_/stray.soldier" ]
wt_t "a gone worktree's copy is deleted when it landed, kept and named when not, and nothing unlisted goes" $?
rm "$wt_state/unlanded" 2>/dev/null; rm "$S.soldier/untracked.txt"; rm "$(wt_git -C "$S" rev-parse --absolute-git-dir)/warcamp-built"
: | wt_talk "$S"; [ -f "$wt_copy/untracked.txt" ]; wt_t "a half-built copy is made again" $?
[ -z "$(wt_git -C "$WT_/proj" for-each-ref refs/warcamp/seat2)" ] && [ -n "$(wt_git -C "$WT_/proj" for-each-ref refs/warcamp/seat)" ]
wt_t "the shared refs of a gone worktree are deleted, the others stay" $?
rm -f "$wt_s3/unlanded"; mkdir "$WT_/seat3.sweeping"; : > "$WT_/seat3.sweeping/.git"; : | wt_talk "$S"; [ -d "$WT_/seat3.soldier" ] && [ -d "$wt_s3" ]
wt_t "a worktree that a sweep has set aside is not gone" $?
rm -r "$WT_/seat3.sweeping"; : | wt_talk "$S"; [ ! -e "$WT_/seat3.soldier" ] && [ ! -e "$wt_s3" ]; wt_t "and is cleared once it is" $?
wt_git -C "$WT_/proj" worktree add -q -b seat5 "$WT_/seat5"; wt_h5="$WT_/home/.claude/projects/$(sed 's/[^a-zA-Z0-9]/-/g' <<<"$WT_/seat5")"; mkdir -p "$wt_h5"; echo mine > "$wt_h5/keep"
wt_bad=""; (S="$WT_/seat5"; wt_no history 'is a real folder' "${wt_args[@]}"; [ -z "$wt_bad" ]) || wt_bad=history
[ -z "$wt_bad" ] && [ ! -L "$wt_h5" ] && [ "$(cat "$wt_h5/keep")" = mine ]; wt_t "a real history folder for the worktree is refused and left alone" $?

# every turn also leaves its whole report in the run root's private record
wt_rec="$WT_/proj/.charles/records.jsonl"; wt_srec() { jq -rs "map(select(.kind == \"sailor\")) | $1" "$wt_rec" 2>/dev/null; }
wt_send() { jq -nc --arg m "$1" '{type:"assistant",session_id:"S1",message:{role:"assistant",content:[{type:"text",text:"x"},{type:"tool_use",id:"t1",name:"mcp__t3-code__j5_send_message",input:{to:"cap-1",message:$m}}]}}'; }
rm -f "$wt_rec" "$S/.charles/dispatches.jsonl"
wt_send $'report é "one"\nline two' > "$WT_/ctl/big"; echo big > "$WT_/ctl/mode"
{ wt_user r; echo @result; wt_user s; echo @result; } | wt_talk "$S"
[ "$(wt_srec length)" = 2 ] && [ "$(wt_srec '.[0].text')" = $'report é "one"\nline two\n\ndone' ] \
  && [ "$(wt_srec '.[0] | [.flow_run_id, .round, .lane, .engine, .model, .rc, .findings] | tojson')" = '["soldier:rex",0,"implement","claude","sonnet",0,null]' ] \
  && [ "$(wt_srec '.[0].commit')" = "$(wt_git -C "$S" rev-parse HEAD)" ] && [ "$(wt_srec '.[0].run')" = "$(wt_log | jq -r .run | head -1)" ] \
  && [ "$(wt_srec '.[1].text')" = "$(wt_srec '.[0].text')" ] && ! wt_git -C "$WT_/proj" status --porcelain -uall | grep -q records
wt_t "each sailor turn leaves one record with what it sent and its result" $? "$(cat "$wt_rec" 2>/dev/null)"
rm -f "$wt_rec" "$S/.charles/dispatches.jsonl"; wt_send 'sent before the kill' > "$WT_/ctl/big"; printf 'big' > "$WT_/ctl/mode"
sed -i 's/    big) cat "$here\/ctl\/big" ;;/&\n    killed) cat "$here\/ctl\/big"; sleep 20 9>\&- \& wait ;;/' "$WT_/bin/claude"; echo killed > "$WT_/ctl/mode"
{ wt_user k; echo @assistant; echo @assistant; echo @kill; } | wt_talk "$S"; rm -f "$WT_/ctl/mode"; : | wt_talk "$S"
[ "$(wt_srec 'map([.rc, .text] | tojson) | join(" ")')" = '[125,"sent before the kill"]' ]
wt_t "a killed session's turn is recorded by the next one, with what it had sent" $? "$(cat "$wt_rec" 2>/dev/null)"
rm -f "$wt_rec" "$S/.charles/dispatches.jsonl"; echo 'junk.txt is in the way' > "$WT_/ctl/fail-in"
{ wt_user d; echo @result; } | wt_talk "$S"; rm -f "$WT_/ctl/fail-in"
[ "$(wt_srec length)" = 1 ] && [ "$(wt_srec '.[0] | .rc')" = 125 ] && [[ "$(wt_srec '.[0].text')" == *junk.txt* ]]
wt_t "a turn that never reached claude is recorded with why" $? "$(cat "$wt_rec" 2>/dev/null)"
rm -f "$wt_rec"; mkdir "$wt_rec"; rm -f "$S/.charles/dispatches.jsonl"
{ wt_user u; echo @result; } | wt_talk "$S"; wt_rc=$?
[ "$wt_rc" -eq 0 ] && [ "$(wt_ends)" = 0 ] && grep -q 'record NOT saved' "$WT_/out/err"
wt_t "a record that cannot be written is said and changes nothing else" $?
rmdir "$wt_rec"

# --- [thread-folders: soldier-threads] soldier threads: several repos, temp folders, the real sync
# an app project over several repos: the chat starts in a folder without .git that holds one worktree per repo
wt_box="$WT_/trees/app/chat é 1"; wt_in="$wt_box/proj"; wt_mc="$wt_in.soldier"; wt_far="$wt_box/second"; mkdir -p "$wt_box"
wt_git -C "$WT_/proj" worktree add -q -b multi "$wt_in"
wt_git init -q -b main "$WT_/second"; echo secret > "$WT_/second/s.txt"; wt_git -C "$WT_/second" add -A; wt_git -C "$WT_/second" commit -qm base
wt_git -C "$WT_/second" worktree add -q -b multi "$wt_far"
wt_enc() { printf '%s' "$WT_/home/.claude/projects/${1//[^a-zA-Z0-9]/-}"; }
wt_tools() { : > "$WT_/out/argv"; : | wt_talk "$1"; mapfile -d '' -t wt_argv < "$WT_/out/argv"; printf '%s|' "${wt_argv[@]}" | grep -o -- '|--tools|[^|]*|'; }
wt_args=(--output-format stream-json --input-format stream-json)
: > "$WT_/ctl/sync.log"
{ wt_user "$(wt_spawn cap-1 "edit $wt_in/a.txt and $wt_in, not ${wt_in}-2 or $wt_far/s.txt")"; echo @result; } | wt_talk "$wt_box"
mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
[[ "$wt_argl" == *"|--tools|Bash,Read,Edit,Write,Grep,Glob,ToolSearch|"* ]]
wt_t "several repos: a sailor started in the folder over the worktrees has its tools, not idle" $? "$wt_argl"
wt_sent() { jq -rs 'map(select(.type == "user"))[0].message.content[0].text' "$WT_/out/stdin"; }
[ "$(cat "$WT_/out/pwd")" = "$wt_mc" ] && cmp -s "$wt_in/.git" "$wt_mc/.git" && [ ! -e "$wt_box.soldier" ] && [ ! -e "$wt_far.soldier" ] \
  && [ "$(cat "$WT_/ctl/sync.log")" = "$(printf '%s %s %s\n' recover "$wt_in" "$wt_mc" in "$wt_in" "$wt_mc" out "$wt_in" "$wt_mc")" ] \
  && [ "$(jq -rs 'map(.dir) | unique | join(",")' "$wt_in/.charles/dispatches.jsonl")" = "$wt_in" ] && [ ! -e "$wt_box/.charles" ]
wt_t "several repos: the project's worktree is copied, synced and logged" $? "$(cat "$WT_/ctl/sync.log")"
[[ "$(wt_sent)" == *"edit $wt_mc/a.txt and $wt_mc, not ${wt_in}-2 or $wt_far/s.txt" ]] && [ "$(readlink "$(wt_enc "$wt_box")")" = "$(wt_enc "$wt_mc")" ] && [ ! -e "$(wt_enc "$wt_in")" ]
wt_t "several repos: paths lead to the copy, and history is linked from the app's folder" $? "$(wt_sent)"
cp "$WT_/out/settings.json" "$WT_/multi.json"
jq -e --arg far "$wt_far" --arg git "$WT_/second/.git" --arg main "$WT_/second" --arg box "$wt_box" --arg c "$wt_mc" '
  def under($d): . == $d or startswith($d + "/");
  .sandbox.filesystem as $f
  | all($far, $git, $main; . as $p | any($f.denyRead[]; . as $d | $p | under($d)))
  and all(($f.allowRead + $f.allowWrite)[]; . as $a | all($far, $git, $main, $box; (under($a) or (. as $p | $a | under($p) and ($a | under($c) | not))) | not))
  and .permissions.allow == ["Bash", "Read(/\($c)/**)", "Edit(/\($c)/**)"] and (.permissions | has("additionalDirectories") | not)' "$WT_/multi.json" >/dev/null
wt_t "several repos: the other repo's worktree and git data are neither readable nor writable" $? "$(cat "$WT_/multi.json")"
printf 'more\n' > "$wt_in/later.txt"; : > "$WT_/ctl/sync.log"
wt_args=(--output-format stream-json --input-format stream-json --resume S1)
{ wt_user "again $wt_in/later.txt"; echo @result; } | wt_talk "$wt_box"
mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"
[[ "$wt_argl" == *"|--resume=S1|"* ]] && [ "$(cat "$WT_/out/pwd")" = "$wt_mc" ] && [ "$(wt_sent)" = "again $wt_mc/later.txt" ] \
  && [ -L "$(wt_enc "$wt_box")" ] && [ "$(readlink "$(wt_enc "$wt_box")")" = "$(wt_enc "$wt_mc")" ] && grep -q "^in $wt_in " "$WT_/ctl/sync.log"
wt_t "several repos: a second turn finds its history and its paths" $? "$wt_argl $(cat "$WT_/out/err")"
wt_args=(--output-format stream-json --input-format stream-json)
# every check of the one-folder layout still holds for the folder inside
wt_o="$WT_/trees/app"; wt_bad=""
wt_idle() { [ "$(wt_tools "$1")" = '|--tools||' ] && [ "$(cat "$WT_/out/pwd")" = "$1" ] && [ ! -e "$2.soldier" ] \
  && [ -d "$wt_wh/.threads/$(printf %s "rex:$1" | sha256sum | cut -c1-24)" ] || wt_bad="$wt_bad [${1##*/}]"; }   # state under the start folder, as before
mkdir -p "$wt_o/none" "$wt_o/near" "$wt_o/link" "$wt_o/main" "$wt_o/other" "$wt_o/subs" "$wt_o/copied/proj"
wt_git -C "$WT_/proj" worktree add -q -b near "$wt_o/near/proj-2"; wt_git -C "$WT_/proj" worktree add -q -b linked "$WT_/linked"; ln -s "$WT_/linked" "$wt_o/link/proj"
wt_git init -q "$wt_o/main/proj"; wt_git -C "$WT_/second" worktree add -q -b other "$wt_o/other/proj"
wt_git -C "$WT_/proj" worktree add -q -b subs "$wt_o/subs/proj"; : > "$wt_o/subs/proj/.gitmodules"; cp "$wt_in/.git" "$wt_o/copied/proj/.git"
wt_idle "$wt_o/none" "$wt_o/none/proj"; wt_idle "$wt_o/near" "$wt_o/near/proj-2"; wt_idle "$wt_o/link" "$WT_/linked"; wt_idle "$wt_o/main" "$wt_o/main/proj"
wt_idle "$wt_o/other" "$wt_o/other/proj"; wt_idle "$wt_o/subs" "$wt_o/subs/proj"; wt_idle "$wt_o/copied" "$wt_o/copied/proj"
# a start folder with a .git of its own is judged by itself
wt_git -C "$WT_/second" worktree add -q -b holder "$wt_o/holder"; wt_git -C "$WT_/proj" worktree add -q -b held "$wt_o/holder/proj"
wt_idle "$wt_o/holder" "$wt_o/holder/proj"
[ -z "$wt_bad" ]; wt_t "several repos: anything but a good worktree of the project inside stays idle" $? "$wt_bad"
[ "$(cat "$wt_wh"/.threads/*/start)" = "$wt_box" ]
wt_t "several repos: only that layout records a start folder" $?
# one folder, one history link: a sailor of a second project never takes it
mkdir -p "$wt_wh/second/bo"; echo BO > "$wt_wh/second/bo/agent.md"; ln -s "$WT_/bin/warcamp-claude" "$wt_wh/second/bo/claude"
wt_bo() { : > "$WT_/out/argv"; (cd "$1" && env HOME="$WT_/home" PATH="$WT_/bin:$PATH" python3 -I "$WT_/drive.py" "$WT_/out/c13" "$wt_wh/second/bo/claude" --output-format=stream-json --input-format=stream-json 2> "$WT_/out/err" </dev/null)
  mapfile -d '' -t wt_argv < "$WT_/out/argv"; wt_argl="$(printf '%s|' "${wt_argv[@]}")"; }
wt_bo "$wt_box"
[[ "$wt_argl" == *"|--tools||"* ]] && [ "$(readlink "$(wt_enc "$wt_box")")" = "$(wt_enc "$wt_mc")" ] && [ ! -e "$wt_far.soldier" ]
wt_t "several repos: a second project's sailor comes up idle and leaves the first one's history link" $? "$wt_argl $(cat "$WT_/out/err")"
mv "$wt_in" "$wt_in.sweeping"; wt_bo "$wt_box"; mv "$wt_in.sweeping" "$wt_in"
[[ "$wt_argl" == *"|--tools||"* ]]; wt_t "several repos: a worktree a sweep has set aside still holds the history link" $? "$wt_argl"
# the history lock is held to claim the link, not while an idle chat stays open or a first copy is made
rm -f "$WT_/out/free"
{ wt_user hi; echo @result; printf '@run flock -n %q true && : > %q\n' "$wt_wh/.threads/history.lock" "$WT_/out/free"; } \
  | (cd "$wt_box" && env HOME="$WT_/home" PATH="$WT_/bin:$PATH" python3 -I "$WT_/drive.py" "$WT_/out/c13" "$wt_wh/second/bo/claude" --output-format=stream-json --input-format=stream-json 2> "$WT_/out/err")
[ -e "$WT_/out/free" ]; wt_t "several repos: an idle sailor's open chat holds no history lock" $? "$(cat "$WT_/out/err")"
rm -f "$WT_/out/held" "$WT_/out/copied" "$(wt_git -C "$wt_in" rev-parse --absolute-git-dir)/warcamp-built"
# -s: the two tar of the copy run at once and must not take it from each other
printf '#!/usr/bin/env bash\n: > %q; flock -s -n %q true || : > %q\nexec %q "$@"\n' "$WT_/out/copied" "$wt_wh/.threads/history.lock" "$WT_/out/held" "$(command -v tar)" > "$WT_/bin/tar"; chmod +x "$WT_/bin/tar"
: | wt_talk "$wt_box"; rm "$WT_/bin/tar"
[ -e "$WT_/out/copied" ] && [ ! -e "$WT_/out/held" ]; wt_t "several repos: the history lock is free while the copy is made" $? "$(cat "$WT_/out/err")"
printf '#!/usr/bin/env bash\n[ "$*" != "-w 30 7" ]\n' > "$WT_/bin/flock"; chmod +x "$WT_/bin/flock"
wt_bad=""; (S="$wt_box"; wt_no history 'cannot lock the history' "${wt_args[@]}"; [ -z "$wt_bad" ]) || wt_bad=lock; rm "$WT_/bin/flock"
[ -z "$wt_bad" ]; wt_t "several repos: two sailors cannot claim the history link at once" $? "$wt_bad"
# a link that leads elsewhere is not this worktree's to remove; its own are, the direct one too
: | wt_talk "$wt_in"; [ "$(readlink "$(wt_enc "$wt_in")")" = "$(wt_enc "$wt_mc")" ]; wt_t "several repos: the same worktree started directly links itself" $?
wt_git -C "$WT_/proj" worktree remove --force "$wt_in"; wt_bo "$wt_box"
[[ "$wt_argl" != *"|--tools||"* ]] && [ "$(readlink "$(wt_enc "$wt_box")")" = "$(wt_enc "$wt_far.soldier")" ]
wt_t "several repos: once the first worktree is gone, the second takes the history link" $? "$wt_argl $(cat "$WT_/out/err")"
# as `shipyard sweep` leaves links behind: a gone worktree's record, its link now another sailor's
mkdir "$wt_wh/.threads/swept"; echo "$wt_in" > "$wt_wh/.threads/swept/worktree"; echo "$wt_box" > "$wt_wh/.threads/swept/start"
# whoever looks at the app folder's link to remove it holds the lock a claim takes
rm -f "$WT_/out/held" "$WT_/out/free"
printf '#!/usr/bin/env bash\n[ "$1" != %q ] || { if flock -n %q true; then : > %q; else : > %q; fi; }\nexec %q "$@"\n' \
  "$(wt_enc "$wt_box")" "$wt_wh/.threads/history.lock" "$WT_/out/free" "$WT_/out/held" "$(command -v readlink)" > "$WT_/bin/readlink"; chmod +x "$WT_/bin/readlink"
: | wt_talk "$S"; rm "$WT_/bin/readlink"
[ -e "$WT_/out/held" ] && [ ! -e "$WT_/out/free" ]; wt_t "several repos: the cleanup checks the app folder's link under the history lock" $? "$(cat "$WT_/out/err")"
[ ! -e "$wt_wh/.threads/swept" ] && [ ! -e "$wt_mc" ] && [ ! -L "$(wt_enc "$wt_in")" ] && [ -d "$wt_far" ] && [ "$(readlink "$(wt_enc "$wt_box")")" = "$(wt_enc "$wt_far.soldier")" ]
wt_t "several repos: a gone worktree takes its copy and its own links, not one another sailor now has" $? "$(cat "$WT_/out/err")"
wt_git -C "$WT_/second" worktree remove --force "$wt_far"; : | wt_talk "$S"
[ ! -e "$wt_far.soldier" ] && [ ! -L "$(wt_enc "$wt_box")" ]
wt_t "several repos: a gone worktree takes the app folder's history link with it" $? "$(cat "$WT_/out/err")"

# R13: each session's temp folder is held by a lock that claude does not inherit, unlike the worktree's; a start removes the free old ones
mkdir -p "$WT_/home/.cache/wc.lane" "$WT_/home/.cache/wt.young"; touch -d '1 hour ago' "$WT_/home/.cache/wc.lane"
wt_args=(--output-format=stream-json --input-format=stream-json)
for wt_d in "$S" "$WT_/proj"; do
  wt_other="$WT_/proj"; [ "$wt_d" = "$S" ] || wt_other="$S"
  echo hang > "$WT_/ctl/mode"; rm -f "$WT_/out/live" "$WT_/out/stayed"
  { wt_user k; echo @assistant
    printf '@run t="$(sed -n s/^TMPDIR=//p %q)"; echo "$t" > %q; touch -d "1 hour ago" "$t"; rm %q; (cd %q && %q %s </dev/null); [ ! -d "$t" ] || : > %q\n' \
      "$WT_/out/env" "$WT_/out/live" "$WT_/ctl/mode" "$wt_other" "$wt_wh/proj/rex/claude" "${wt_args[*]}" "$WT_/out/stayed"
    echo @kill; } | wt_talk "$wt_d"
  wt_dead="$(cat "$WT_/out/live" 2>/dev/null)"; wt_orphan="$(cat "$WT_/out/pid.hang" 2>/dev/null)"
  wt_ok=1; [ -e "$WT_/out/stayed" ] && [ -d "$wt_dead" ] && wt_ok=0
  wt_t "a live session's temp folder stays when another starts (${wt_d##*/})" "$wt_ok" "$wt_dead"
  touch -d '1 hour ago' "$wt_dead"
  : | wt_talk "$wt_d"
  [ -n "$wt_dead" ] && [ ! -e "$wt_dead" ] && [ -n "$wt_orphan" ] && ! kill -0 "$wt_orphan" 2>/dev/null
  wt_t "a killed session takes its claude with it, and its temp folder goes at the next start (${wt_d##*/})" $? "$wt_dead $wt_orphan"
done
# the filter dies after the fork, before claude's death signal is set
python3 -I - "$wt_repo/scripts/warcamp-filter.py" "$WT_/raced" <<'EOF2'
import json, os, subprocess, sys, threading, time
path, mark = sys.argv[1:]
source = open(path).read().rsplit("\nmain()", 1)[0]
filter_pid = os.fork()
if filter_pid == 0:
    sys.argv = [path, json.dumps({"mode": "idle", "state": "/", "tools": ""})]
    names = {}
    exec(source, names)
    threading.Timer(0.1, lambda: os._exit(7)).start()
    subprocess.Popen(["touch", mark], preexec_fn=lambda: (time.sleep(0.4), names["die_with_filter"]()))
    os._exit(0)
code = os.waitstatus_to_exitcode(os.waitpid(filter_pid, 0)[1])
time.sleep(0.8)
sys.exit(code != 7 or os.path.exists(mark))
EOF2
wt_t "claude does not start when the filter dies first" $?
[ -d "$WT_/home/.cache/wc.lane" ] && [ -d "$WT_/home/.cache/wt.young" ]; wt_t "the sweep leaves wc. folders and folders younger than a minute" $?

# R4, R10: the real wrapper with the real sync, two turns in one session; only claude is a stub
WR="$BOX/real"; mkdir -p "$WR/bin" "$WR/home" "$WR/wh/proj/rex"
cat > "$WR/bin/claude" <<'EOF2'
#!/usr/bin/env bash
n=0
while IFS= read -r l; do
  [[ "$l" == *'"type": "user"'* ]] || continue
  n=$((n + 1)); echo "turn$n $(cat cmd.txt 2>/dev/null)" > "soldier$n.txt"
  echo '{"type":"assistant","session_id":"S1"}'
  echo '{"type":"result","subtype":"success","is_error":false,"session_id":"S1","result":"done"}'
done
EOF2
chmod +x "$WR/bin/claude"; echo REAL-AGENT > "$WR/wh/proj/rex/agent.md"; ln -s "$wt_repo/scripts/warcamp-claude.sh" "$WR/wh/proj/rex/claude"
wt_git init -q -b main "$WR/proj"; printf '.charles/\n' > "$WR/proj/.gitignore"; echo one > "$WR/proj/a.txt"
wt_git -C "$WR/proj" add -A; wt_git -C "$WR/proj" commit -qm base; wt_git -C "$WR/proj" worktree add -q -b seat "$WR/seat"
{ wt_user one; echo @result
  printf '@run cp %q %q; echo commander > %q\n' "$WR/seat/soldier1.txt" "$WR/after1" "$WR/seat/cmd.txt"
  wt_user two; echo @result
  printf '@run cp %q %q\n' "$WR/seat/soldier2.txt" "$WR/after2"
} | (cd "$WR/seat" && env HOME="$WR/home" PATH="$WR/bin:$WT_/bin:$PATH" python3 -I "$WT_/drive.py" "$WR/c13" "$WR/wh/proj/rex/claude" --output-format=stream-json --input-format=stream-json 2> "$WT_/out/err")
[ "$(cat "$WR/after1" 2>/dev/null)" = 'turn1 ' ] && [ "$(cat "$WR/after2" 2>/dev/null)" = 'turn2 commander' ] \
  && jq -es 'length == 4 and all(.[]; .is_error != true)' "$WR/c13" >/dev/null \
  && jq -es 'map(select(.event == "end") | .rc) == [0, 0]' "$WR/seat/.charles/dispatches.jsonl" >/dev/null
wt_t "a new copy, two synced turns and a commander edit between them, with .charles/ ignored by the repo" $? "$(cat "$WR/c13")"

# --- [thread-gitlinks: soldier-threads] soldier threads: empty gitlinks
# gitlinks with no .gitmodules over nothing: vendored code, not a submodule. Real wrapper and sync; claude runs $GL/act
GL="$BOX/links"; mkdir -p "$GL/bin" "$GL/home" "$GL/wh/proj/rex"
cat > "$GL/bin/claude" <<'EOF2'
#!/usr/bin/env bash
g="$(dirname "$0")/.."; printf '%s|' "$@" > "$g/argv"
while [ $# -gt 0 ]; do [ "$1" != --settings ] || cp "$2" "$g/settings.json"; shift; done
while IFS= read -r l; do
  [[ "$l" == *'"type": "user"'* ]] || continue
  [ ! -e "$g/act" ] || . "$g/act"
  echo '{"type":"result","subtype":"success","is_error":false,"session_id":"S1","result":"done"}'
done
EOF2
chmod +x "$GL/bin/claude"; echo AGENT > "$GL/wh/proj/rex/agent.md"; ln -s "$wt_repo/scripts/warcamp-claude.sh" "$GL/wh/proj/rex/claude"
wt_git init -q -b main "$GL/proj"; echo one > "$GL/proj/a.txt"; wt_git -C "$GL/proj" add a.txt
wt_git -C "$GL/proj" commit -qm base; gl_id="$(wt_git -C "$GL/proj" rev-parse HEAD)"
for p in vendor/lib 'far é x'; do wt_git -C "$GL/proj" update-index --add --cacheinfo "160000,$gl_id,$p"; done; wt_git -C "$GL/proj" commit -qm links
gl_new() { gl_w="$GL${2:+/$2}/$1"; mkdir -p "${gl_w%/*}"; wt_git -C "$GL/proj" worktree add -q -b "gl-$1" "$gl_w"; rm -f "$GL/act"; }
gl_turn() { # gl_turn DIR: one message; -> gl_out
  rm -f "$GL/argv"; { wt_user go; echo @result; } | (cd "$1" && env HOME="$GL/home" PATH="$GL/bin:$WT_/bin:$PATH" python3 -I "$WT_/drive.py" "$GL/c13" "$GL/wh/proj/rex/claude" --output-format=stream-json --input-format=stream-json 2> "$WT_/out/err"); gl_out="$(cat "$GL/c13")"; }
gl_tools() { grep -qF -- '|--tools|Bash,' "$GL/argv"; }
gl_ok() { [ "$(tail -n 1 <<<"$gl_out" | jq -r .is_error)" = false ]; }
gl_bare() { [ -d "$gl_w/vendor/lib" ] && [ ! -L "$gl_w/vendor/lib" ] && [ ! -L "$gl_w/vendor" ] && [ -z "$(ls -A "$gl_w/vendor/lib")" ] && [ -z "$(wt_git -C "$gl_w" status --porcelain -- vendor)" ]; }
gl_new one; rmdir "$gl_w/far é x"; echo 'echo two > a.txt' > "$GL/act"; gl_turn "$gl_w"
gl_tools && gl_ok && [ "$(cat "$gl_w/a.txt")" = two ] && gl_bare && [ ! -e "$gl_w/far é x" ] && [ -d "$gl_w.soldier/far é x" ]
wt_t "gitlinks over an empty and a missing folder: the sailor works, and its turn leaves them alone" $? "$gl_out $(cat "$WT_/out/err")"
jq -e --arg c "$gl_w.soldier" '.sandbox.filesystem.denyWrite as $d | .permissions.deny as $p
  | all("\($c)/vendor/lib", "\($c)/far é x"; . as $l | ($d | index($l)) and ($p | index("Edit(/\($l))")) and ($p | index("Edit(/\($l)/**)")))' "$GL/settings.json" >/dev/null
wt_t "gitlinks: each is closed for writing, to the shell and to the file tools" $? "$(cat "$GL/settings.json")"
echo 'rmdir vendor/lib; echo three > a.txt' > "$GL/act"; gl_turn "$gl_w"
gl_ok && [ "$(cat "$gl_w/a.txt")" = three ] && gl_bare
wt_t "gitlinks: a folder the sailor removed stays in the worktree" $? "$gl_out"
gl_new proj trees/chat; echo 'echo boxed > a.txt' > "$GL/act"; gl_turn "$GL/trees/chat"
gl_tools && gl_ok && [ "$(cat "$gl_w/a.txt")" = boxed ] && gl_bare
wt_t "gitlinks in the container layout: the sailor works" $? "$gl_out $(cat "$WT_/out/err")"
# what a sailor leaves at a gitlink never reaches the worktree, and a planted repo's config never runs
gl_evil='git init -q vendor/lib; git -C vendor/lib -c user.name=t -c user.email=t@e.invalid commit -q --allow-empty -m x
printf "#!/bin/sh\ntouch %s\n" "'"$GL/ran"'" > vendor/lib/run; chmod +x vendor/lib/run; git -C vendor/lib config core.fsmonitor "$PWD/vendor/lib/run"
printf "* filter=x\n" > vendor/lib/.gitattributes; : > vendor/lib/f; git -C vendor/lib config filter.x.clean "$PWD/vendor/lib/run"'
gl_bad=""; gl_n=0
for gl_c in "$gl_evil" 'echo x > vendor/lib/x' 'mkdir vendor/lib/sub' 'rmdir vendor/lib; ln -s ../a.txt vendor/lib' 'rmdir vendor/lib; : > vendor/lib' \
    'mv vendor v2; ln -s v2 vendor' 'printf "[submodule]\n" > .gitmodules'; do
  gl_n=$((gl_n + 1)); gl_new "bad$gl_n"; printf 'echo lost > a.txt\n%s\n' "$gl_c" > "$GL/act"; gl_turn "$gl_w"
  gl_tools && ! gl_ok && [ "$(cat "$gl_w/a.txt")" = one ] && gl_bare && [ ! -e "$gl_w/.gitmodules" ] && [ ! -e "$gl_w/v2" ] && [ ! -e "$GL/ran" ] || gl_bad="$gl_bad [$gl_n $gl_out]"
done
[ -z "$gl_bad" ]; wt_t "gitlinks: a repo, a file, a folder, a symlink or a .gitmodules from the sailor brings nothing back" $? "$gl_bad"
# the worktree's side: each of these shapes stays idle
gl_bad=""; gl_n=0
for gl_c in ': > vendor/lib/x' 'git init -q vendor/lib' 'mkdir vendor/lib/.git' ': > .gitmodules' 'ln -s nowhere .gitmodules' \
    'rmdir vendor/lib; ln -s ../a.txt vendor/lib' 'rmdir vendor/lib; : > vendor/lib' 'mv vendor v2; ln -s v2 vendor' 'chmod 0 vendor/lib' \
    ': > .gitmodules; git add .gitmodules; git -c user.name=t -c user.email=t@e.invalid commit -qm m; rm .gitmodules' \
    'git update-index --add --cacheinfo 160000,'"$gl_id"',g[1]; git -c user.name=t -c user.email=t@e.invalid commit -qm g'; do
  gl_n=$((gl_n + 1)); gl_new "idle$gl_n"; (cd "$gl_w" && eval "$gl_c") >/dev/null 2>&1; gl_turn "$gl_w"
  [ "$(id -u)" = 0 ] || { ! gl_tools && [ ! -e "$gl_w.soldier" ]; } || gl_bad="$gl_bad [$gl_n]"
done
[ -z "$gl_bad" ]; wt_t "gitlinks: content, a repo, a symlink, a file, .gitmodules or a pattern path stays idle" $? "$gl_bad"
# the commander's side, during a chat
gl_new late; gl_turn "$gl_w"; : > "$gl_w/vendor/lib/x"; gl_turn "$gl_w"
! gl_tools && [ "$(cat "$gl_w/a.txt")" = one ]; wt_t "gitlinks: content that appears later in the worktree stops the next start" $? "$gl_out"
rm "$gl_w/vendor/lib/x"; printf 'echo two > a.txt; : > %q\n' "$gl_w/vendor/lib/x" > "$GL/act"; gl_turn "$gl_w"
! gl_ok && [ "$(cat "$gl_w/a.txt")" = one ] && [[ "$gl_out" == *"gitlink vendor/lib"* ]]
wt_t "gitlinks: content that appears in the worktree during a turn refuses the sync" $? "$gl_out"
# a symlink left in the copy where a gitlink's parent was: the next start makes no folder through it
gl_new out; gl_turn "$gl_w"; mkdir "$GL/outside"; rm -rf "$gl_w.soldier/vendor"; ln -s "$GL/outside" "$gl_w.soldier/vendor"; gl_turn "$gl_w"
[ ! -e "$GL/outside/lib" ] && [ ! -e "$GL/argv" ] && grep -q 'symlink on the way' "$WT_/out/err"; wt_t "gitlinks: a start makes no folder through a symlink in the copy" $? "$(cat "$WT_/out/err")"
# finishing a cut landing runs git over the copy, so the look comes first there too
gl_new cut; gl_turn "$gl_w"; gl_t="$(wt_git -C "$gl_w" rev-parse 'HEAD^{tree}')"
for p in from to; do wt_git -C "$gl_w" update-ref "refs/worktree/warcamp-$p" "$gl_t"; done; echo copy > "$(wt_git -C "$gl_w" rev-parse --absolute-git-dir)/warcamp-landing"
git init -q "$gl_w.soldier/vendor/lib"; gl_out="$(bash "$wt_repo/scripts/soldier-sync.sh" recover "$gl_w" "$gl_w.soldier")"; gl_rc=$?
[ "$gl_rc" -eq 1 ] && [[ "$gl_out" == *"gitlink vendor/lib"* ]]; wt_t "gitlinks: a cut landing is not finished over a repo at a gitlink" $? "$gl_rc $gl_out"

# R2: the session hook links warcamp-claude beside codex-run and warcamp
wt_h="$WT_/linkhome"; mkdir -p "$wt_h/.claude/plugins/cache/cstack/cstack/9.9.9/scripts" "$WT_/linkroot/.claude-plugin"
echo '{"version":"9.9.9"}' > "$WT_/linkroot/.claude-plugin/plugin.json"
for f in codex-run warcamp warcamp-claude; do cp "$WT_/bin/socat" "$wt_h/.claude/plugins/cache/cstack/cstack/9.9.9/scripts/$f.sh"; done
(cd "$WT_" && env HOME="$wt_h" CLAUDE_PLUGIN_ROOT="$WT_/linkroot" bash "$wt_repo/hooks/link-dispatcher.sh" >/dev/null 2>&1)
[ "$(readlink "$wt_h/.local/bin/warcamp-claude")" = "$wt_h/.claude/plugins/cache/cstack/cstack/9.9.9/scripts/warcamp-claude.sh" ]
wt_t "the session hook links warcamp-claude" $?
wt_w="$wt_h/.claude/plugins/cache/cstack/cstack/9.9.9/scripts/warcamp.sh"
[ "$(readlink "$wt_h/.local/bin/shipyard")" = "$wt_w" ] && [ "$(readlink "$wt_h/.local/bin/warcamp")" = "$wt_w" ]
wt_t "the session hook links shipyard and warcamp to warcamp.sh" $?
ln -sfn /nonexistent "$wt_h/.local/bin/shipyard"
(cd "$WT_" && env HOME="$wt_h" CLAUDE_PLUGIN_ROOT="$WT_/linkroot" bash "$wt_repo/hooks/link-dispatcher.sh" >/dev/null 2>&1)
[ "$(readlink "$wt_h/.local/bin/shipyard")" = "$wt_w" ]; wt_t "the session hook brings a stale shipyard link up to date" $?

# --- [shipyard-push] shipyard push (R7-R10): stub gh, a local bare remote, no network --------------------------
WC="$BOX/wc"; mkdir -p "$WC/bin"
cat > "$WC/bin/gh" <<'EOF2'
#!/usr/bin/env bash
st="$(dirname "$0")/.."; printf '%s\n' "$*" >> "$st/gh.log"
case "$1 $2" in
  "pr list") cat "$st/pr-existing" 2>/dev/null; exit 0 ;;
  "pr create") [ ! -e "$st/gh-fail" ] || exit 1; echo "https://example.invalid/o/r/pull/9" ;;
  "api --hostname") [ "$4" = repos/o/r ] && cat "$st/api" 2>/dev/null || exit 1 ;;
  *) exit 9 ;;
esac
EOF2
chmod +x "$WC/bin/gh"
wc_new() { # wc_new NAME RANK [TOML]: remote, repo, worktree on branch feat, an open run with a passed review and one soldier lane
  W="$WC/$1"; rm -rf "$W"; mkdir -p "$W/wh/proj/rex" "$W/bin"; cp "$WC/bin/gh" "$W/bin/gh"
  sl_git init -q --bare -b main "$W/remote.git"; sl_git init -q -b main "$W/proj"; sl_git -C "$W/proj" remote add origin "$W/remote.git"
  mkdir -p "$W/proj/src"; echo v1 > "$W/proj/src/api.txt"; echo v1 > "$W/proj/package-lock.json"
  printf '%s\n' "${3:-deploy_paths = [\"package-lock.json\", \"infra/*\"]}" > "$W/proj/.charles.toml"
  sl_git -C "$W/proj" add -A; sl_git -C "$W/proj" commit -qm base; sl_git -C "$W/proj" push -q origin main
  sl_git -C "$W/proj" worktree add -q -b feat "$W/wt"
  printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$W" > "$W/proj/.git/hooks/pre-push"; chmod +x "$W/proj/.git/hooks/pre-push"
  [ -z "${2:-}" ] || printf '%s\n' "$2" > "$W/wh/proj/rex/rank"
  mkdir -p "$W/proj/.charles/runs/r1"
  printf '# Run r1\n\n- flow: feature\n\n## Phases\n\n- [00:20Z] review\n  ```\n  1 proven, 0 dropped; open: 0\n  ```\n\n## Open items\n' > "$W/proj/.charles/runs/r1/RUN.md"
  { jq -nc --arg d "$W/wt" '{ts:"2026-01-01T00:01:00Z",event:"start",lane:"implement",engine:"claude",run:"im1",dir:$d,soldier:"rex",flow_run_id:"r1",req:["R1"]}'
    jq -nc --arg d "$W/wt" '{ts:"2026-01-01T00:02:00Z",event:"end",lane:"implement",engine:"claude",run:"im1",dir:$d,soldier:"rex",flow_run_id:"r1",rc:0}'
    wc_ev start review rv1 r1; wc_ev end review rv1 r1 '{rc:0}'; } > "$W/proj/.charles/dispatches.jsonl"
  printf 'body\n' > "$W/body.md"; WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"
}
wc_ev() { jq -nc --arg e "$1" --arg l "$2" --arg run "$3" --arg f "$4" --arg d "$W/wt" '{ts:"2026-01-01T00:05:00Z",event:$e,lane:$l,run:$run,flow_run_id:$f,dir:$d,branch:"feat"} + '"${5:-{\}}"; }
wc_add() { wc_ev "$@" >> "$W/proj/.charles/dispatches.jsonl"; }
wc_no() { # wc_no LABEL TEXT: the push is refused for TEXT and the remote is unchanged
  wc_push; { [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == "REFUSED: "*"$2"* ]] && wc_same; }; wc_t "$1" $?
}
wc_commit() { mkdir -p "$W/wt/$(dirname -- "$1")"; printf '%s\n' "$RANDOM" > "$W/wt/$1"; sl_git -C "$W/wt" add -A; sl_git -C "$W/wt" commit -qm "edit $RANDOM"; }
wc_push() { wc_out="$(env WARCAMP_HOME="$W/wh" PATH="$W/bin:$PATH" bash "$WCS" push "$W/wt" --title T --body-file "$W/body.md" 2>&1)"; wc_rc=$?; }
wc_last() { jq -sc 'map(select(.event == "warcamp")) | last' "$W/proj/.charles/dispatches.jsonl"; }
wc_same() { [ "$(sl_git -C "$W/remote.git" for-each-ref)" = "$WC_REMOTE_BEFORE" ]; }
wc_head() { sl_git -C "$W/wt" rev-parse HEAD; }
wc_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1 (rc=$wc_rc): $wc_out"; fail=$((fail+1)); fi; }

# ranks are a record, not a gate (R7): each of these is pushed, with the lowest rank in the log
wc_rank() { # wc_rank LABEL RANK SOLDIER
  wc_push
  { [ "$wc_rc" -eq 0 ] && [ "$(sl_git -C "$W/remote.git" rev-parse refs/heads/feat)" = "$(wc_head)" ] \
    && [ "$(wc_last | jq -r --arg s "$3" '.action + " " + .rank + " " + (.soldiers | index($s) != null | tostring)')" = "pushed $2 true" ]; }
  wc_t "$1" $?
}
wc_new rookie rookie; wc_commit package-lock.json
wc_rank "a rookie's lockfile change is pushed and logged as rookie" rookie rex
[ ! -e "$W/hook-ran" ] && grep -q '^pr create .*--base main' "$W/gh.log"; wc_t "the push opens a PR on main and the pre-push hook does not run" $?

wc_new norank ""; wc_commit src/api.txt; wc_rank "a missing rank file is logged as rookie" rookie rex

wc_new private "private  "; wc_commit src/api.txt
wc_rank "a private's rank is logged (trailing spaces in rank ok)" private rex
[ "$wc_out" = "PUSHED $(wc_head) https://example.invalid/o/r/pull/9" ]; wc_t "a push prints the sha and the PR" $?

wc_new privlock private; wc_commit package-lock.json; wc_rank "a private's lockfile change is pushed" private rex
wc_new privgh private; wc_commit .github/workflows/ci.yml; wc_rank "a private's change under .github is pushed" private rex
wc_new notoml private 'x = 1'; wc_commit src/api.txt; wc_rank "a repo without deploy_paths does not hold a private" private rex

# --- [push-refused: shipyard-push] shipyard push: what is refused, and failures
wc_new sergeant sergeant; wc_commit package-lock.json; wc_rank "a sergeant's lockfile change is pushed" sergeant rex

wc_new mate "first mate"; wc_commit src/api.txt; wc_rank "a first mate's rank is logged" "first mate" rex

wc_new late sergeant; wc_commit src/api.txt
jq -nc --arg d "$W/wt" '{ts:"2026-01-01T00:09:00Z",event:"end",lane:"implement",engine:"claude",run:"im2",dir:$d,soldier:"rex",flow_run_id:"r1",rc:0}' >> "$W/proj/.charles/dispatches.jsonl"; wc_push
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"after the last review started"* ]] && wc_same; }
wc_t "a soldier slice that ended after the review started blocks the push, by log position" $?

wc_new openrev sergeant; wc_commit src/api.txt; sed -i 's/open: 0/open: 2/' "$W/proj/.charles/runs/r1/RUN.md"; wc_push
{ [ "$wc_rc" -eq 1 ] && [ "$wc_out" = "REFUSED: review has open findings" ] && wc_same; }
wc_t "a review with open findings blocks the push" $?

wc_new nonff sergeant; wc_commit src/api.txt
printf 'other\n' > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A; sl_git -C "$W/proj" commit -qm other; sl_git -C "$W/proj" push -q origin main:refs/heads/feat
WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"; wc_push
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"FAILED: push of feat failed" ]] && wc_same && [ "$(wc_last | jq -r .action)" = failed ]; }
wc_t "a push that is not a fast-forward fails, is never forced, and the failure is logged" $?

wc_new prfail sergeant; wc_commit src/api.txt; touch "$W/gh-fail"; wc_push
{ [ "$wc_rc" -eq 1 ] && [ "$wc_out" = "FAILED: pushed, but opening the pull request failed" ] && [ "$(wc_last | jq -r .action)" = failed ]; }
wc_t "a failed PR creation exits non-zero, names the step, and is logged" $?

wc_new prold sergeant; wc_commit src/api.txt; printf 'https://example.invalid/o/r/pull/3\n' > "$W/pr-existing"; wc_push
{ [ "$wc_rc" -eq 0 ] && [[ "$wc_out" == *"pull/3" ]] && ! grep -q '^pr create' "$W/gh.log"; }
wc_t "an open PR on the branch is kept, not duplicated" $?

wc_new onmain sergeant; sl_git -C "$W/wt" checkout -q --detach; wc_push
{ [ "$wc_rc" -eq 1 ] && [ "$wc_out" = "REFUSED: HEAD is detached" ]; }; wc_t "a detached HEAD is refused" $?
sl_git -C "$W/proj" checkout -q --detach; sl_git -C "$W/wt" checkout -q main; wc_push
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"default branch (main)"* ]]; }; wc_t "the remote's default branch is refused" $?
printf 'dirty\n' > "$W/wt/junk.txt"; wc_push
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"not clean"* ]]; }; wc_t "an unclean tree is refused" $?
wc_new nosoldier sergeant; sed -i '/"soldier"/d' "$W/proj/.charles/dispatches.jsonl"; wc_push
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"no soldier made this work"* ]]; }; wc_t "a run without a soldier lane is refused" $?

wc_new tworuns sergeant; wc_commit src/api.txt; cp -r "$W/proj/.charles/runs/r1" "$W/proj/.charles/runs/r2"; wc_push
[ "$wc_rc" -eq 0 ]; wc_t "another open run in the repo does not block the push" $?
wc_new otherdir sergeant; sl_git -C "$W/proj" worktree add -q -b feat2 "$W/wt2"
wc_out="$(env WARCAMP_HOME="$W/wh" PATH="$W/bin:$PATH" bash "$WCS" push "$W/wt2" --title T --body-file "$W/body.md" 2>&1)"; wc_rc=$?
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"no review of"* ]] && wc_same; }; wc_t "a tree the run never worked in is refused, whatever its review says" $?
wc_new nostart sergeant; wc_commit src/api.txt; sed -i '/"event":"start","lane":"review"/d' "$W/proj/.charles/dispatches.jsonl"; wc_push
{ [ "$wc_rc" -eq 1 ] && wc_same; }; wc_t "a log that can't show when the review started blocks the push" $?

wc_new second sergeant; wc_commit src/api.txt; wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; wc_add start review rv2 r1
wc_no "starting a second review does not unlock work the first one never saw" "has not finished"
wc_add end review rv2 r1 '{rc:0}'; wc_no "a finished review nobody recorded blocks the push" "not recorded"
wc_new twotrees sergeant; wc_commit src/api.txt; wc_add start review rv2 r1 '{dir:"/other/wt"}'; wc_add end review rv2 r1 '{dir:"/other/wt",rc:0}'
wc_no "a later review of another folder does not cover this one" "graded another folder"
wc_new closed sergeant; wc_commit src/api.txt; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wc_no "a closed run's review is refused" "no open run"

# --- [push-commits: shipyard-push] shipyard push: which commits a review covers
# the lowest rank is logged: a second soldier beside sergeant rex, seen by run or by folder
for wc_c in 'run|r1|{dir:"/other/wt"}' 'folder|r0|{}'; do
  IFS='|' read -r wc_by wc_run wc_x <<<"$wc_c"
  wc_new "low-$wc_by" sergeant; wc_commit src/api.txt; mkdir -p "$W/wh/proj/noob"; echo rookie > "$W/wh/proj/noob/rank"
  { wc_ev end implement im0 "$wc_run" "{soldier:\"noob\",rc:0} + $wc_x"; cat "$W/proj/.charles/dispatches.jsonl"; } > "$W/l" && cp "$W/l" "$W/proj/.charles/dispatches.jsonl"
  wc_rank "a rookie's work found by $wc_by is logged as the rank of a sergeant's push" rookie noob
done
wc_new killed sergeant; wc_commit src/api.txt; wc_add end implement im2 r1 '{soldier:"rex",rc:143}'
wc_no "a soldier lane killed after the review started counts as work" "after the last review started"
wc_new running sergeant; wc_commit src/api.txt; wc_add start implement im2 r1 '{soldier:"rex"}'; wc_no "a soldier lane with no end blocks the push" "without an end in the log"
wc_new failed sergeant; wc_commit src/api.txt; wc_add start implement im2 r1 '{soldier:"rex"}'; wc_add end implement im2 r1 '{soldier:"rex",rc:3}'; wc_push
[ "$wc_rc" -eq 0 ]; wc_t "a soldier lane that failed and changed nothing does not block the push" $?

# every commit leads to the folder it was made in, and to that folder's soldiers
wc_old() { # wc_old RANK RUN END: noob works in folder oldwt, on branch old
  mkdir -p "$W/wh/proj/noob"; echo "$1" > "$W/wh/proj/noob/rank"
  sl_git -C "$W/proj" worktree add -q -b old "$W/oldwt"; wc_oldc r1
  { wc_ev start implement im0 "$2" "{soldier:\"noob\",dir:\"$W/oldwt\",branch:\"old\"}"
    [ -z "$3" ] || wc_ev end implement im0 "$2" "{soldier:\"noob\",dir:\"$W/oldwt\"} + $3 | del(.branch)"
    cat "$W/proj/.charles/dispatches.jsonl"; } > "$W/l" && cp "$W/l" "$W/proj/.charles/dispatches.jsonl"
}
wc_oldc() { echo "$1" > "$W/oldwt/$1.txt"; sl_git -C "$W/oldwt" add -A; sl_git -C "$W/oldwt" commit -qm "$1"; }
wc_unpush() { sl_git -C "$W/remote.git" update-ref -d refs/heads/feat; }
wc_merge() { sl_git -C "$W/wt" merge -q --no-edit "$@"; }
wc_review() { wc_add start review "$1" r1 "{head:\"$(sl_git -C "$W/wt" rev-parse HEAD)\"}"; wc_add end review "$1" r1 '{rc:0}'
  sed -i 's/^## Open items/- [00:30Z] review\n  ```\n  0 proven, 0 dropped; open: 0\n  ```\n\n&/' "$W/proj/.charles/runs/r1/RUN.md"; }
wc_yes() { wc_push; [ "$wc_rc" -eq 0 ]; wc_t "$1" $?; [ "$wc_rc" -eq 0 ] || echo "        $wc_out"; }
for wc_c in 'ended|{rc:0}' 'killed|{rc:143,wrapper_death:true}' 'died|'; do
  wc_new "stacked-${wc_c%%|*}" sergeant; wc_old rookie r0 "${wc_c#*|}"; wc_merge --ff-only old; wc_commit src/api.txt; wc_review rv2
  wc_rank "a branch cut from a rookie's branch carries the rookie (lane ${wc_c%%|*})" rookie noob; wc_unpush
done
sl_git -C "$W/oldwt" commit -q --amend -m amended; wc_rank "amending the rookie's branch afterwards doesn't hide its commits" rookie noob; wc_unpush
sl_git -C "$W/oldwt" checkout -q --detach; sl_git -C "$W/proj" branch -qD old; wc_rank "nor does deleting it" rookie noob; wc_unpush
sl_git -C "$W/proj" worktree remove --force "$W/oldwt"; wc_no "once the rookie's folder is gone, nobody can say who made them" "cannot tell who made commit"
wc_new amendhere sergeant; wc_old rookie r0 '{rc:0}'; wc_merge --ff-only old; sl_git -C "$W/wt" commit -q --amend -m mine; wc_review rv2
wc_rank "amending a rookie's commit in this folder doesn't make it this folder's" rookie noob
for wc_c in cherry-pick rebase; do
  wc_new "$wc_c" sergeant; wc_old rookie r0 '{rc:0}'; wc_commit src/api.txt
  if [ "$wc_c" = rebase ]; then sl_git -C "$W/wt" rebase -q old; else sl_git -C "$W/wt" cherry-pick old >/dev/null; fi; wc_review rv2
  wc_no "a $wc_c copies commits, so it is refused" "cannot tell who made commit"
done
wc_new child sergeant; wc_old rookie r0 '{rc:0}'; wc_commit src/api.txt; sl_git -C "$W/oldwt" merge -q --no-edit feat
wc_yes "a rookie's branch that merged this one in does not block it"
for wc_c in r0 r1; do
  wc_new "mergedin-$wc_c" sergeant; wc_old sergeant "$wc_c" '{rc:0}'; wc_commit src/api.txt; wc_review rv2; wc_merge old
  wc_no "a soldier's branch merged in after the review needs a new one (run $wc_c)" "came in after the last review started"
  wc_review rv3; wc_yes "and goes out once it is reviewed (run $wc_c)"
done
wc_new samefolder sergeant; sl_git -C "$W/wt" checkout -q -b aside; export GIT_COMMITTER_DATE=2026-01-01T00:00:30Z; wc_commit src/aside.txt; unset GIT_COMMITTER_DATE
sl_git -C "$W/wt" checkout -q feat; wc_commit src/api.txt; wc_review rv2; wc_merge aside
wc_no "older work from this folder's other branch, merged in after the review, needs a new one" "came in after the last review started"
wc_new inherited sergeant; sed -i '/"soldier"/d' "$W/proj/.charles/dispatches.jsonl"; wc_old sergeant r0 '{rc:0}'; wc_merge --ff-only old; wc_commit src/api.txt; wc_review rv2
wc_yes "a branch whose only soldier is the one it was cut from goes out at that soldier's rank"
wc_new pullrebase sergeant; wc_old rookie r0 '{rc:0}'; wc_merge --ff-only old; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main; WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"
sl_git -C "$W/wt" pull -q --rebase origin main; wc_review rv2
wc_no "pull --rebase copies commits, so it is refused" "cannot tell who made commit"
wc_new mergem sergeant; wc_old sergeant r0 '{rc:0}'; wc_review rv2; wc_merge -m msg old
wc_no "a fast-forward with -m after the review needs a new one" "came in after the last review started"
wc_new mergemgone sergeant; wc_old rookie r0 '{rc:0}'; wc_merge -m msg old; sl_git -C "$W/proj" worktree remove --force "$W/oldwt"; wc_review rv2
wc_no "a fast-forward with -m doesn't make the commit this folder's" "cannot tell who made commit"
wc_new moved sergeant; wc_old rookie r0 '{rc:0}'; wc_merge --ff-only old; sl_git -C "$W/proj" worktree move "$W/oldwt" "$W/oldwt2"; wc_review rv2
wc_no "moving the rookie's folder doesn't hide the rookie" "if the folder was moved, move it back"
wc_new ffamend sergeant; wc_old sergeant r0 '{rc:0}'; wc_review rv2; wc_merge --ff-only old; sl_git -C "$W/wt" commit -q --amend -m mine
wc_no "fast-forward then amend after the review needs a new one" "came in after the last review started"
wc_new ownamend sergeant; wc_commit src/api.txt; wc_review rv2; sl_git -C "$W/wt" commit -q --amend -m mine; sl_git -C "$W/wt" commit -q --amend -m again
wc_yes "amending this folder's own reviewed commit is fine"
wc_new reverted sergeant; wc_commit src/api.txt; wc_commit src/b.txt; sl_git -C "$W/wt" revert --no-edit HEAD >/dev/null; wc_review rv2
wc_yes "a revert made in this folder goes out"
wc_new pullmerge sergeant; wc_commit src/api.txt; wc_review rv2; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main
sl_git -C "$W/wt" branch -q -u origin/main; GIT_MERGE_AUTOEDIT=no sl_git -C "$W/wt" -c pull.rebase=false pull >/dev/null 2>&1
sl_git -C "$W/wt" rev-parse -q --verify 'HEAD^2' >/dev/null; wc_t "the bare git pull made a merge commit" $?
wc_yes "a bare git pull that merges the default branch in after the review is fine"
wc_new pullcopy sergeant; wc_commit src/api.txt; wc_review rv2; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main
ln -s remote.git "$W/remote (copy)"; sl_git -C "$W/wt" pull -q --no-rebase --no-edit "$W/remote (copy)" >/dev/null 2>&1
sl_git -C "$W/wt" reflog -1 --format=%gs | grep -q '(copy): Merge made by'; wc_t "a pull from a path ending in (copy) made a merge" $?
wc_yes "a real pull merge from a path ending in (copy) is fine"
wc_new pickmerge sergeant; wc_old rookie r0 '{rc:0}'; sl_git -C "$W/oldwt" commit -q --amend -m "In-index merge"; wc_merge --ff-only old; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main; WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"
sl_git -C "$W/wt" pull -q --rebase "file://$W/remote.git" main; wc_review rv2 # a URL puts a colon before "(pick)"
wc_no "a rebase pick whose subject is In-index merge is still refused as rebased" "cannot tell who made commit"
wc_new resolvemerge sergeant; wc_commit src/api.txt; wc_review rv2; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main; wc_merge -s resolve main
sl_git -C "$W/wt" reflog -1 --format=%gs | grep -q ': In-index merge$'; wc_t "git logs a resolve merge as In-index merge" $?
wc_yes "a merge git logs as In-index merge (-s resolve) is allowed"
wc_new badtime sergeant; wc_review rv2; sed -i 's/"ts":"[^"]*"/"ts":"soon"/' "$W/proj/.charles/dispatches.jsonl"; wc_commit src/api.txt
wc_no "a review start with no readable time can't vouch for later commits" "came in after the last review started"
wc_new update sergeant; wc_commit src/api.txt; wc_review rv2; echo v2 > "$W/proj/other.txt"; sl_git -C "$W/proj" add -A . ':!.charles'; sl_git -C "$W/proj" commit -qm up; sl_git -C "$W/proj" push -q origin main; wc_merge main
wc_yes "merging the default branch in after the review is fine"
sl_git clone -q -b feat "$W/remote.git" "$W/elsewhere"; echo x > "$W/elsewhere/x.txt"; sl_git -C "$W/elsewhere" add -A; sl_git -C "$W/elsewhere" commit -qm x; sl_git -C "$W/elsewhere" push -q origin feat
sl_git -C "$W/wt" pull -q --ff-only origin feat; wc_commit src/api.txt
wc_yes "commits the remote branch already has are not questioned again"
wc_new otherbranch sergeant; sl_git -C "$W/wt" checkout -q -b feat9; wc_commit src/api.txt
wc_no "a review of one branch does not cover another one in the same folder" "graded another branch"
wc_new checklist sergeant; wc_commit src/api.txt; printf '\n- [x] review findings triaged\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wc_push
[ "$wc_rc" -eq 0 ]; wc_t "a checklist line about the review is not a recorded review (and blocks nothing)" $?
wc_new checklist2 sergeant; wc_commit src/api.txt; printf '\n- [x] review findings triaged\n' >> "$W/proj/.charles/runs/r1/RUN.md"
wc_add start review rv2 r1; wc_add end review rv2 r1 '{rc:0}'; wc_no "a checklist line can't stand in for an unrecorded review" "not recorded"
wc_new deadelsewhere sergeant; wc_commit src/api.txt
{ wc_ev start implement im0 r0 '{soldier:"rex",dir:"/other/wt"}'; cat "$W/proj/.charles/dispatches.jsonl"; } > "$W/l" && cp "$W/l" "$W/proj/.charles/dispatches.jsonl"; wc_push
[ "$wc_rc" -eq 0 ]; wc_t "a new run in a new worktree gets past a lane that died on the same branch" $?
wc_new timedout sergeant; wc_commit src/api.txt; wc_add start implement im2 r1 '{soldier:"rex"}'; wc_add end implement im2 r1 '{soldier:"rex",rc:124}'; wc_push
[ "$wc_rc" -eq 0 ]; wc_t "a soldier lane that timed out changed nothing and does not block the push" $?

# --- [push-first: captain-block mission shipyard-push] shipyard push: the first upload, the mission record
# shipyard push --first (wf_): the first upload. github.com/o/r is a local bare repo by the global git config.
WF_GL="$(command -v gitleaks || true)"
mkdir -p "$WC/nogl"; (IFS=:; for d in $PATH; do ln -s "$d"/* "$WC/nogl/" 2>/dev/null; done); rm -f "$WC/nogl/gitleaks"
cat > "$WC/fake-gitleaks" <<'EOF2'
#!/usr/bin/env bash
st="$(dirname "$0")/.."; printf '%s\n' "$*" >> "$st/gl.log"
while [ $# -gt 0 ]; do [ "$1" != -r ] || out="$2"; shift; done
if grep -q '^stdin ' <<<"$(tail -n 1 "$st/gl.log")"; then cat "$st/gl-msgs" 2>/dev/null > "$out" || echo '[]' > "$out"; echo '9:00PM INF scanned ~9 bytes (9 bytes) in 1ms'; exit 0; fi
cat "$st/gl-report" 2>/dev/null > "$out" || echo '[]' > "$out"
cat "$st/gl-say" 2>/dev/null || echo '9:00PM INF 1 commits scanned.'
exit "$(cat "$st/gl-rc" 2>/dev/null || echo 0)"
EOF2
wf_new() { # wf_new NAME [real]: an empty private repo and one commit; a fake gitleaks unless real
  W="$WC/first-$1"; rm -rf "$W"; mkdir -p "$W/wt" "$W/bin" "$W/wh"; cp "$WC/bin/gh" "$W/bin/gh"
  [ "${2:-}" = real ] || { cp "$WC/fake-gitleaks" "$W/bin/gitleaks"; chmod +x "$W/bin/gitleaks"; }
  sl_git init -q --bare -b main "$W/remote.git"; sl_git init -q -b main "$W/wt"
  git config -f "$W/gitconfig" "url.$W/remote.git.insteadOf" https://github.com/o/r.git
  echo '{"visibility":"private","default_branch":"trunk"}' > "$W/api"
  sl_git -C "$W/wt" remote add origin https://github.com/o/r.git
  printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$W" > "$W/wt/.git/hooks/pre-push"; chmod +x "$W/wt/.git/hooks/pre-push"
  wc_commit src/a.txt; WC_REMOTE_BEFORE=""
}
wf_run() { wc_out="$(env GIT_CONFIG_GLOBAL="$W/gitconfig" WARCAMP_HOME="$W/wh" PATH="$W/bin:${WF_PATH:-$PATH}" bash "$WCS" push "$W/wt" "$@" 2>&1)"; wc_rc=$?; }
wf_no() { # wf_no LABEL TEXT [ARG...]: refused for TEXT, one line, and the remote is unchanged
  wf_run --first "${@:3}"; { [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == "REFUSED: "*"$2"* ]] && [[ "$wc_out" != *$'\n'* ]] && wc_same; }; wc_t "first: $1" $?
}
wf_sent() { # wf_sent LABEL: HEAD went to the repo that was checked, and nowhere else
  wf_run --first; { [ "$wc_rc" -eq 0 ] && [ "$(sl_git -C "$W/remote.git" rev-parse refs/heads/trunk)" = "$(wc_head)" ] \
    && { [ ! -e "$W/other.git" ] || [ -z "$(sl_git -C "$W/other.git" for-each-ref)" ]; }; }; wc_t "first: $1" $?
}
wf_last() { jq -sc 'map(select(.event == "warcamp")) | last' "$W/wt/.charles/dispatches.jsonl"; }
wf_add() { printf '%s\n' "$2" > "$W/wt/$1"; sl_git -C "$W/wt" add -Af -- "$1"; sl_git -C "$W/wt" commit -qm "add $1"; }

wf_new ok; sl_git -C "$W/wt" tag v1; sl_git -C "$W/wt" branch other; git config -f "$W/gitconfig" push.followTags true; wf_run --first
{ [ "$wc_rc" -eq 0 ] && [ "$wc_out" = "PUSHED $(wc_head) https://github.com/o/r" ] && [ ! -e "$W/hook-ran" ] \
  && [ "$(sl_git -C "$W/remote.git" for-each-ref --format='%(refname) %(objectname)')" = "refs/heads/trunk $(wc_head)" ] \
  && [ "$(sl_git -C "$W/wt" symbolic-ref refs/remotes/origin/HEAD)" = refs/remotes/origin/trunk ] \
  && [ "$(wf_last | jq -r '[.action, .branch, .rank, (.soldiers | length)] | join(" ")')" = "pushed trunk  0" ] \
  && grep -q -- "^git .*--log-opts=-m .*$(wc_head) -c [^ ]*/rules.toml .*--ignore-gitleaks-allow --redact" "$W/gl.log" && grep -q -- '^stdin -c [^ ]*/rules.toml .*--ignore-gitleaks-allow --redact' "$W/gl.log"; }
wc_t "first: uploads HEAD as GitHub's default branch, one ref, no hook, origin/HEAD set, logged" $?
WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"; wc_commit src/b.txt; wf_run --title T --body-file "$W/api"
{ [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == "REFUSED: no review of"* ]] && wc_same; }; wc_t "first: the next push meets the review gate" $?
for wc_c in --title --body-file; do
  wf_new usage; wf_run --first "$wc_c" ""; { [ "$wc_rc" -eq 2 ] && wc_same; }; wc_t "first: $wc_c is a usage error" $?
done
# the message needs a reviewed run, so the empty origin is met with one
wc_new emptyorigin sergeant; wc_commit src/api.txt; rm -rf "$W/remote.git"; sl_git init -q --bare -b main "$W/remote.git"; WC_REMOTE_BEFORE=""
wc_no "first: a reviewed push to an empty origin is refused and names --first" "--first"

for wc_c in heads tags; do
  wf_new "$wc_c"; sl_git -C "$W/wt" push -q --no-verify "$W/remote.git" "HEAD:refs/$wc_c/x"; WC_REMOTE_BEFORE="$(sl_git -C "$W/remote.git" for-each-ref)"
  wf_no "origin with a ref under $wc_c is refused" "not empty"
done
wf_new gone; rm -rf "$W/remote.git"; wf_run --first; [ "$wc_rc" -eq 1 ] && [ "$wc_out" = "REFUSED: cannot read origin" ]; wc_t "first: an origin that cannot be read is refused" $?
wf_new dirty; echo x > "$W/wt/new.txt"; wf_no "an unclean tree is refused" "not clean"
wf_new nocommit; sl_git -C "$W/wt" update-ref -d refs/heads/main; sl_git -C "$W/wt" read-tree --empty; rm -r "$W/wt/src"; wf_no "a repo without a commit is refused" "no commit"
wf_new public; echo '{"visibility":"public","default_branch":"main"}' > "$W/api"; wf_no "a public repo is refused" "private"
wf_new badapi; echo oops > "$W/api"; wf_no "an unreadable GitHub answer is refused" "private"
wf_new noapi; rm "$W/api"; wf_no "GitHub that cannot be asked is refused" "cannot ask GitHub"
wf_new wf; mkdir -p "$W/wt/.github/workflows"; wf_add .github/workflows/ci.yml x; wf_no "a workflow file is refused" "workflows"
wf_new two; sl_git -C "$W/wt" config --add remote.origin.pushurl https://github.com/o/r.git; sl_git -C "$W/wt" config --add remote.origin.pushurl https://github.com/o/other.git; wf_no "a second push address is refused" "exactly one GitHub address"
wf_new notgh; sl_git -C "$W/wt" remote set-url origin "$W/remote.git"; wf_no "an address that is not GitHub is refused" "exactly one GitHub address"
wf_new nodef; echo '{"visibility":"private"}' > "$W/api"; wf_no "GitHub that names no default branch is refused" "no default branch"
wf_new shallow; wc_commit src/b.txt; sl_git clone -q --depth 1 "file://$W/wt" "$W/sh"; rm -rf "$W/wt"; mv "$W/sh" "$W/wt"; sl_git -C "$W/wt" remote set-url origin https://github.com/o/r.git; wf_no "a shallow clone is refused" "whole history"
# no setting may send the push to another repo than the one that was checked
wf_new rewrite; sl_git init -q --bare "$W/other.git"; sl_git -C "$W/wt" config "url.$W/other.git.insteadOf" https://github.com/o/r.git; wf_sent "a rewrite in the repo's config redirects nothing"
wf_new urlname; sl_git init -q --bare "$W/other.git"; sl_git -C "$W/wt" config remote.https://github.com/o/r.git.pushurl "$W/other.git"; wf_sent "a remote named after the address redirects nothing"
wf_new envrw; sl_git init -q --bare "$W/other.git"; export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$W/other.git.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/o/r.git; wf_sent "a rewrite in the environment redirects nothing"; unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
wf_new pushrw; sl_git init -q --bare "$W/other.git"; git config -f "$W/gitconfig" "url.$W/other.git.pushInsteadOf" https://github.com/; wf_sent "a push-only rewrite redirects nothing"
wf_new nogl; rm "$W/bin/gitleaks"; WF_PATH="$WC/nogl"; wf_no "gitleaks missing is refused" "gitleaks is not installed"; WF_PATH=""
wf_new glerr; printf '9:00PM ERR bad revision\n9:00PM INF 1 commits scanned.\n' > "$W/gl-say"; wf_no "an ERR line from gitleaks is a broken scan" "scan broke"
wf_new glzero; echo '9:00PM INF 0 commits scanned.' > "$W/gl-say"; wf_no "0 commits scanned is a broken scan" "scan broke"
wf_new glrc; echo 2 > "$W/gl-rc"; wf_no "a failing gitleaks is a broken scan" "scan broke"
wf_new glfind; echo '[{"Fingerprint":"abc:src/a.txt:rule:1"}]' > "$W/gl-report"; echo 1 > "$W/gl-rc"; wf_no "a finding is refused with its fingerprint" "abc:src/a.txt:rule:1"
wf_new glmsg; echo '[{"Fingerprint":":rule:1"}]' > "$W/gl-msgs"; wf_no "a finding in a commit message is refused" "in a commit message"
wf_new ignany; wf_add .gitleaksignore src/a.txt:rule:1; wf_no "an ignore entry without its commit is refused" "only exact fingerprints"

# --false-alarm: the push takes the fingerprint itself
wf_two() { wf_new "$1"; echo '[{"Fingerprint":"aaa:src/a.txt:rule:1"},{"Fingerprint":"bbb:src/a.txt:rule:2"}]' > "$W/gl-report"; echo 1 > "$W/gl-rc"; }
for wc_c in noflag empty missing; do
  wf_two "fa-$wc_c"
  case "$wc_c" in noflag) wf_run --title T --body-file "$W/api" --false-alarm x ;; empty) wf_run --first --false-alarm "" ;; missing) wf_run --first --false-alarm ;; esac
  { [ "$wc_rc" -eq 2 ] && [[ "$wc_out" == "usage: "*"--false-alarm"* ]] && wc_same; }; wc_t "first: --false-alarm ($wc_c) is a usage error" $?
done
wf_two fa-one; wf_no "one of two findings given: still refused, in words no chat app blanks out" "found secrets at bbb:src/a.txt:rule:2 (" --false-alarm aaa:src/a.txt:rule:1
[[ "$wc_out" != *aaa:* && "$wc_out" == *"add --false-alarm <fingerprint>"* ]]; wc_t "first: ...only the open one is listed, with what to do" $?
wf_two fa-typo; wf_no "a fingerprint that is not reported is refused" "does not report: ccc:x:rule:1" --false-alarm aaa:src/a.txt:rule:1 --false-alarm bbb:src/a.txt:rule:2 --false-alarm ccc:x:rule:1
wf_two fa-part; wf_no "part of a fingerprint is refused" "does not report: src/a.txt:rule" --false-alarm src/a.txt:rule
wf_new fa-dash; wf_no "a value that looks like a jq option is refused too" "does not report: --arg x y" --false-alarm --arg --false-alarm x --false-alarm y
wf_new fa-clean; wf_no "nothing is cleared in advance" "does not report: aaa:x:rule:1" --false-alarm aaa:x:rule:1
wf_two fa-msg; echo '[{"Fingerprint":":rule:1"}]' > "$W/gl-msgs"; wf_no "a commit message finding stays refused with the flag" "in a commit message" --false-alarm aaa:src/a.txt:rule:1 --false-alarm bbb:src/a.txt:rule:2
wf_two fa-bad; echo oops > "$W/gl-report"; wf_no "an unreadable report is refused with the flag" "scan broke" --false-alarm aaa:src/a.txt:rule:1
wf_two fa-nofp; echo '[{"Fingerprint":""}]' > "$W/gl-report"; wf_no "a finding without a fingerprint stays open" "gitleaks found secrets"
wf_two fa-ok; wf_old="$(printf 'd%.0s' {1..40}):old.txt:rule:3"; wf_add .gitleaksignore "$wf_old"; wf_head="$(wc_head)"
wf_run --first --false-alarm aaa:src/a.txt:rule:1 --false-alarm bbb:src/a.txt:rule:2; wf_all="$wf_old aaa:src/a.txt:rule:1 bbb:src/a.txt:rule:2"
{ [ "$wc_rc" -eq 0 ] && [[ "$wc_out" == "cleared as false alarm: $wf_all"$'\n'"PUSHED $wf_head "* ]] && [ "$(wf_last | jq -r .reason)" = "cleared: $wf_all" ]; }
wc_t "first: given fingerprints go through, named with the committed ones in output and log" $?
{ [ "$(wc_head)" = "$wf_head" ] && [ -z "$(sl_git -C "$W/wt" status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] \
  && [ "$(sl_git -C "$W/remote.git" for-each-ref --format='%(refname) %(objectname)')" = "refs/heads/trunk $wf_head" ]; }
wc_t "first: ...no commit, no file, only HEAD's sha sent" $?

# the captain block lets through every command of the "New repo:" rule
wf_cmds="$(grep '^New repo:' "$(dirname "$WCS")/../rules/commander.md" | grep -o '`[^`]*`' | tr -d '`' \
  | sed "s/<owner>/o/g; s/<name>/r/g; s/<dir>/\/tmp\/wt/g; s/<fingerprint>/$(printf 'a%.0s' {1..40}):k.txt:rule:1/g")"
wc_out="$({ printf '%s\n' "$wf_cmds"; cb_old "$wf_cmds"; echo 'git commit -m first'; echo 'git push origin main'; } | jq -Rc '{tool:"Bash",input:{command:.},cwd:"/tmp",background:false}' | python3 -I "$(dirname "$WCS")/warcamp-block.py" --replay 2>&1)"; wc_rc=$?
{ [ "$wc_rc" -eq 0 ] && grep -q -- '^shipyard push .*--first --false-alarm ' <<<"$wf_cmds" && [[ "$(tail -1 <<<"$wc_out")" == refuse* ]] && [ "$(sed '$d' <<<"$wc_out" | sort -u)" = pass ]; }
wc_t "first: the captain block lets each command of the New repo rule through, and not a plain git push" $?

if [ -n "$WF_GL" ]; then
  # a made-up GitHub-style key, put together here so this file holds nothing key-like
  wf_fake() { printf 'v = "%s_%s"' ghp "$(LC_ALL=C tr -dc A-Za-z0-9 < /dev/urandom | head -c 36)"; }
  wf_found() { wf_no "$1" "gitleaks found secrets"; [[ "$wc_out" != *ghp_* ]]; wc_t "first: ...and nothing secret is printed ($1)" $?; }
  wf_new real-clean real; wf_run --first; [ "$wc_rc" -eq 0 ]; wc_t "first: the real gitleaks passes a clean repo" $?
  wf_new real-find real; wf_add k.txt "$(wf_fake)"; wf_found "a finding is refused"
  wf_new real-msg real; wf_key="$(wf_fake)"; sl_git -C "$W/wt" commit -q --allow-empty -m "use $wf_key"; wf_no "a finding only in a commit message is refused" "in a commit message"; [[ "$wc_out" != *ghp_* ]]; wc_t "first: ...and is not printed" $?
  wf_new real-root real; sl_git -C "$W/wt" config log.showRoot false; wf_fake > "$W/wt/k.txt"; sl_git -C "$W/wt" add -A; sl_git -C "$W/wt" commit -q --amend -m root; wf_found "a finding in the root commit, despite log.showRoot"
  wf_new real-merge real; sl_git -C "$W/wt" checkout -q -b side; wc_commit src/side.txt; sl_git -C "$W/wt" checkout -q main; wc_commit src/main.txt
  sl_git -C "$W/wt" merge -q --no-commit side >/dev/null 2>&1; wf_add k.txt "$(wf_fake)"; sl_git -C "$W/wt" rm -q k.txt; sl_git -C "$W/wt" commit -qm gone; sl_git -C "$W/wt" config log.diffMerges off; wf_found "a finding only in a merge commit, despite log.diffMerges"
  wf_new real-allow real; wf_add k.txt "$(wf_fake) # gitleaks:allow"; wf_found "an inline allow comment does not count"
  wf_new real-config real; wf_add .gitleaks.toml $'[allowlist]\npaths = [\'\'\'.*\'\'\']'; wf_add k.txt "$(wf_fake)"; wf_found "a repo config that allows everything does not count"
  wf_new real-attr real; wf_add .gitattributes '*.txt -diff'; wf_add k.txt "$(wf_fake)"; wf_found "a -diff attribute hides nothing"
  wf_new real-graft real; wf_add k.txt "$(wf_fake)"; sl_git -C "$W/wt" rm -q k.txt; sl_git -C "$W/wt" commit -qm gone; sl_git -C "$W/wt" config advice.graftFileDeprecated false; wc_head > "$W/wt/.git/info/grafts"; wf_found "a grafts file hides nothing"
  wf_new real-ign real; wf_add k.txt "$(wf_fake)"; wf_run --first; echo .gitleaksignore >> "$W/wt/.git/info/exclude"; grep -o '[0-9a-f]\{40\}:k\.txt:[^ ]*:[0-9]*' <<<"$wc_out" > "$W/wt/.gitleaksignore"; [ -s "$W/wt/.gitleaksignore" ]; wc_t "first: ...the refusal names the fingerprint" $?; wf_found "an uncommitted .gitleaksignore does not count"
  wf_new real-clear real; wf_add k.txt "$(wf_fake)"; wf_run --first; wf_fp="$(grep -o '[0-9a-f]\{40\}:k\.txt:[^ ]*:[0-9]*' <<<"$wc_out")"
  wf_add .gitleaksignore "# proven false"$'\n'"$wf_fp"; wf_run --first
  { [ -n "$wf_fp" ] && [ "$wc_rc" -eq 0 ] && [[ "$wc_out" == "cleared as false alarm: $wf_fp"$'\n'"PUSHED "* ]] && [ "$(wf_last | jq -r .reason)" = "cleared: $wf_fp" ]; }
  wc_t "first: a cleared fingerprint goes through and is named" $?
  wf_new real-flag real; wf_add k.txt "$(wf_fake)"; wf_run --first; wf_fp="$(grep -o '[0-9a-f]\{40\}:k\.txt:[^ ]*:[0-9]*' <<<"$wc_out")"; wf_head="$(wc_head)"
  wf_run --first --false-alarm "$wf_fp"
  { [ -n "$wf_fp" ] && [ "$wc_rc" -eq 0 ] && [[ "$wc_out" == "cleared as false alarm: $wf_fp"$'\n'"PUSHED $wf_head "* && "$wc_out" != *ghp_* ]] \
    && [ "$(wf_last | jq -r .reason)" = "cleared: $wf_fp" ] && [ "$(sl_git -C "$W/remote.git" rev-parse refs/heads/trunk)" = "$wf_head" ] && [ "$(wc_head)" = "$wf_head" ]; }
  wc_t "first: the real gitleaks finding goes through with --false-alarm" $?
  wf_new real-flagmsg real; wf_add k.txt "$(wf_fake)"; wf_run --first; wf_fp="$(grep -o '[0-9a-f]\{40\}:k\.txt:[^ ]*:[0-9]*' <<<"$wc_out")"
  sl_git -C "$W/wt" commit -q --allow-empty -m "use $(wf_fake)"; wf_no "a real commit message finding stays refused with the flag" "in a commit message" --false-alarm "$wf_fp"
else
  echo "  SKIP  first: the real-gitleaks scan cases (gitleaks is not installed)"
fi

# R10: the mission record names the soldiers, or says plain
wc_new mission sergeant; bash "$MS" "$W/proj" --run r1 >/dev/null 2>&1
{ [ "$(jq -r .soldier "$W/proj/.charles/runs/r1/mission.json")" = rex ]; }; wc_t "mission.json names the soldier" $?
{ [ "$(mm_json .soldier "$mm_id")" = '"plain"' ]; }; wc_t "mission.json says plain for a run without soldiers" $?

# --- [shipyard-next: captain-block shipyard-push] shipyard rules, golive, next (wn_, R8-R10): stub gh, no network ------------------------------
cat > "$WC/gh-next" <<'EOF2'
#!/usr/bin/env bash
st="$(dirname "$0")/.."; printf '%s\n' "$*" >> "$st/gh.log"
[ ! -e "$st/gh-hang" ] || exec sleep 30
[ ! -e "$st/gh-fail" ] || { echo "HTTP 502: bad gateway" >&2; exit 1; }
case "$1 $2" in
  "api repos/{owner}/{repo}/pulls?head="*) k=head ;;
  "api "*) k=pulls ;;
  "pr view") k=view ;;
  *) exit 9 ;;
esac
[ ! -e "$st/$k-hang" ] || exec sleep 30
[ ! -e "$st/$k-err" ] || { printf '{"message":"no"}\n'; cat "$st/$k-err" >&2; exit 1; }
case " $* " in *" --cache "*) [ ! -e "$st/$k-kept" ] || exec cat "$st/$k-kept" ;; esac   # a stale kept reply
[ ! -e "$st/$k" ] || exec cat "$st/$k"
case "$k" in
  pulls) printf '[]\n' ;;
  view) jq -c --argjson n "$3" 'first(.[] | select(.number == $n)) | {statusCheckRollup}' "$st/prs" ;;
  head) jq -c 'map({number, state: (if .state == "OPEN" then "open" else "closed" end), merged_at: (if .state == "MERGED" then "2026-01-01T00:00:00Z" else null end), head: {sha: .headRefOid}})' "$st/prs" 2>/dev/null || printf '[]\n' ;;
esac
EOF2
wn_new() { # wn_new NAME: wc_new's repo, one commit, the plan bound in the run, a gh stub for its questions
  wc_new "wn-$1" sergeant; cp "$WC/gh-next" "$W/bin/gh"; chmod +x "$W/bin/gh"
  wc_commit src/api.txt; sed -i "s|^- flow: feature|- flow: feature\n- spec: $W/wt/docs/specs/p.md|" "$W/proj/.charles/runs/r1/RUN.md"
}
wn_seen() { # as codex-run logs it: the commit each review started from, where a test gave none
  local f="$W/proj/.charles/dispatches.jsonl"
  jq -c --arg h "$(wc_head)" 'if .event == "start" and .lane == "review" then .head //= $h else . end' "$f" > "$W/seen" 2>/dev/null && ! cmp -s "$W/seen" "$f" && cat "$W/seen" > "$f"
}
wn_next() { wn_seen; : > "$W/gh.log"; wc_out="$(env WARCAMP_HOME="$W/wh" WARCAMP_GH_TIMEOUT=2 PATH="$W/bin:$PATH" bash "$WCS" next "${1-$W/wt}" 2>&1)"; wc_rc=$?; grep '^next: ' <<<"$wc_out" >> "$WC/next-lines"; cat "$W/gh.log" >> "$WC/gh-all"; }
wn_has() { # wn_has LABEL TEXT...: next succeeds and prints every TEXT
  local label="$1" t rc=0; shift; wn_next
  [ "$wc_rc" -eq 0 ] || rc=1; for t in "$@"; do [[ "$wc_out" == *"$t"* ]] || rc=1; done; wc_t "next: $label" "$rc"
}
wn_pr() { # wn_pr STATE HEAD [CHECKS]
  jq -nc --arg s "$1" --arg h "$2" --argjson c "${3:-[]}" '[{number:7,state:$s,headRefOid:$h,statusCheckRollup:$c}]' > "$W/prs"
}
wn_check() { jq -nc --arg n "$1" --arg s "$2" --arg c "${3:-}" '{__typename:"CheckRun",name:$n,status:$s,conclusion:$c}'; }
wn_drop() { sed -i "$1" "$W/proj/.charles/dispatches.jsonl"; }
wn_start() { # wn_start TS: a soldier turn with no end
  jq -nc --arg d "$W/wt" --arg ts "$1" '{ts:$ts,event:"start",lane:"implement",run:"im9",dir:$d,soldier:"rex",flow_run_id:"soldier:rex"}' >> "$W/proj/.charles/dispatches.jsonl"
}

# R8
wn_ver="$(jq -r .version "$WN_ROOT/.claude-plugin/plugin.json")"; wn_sha="$(sha256sum "$WN_ROOT/rules/commander.md" | cut -c1-8)"
wc_out="$(bash "$WCS" rules 2>&1)"; wc_rc=$?
{ [ "$wc_rc" -eq 0 ] && [ "$(head -n 1 <<<"$wc_out")" = "Rules $wn_ver $wn_sha" ] && [ "$(tail -n +2 <<<"$wc_out")" = "$(cat "$WN_ROOT/rules/commander.md")" ]; }
wc_t "rules prints this install's commander rules under their version and hash" $?
# captain block R2: nothing the rules or `shipyard next` tell a captain to run is refused.
# Judged in a made-up checkout and in the foreground; only these are meant for the background.
cb_passes() { # LABEL, one command per line on stdin
  local cmds; cmds="$(cat)"
  wc_out="$(printf '%s\n' "$cmds" "$(cb_old "$cmds")" | sed 's/<[^<>]*>/word/g' | jq -Rc --arg d "$CBR" '{tool:"Bash",input:{command:.},cwd:$d,
      background:test("^(gh pr checks .*--watch|gh run watch|sleep$)")}' | python3 -I "$WN_ROOT/scripts/warcamp-block.py" --replay 2>&1)"; wc_rc=$?
  [ "$wc_rc" -eq 0 ] && [ -n "$cmds" ] && ! grep -qv '^pass' <<<"$wc_out"; wc_t "$1" $?
}
[ "$(wc -w < "$WN_ROOT/rules/commander.md")" -le 1647 ]; wc_t "the commander rules are at most 1647 words" $?
wc_out="$(cat "$WN_ROOT/rules/commander.md" "$WN_ROOT/agents/claude-checker.md")" && ! grep -qi soldier <<<"$wc_out" && grep -qxF "Say captain and sailor; commands keep the old names." <<<"$wc_out"; wc_t "the captain's rules and the checker say sailor" $?
cb_passes "captain block passes every command in the commander rules" < <(grep -o '`[^`]*`' "$WN_ROOT/rules/commander.md" | tr -d '`')
: > "$WC/next-lines"; : > "$WC/gh-all"
mkdir -p "$WC/golive"; cp "$WN_ROOT"/scripts/{warcamp.sh,run-common.sh} "$WC/golive/"
printf '#!/usr/bin/env bash\nprintf "[%%s]" "$@"; exit 7\n' > "$WC/golive/warcamp-golive.sh"
wc_out="$(bash "$WC/golive/warcamp.sh" golive /d --deploy 'a b' 2>&1)"; wc_rc=$?
[ "$wc_rc" -eq 7 ] && [ "$wc_out" = "[/d][--deploy][a b]" ]; wc_t "golive hands its arguments and exit code to warcamp-golive.sh" $?

# R9: each state
wn_new working; wn_start "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
wn_has "a soldier turn with no end is working" "Rules $wn_ver $wn_sha" "feat  rex  soldier working  (review rounds: 1)" "next: "
[ "$(head -n 1 <<<"$wc_out")" = "Rules $wn_ver $wn_sha" ]; wc_t "next: the first line is the Rules line" $?
wn_new stopped; wn_start 2026-01-01T00:09:00Z; wn_has "after 2 hours it stopped without a result" "soldier stopped without a result" "new worktree"
wn_new dirty; echo x > "$W/wt/new.txt"; wn_has "uncommitted work" "uncommitted work" "git -C $W/wt status" "only files of the piece may have changed; then: git -C $W/wt add -A" "git -C $W/wt commit"
[[ "$wc_out" != *claude-checker* ]]; wc_t "next: no helper reads the diff before the review" $?
wn_new noreview; wn_drop '/"lane":"review"/d'
wn_has "never reviewed: reviewer headers and the run" "never reviewed" "cstack:claude-reviewer" "in the same step have cstack:claude-checker (Agent tool) run the piece's proof commands, unless it is a small fix" "charles-dir: $W/wt" "charles-plan: $W/wt/docs/specs/p.md" "charles-base: origin/main" "r1"
rm -r "$W/proj/.charles/runs/r1"; wn_has "with no run, init comes first" "never reviewed  (review rounds: 0)" "run-state.sh init $W/wt fast-flow"
wn_new late; wn_seen; echo z > "$W/wt/late.txt"; sl_git -C "$W/wt" add late.txt; sl_git -C "$W/wt" commit -qm late; wn_has "a commit after the last review" "late.txt changed after the last review" "charles-dir: $W/wt"
wn_new after; wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; wn_has "soldier work after the last review" "soldier work after the last review" "charles-dir: $W/wt"
wn_new running; wc_add start review rv2 r1 "{ts:\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"; wn_has "a review with no end is running" "review running"
wn_new unrec; wc_add start review rv2 r1; wc_add end review rv2 r1 '{rc:0}'
wn_send='to rex at once, word for word (j5_send_message), with this instruction: run each Repro before touching the code; where it shows the fault, '
wn_fix='write a test that fails, then fix it; where it does not, change nothing and send back the command and its output'
wn_brake='do not patch: rebuild that part another way, or cut it; where it does not, change nothing'
wn_has "a finished review nobody recorded" "a finished review is not recorded" \
  'With nothing Critical or Required in it and no failed proof command, record: CHARLES_RUN=r1 bash ' 'phase '"$W"'/wt review "0 proven, 0 dropped; open: 0"; else send every Critical and Required finding and failed proof '"$wn_send$wn_fix"'; when it answers, have cstack:claude-checker'
wn_has "then only the disputed and the dangerous Repros, then the record" 'run only the Repros rex calls wrong and every one on money, sign-in or data loss; k is the proven ones not fixed; then: CHARLES_RUN=r1 bash ' 'review "<n> proven, <m> dropped; open: <k>"'
[[ "$wc_out" != *"send them again"* ]]; wc_t "next: before the sailor worked again, nothing about an answer" $?
wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; wn_has "a sailor's answer does not hide the missing record, and is not asked for twice" "a finished review is not recorded" "rex worked after it: if that was its answer to the findings, do not send them again"
wc_add start review rv3 r1 "{ts:\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"; wn_has "a running review is told before an unrecorded one" "review running"
wn_round() { wc_add start review "$1" r1; wc_add end review "$1" r1 '{rc:0}'; }
wn_new brake; wn_round rv2; wn_round rv3; sed -i 's/^## Open items/- [00:30Z] review\n  ```\n  1 proven, 0 dropped; open: 1\n  ```\n\n&/' "$W/proj/.charles/runs/r1/RUN.md"
wn_has "two rounds recorded and one not: rebuild or cut" "a finished review is not recorded  (review rounds: 2)" "$wn_send$wn_brake"
[[ "$wc_out" != *"then fix it"* ]]; wc_t "next: and no patching" $?
wn_new open; sed -i 's/open: 0/open: 2/' "$W/proj/.charles/runs/r1/RUN.md"; wn_has "open findings go to the soldier" "findings open  (review rounds: 1)" "send every proven finding $wn_send$wn_fix"

# R10
wn_third() { local i; for i in 2 3; do wc_add start review "rv$i" r1; wc_add end review "rv$i" r1 '{rc:0}'
  sed -i 's/^## Open items/- [00:30Z] review\n  ```\n  1 proven, 0 dropped; open: 1\n  ```\n\n&/' "$W/proj/.charles/runs/r1/RUN.md"; done; }
wn_new third; wn_third; wn_has "from the third round, stop patching" "findings open  (review rounds: 3)" "stop patching and change the approach"
[[ "$wc_out" != *"send every proven finding"* ]]; wc_t "next: round three does not send findings again" $?

wn_new unpushed; wn_has "reviewed and not pushed" "reviewed and not pushed" "shipyard push $W/wt --title"
wn_new pending; wn_pr OPEN "$(wc_head)" "[$(wn_check build IN_PROGRESS)]"
wn_has "checks running: ship.sh right away, so a hold shows now" "pull request #7 open, checks running" "scripts/ship.sh $W/proj 7 --run r1 --commander \"" "\" --timeout 5400"
[[ "$wc_out" != *"gh pr checks"* ]]; wc_t "next: running checks are left to ship.sh" $?
wn_lock="$W/proj/.charles/ship-7.lock"; echo $$ > "$wn_lock"
wn_has "a live ship.sh is waited for" "ship.sh is already on it (pid $$" "wait for it"
[[ "$wc_out" != *"scripts/ship.sh"* ]]; wc_t "next: and no second ship.sh" $?
wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; wn_has "a live ship.sh is waited for once the checks passed" "checks passed" "ship.sh is already" "$wn_lock"
[[ "$wc_out" != *"scripts/ship.sh"* ]]; wc_t "next: and no second ship.sh after they passed" $?
wn_pr OPEN "$(wc_head)" "[$(wn_check build IN_PROGRESS)]"; mv "$wn_lock" "$W/proj/.charles/ship-8.lock"
wn_has "another pull request's live ship.sh does not hold this one up" "scripts/ship.sh $W/proj 7 --run r1" "--timeout 5400"
wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; wn_has "nor once the checks passed" "scripts/ship.sh $W/proj 7 --run r1"
[[ "$wc_out" != *"--check"* ]]; wc_t "next: and it is the merge, not a check" $?
wn_pr OPEN "$(wc_head)" "[$(wn_check build IN_PROGRESS)]"
rm "$W/proj/.charles/ship-8.lock"; echo 0 > "$wn_lock"; wn_has "pid 0 is no lock" "scripts/ship.sh $W/proj 7" "--timeout 5400"
bash -c 'echo $$' > "$wn_lock"; wn_has "a dead lock pid is no lock" "scripts/ship.sh $W/proj 7" "--timeout 5400"
echo junk > "$wn_lock"; wn_has "an unreadable lock pid is no lock" "scripts/ship.sh $W/proj 7" "--timeout 5400"
rm "$wn_lock"; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"
wn_has "running checks, run closed: reopen first" "run-state.sh reopen $W/proj --run r1, then bash " "--timeout 5400"
wn_new red; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED FAILURE),$(wn_check lint COMPLETED SUCCESS),{\"__typename\":\"StatusContext\",\"context\":\"vercel\",\"state\":\"ERROR\"}]"
wn_has "failed checks are named" "pull request #7 open, checks failed (build, vercel)" "gh pr checks 7"
wn_new nochecks; wn_pr OPEN "$(wc_head)"; wn_has "a PR with no checks is not passed" "pull request #7 open, no checks yet"
wn_new green; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"
wn_has "passed: the ship command" "pull request #7 open, checks passed" "scripts/ship.sh $W/proj 7 --run r1 --commander \""
wn_new behind; wn_pr OPEN "$(sl_git -C "$W/wt" rev-parse HEAD~1)"; wn_has "an open PR without the last commit is not pushed" "reviewed and not pushed" "#7"
wn_new merged; wn_pr MERGED "$(wc_head)"
wn_has "merged with the run open: go live, then close" "merged (#7), run still open" "shipyard golive $W/proj --deploy" "CHARLES_RUN=r1 bash" "run-state.sh close $W/wt"
printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wn_next
[ "$wc_rc" -eq 0 ] && [ "$wc_out" = "Rules $wn_ver $wn_sha"$'\n'"no open pieces" ]; wc_t "next: merged and closed is no piece" $?

# --- [next-github: shipyard-next] shipyard next: what GitHub answers
# R1: its commits went in through another branch's pull request
wn_new otherpr; wn_rest merged "$(sl_git -C "$W/wt" rev-parse HEAD~1)" "$(sl_git -C "$W/wt" rev-parse HEAD~1)"
wn_has "merged through another branch's pull request is merged" "merged (#7), run still open"
grep -qxF "api repos/{owner}/{repo}/commits/$(wc_head)/pulls --cache 3m" "$W/gh.log"; wc_t "next: asked by HEAD" $?
wn_new direct; wn_pr MERGED "$(wc_head)"; wn_next; ! grep -q '/commits/' "$W/gh.log"; wc_t "next: found by the branch, nothing more is asked" $?
wn_new head; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; wn_next; ! grep -q '/commits/' "$W/gh.log"; wc_t "next: nor for an open pull request that ends at HEAD" $?
# the branch was used again: its old pull request merged at HEAD, a newer open one holds HEAD too
wn_new reuse; wn_pr MERGED "$(wc_head)"; sed 's/7/5/' "$W/prs" > "$W/old"; wn_pr OPEN aaaa "[$(wn_check build COMPLETED SUCCESS)]"
jq -sc add "$W/prs" "$W/old" > "$W/both"; mv "$W/both" "$W/prs"; wn_rest open aaaa
wn_has "a newer open pull request that holds HEAD beats the merged one" "pull request #7 open"
wn_rest closed aaaa; wn_has "and without HEAD the merged one stands" "merged (#5), run still open"

# the one REST question by HEAD
wn_new middle; wn_pr OPEN aaaa "[$(wn_check build COMPLETED SUCCESS)]"; wn_rest open aaaa
wn_has "a middle commit of an open pull request is covered" "pull request #7 open, checks passed"
wn_rest closed aaaa; wn_has "a closed pull request holds nothing" "reviewed and not pushed (#7 lacks the last commit)"
wn_new fresh; wn_rest merged aaaa "$(wc_head)"; wn_has "the squash commit a merge left is not merged work" "reviewed and not pushed"
[[ "$wc_out" != *"merged (#"* ]]; wc_t "next: and says no merge" $?
wn_new unknown; printf 'gh: No commit found for SHA: %s (HTTP 422)\n' "$(wc_head)" > "$W/pulls-err"; wn_has "a commit GitHub does not have is not pushed" "reviewed and not pushed"
printf 'gh: Git Repository is empty. (HTTP 409)\n' > "$W/pulls-err"; wn_has "nor is one in an empty repo" "reviewed and not pushed"
for wn_e in 'gh: Server Error (HTTP 502)' 'gh: Validation Failed (HTTP 422)'; do
  printf '%s\n' "$wn_e" > "$W/pulls-err"; wn_has "a failed question by HEAD says so: $wn_e" "cannot read GitHub: $wn_e"
  [[ "$wc_out" != *"merged (#"* && "$wc_out" != *"not pushed"* ]]; wc_t "next: and guesses no state" $?
done
rm "$W/pulls-err"
for wn_e in '' 'junk' '{}'; do
  printf '%s' "$wn_e" > "$W/pulls"; wn_has "an unreadable reply by HEAD '$wn_e'" "cannot read GitHub: unreadable reply"
done
rm "$W/pulls"; touch "$W/pulls-hang"; wn_has "a hung question by HEAD times out" "cannot read GitHub: timed out after 2s"

# --- [next-checks: shipyard-next] shipyard next: the checks, kept answers
# the checks: only for the open pull request that holds HEAD, after the review steps
wn_new early; wn_pr OPEN "$(wc_head)"; wn_drop '/"lane":"review"/d'; wn_has "an unreviewed piece with an open pull request" "never reviewed"
! grep -q '^pr view' "$W/gh.log"; wc_t "next: the checks are not asked before the review" $?
wn_new openfix; wn_pr OPEN "$(wc_head)"; sed -i 's/open: 0/open: 2/' "$W/proj/.charles/runs/r1/RUN.md"; wn_has "open findings with an open pull request" "findings open"
! grep -q '^pr view' "$W/gh.log"; wc_t "next: nor while findings are open" $?
wn_new view; wn_pr OPEN "$(wc_head)"; printf 'HTTP 502: view down\n' > "$W/view-err"; wn_has "a failed question for the checks says so" "cannot read GitHub: HTTP 502: view down"
rm "$W/view-err"; for wn_e in '' 'junk' '[]' '{}'; do
  printf '%s' "$wn_e" > "$W/view"; wn_has "unreadable checks '$wn_e'" "cannot read GitHub: unreadable reply"
done
rm "$W/view"; touch "$W/view-hang"; wn_has "hung checks time out" "cannot read GitHub: timed out after 2s"

# GitHub's answers: kept for 3 minutes for reading, asked fresh before a push, checks or merge step
wn_kept() { grep '^api ' "$W/gh.log" | grep -c -- ' --cache 3m$'; }
wn_live() { grep '^api ' "$W/gh.log" | grep -vc -- ' --cache 3m$'; }
wn_q='api repos/{owner}/{repo}/pulls?head={owner}%3A'   # gh api would read a plain : before a branch named repo-x as its placeholder :repo
wn_new enc; sl_git -C "$W/wt" checkout -q -b 'fix#1&2'
wn_has "a branch with # and & is asked about" "never reviewed"
grep -qxF "${wn_q}fix%231%262&state=all&per_page=10 --cache 3m" "$W/gh.log"; wc_t "next: and it is percent-encoded" $?
wn_new kept; wn_drop '/"lane":"review"/d'; wn_next
[ "$(wn_kept)" = 2 ] && [ "$(wn_live)" = 0 ]; wc_t "next: a piece that only needs review is asked with --cache only" $?
wn_new stalenone; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; echo '[]' > "$W/head-kept"
wn_has "a kept 'no pull request' does not hide the one open by now" "pull request #7 open, checks passed"
[[ "$wc_out" != *"not pushed"* ]]; wc_t "next: and does not say to push" $?
grep -qx 'pr view 7 --json statusCheckRollup' "$W/gh.log"; wc_t "next: the checks are asked without --cache" $?
wn_new staleopen; wn_pr MERGED "$(wc_head)"
jq -nc --arg h "$(wc_head)" '[{number:7,state:"open",merged_at:null,head:{sha:$h}}]' > "$W/head-kept"
wn_has "a kept open pull request that is merged by now" "merged (#7), run still open"
! grep -q '^pr view' "$W/gh.log"; wc_t "next: and its checks are not asked" $?
wn_new stalesha; wn_rest merged aaaa; echo '[]' > "$W/pulls-kept"
wn_has "the question by HEAD is asked fresh too" "merged (#7), run still open"
for wn_e in '' 'junk' '{}'; do
  wn_new "badkept$wn_e"; wn_drop '/"lane":"review"/d'; printf '%s' "$wn_e" > "$W/head-kept"; printf '%s' "$wn_e" > "$W/pulls-kept"
  wn_has "an unreadable kept reply '$wn_e' is asked again" "never reviewed"
  [ "$(wn_kept)" = 2 ] && [ "$(wn_live)" = 2 ]; wc_t "next: once each, without --cache" $?
done
wn_new keptfail; touch "$W/gh-fail"; wn_next; [ "$(wn_kept)" = 1 ] && [ "$(wn_live)" = 0 ]; wc_t "next: a failed call is not asked again" $?
wn_new kepthang; touch "$W/head-hang"; wn_next; [ "$(wn_kept)" = 1 ] && [ "$(wn_live)" = 0 ]; wc_t "next: nor one that timed out" $?

# --- [next-unreadable: shipyard-next] shipyard next: outcomes, what cannot be read, waiting pieces
# the outcome `run-state.sh close` appends to the plan is not uncommitted work; any other edit is
for wnc in "" "## Outcome"; do
  wn_new "cut$wnc"; wn_start 2026-01-01T00:09:00Z; wn_pr MERGED "$(wc_head)"; [ -z "$wnc" ] || printf '\n%s\n\ndone\n' "$wnc" >> "$W/proj/.charles/runs/r1/RUN.md"
  if [ -n "$wnc" ]; then wn_has "a lane cut off after the merge, run closed: nothing open" "no open pieces"; else wn_has "a lane cut off after the merge, run open: close it" "merged (#7), run still open"; fi
done
wn_new outcome; mkdir -p "$W/wt/docs/specs"; printf '# plan\n' > "$W/wt/docs/specs/p.md"; sl_git -C "$W/wt" add -A; sl_git -C "$W/wt" commit -qm plan; wn_pr MERGED "$(wc_head)"
printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; printf '\n## Run outcome \xe2\x80\x94 2026-01-02\n\nmerged\n' >> "$W/wt/docs/specs/p.md"
wn_has "a closed run's outcome left in the plan is no piece" "no open pieces"
sed -i 's/^# plan/# changed/' "$W/wt/docs/specs/p.md"; wn_has "another edit in that file still is uncommitted work" "uncommitted work"

# unreadable is said, never guessed or left out
wn_new ghfail; touch "$W/gh-fail"; wn_has "a failed gh call says so" "feat  rex  cannot read GitHub: HTTP 502: bad gateway"
[[ "$wc_out" != *"not pushed"* ]]; wc_t "next: and guesses no state" $?
wn_new ghhang; touch "$W/gh-hang"; wn_t0=$SECONDS; wn_has "a hung gh call times out" "cannot read GitHub: timed out"
[ $((SECONDS - wn_t0)) -lt 15 ]; wc_t "next: and ends" $?
wn_new badrun; rm "$W/proj/.charles/runs/r1/RUN.md"; wn_has "a missing RUN.md is named" "cannot read" "r1/RUN.md"
wn_new gone; rm -rf "$W/wt"; wn_next "$W/proj"
[ "$wc_rc" -eq 0 ] && [[ "$wc_out" == *"feat  rex  cannot read the folder"* ]]; wc_t "next: a worktree with no folder is still listed" $?
wn_new badlog; chmod 000 "$W/proj/.charles/dispatches.jsonl"; wn_next
[ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"cannot list pieces: cannot read"* ]] && [[ "$wc_out" != *"no open pieces"* ]]; wc_t "next: an unreadable log is not no pieces" $?
chmod 600 "$W/proj/.charles/dispatches.jsonl"

# R8: what the last hand-out pass left waiting, cleaned, after the pieces
wn_new waiting; printf 'waiting: a  rex is busy\nnot this\nwaiting: b  \033[31mred\n' > "$W/wh/proj/waiting"
wn_w=$'\nwaiting: a  rex is busy\nwaiting: b  [31mred\nnext: shipyard handout'
wn_snap_w() { find "$W/wh" -type f -printf '%p %T@ %s\n' | sort; }
wn_before="$(wn_snap_w)"; wn_has "waiting pieces follow the pieces" "reviewed and not pushed" "$wn_w"
[[ "$wc_out" != *"not this"* ]] && [ "$(wn_snap_w)" = "$wn_before" ]; wc_t "next: only waiting lines, and the list is left alone" $?
wn_pr MERGED "$(wc_head)"; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"
wn_has "with no open piece it says both" "no open pieces$wn_w"
: > "$W/wh/proj/waiting"; wn_next; [[ "$wc_out" != *"shipyard handout"* ]]; wc_t "next: an empty waiting file adds nothing" $?

# the main checkout, a subfolder and no argument see the same, and nothing is written
wn_new where; sl_git -C "$W/proj" worktree add -q -b idle "$W/idle"
wn_snap() { find "$W/proj" "$W/wt" -type f -printf '%p %T@ %s\n' | sort; }
wn_next; wn_a="$wc_out"; touch "$W/wt/src/api.txt"; wn_before="$(wn_snap)"
wn_next "$W/proj"; [ "$wc_out" = "$wn_a" ] && [[ "$wc_out" != *idle* ]]; wc_t "next: the main checkout lists the same pieces, only where a soldier ran" $?
[ "$(wn_snap)" = "$wn_before" ]; wc_t "next: writes nothing" $?
wc_out="$(cd "$W/wt/src" && env PATH="$W/bin:$PATH" bash "$WCS" next 2>&1)"; wc_rc=$?; [ "$wc_out" = "$wn_a" ]; wc_t "next: with no argument, the current folder" $?
wn_next "$BOX/plain"; [ "$wc_rc" -eq 1 ] && [[ "$wc_out" == *"not a git repository"* ]]; wc_t "next: outside a repo says so" $?
grep -q '^pr view 7 --json statusCheckRollup$' "$WC/gh-all" && grep -q '^api .*/pulls?head=' "$WC/gh-all" && ! grep -qE -- '^pr list|--search|--json[ =]([a-zA-Z,]*,)?commits(,|$| )' "$WC/gh-all"; wc_t "next: no call is pr list, asks for commits or searches" $?
# the prose in front of each command goes, so the command itself is judged
cb_passes "captain block passes every command shipyard next printed" < <(sed 's/^next: //; s/.*own tests: //; s/\(check it\|record\|then\): /; /g' "$WC/next-lines" | sort -u)

# --- [handout-triggers: shipyard-push] hand-out triggers (ho_): a stub warcamp-handout.py that records how it was started -----------
HO="$BOX/ho"; mkdir -p "$HO/repo"; cp -r "$WN_ROOT/scripts" "$HO/scripts"
cat > "$HO/scripts/warcamp-handout.py" <<'EOF2'
import os, sys
def is_open(n):
    try:
        return os.get_inheritable(n)  # python's own handle on the script is not
    except OSError:
        return False
quiet = all(os.readlink(f"/proc/self/fd/{n}") == "/dev/null" for n in (0, 1, 2))
with open(os.path.join(os.path.dirname(__file__), "..", "ran"), "a") as f:
    f.write(f"{sys.argv[1]} session={os.getsid(0) == os.getpid()} quiet={quiet} fds={[n for n in range(3, 256) if is_open(n)]}\n")
EOF2
ho_line="handout session=True quiet=True fds=[]"
ho_ran() { # ho_ran N: N passes ran, each detached, silent and with no inherited fd
  local i; for i in $(seq 50); do [ "$(wc -l < "$HO/ran" 2>/dev/null || echo 0)" -ge "$1" ] && break; sleep 0.1; done
  sleep 0.3; [ "$(cat "$HO/ran" 2>/dev/null)" = "$(for i in $(seq "$1"); do echo "$ho_line"; done)" ]
}
ho_t() { if [ "$2" -eq 0 ]; then echo "  PASS  handout: $1"; pass=$((pass+1)); else echo "  FAIL  handout: $1: $(cat "$HO/ran" 2>/dev/null) ${3:-}"; fail=$((fail+1)); fi; }
git -C "$HO/repo" init -q
ho_state() { env WARCAMP_HOME="$HO/wh" CHARLES_NO_TASKS=1 bash "$HO/scripts/run-state.sh" "$@" 2>/dev/null; }
ho_id="$(ho_state init "$HO/repo" fast-flow goal)"
ho_a="$(ho_state phase "$HO/repo" plan)"; ho_arc=$?; sleep 0.5
[ ! -e "$HO/ran" ]; ho_t "no list, no pass" $?
mkdir -p "$HO/wh/proj"; : > "$HO/wh/proj/queue.jsonl"
ho_b="$(ho_state phase "$HO/repo" plan)"; ho_brc=$?
ho_ran 1 && [ "$ho_a" = "$ho_b" ] && [ "$ho_arc$ho_brc" = 00 ]; ho_t "a recorded phase starts one, with the same output and exit code" $? "$ho_a / $ho_b"
ho_c="$(ho_state close "$HO/repo" done --run "$ho_id" --force)"; ho_crc=$?
ho_ran 2 && [ "$ho_crc" -eq 0 ] && [[ "$ho_c" == *"closed run: $ho_id"* ]]; ho_t "closing a run starts one" $? "$ho_c"
rm "$HO/ran"; ho_wcs="$WCS"; WCS="$HO/scripts/warcamp.sh"
wc_new handout sergeant; : > "$W/wh/proj/queue.jsonl"; wc_commit src/api.txt; touch "$W/gh-fail"; wc_push; sleep 0.5
[ "$wc_rc" -eq 1 ] && [ ! -e "$HO/ran" ]; ho_t "a push that failed starts none" $? "$wc_out"
rm "$W/gh-fail"; wc_push
ho_ran 1 && [ "$wc_rc" -eq 0 ] && [[ "$wc_out" == "PUSHED "* ]] && [ "$(wc -l <<<"$wc_out")" -eq 1 ]; ho_t "a push that pushed starts one" $? "$wc_out"
WCS="$ho_wcs"

# --- [shipyard-rank] shipyard show, rank, recruit (wr_): temp WARCAMP_HOME and C13 settings, no network -------------
WR_="$BOX/wr_"; wr_wh="$WR_/wh"; wr_set="$WR_/settings.json"; wr_p="$WR_/proj"; mkdir -p "$WR_" "$wr_p"
wr_w() { env HOME="$WR_/home" WARCAMP_HOME="$wr_wh" WARCAMP_C13_SETTINGS="$wr_set" bash "$WCS" "$@" 2>&1; }
wr_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: ${wr_out:-}"; fail=$((fail+1)); fi; }
wr_q() { jq -e "$1" <<<"$wr_out" >/dev/null 2>&1; }
wr_snap() { { find "$wr_wh" -printf '%p %y %l\n' 2>/dev/null | sort; find "$wr_wh" -type f -exec cat {} + 2>/dev/null; cat "$wr_set"; } | sha256sum; }
wr_agent() { printf '# %s\n\nField: the %s.\n\n## Yours\n%b\n## Not yours\n- `docs/**`\n' "$1" "$1" "$2" > "$WR_/$1.md"; }

wr_out="$(wr_w show --json)"; wr_q '. == {projects: [], problems: []}'; wr_t "show with no soldiers is empty" $?

sl_git init -q -b main "$wr_p"; mkdir -p "$wr_p/app" "$wr_p/api" "$wr_p/scripts" "$wr_p/docs"
for f in app/1 app/2 app/3 api/1 scripts/engine-a.sh scripts/pack.sh docs/d; do echo x > "$wr_p/$f"; done
sl_git -C "$wr_p" add -A; sl_git -C "$wr_p" commit -qm base
printf '{"keep": {"n": 1.5, "s": "é"}, "cut": "\\ud83d", "providerInstances": {"other": {"driver": "x"}, "soldier-taken": {}}}\n' > "$wr_set"; chmod 640 "$wr_set"
wr_agent ann '- `app/**`: `src/`'; wr_agent bob '- `api/**`\n- `scripts/`: `engine-*.sh`'
wr_out="$(wr_w recruit "$wr_p" ann --agent-file "$WR_/ann.md")" && wr_out="$(wr_w recruit "$wr_p" bob --agent-file "$WR_/bob.md" --rank private)"
{ [ $? -eq 0 ] && cmp -s "$WR_/ann.md" "$wr_wh/proj/ann/agent.md" && [ "$(cat "$wr_wh/proj/ann/rank")" = rookie ] && [ "$(cat "$wr_wh/proj/bob/rank")" = private ] \
  && [ "$(readlink "$wr_wh/proj/ann/claude")" = "$WR_/home/.local/bin/warcamp-claude" ] && [ "$(cat "$wr_wh/proj/path")" = "$wr_p" ] && [ "$(stat -c %a "$wr_set")" = 640 ] \
  && python3 -c 'import json,sys; assert json.loads(open(sys.argv[1], "rb").read().decode())["cut"] == "\ud83d"' "$wr_set" \
  && jq -e --arg b "$wr_wh/proj/ann/claude" '.keep == {n: 1.5, s: "é"} and .providerInstances.other == {driver: "x"}
      and .providerInstances["soldier-ann"] == {driver: "claudeAgent", displayName: "ann", enabled: true, config: {binaryPath: $b}, environment: []}' <(sed 's/\\ud83d//' "$wr_set") >/dev/null; }
wr_t "recruit writes the soldier, the path file and the C13 account, and keeps the rest and the mode" $?

wr_no() { # wr_no LABEL TEXT args...: refused with TEXT, exit 1, nothing written
  local l="$1" x="$2" rc before; shift 2; before="$(wr_snap)"; wr_out="$(wr_w recruit "$wr_p" "$@")"; rc=$?
  { [ "$rc" -eq 1 ] && [[ "$wr_out" == *"$x"* ]] && [ "$(wr_snap)" = "$before" ]; }; wr_t "$l" $?
}
wr_agent cat '- `docs/**`'
cp -p "$wr_set" "$WR_/set.ok"; printf '{"a": "\377"}\n' > "$wr_set"
wr_no "recruit refuses a settings file with broken bytes and leaves it alone" "settings" cat --agent-file "$WR_/cat.md"; cp -p "$WR_/set.ok" "$wr_set"
wr_no "recruit refuses a bad name" "name" 'Bad_1' --agent-file "$WR_/cat.md"
wr_no "recruit refuses a name in use" "already" ann --agent-file "$WR_/cat.md"
wr_no "recruit refuses an existing account" "account" taken --agent-file "$WR_/cat.md"
printf '## Yours\n- `docs/**`\n' > "$WR_/nofield.md"; wr_no "recruit refuses an agent file with no Field line" "Field" cat --agent-file "$WR_/nofield.md"
printf 'Field: x\n## Yours\nnone\n## Not yours\n- `docs/**`\n' > "$WR_/nopath.md"; wr_no "recruit refuses an agent file with no path" "Yours" cat --agent-file "$WR_/nopath.md"
wr_no "recruit refuses a missing agent file" "agent file" cat --agent-file "$WR_/none.md"
wr_agent over '- `app/1`, `app/2`, `app/3`, `docs/d`'; wr_no "recruit refuses 70% overlap and names the soldier" "ann" cat --agent-file "$WR_/over.md"
cp "$wr_set" "$WR_/set.ok"; echo '{ZZMARK' > "$wr_set"; wr_no "recruit refuses unreadable settings" "settings" cat --agent-file "$WR_/cat.md"
[[ "$wr_out" != *ZZMARK* ]]; wr_t "the settings text is never printed" $?; cp "$WR_/set.ok" "$wr_set"
for n in c d e; do wr_agent "$n" "- \`nothing-$n/**\`"; wr_w recruit "$wr_p" "$n" --agent-file "$WR_/$n.md" >/dev/null; done
wr_no "recruit refuses a sixth soldier" "five" cat --agent-file "$WR_/cat.md"
rm -rf "$wr_wh/proj/c" "$wr_wh/proj/d" "$wr_wh/proj/e"

wr_out="$(wr_w rank proj/ann private --reason "did well")"
{ [ $? -eq 0 ] && [ "$(cat "$wr_wh/proj/ann/rank")" = private ] && jq -e '.from == "rookie" and .to == "private" and .reason == "did well" and .ts' "$wr_wh/proj/ann/ranks.jsonl" >/dev/null; }
wr_t "rank writes the rank and logs the change" $?
wr_bad=0; wr_before="$(wr_snap)"
for a in "proj/nobody private --reason r" "proj/ann general --reason r" "proj/ann sergeant --reason " "../proj/ann sergeant --reason r" "proj/ann sergeant"; do
  read -r w r f why <<<"$a"; wr_out="$(wr_w rank "$w" "$r" ${f:+"$f" "$why"})"; [ $? -eq 2 ] || wr_bad=1
done
{ [ "$wr_bad" -eq 0 ] && [ "$(wr_snap)" = "$wr_before" ]; }; wr_t "rank with an unknown soldier, rank or empty reason exits 2 and writes nothing" $?

# records by hand: each run has its own folder (r13 reuses r05's), and the soldier lines name a wrong run, as old logs do
mkdir -p "$wr_p/.charles"
python3 -I - "$wr_p/.charles" <<'EOF2'
import json, os, sys
c = sys.argv[1]; log = open(c + "/dispatches.jsonl", "w")
def ev(**k): log.write(json.dumps(k) + "\n")
def run(i, proofs=(0,), state="closed", who=("ann",), reopened=0, green=0, pr=None, late=False, refused=0, seat=None):
    r = "r%02d" % i; d = "/wr/wt%02d" % (seat or i); t = "2026-01-%02dT00:%%02d:00Z" % i; b = "feat%02d" % i
    for s in who:
        for e, m in (("start", 1), ("end", 2)):
            ev(ts=t % m, event=e, lane="implement", run=r + s, dir=d, branch=b, soldier=s, flow_run_id="wrong-run", rc=0)
    for e, m in (("start", 3), ("end", 4)):
        ev(ts=t % m, event=e, lane="review", run=r + "v", dir=d, branch=b, flow_run_id=r, rc=0)
    if green is not None:
        ev(ts=t % 5, event="green", dir=d, rc=0); ev(ts=t % 6, event="green", dir=d, rc=green)
    for _ in range(refused): ev(ts=t % 7, event="warcamp", action="refused", branch=b, soldiers=list(who), reason="x")
    if pr: ev(ts=t % 8, event="warcamp", action="pushed", branch=b, soldiers=list(who), pr="https://x/o/r/pull/%d" % pr)
    if late: ev(ts=t % 30, event="start", lane="implement", run=r + "late", dir=d, soldier="bob", flow_run_id=r)
    md = "# Run %s\n\n- goal: goal %d\n- started: %s\n\n## Phases\n\n" % (r, i, t % 0)
    md += "".join("- [00:0%dZ] review\n  ```\n%d proven, 0 dropped; open: 0\n  ```\n" % (n, x) for n, x in enumerate(proofs))
    md += "\n## Open items\n" + "\n## Previous outcome (superseded by reopen x)\n" * reopened
    if state != "open": md += "\n## Outcome\n\ndone\n" + ("\n## Abandoned\n" if state == "abandoned" else "") + "\nclosed: %s\n" % (t % 20)
    os.makedirs("%s/runs/%s" % (c, r)); open("%s/runs/%s/RUN.md" % (c, r), "w").write(md)
run(1, pr=1, late=True)                                       # +3 +2 +3 = 8
run(2, proofs=(1, 0), reopened=1, pr=2)                       # +1 +2 -6 -3 = -6
run(3, state="open", pr=3)                                    # 0
run(4, state="abandoned")                                     # 0
run(5, who=("ann", "bob"), green=1, pr=4, refused=2)          # +3, merged today
for i in range(6, 13): run(i, green=None)                     # 7 x +3 = 21
run(13, who=("cy",), green=None, seat=5)                      # +3 for cy alone, nothing of r05's
log.write('not json\n[1]\n{"event":"start","soldier":["x"],"dir":5}\n{"event":"end","lane":"review","flow_run_id":["a"],"rc":0}\n')
log.write('{"event":"start","lane":"implement","soldier":"ann","dir":"/g","ts":7}\n{"event":"end","lane":"review","flow_run_id":"../..","dir":"/g","rc":0}\n')
log.write('{"event":"end","lane":"review","flow_run_id":"junk","dir":"/g","rc":0}\n{"event":"warcamp","branch":["b"],"soldiers":3,"pr":4}\n')
os.makedirs(c + "/runs/junk"); open(c + "/runs/junk/RUN.md", "wb").write(b"\xff\x00garbage\n- [x] review\n```\n")
EOF2
wr_c() { GIT_COMMITTER_DATE="$1" sl_git -C "$wr_p" commit -q --allow-empty -m "$2"; }
wr_c 2026-01-01T00:00:00Z "one (#1)"; wr_c 2026-01-01T00:00:00Z "two (#2)"
wr_c 2026-01-02T00:00:00Z "Revert two"$'\n\n'"This reverts commit $(sl_git -C "$wr_p" rev-parse HEAD)."
wr_c "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "four (#4)"
sl_git -C "$wr_p" update-ref refs/remotes/origin/main HEAD
mkdir -p "$wr_wh/gone/zed" "$wr_wh/proj/.hid"; echo 'Field: z' > "$wr_wh/gone/zed/agent.md"; echo "$WR_/nowhere" > "$wr_wh/gone/path"; echo x > "$wr_wh/proj/.hid/agent.md"
mkdir -p "$wr_wh/proj/cy"; echo 'Field: cy' > "$wr_wh/proj/cy/agent.md"
printf -- '- check the lock\n\n' > "$wr_wh/proj/ann/lessons.md"; printf '\377boss\n' > "$wr_wh/proj/bob/rank"
wr_all() { wr_snap; find "$wr_p" -type f -exec sha256sum {} + | sort; }
wr_before="$(wr_all)"; wr_out="$(wr_w show --json)"; wr_rc=$?
[ "$wr_rc" -eq 0 ] && [ "$(wr_all)" = "$wr_before" ]; wr_t "show exits 0 and writes nothing" $?
wr_q '[.projects[].project] == ["gone", "proj"] and (.problems | length == 1 and (.[0] | contains("gone"))) and .projects[0].path == "'"$WR_"'/nowhere"
  and [.projects[0].soldiers[].name] == ["zed"] and [.projects[1].soldiers[].name] == ["ann", "bob", "cy"]'
wr_t "an unreadable project is named in problems and the others still show" $?
wr_q '.projects[1].soldiers[0] | .field == "the ann." and .rank == "private" and .lessons == ["check the lock"] and .points == 26 and .ready_for == null
  and (.missions | length == 13 and .[0].run == "r12" and .[-2].run == "r01" and .[-1].run == "junk") and .reflections == []'
wr_t "points count every mission, the JSON lists them, and soldiers are linked by graded folder" $?
[ "$(wr_w show proj | grep -cE '^ +[+-][0-9]+ +r[0-9]+ ')" -eq "$(jq '[.projects[1].soldiers[].missions[:10] | length] | add' <<<"$wr_out")" ]
wr_t "show without --json still lists the newest ten" $?
wr_q '.projects[1].soldiers[1] | .rank == "rookie" and .points == 3 and .ready_for == null and [.missions[].run] == ["r05"]'
wr_t "a shared mission pays each soldier the same, and a lane started after the close does not count" $?
wr_q '.projects[1].soldiers[2].missions | length == 1 and (.[0] | .run == "r13" and .branch == "feat13" and .pr == null and .why == ["+3 clean first review"])'
wr_t "a reused folder pays only the soldier whose turn that run's review was the first to grade" $?
wr_q '.projects[1].soldiers[0].missions | (map({(.run): .}) | add) as $m
  | $m.r05 == {run: "r05", goal: "goal 5", branch: "feat05", at: "2026-01-05T00:20:00Z", state: "closed", reviews: 1, proven: 0, first_clean: true, points: 3,
      why: ["+3 clean first review"], pr: "https://x/o/r/pull/4", merged: true, refused: 2}
  and $m.r03.points == 0 and $m.r03.state == "open" and $m.r03.why == [] and $m.r04.state == "abandoned" and $m.r04.points == 0'
wr_t "a mission carries its record; open and abandoned runs earn nothing" $?
for i in 06 07 08 09 10 11 12; do mv "$wr_p/.charles/runs/r$i" "$WR_/"; done
wr_out="$(wr_w show proj --json)"
wr_q '[.projects[].project] == ["proj"] and (.projects[0].soldiers[0] | (.missions | map({(.run): .}) | add) as $m
  | .points == 5 and $m.r01.points == 8 and $m.r01.why == ["+3 clean first review", "+2 green", "+3 merged 7 days, not reverted"]
  and $m.r02.points == -6 and $m.r02.why == ["+1 review passed after fixes", "+2 green", "-6 reverted", "-3 reopened"] and $m.r02.proven == 0 and $m.r02.reviews == 2)'
wr_t "points: clean, fixed, green, merged, reverted and reopened" $?
mv "$WR_"/r0[6-9] "$WR_"/r1[0-2] "$wr_p/.charles/runs/"
wr_out="$(wr_w rank proj/ann rookie --reason reset; wr_w show proj --json | jq -c '.projects[0].soldiers[0] | [.rank, .ready_for]')"
[[ "$wr_out" == *'["rookie","private"]' ]]; wr_t "ready_for names the next rank once its points are reached" $?
wr_out="$(wr_w show)"; [ $? -eq 0 ] && [[ "$wr_out" == *ann* && "$wr_out" == *"26 points"* && "$wr_out" == *"problem:"* ]]; wr_t "show without --json is a plain list" $?
wr_ship() { sed -i "s|^## Open items\$|- [00:09Z] ship\n  \`\`\`\n$2\n  \`\`\`\n&|" "$wr_p/.charles/runs/$1/RUN.md"; }
wr_green() { printf '{"ts":"2026-01-%sT00:07:00Z","event":"green","dir":"/wr/wt%s","rc":%s}\n' "$1" "$1" "$2" >> "$wr_p/.charles/dispatches.jsonl"; }
wr_both='pr: https://x/o/r/pull/99\nhead: abc\nmerge commit: cafe123'
wr_ship r06 "$wr_both"; wr_ship r07 "$wr_both"; wr_green 07 1; wr_ship r08 "$wr_both"; wr_green 08 0
wr_ship r09 'pr: https://x/o/r/pull/99\nhead: abc\nmerge commit: '; wr_ship r10 'pr: https://x/o/r/pull/99\nmerge commit: cafe123'
wr_out="$(wr_w show proj --json)"
wr_q '.projects[0].soldiers[0].missions | map({(.run): [.points, ([.why[] | select(. == "+2 green")] | length)]}) | add
  | [.r06, .r07, .r08, .r09, .r10] == [[5, 1], [5, 1], [5, 1], [3, 0], [3, 0]]'
wr_t "a ship phase with head and merge commit earns the green points once; an incomplete one earns nothing" $?

# --- [fifth-rank: shipyard-rank] the fifth rank, ranks raised by the hand-out pass, script recruits (wr_) -------------------------
wr_bad=0
for a in "deckhand=rookie" "sailor=private" "bosun=sergeant" "second mate=lieutenant" "first mate=first mate" "sergeant=sergeant"; do
  wr_w rank proj/ann "${a%=*}" --reason r >/dev/null && [ "$(cat "$wr_wh/proj/ann/rank")" = "${a#*=}" ] \
    && [ "$(tail -1 "$wr_wh/proj/ann/ranks.jsonl" | jq -r .to)" = "${a#*=}" ] || wr_bad=1
done
wr_out="$wr_bad"; [ "$wr_bad" -eq 0 ]; wr_t "rank takes stored words and sea names and stores the stored word" $?
echo admiral > "$wr_wh/proj/bob/rank"; echo "first mate" > "$wr_wh/proj/ann/rank"; echo lieutenant > "$wr_wh/proj/cy/rank"
wr_out="$(wr_w show proj)"; grep -q '^  ann  first mate  ' <<<"$wr_out" && grep -q '^  bob  deckhand  ' <<<"$wr_out" && grep -q '^  cy  second mate  ' <<<"$wr_out"
wr_t "show prints the sea names, and an unknown word is a deckhand" $?
wr_out="$(wr_w show proj --json)"; wr_q '[.projects[0].soldiers[].rank] == ["first mate", "rookie", "lieutenant"]'; wr_t "show --json keeps the stored words" $?
wr_agent mo '- `nothing-mo/**`'; wr_out="$(wr_w recruit "$wr_p" mo --agent-file "$WR_/mo.md" --rank "second mate")" && [ "$(cat "$wr_wh/proj/mo/rank")" = lieutenant ]
wr_t "recruit --rank takes a sea name" $?

PR="$WR_/pr"; pr_wh="$PR/wh"; mkdir -p "$PR/repo/.charles"
python3 -I - "$PR/repo/.charles" <<'EOF2'
import json, os, sys
c = sys.argv[1]; log = open(c + "/dispatches.jsonl", "w")
for i in range(20):  # 20 clean and green runs: 100 points
    r, d, t = "p%02d" % i, "/pr/%02d" % i, "2026-01-01T%02d:0%%d:00Z" % i
    for s in ("vet", "low"):
        for e, m in (("start", 1), ("end", 2)):
            log.write(json.dumps(dict(ts=t % m, event=e, lane="implement", run=r + s, dir=d, soldier=s, rc=0)) + "\n")
    log.write(json.dumps(dict(ts=t % 3, event="end", lane="review", run=r + "v", dir=d, flow_run_id=r, rc=0)) + "\n")
    log.write(json.dumps(dict(ts=t % 4, event="green", dir=d, rc=0)) + "\n")
    os.makedirs("%s/runs/%s" % (c, r))
    open("%s/runs/%s/RUN.md" % (c, r), "w").write("- [00:01Z] review\n  ```\n0 proven, 0 dropped; open: 0\n  ```\n## Outcome\nclosed: %s\n" % (t % 9))
EOF2
sl_git init -q "$PR/repo"
pr_sailor() { mkdir -p "$pr_wh/$1/$2"; echo "$PR/repo" > "$pr_wh/$1/path"; echo 'Field: f' > "$pr_wh/$1/$2/agent.md"; echo "$3" > "$pr_wh/$1/$2/rank"; }
pr_w() { env HOME="$WR_/home" WARCAMP_HOME="$pr_wh" WARCAMP_C13_SETTINGS="$PR/none.json" bash "$WCS" "$@" 2>&1; }
pr_sailor aaa vet rookie; mkdir "$pr_wh/aaa/vet/ranks.jsonl"  # cannot be written
pr_sailor abb vet rookie; mkdir "$pr_wh/abb/captain-block"      # cannot be read
pr_sailor bbb vet lieutenant; pr_sailor ccc low rookie; pr_sailor ddd vet private
echo '{"from":"sergeant","to":"private","reason":"by hand"}' > "$pr_wh/ddd/vet/ranks.jsonl"
wr_out="$(pr_w handout)"; wr_rc=$?
[ "$wr_rc" -eq 0 ] && grep -qxF 'bbb/vet: lieutenant -> first mate (points: 100)' <<<"$wr_out" && [ "$(cat "$pr_wh/bbb/vet/rank")" = "first mate" ] \
  && jq -e '.from == "lieutenant" and .to == "first mate" and .reason == "points: 100" and .ts' "$pr_wh/bbb/vet/ranks.jsonl" >/dev/null
wr_t "a hand-out pass raises a sailor whose points reach the next rank, up to first mate" $?
[ "$(cat "$pr_wh/ccc/low/rank")" = private ]; wr_t "a pass raises one step only" $?
[ "$(cat "$pr_wh/ddd/vet/rank")" = private ] && [ "$(wc -l < "$pr_wh/ddd/vet/ranks.jsonl")" -eq 1 ]; wr_t "a sailor lowered by hand stays there" $?
grep -q '^problem: aaa/vet: ' <<<"$wr_out" && [ "$(cat "$pr_wh/aaa/vet/rank")" = rookie ]; wr_t "a sailor that cannot be written stops nobody else" $?
wr_out="$(pr_w show abb)"; [ $? -eq 0 ] && [[ "$wr_out" == *"problem: abb: "* ]]; wr_t "a project with a flag that cannot be read is named, not fatal" $?
pr_w rank ddd/vet sergeant --reason up >/dev/null; wr_out="$(pr_w handout)"; [ "$(cat "$pr_wh/ddd/vet/rank")" = lieutenant ]
wr_t "raised by hand again, the points count again" $?

echo '{"from":"sergeant","to":"private","reason":"by hand"}' > "$pr_wh/ddd/vet/ranks.jsonl"; echo private > "$pr_wh/ddd/vet/rank"; pr_w rank ddd/vet private --reason same >/dev/null; pr_w handout >/dev/null
[ "$(cat "$pr_wh/ddd/vet/rank")" = private ]; wr_t "the same rank given again does not undo a lowering" $?
wr_out="$(WARCAMP_HOME="$pr_wh" WARCAMP_C13_SETTINGS="$PR/none.json" python3 -I -B - "$(dirname "$WCS")/warcamp-roster.py" 2>&1 <<'EOF2'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("r", sys.argv[1]); r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
folder, real = r.HOME + "/ccc/low", r.collect
r.set_rank(folder, "rookie", "test"); open(folder + "/ranks.jsonl", "w").close()
def slow(only):
    out = real(only)
    r.set_rank(folder, "lieutenant", "by hand")
    return out
r.collect = slow; r.promote()
print("rank:", r.rank_of(folder))
EOF2
)"; [ "$(tail -1 <<<"$wr_out")" = "rank: lieutenant" ]; wr_t "a rank raised by hand during a pass is not lowered by it" $?

# the limit of five and the 70% count only sailors the script did not recruit
wr_put() { mkdir -p "$wr_wh/proj/$1"; printf 'Field: f\n## Yours\n- `docs/**`\n' > "$wr_wh/proj/$1/agent.md"; }
rm -rf "$wr_wh/proj/mo"; for n in ann-3 deckhand-1 deckhand-2 deckhand-3; do wr_put $n; done
wr_agent new '- `docs/**`'; wr_out="$(wr_w recruit "$wr_p" new --agent-file "$WR_/new.md")"; [ $? -eq 0 ]; wr_t "script recruits count for neither the five nor the 70%" $?
wr_put zeta-2; wr_agent six '- `nothing-six/**`'; wr_out="$(wr_w recruit "$wr_p" six --agent-file "$WR_/six.md")"; [[ "$wr_out" == *"five"* ]]
wr_t "a numbered name with no sailor before the number counts" $?

# --- [reflect] shipyard reflect (rf_): temp WARCAMP_HOME, a fake claude, no network ------------------------------
RF="$BOX/rf_"; rf_wh="$RF/wh"; rf_p="$RF/zzrepo"; rf_h="$RF/home"; mkdir -p "$RF/bin" "$rf_p" "$rf_h" "$rf_wh/zzproj/quill"
# the fake finds its script in HOME: reflect passes almost nothing else of the environment
cat > "$RF/bin/claude" <<'EOF2'
#!/usr/bin/env python3
import json, os, sys, time
h = os.path.expanduser("~"); a = sys.argv[1:]; q = sys.stdin.read()
c = json.load(open(h + "/conf.json")); system = a[a.index("--append-system-prompt") + 1]
kind = ("read" if "Look the question up" in system else "cause" if "Name the one cause" in system else
        "edit" if "replace at most ONE line" in system else "grade" if "compare two lists" in system else "replay")
with open(h + "/calls.jsonl", "a") as f:
    f.write(json.dumps({"kind": kind, "args": a, "in": q, "env": sorted(os.environ), "cwd": os.listdir("."), "pid": os.getpid()}) + "\n")
if c.get("hang") == kind: time.sleep(60)
if c.get("freeze") == kind: os.kill(os.getppid(), 19); time.sleep(60)  # SIGSTOP: reflect cannot act on a stop
if c.get("touch") == kind: open(c["file"], "w").write("# rewritten meanwhile\n")
if c.get("fail") == kind: sys.exit(3)
def out(x): print(json.dumps({"type": "result", "result": x if isinstance(x, str) else "```json\n%s\n```" % json.dumps(x)}))
if kind == "cause": out({"cause": "no guard\x1b[31m " + "x" * 200, "question": c.get("question", "How should a lock be released when a process dies?"), "check": "grep for open locks"})
elif kind == "read":
    def use(i, u): print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": i, "name": "WebFetch", "input": {"url": u}}]}}))
    def res(i, e): print(json.dumps({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": i, "is_error": e}]}}))
    urls = ["https://ex.test/a", "https://ex.test/failed", "http://ex.test/plain", "https://ex.test/untitled", "https://ex.test/b", "https://ex.test/c", "https://ex.test/d"]
    for i, u in enumerate(urls): use("t%d" % i, u); res("t%d" % i, "failed" in u)
    out({"answer": "Use flock.", "sources": [{"url": u, "title": "T " + u.rsplit("/", 1)[1]} for u in urls + ["https://ex.test/never"] if "untitled" not in u]})
elif kind == "edit": out(c["edit"])
elif kind == "replay":
    arm = 1 if c.get("mark", "FLOCK") in q else 0
    hit, extra = arm, 0
    if "found" in c:
        run = q.split("\n+change ")[1].split("\n")[0]
        hit = c["found"].get(run, [0, 0])["FLOCK" in q]; extra = c.get("extra", [0, 0])["FLOCK" in q]
    out([{"title": "lock", "file": "f", "why": "w"}] * hit + [{"title": "other", "file": "g", "why": "w"}] * extra)
else:
    n = q.split("RAISED:")[1].count(". lock (")
    out([{"proven": i, "raised": i} for i in range(n)] + [{"proven": 99, "raised": 0}])
EOF2
chmod +x "$RF/bin/claude"
sl_git init -q -b main "$rf_p"; mkdir -p "$rf_p/app" "$rf_p/.charles"; echo base > "$rf_p/app/base"; sl_git -C "$rf_p" add app; sl_git -C "$rf_p" commit -qm base
rf_base="$(sl_git -C "$rf_p" rev-parse HEAD)"
rf_run() { # rf_run ID PR-NUMBER STATE PROVEN MERGED [CLOSED-AT]
  local r="$1" head d="/rf/$1" at="${6:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" e
  sl_git -C "$rf_p" checkout -q -b "b-$r" "$rf_base"; echo "change $r" > "$rf_p/app/$r"; sl_git -C "$rf_p" add app; sl_git -C "$rf_p" commit -qm "$r"
  head="$(sl_git -C "$rf_p" rev-parse HEAD)"; sl_git -C "$rf_p" checkout -q main
  [ "$5" = 0 ] || sl_git -C "$rf_p" commit -q --allow-empty -m "$r (#$2)"
  { for e in start end; do printf '{"ts":"2026-01-01T00:0%s:00Z","event":"%s","lane":"implement","run":"%s-i","dir":"%s","branch":"b-%s","soldier":"quill"}\n' "$2" "$e" "$r" "$d" "$r"; done
    printf '{"ts":"2026-01-01T00:0%s:30Z","event":"end","lane":"review","rc":0,"dir":"%s","branch":"b-%s","flow_run_id":"%s","head":"%s","review":{"findings":[{"severity":"Required","title":"zzfinding lock stays","file":"%s/app/%s:4","repro":"ZZREPRO"},{"severity":"Nit","title":"zznit","file":"x","repro":"y"}]}}\n' "$2" "$d" "$r" "$r" "$head" "$d" "$r"
    printf '{"ts":"2026-01-01T00:0%s:40Z","event":"warcamp","action":"pushed","branch":"b-%s","soldiers":["quill"],"pr":"https://x/o/r/pull/%s"}\n' "$2" "$r" "$2"
  } >> "$rf_p/.charles/dispatches.jsonl"
  mkdir -p "$rf_p/.charles/runs/$r"
  { printf '# Run\n\n- goal: goal %s\n\n## Phases\n\n- [00:01Z] review\n  ```\n%s proven, 0 dropped; open: 0\n  ```\n\n## Open items\n' "$r" "$4"
    case "$3" in closed) printf '\n## Outcome\n\ndone\n\nclosed: %s\n' "$at" ;; abandoned) printf '\n## Outcome\n\n## Abandoned\n' ;; esac
  } > "$rf_p/.charles/runs/$r/RUN.md"
}
rf_run r1 1 closed 1 1 2026-01-01T01:00:00Z; rf_run r2 2 closed 1 1; rf_run rclean 3 closed 0 1; rf_run ropen 4 open 1 1; rf_run rgone 5 abandoned 1 1; rf_run runmerged 6 closed 1 0
sl_git -C "$rf_p" update-ref refs/remotes/origin/main main
echo "$rf_p" > "$rf_wh/zzproj/path"
printf '# quill\n\nField: locks.\n\n## Yours\n- `app/**`\n' > "$rf_wh/zzproj/quill/agent.md"
rf_l="$rf_wh/zzproj/quill/lessons.md"; rf_j="$rf_wh/zzproj/quill/reflections.jsonl"
rf_old='- check that every lock is released on each error path'; rf_new='- release each lock with FLOCK so a dead one frees it'
printf '# Lessons\n%s\n- second line\n' "$rf_old" > "$RF/lessons.orig"
rf_conf() { jq -nc --arg o "$rf_old" --arg n "$rf_new" '{edit: {old: $o, new: $n}}' | jq -c "${1:-.}" > "$rf_h/conf.json"; }
rf_reset() { cp "$RF/lessons.orig" "$rf_l"; rm -f "$rf_j"; : > "$rf_h/calls.jsonl"; rf_conf "${1:-.}"; }
rf_env() { env HOME="$rf_h" PATH="$RF/bin:$PATH" WARCAMP_HOME="$rf_wh" ANTHROPIC_API_KEY=zzkey RF_OTHER=1 "$@"; }
rf_w() { rf_out="$(rf_env timeout 60 bash "$WCS" reflect "$@" 2>"$RF/err")"; rf_rc=$?; }
rf_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: rc=${rf_rc:-} ${rf_out:-} $(tail -n 3 "$RF/err" 2>/dev/null) $(tail -n 1 "$rf_j" 2>/dev/null)"; fail=$((fail+1)); fi; }
rf_n() { jq -s --arg k "$1" 'map(select($k == "" or .kind == $k)) | length' "$rf_h/calls.jsonl"; }
rf_last() { tail -n 1 "$rf_j" | jq -e --arg n "$rf_new" --arg o "$rf_old" "$1" >/dev/null 2>&1; }
rf_same() { cmp -s "$RF/lessons.orig" "$rf_l"; }
rf_repo() { { sl_git -C "$rf_p" for-each-ref; sl_git -C "$rf_p" status --porcelain; find "$rf_p" -type f -not -path '*/.git/*' -exec sha256sum {} +; } | sha256sum; }

cp "$rf_p/.charles/dispatches.jsonl" "$RF/log"
rf_reset; rf_w zzproj rclean
[ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "NOTHING TO LEARN zzproj/quill:"* ]] && [ "$(rf_n '')" -eq 0 ] && rf_same && rf_last '.state == "done" and (.note | contains("proved nothing")) and .kept == null and .failed == false'
rf_t "reflect: a clean first review is recorded and calls no model" $?

rf_bad=0; rm -f "$rf_j"
for a in "ropen is open" "rgone is abandoned" "runmerged not merged" "nope unknown run"; do
  rf_w zzproj "${a%% *}"; { [ "$rf_rc" -eq 1 ] && [[ "$rf_out" == "REFUSED: "*"${a#* }"* ]]; } || rf_bad=1
done
[ "$rf_bad" -eq 0 ] && [ ! -e "$rf_j" ] && [ "$(rf_n '')" -eq 0 ] && rf_same; rf_t "reflect: an open, abandoned, unmerged or unknown run is refused and writes nothing" $?

rf_reset; rf_before="$(rf_repo)"; rf_w zzproj r2
[ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "KEPT zzproj/quill: ${rf_new#- } (12 of 12, was 0)"$'\n'"check: grep for open locks" ]] \
  && [ "$(cat "$rf_l")" = "$(printf '# Lessons\n%s\n- second line' "$rf_new")" ] && [ "$(rf_n replay)" -eq 24 ] && [ "$(rf_n grade)" -eq 12 ] \
  && rf_last '.run == "r2" and .state == "done" and .failed == false and .kept == ($n[2:]) and .tossed == null and .before == [0,12] and .after == [12,12] and .past == [12,12] and .old == $o and (.wrong | length <= 90 and startswith("no guard"))' \
  && [ "$(jq -sr 'map(.state) | join(",")' "$rf_j")" = running,done ] && [ "$(rf_repo)" = "$rf_before" ] && [ "$(ls -A "$rf_wh/zzproj/quill" | tr '\n' ' ')" = "agent.md lessons.md reflections.jsonl " ]
rf_t "reflect: a better line is kept, scored, and only the journal and lessons.md are written" $?
[ "$(tail -n 1 "$rf_j" | jq -c .read)" = '[{"title":"T a","url":"https://ex.test/a"},{"title":"T b","url":"https://ex.test/b"},{"title":"T c","url":"https://ex.test/c"}]' ]
rf_t "reflect: only pages really fetched, https and titled, at most three, are recorded" $?
jq -se 'map(select(.kind == "read")) | length == 1 and (.[0] | .in == "How should a lock be released when a process dies?"
  and ([.args[] | select(test("zzfinding|zzproj|zzrepo|quill|app/|ZZREPRO"; "i"))] == [])
  and .args[(.args | index("--tools")) + 1] == "WebSearch,WebFetch" and .args[(.args | index("--allowedTools")) + 1] == "WebSearch,WebFetch")' "$rf_h/calls.jsonl" >/dev/null
rf_t "reflect: the web call gets the question and nothing else" $?
jq -se 'all(.[]; (.env - ["HOME","PATH","LANG","TERM","CLAUDE_CONFIG_DIR","CLAUDE_CODE_OAUTH_TOKEN","LC_CTYPE"]) == [] and .cwd == []
    and (.args as $a | ($a | index("--strict-mcp-config")) != null and $a[($a | index("--setting-sources")) + 1] == "" and $a[($a | index("--model")) + 1] == "sonnet"
      and (.kind == "read" or $a[($a | index("--tools")) + 1] == "")) and (.in | (contains("ZZREPRO") or contains("zznit")) | not))' "$rf_h/calls.jsonl" >/dev/null
rf_t "reflect: every call has a bare environment (no API key), an empty folder, no tools and no repro" $?
rf_w zzproj r2; [ "$rf_rc" -eq 0 ] && [[ "$rf_out" == *"already reflected"* ]] && [ "$(wc -l < "$rf_j")" -eq 2 ]; rf_t "reflect: a finished run is skipped and said so" $?

rf_w --undo zzproj/quill; [ "$rf_rc" -eq 0 ] && rf_same && rf_last '.run == "r2" and .kept == null and .note == "undone" and .past == [0,12]'
rf_t "reflect: --undo puts the old line back and records it" $?
rf_w --undo zzproj/quill; [ "$rf_rc" -eq 1 ] && [[ "$rf_out" == *"nothing to undo"* ]] && rf_same; rf_t "reflect: --undo says when there is nothing to undo" $?
rf_reset; rf_w zzproj r2; sed -i 's/FLOCK/flock/' "$rf_l"; cp "$rf_l" "$RF/changed"; rf_w --undo zzproj/quill
[ "$rf_rc" -eq 1 ] && [[ "$rf_out" == *"has changed"* ]] && cmp -s "$rf_l" "$RF/changed"; rf_t "reflect: --undo leaves a line that changed since" $?

rf_reset; sed -i 's/$/\r/' "$rf_l"; cp "$rf_l" "$RF/crlf"; rf_w zzproj r2; [[ "$rf_out" == "KEPT "* ]] && ! cmp -s "$rf_l" "$RF/crlf" && rf_w --undo zzproj/quill && cmp -s "$rf_l" "$RF/crlf"
rf_t "reflect: keep and undo leave Windows line ends byte for byte" $?

rf_reset '.mark = "NOWHERE"'; rf_w zzproj r2
[ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "NO CHANGE zzproj/quill: it does not find 5% more (0 of 12, was 0)"* ]] && rf_same && rf_last '.kept == null and .tossed == ($n[2:]) and .past == null and .after == [0,12]'
rf_t "reflect: a line that is no better is thrown away and the file is byte for byte the same" $?

rf_case() { # rf_case LABEL NOTE CONF
  rf_reset "$3"; rf_w zzproj r2; [ "$rf_rc" -eq 0 ] && rf_same && rf_last ".kept == null and .note == \"$2\""; rf_t "reflect: $1" $?; }
rf_log="$rf_p/.charles/dispatches.jsonl"
rf_three() { jq -c --arg r "$1" 'if .flow_run_id == $r then .review.findings |= [.[0], .[0], .[0]] else . end' "$RF/log" > "$rf_log"; } # rf_three RUN: it has 3 findings
rf_three r2; rf_case "a line that finds fewer on the other missions is not kept" "it finds fewer on the other missions" '.found = {r2: [0,3], r1: [1,0]}'
rf_three runmerged; rf_case "a line that is better on no more missions than worse is not kept" "it does not do better on more missions than it does worse" '.found = {runmerged: [0,3], r2: [1,0]}'
cp "$RF/log" "$rf_log"
rf_case "a line that raises over a quarter more other items is not kept" "it raises over a quarter more other items" '.found = {r2: [0,1], r1: [0,1], runmerged: [0,1], ropen: [0,1], rgone: [0,1]} | .extra = [4,6]'
rf_reset '.found = {r2: [0,1], r1: [0,1], runmerged: [0,1], ropen: [0,1], rgone: [0,1]} | .extra = [4,5]'; rf_w zzproj r2
[[ "$rf_out" == "KEPT "* ]]; rf_t "reflect: exactly a quarter more other items is still kept" $?
sed -i 's/^- goal:.*/&\n- started: 2026-02-01T00:00:00Z/' "$rf_p/.charles/runs/ropen/RUN.md" "$rf_p/.charles/runs/rgone/RUN.md"
rf_reset; rf_w zzproj r1
jq -se '[.[] | select(.kind == "replay") | .in | capture("\n\\+change (?<r>\\w+)").r] | unique | length == 4 and (index("r1") != null)' "$rf_h/calls.jsonl" >/dev/null
rf_t "reflect: four missions are replayed, this one included even when it is older" $?

# --- [reflect-refused: reflect] shipyard reflect: refused lines, failures, stops, show
rf_bad=""
for a in '.edit.new = .edit.old + " and more"' '.edit.new = "- a\n- b"' '.edit.new = "- see https://e.test"' '.edit.old = "- not in the file"' \
  '.edit.old = "# Lessons" | .edit.new = "- x"' '.edit.new = "- run `x` first"' '.edit.new = "- costs $5"' '.edit.new = "no dash"' '.edit.new = "- ask for review"' '.edit.new = "- esc \u001b"' '.edit = null'; do
  rf_reset "$a"; rf_w zzproj r2
  { [ "$rf_rc" -eq 0 ] && rf_same && [ "$(rf_n replay)" -eq 0 ] && rf_last '.note == "no usable new line" and .tossed == null and .new == null'; } || rf_bad="$rf_bad [$a]"
done
rf_reset; printf '%s\n' "$rf_old" >> "$rf_l"; cp "$rf_l" "$RF/changed"; rf_w zzproj r2
{ cmp -s "$rf_l" "$RF/changed" && rf_last '.note == "no usable new line" and .tossed == null'; } || rf_bad="$rf_bad [old line twice]"
rf_out="$rf_bad"; [ -z "$rf_bad" ]; rf_t "reflect: a longer line, two lines, a URL, a missing old line and the rest are refused" $?

rf_bad=""
for q in 'how does zzproj lock' 'how does Quill lock' 'zzrepo locks' 'what is in app/x' 'see www.e.test' 'why does run-state.sh hang' 'is dash.e.test up' 'mail a@b.test' 'error 500 handling' "$(printf 'w%.0s' {1..201})" 'why zzfinding lock stays'; do
  rf_reset; rf_conf ".question = \"$q\" | .mark = \"NOWHERE\""; rf_w zzproj r2
  { [ "$(rf_n read)" -eq 0 ] && [ "$(rf_n edit)" -eq 1 ] && rf_last '(.note | contains("question not sent")) and .read == [] and .tossed != null'; } || rf_bad="$rf_bad [$q]"
done
rf_out="$rf_bad"; [ -z "$rf_bad" ]; rf_t "reflect: a question with a name, path, URL, @, number, finding or over 200 characters is never sent" $?

rf_reset; rm "$rf_l"; rf_w zzproj r2
[ "$rf_rc" -eq 0 ] && [ ! -e "$rf_l" ] && [ "$(rf_n '')" -eq 1 ] && rf_last '.note == "no lessons.md" and (.wrong | length > 0)'
rf_t "reflect: with no lessons.md the cause is recorded and no file is made" $?

rf_reset '.fail = "replay"'; rf_w zzproj r2
[ "$rf_rc" -eq 1 ] && rf_same && rf_last '.state == "done" and .failed == true and .kept == null and (.note | contains("exited 3")) and .tossed != null'
rf_t "reflect: a call that fails twice keeps nothing and ends the record" $?
: > "$rf_h/calls.jsonl"; rf_conf; rf_w zzproj
[ "$rf_rc" -eq 0 ] && rf_same && [ "$(rf_n '')" -eq 0 ] && [ "$(jq -sr 'map(select(.run == "r2")) | length' "$rf_j")" -eq 2 ]
rf_t "reflect: without a run a failed one is not tried again" $?
rf_reset '.fail = "cause"'; rf_w zzproj; rf_w zzproj
[ "$rf_rc" -eq 0 ] && [ "$rf_out" = "NOT FINISHED zzproj/quill: name run r2 to try it again" ]; rf_t "reflect: a failed one is named, not called nothing to learn" $?
rf_conf
mkdir -p "$rf_wh/zzproj/bram"; printf 'Field: docs.\n## Yours\n- `docs/**`\n' > "$rf_wh/zzproj/bram/agent.md"
jq -c 'if (.run // "") == "r2-i" then ., (.soldier = "bram") else . end' "$RF/log" > "$rf_p/.charles/dispatches.jsonl"
: > "$rf_h/calls.jsonl"; rf_w zzproj
[[ "$rf_out" == *"zzproj/quill: not finished"* ]] && [ "$(jq -sr 'map(select(.run == "r2")) | length' "$rf_j")" -eq 2 ] && [ -e "$rf_wh/zzproj/bram/reflections.jsonl" ]
rf_t "reflect: without a run, a run another soldier still needs does not retry the failed one" $?
rm -rf "$rf_wh/zzproj/bram"; cp "$RF/log" "$rf_p/.charles/dispatches.jsonl"
rf_w zzproj r2; [ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "KEPT "* ]] && rf_last '.failed == false'
rf_t "reflect: naming the run tries a failed one again" $?
rf_reset; jq -c 'if .flow_run_id == "r2" then del(.review) else . end' "$RF/log" > "$rf_p/.charles/dispatches.jsonl"
rf_w zzproj r2; [ "$rf_rc" -eq 1 ] && [ "$(rf_n '')" -eq 0 ] && rf_last '.failed == true and (.note | contains("cannot be read"))'
rf_t "reflect: findings that cannot be read end as failed" $?
rf_reset; jq -c 'if .flow_run_id == "r2" then .review.findings |= map(select(.severity == "Nit")) else . end' "$RF/log" > "$rf_p/.charles/dispatches.jsonl"
rf_w zzproj r2; [ "$rf_rc" -eq 1 ] && rf_last '.failed == true and (.note | contains("cannot be read"))'
rf_t "reflect: a proven finding the log does not hold is not called nothing" $?
cp "$RF/log" "$rf_p/.charles/dispatches.jsonl"

rf_reset '.hang = "cause"'; rf_t0=$SECONDS; WARCAMP_REFLECT_TIMEOUT=1 rf_w zzproj r2
[ "$rf_rc" -eq 1 ] && [ $((SECONDS - rf_t0)) -lt 30 ] && rf_last '.state == "done" and .failed == true and (.note | contains("ran over"))'; rf_t "reflect: each call has a time limit" $?

rf_start() { rf_reset '.hang = "cause"'
  rf_env bash "$WCS" reflect zzproj r2 > "$RF/out" 2>"$RF/err" & rf_bg=$!
  for _ in {1..200}; do [ -s "$rf_h/calls.jsonl" ] && break; sleep 0.05; done
  rf_child="$(jq -r .pid "$rf_h/calls.jsonl")"
  rf_py="$(ps -o ppid= -p "$rf_child" | tr -d ' ')"; }
rf_start
rf_w zzproj r2; [ "$rf_rc" -eq 1 ] && [[ "$rf_out" == "REFUSED: zzproj/quill: "*"already running"* ]] && [ "$(wc -l < "$rf_j")" -eq 1 ]
rf_t "reflect: a second one for the same soldier is refused and writes nothing" $?
kill -TERM "$rf_py"; wait "$rf_bg"; rf_rc=$?; rf_out="$(cat "$RF/out")"
[ "$rf_rc" -eq 1 ] && rf_last '.state == "done" and .failed == true and .note == "stopped by SIGTERM"' && ! kill -0 "$rf_child" 2>/dev/null
rf_t "reflect: a stop signal leaves a done record and no child" $?
rf_start; kill -KILL "$rf_py"; wait "$rf_bg" 2>/dev/null; kill -KILL "$rf_child" 2>/dev/null
rf_conf; rf_w zzproj r2; [ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "KEPT "* ]]; rf_t "reflect: the lock of a dead process does not hold" $?

rf_reset ".touch = \"replay\" | .file = \"$rf_l\""; rf_w zzproj r2
[ "$(cat "$rf_l")" = "# rewritten meanwhile" ] && rf_last '.kept == null and .note == "lessons.md changed meanwhile"'; rf_t "reflect: a lessons.md changed during the replay is left alone" $?

jq -c 'select(.flow_run_id == "r2" or (.run // "") == "r2-i" or .branch == "b-r2")' "$RF/log" > "$rf_log"
rf_reset; rf_w zzproj r2
[ "$rf_rc" -eq 0 ] && rf_same && [ "$(rf_n replay)" -eq 0 ] && rf_last '.note == "fewer than 2 missions to replay" and .tossed != null'; rf_t "reflect: with fewer than 2 missions to replay nothing is kept" $?
mkdir -p "$rf_wh/zzproj/bram"; printf 'Field: docs.\n## Yours\n- `docs/**`\n' > "$rf_wh/zzproj/bram/agent.md"
{ cat "$rf_log"; jq -c 'select(.flow_run_id == "r1" or (.run // "") == "r1-i" or .branch == "b-r1") | if .soldier then .soldier = "bram" else . end' "$RF/log"; } > "$RF/two"; cp "$RF/two" "$rf_log"
rf_reset; rf_w zzproj r2
[[ "$rf_out" == "KEPT "*"(6 of 6, was 0)"* ]]; rf_t "reflect: with one mission of its own it adds the other soldiers' missions" $?
jq -c 'if .flow_run_id == "r2" then .review.findings[0].file = "docs/x.md" else . end | if (.run // "") == "r2-i" then ., (.soldier = "bram") else . end' "$RF/log" > "$rf_log"
rf_reset; rf_w zzproj r2
[[ "$rf_out" == *"NOTHING TO LEARN zzproj/quill: no finding is in this soldier's files"* && "$rf_out" != *"NOTHING TO LEARN zzproj/bram"* ]]; rf_t "reflect: a finding goes to the soldier whose paths hold its file" $?
rm -rf "$rf_wh/zzproj/bram"; cp "$RF/log" "$rf_log"
rf_head="$(jq -r 'select(.flow_run_id == "r2") | .head' "$RF/log")"
sl_git -C "$rf_p" checkout -q -b big b-r2; head -c 100000 /dev/zero | tr '\0' a > "$rf_p/app/big"; sl_git -C "$rf_p" add app; sl_git -C "$rf_p" commit -qm big
sed -i "s/$rf_head/$(sl_git -C "$rf_p" rev-parse HEAD)/" "$rf_log"; sl_git -C "$rf_p" checkout -q main
rf_reset; rf_w zzproj r2
jq -se 'map(select(.kind == "replay")) | length > 0 and all(.[]; .in | contains("+change r2") | not)' "$rf_h/calls.jsonl" >/dev/null; rf_t "reflect: a diff over 90,000 characters is skipped" $?
cp "$RF/log" "$rf_log"
rf_main="$(sl_git -C "$rf_p" rev-parse main)"; sl_git -C "$rf_p" merge -q --no-ff -m "merge r2" b-r2; sl_git -C "$rf_p" commit -q --allow-empty -m later; sl_git -C "$rf_p" update-ref refs/remotes/origin/main main
rf_reset; rf_w zzproj r2; sl_git -C "$rf_p" reset -q --hard "$rf_main"; sl_git -C "$rf_p" update-ref refs/remotes/origin/main main
jq -se 'any(.[]; .kind == "replay" and (.in | contains("+change r2")))' "$rf_h/calls.jsonl" >/dev/null; rf_t "reflect: a branch merged with a merge commit still has its diff" $?

rf_reset; rf_w zzproj
[ "$rf_rc" -eq 0 ] && [ "$(jq -sr 'map(.run) | join(",")' "$rf_j")" = r2,r2,rclean,rclean ]
rf_t "reflect: without a run it takes the merged runs of the last day, oldest first" $?
rf_w zzproj; [ "$rf_rc" -eq 0 ] && [[ "$rf_out" == "NOTHING TO LEARN zzproj:"* ]]; rf_t "reflect: nothing left says so" $?

# show --json: first_clean and reflections; the journal is untrusted text
rf_show() { rf_out="$(rf_env bash "$WCS" show zzproj --json 2>"$RF/err")"; rf_rc=$?; }
rf_q() { [ "$rf_rc" -eq 0 ] && jq -e ".projects[0].soldiers[0] | $1" <<<"$rf_out" >/dev/null 2>&1; }
sed -i '/proven, 0 dropped/d' "$rf_p/.charles/runs/rgone/RUN.md"
rf_show; rf_q '.missions | (map({(.run): .first_clean}) | add) | .r2 == false and .rclean == true and .rgone == null'
rf_t "show: first_clean is false, true, or null when it cannot be told" $?
rf_jr() { jq -nc --arg r "$1" --arg s "$2" --arg at "${3:-2026-01-01T00:00:00Z}" '{run:$r,state:$s,at:$at}'; }
{ echo 'not json'; echo '[1]'; echo '{"run":5,"state":"done"}'; rf_jr a done; rf_jr b done; rf_jr c done; rf_jr d done; rf_jr e done
  rf_jr f running; rf_jr g running "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; rf_jr gone bogus
  jq -nc '{run:"a",state:"done",at:7,wrong:("x\u001b" + "y" * 200),check:["no"],kept:5,tossed:null,past:[1,"2"],before:[true,2],after:[3,4],failed:"yes",old:"o",new:"n",note:"n",extra:1,
    read:[{title:"T",url:"https://ex.test/a"},{title:"U",url:"http://ex.test/b"},{title:"V",url:"javascript:1"},{title:9,url:"https://ex.test/c"},"s"]}'
} > "$rf_j"
rf_show; rf_q '.reflections | [.[].run] == ["a","g","e","d","c"] and .[0] == {run:"a",at:null,state:"done",wrong:("x " + "y" * 88),check:null,kept:null,tossed:null,past:null,before:null,after:[3,4],failed:null,
    read:[{title:"T",url:"https://ex.test/a"},{title:null,url:"https://ex.test/c"}]}'
rf_t "show: five reflections, newest line per run, known fields and types only, an old running one left out" $?
rm "$rf_j"; rf_show; rf_q '.reflections == []' && { mkdir "$rf_j"; rf_show; rf_q '.name == "quill" and .reflections == []'; }
rf_t "show: a missing or broken journal gives [] and keeps the soldier" $?
rmdir "$rf_j"
python3 -I - "$rf_p/.charles" <<'EOF2'
import json, os, sys
c = sys.argv[1]
with open(c + "/dispatches.jsonl", "a") as log:
    for i in range(41):
        r, d = "m%02d" % i, "/rf/m%02d" % i
        for e in ("start", "end"):
            log.write(json.dumps({"ts": "2026-01-02T00:00:00Z", "event": e, "lane": "implement", "run": r, "dir": d, "soldier": "quill"}) + "\n")
        log.write(json.dumps({"ts": "2026-01-02T00:00:01Z", "event": "end", "lane": "review", "rc": 0, "dir": d, "flow_run_id": r}) + "\n")
        os.makedirs(c + "/runs/" + r); open(c + "/runs/%s/RUN.md" % r, "w").write("# Run\n")
EOF2
rf_show; rf_q '.missions | length == 40'; rf_t "show: at most 40 missions in the JSON" $?
rm -rf "$rf_p"/.charles/runs/m??; cp "$RF/log" "$rf_p/.charles/dispatches.jsonl"

# the line in `next`: the project is the repo folder's name, as recruit makes it
rf_next() { rf_out="$(rf_env timeout 90 bash "$WCS" next "$rf_p" 2>"$RF/err")"; rf_rc=$?; }
rf_next; rf_plain="$rf_out"; [ "$rf_rc" -eq 0 ] && [[ "$rf_plain" != *reflect* ]]; rf_t "next: no project, no reflect line" $?
cp -a "$rf_wh/zzproj" "$rf_wh/zzrepo"; rm -f "$rf_wh/zzrepo/quill/reflections.jsonl"
rf_next; [ "$rf_rc" -eq 0 ] && [ "$rf_out" = "$rf_plain"$'\n'"reflect: 2 shipped, not reflected on yet"$'\n'"next: shipyard reflect zzrepo" ]
rf_t "next: says what shipped and was not reflected on, after the pieces" $?
rf_jr r2 done > "$rf_wh/zzrepo/quill/reflections.jsonl"; rf_jr rclean done >> "$rf_wh/zzrepo/quill/reflections.jsonl"
rf_next; [ "$rf_rc" -eq 0 ] && [ "$rf_out" = "$rf_plain" ]; rf_t "next: nothing left, no reflect line" $?
rm "$rf_wh/zzrepo/quill/reflections.jsonl"; mkdir "$rf_wh/zzrepo/quill/reflections.jsonl"
rf_next; [ "$rf_rc" -eq 0 ] && [ "$rf_out" = "$rf_plain" ]; rf_t "next: a failed lookup prints nothing and keeps the exit code" $?
rm -r "$rf_wh/zzrepo/quill/reflections.jsonl"; sl_git init -q -b main "$RF/other/zzrepo"
rf_out="$(rf_env timeout 90 bash "$WCS" next "$RF/other/zzrepo" 2>"$RF/err")"; rf_rc=$?; [ "$rf_rc" -eq 0 ] && [[ "$rf_out" != *reflect* ]]; rf_t "next: a same-named project of another folder is not counted" $?
rm -rf "$rf_wh/zzrepo"

# --- [idle: reflect] shipyard idle (id_): the rf_ repo and fake claude, temp HOME and C13 records, fake j5 and systemctl --
ID="$BOX/id_"; id_wh="$ID/wh"; rf_h="$ID/home"; id_db="$ID/db"; id_log="$id_wh/idle.jsonl"; id_proj="$rf_h/.claude/projects"
id_q="$id_wh/zzproj/quill"; mkdir -p "$ID/bin" "$rf_h/.local/bin"
printf '#!/usr/bin/env bash\nexit 1\n' > "$ID/bin/j5"
cat > "$ID/bin/systemctl" <<'EOF2'
#!/usr/bin/env bash
d="$(dirname "$0")"; printf '%s\n' "$*" >> "$d/log"
[ ! -e "$d/broken" ] || { printf 'no bus\n' >&2; exit 1; }
case "$2" in enable) : > "$d/active" ;; disable) rm -f "$d/active" ;; is-active) [ -e "$d/active" ] ;; esac
EOF2
chmod +x "$ID/bin/j5" "$ID/bin/systemctl"
id_env() { env HOME="$rf_h" PATH="$ID/bin:$RF/bin:$PATH" WARCAMP_HOME="$id_wh" WARCAMP_C13_DB="$id_db" WARCAMP_C13_SETTINGS="$ID/settings.json" \
  WARCAMP_J5="$ID/bin/j5" WARCAMP_IDLE_POLL=0.2 "$@"; }
id_w() { rf_out="$(id_env timeout 60 bash "$WCS" idle "$@" 2>"$RF/err")"; rf_rc=$?; }
id_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: rc=${rf_rc:-} ${rf_out:-} $(tail -n 3 "$RF/err" 2>/dev/null) $(tail -n 2 "$id_log" 2>/dev/null)"; fail=$((fail+1)); fi; }
id_turn() { # id_turn [STATUS REQUESTED-AGO [COMPLETED-AGO]]: the C13 records, with that one turn
  python3 -I - "$id_db" "$@" <<'EOF2'
import os, sqlite3, sys, time
path, a = sys.argv[1], sys.argv[2:]
new = path + ".new"  # renamed over the old one: a pass that polls must never find no records, or half of them
if os.path.exists(new): os.unlink(new)
at = lambda ago: time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(time.time() - int(ago)))
db = sqlite3.connect(new)
db.execute("create table orchestration_v2_projection_runs (status text, requested_at text, completed_at text)")
if a: db.execute("insert into orchestration_v2_projection_runs values (?, ?, ?)", (a[0], at(a[1]), at(a[2]) if len(a) > 2 else None))
db.commit()
db.close()
os.replace(new, path)
EOF2
}
id_reset() { rm -rf "$id_wh" "$rf_h/.claude"; mkdir -p "$id_q" "$id_proj/-home-x"; id_turn
  printf '%s\n' "$rf_p" > "$id_wh/zzproj/path"; cp "$rf_wh/zzproj/quill/agent.md" "$id_q/agent.md"; cp "$RF/lessons.orig" "$id_q/lessons.md"
  : > "$rf_h/calls.jsonl"; rf_conf "${1:-.}"; }
id_starts() { [ -e "$id_log" ] && jq -s 'map(select(.event == "start")) | length' "$id_log" || printf '0\n'; }
sed -i "s/^closed: .*/closed: $(date -u -d '1 minute ago' +%Y-%m-%dT%H:%M:%SZ)/" "$rf_p/.charles/runs/r2/RUN.md"
sed -i "s/^closed: .*/closed: $(date -u +%Y-%m-%dT%H:%M:%SZ)/" "$rf_p/.charles/runs/rclean/RUN.md"

id_reset; id_snap="$(find "$ID" -type f -exec sha256sum {} + | sort)"; id_w
[ "$rf_rc" -eq 0 ] && [ "$rf_out" = "$(printf 'idle pass: off\nquiet now: yes\nreflections today: 0 of 6\nsoldier-missions waiting: 2')" ] && [ "$(find "$ID" -type f ! -path "$ID/bin/log" -exec sha256sum {} + | sort)" = "$id_snap" ]
id_t "idle: the status says off, quiet, none used, two of the last 14 days waiting, and changes nothing" $?

id_no() { # id_no LABEL REASON: a pass starts no reflection and the status says why
  local bad=0; id_w pass; [ "$rf_rc" -eq 0 ] && [ "$(id_starts)" -eq 0 ] && [ "$(rf_n '')" -eq 0 ] || bad=1
  id_w; [[ "$rf_out" == *"quiet now: no, $2"* ]] || bad=1; id_t "idle: $1" $bad; }
id_reset; id_turn running 60; id_no "a chat that works" "a chat is working"
id_reset; id_turn completed 900 300; id_no "a chat that ended 5 minutes ago" "a chat ended a moment ago"
id_reset; : > "$id_proj/-home-x/s.jsonl"; id_no "a session file just written" "a session file changed"
id_reset; mv "$id_proj/-home-x" "$ID/moved"; ln -s "$ID/moved" "$id_proj/-home-x"; : > "$ID/moved/s.jsonl"; id_no "a session file in a linked folder" "a session file changed"; rm -rf "$ID/moved"
id_reset; mkdir -p "$id_wh/.threads/1"; printf '%s\n' "$rf_p" > "$id_wh/.threads/1/worktree"; : > "$id_wh/.threads/1/turn"; id_no "a soldier's turn" "a soldier is at work"
id_reset; printf 'junk\n' > "$id_db"; id_no "a database that cannot be read" "cannot tell"
id_reset; rm "$id_db"; id_no "no database" "cannot tell"
id_reset; python3 -I -c 'import sqlite3,sys; sqlite3.connect(sys.argv[1]).execute("alter table orchestration_v2_projection_runs rename column status to state")' "$id_db"; id_no "a changed table" "cannot tell"

id_reset; id_turn running 90000; rm -rf "$id_proj"
mkdir -p "$id_wh/.threads/1" "$id_wh/.threads/2"; : > "$id_wh/.threads/3"; printf '%s\n' "$rf_p" > "$id_wh/.threads/1/worktree"; : > "$id_wh/.threads/1/turn"; touch -d '3 hours ago' "$id_wh/.threads/1/turn"
printf '%s\n' "$ID/gone" > "$id_wh/.threads/2/worktree"; : > "$id_wh/.threads/2/turn"
id_w; [[ "$rf_out" == *"quiet now: yes"* ]]; id_t "idle: an old turn, an old or gone soldier turn and no projects folder are quiet, and so is a stray file" $?
mkdir -p "$id_proj/-home-x"; : > "$id_proj/-home-x/s.jsonl"; touch -d '11 minutes ago' "$id_proj/-home-x/s.jsonl"; id_turn interrupted 900 660
id_w pass
[ "$rf_rc" -eq 0 ] && jq -se 'map([.event, .run, .free == true]) == [["start","rclean",false],["end","rclean",true],["start","r2",false],["end","r2",false]]
  and all(.[]; .project == "zzproj" and (.at | test("Z$"))) and .[3].stopped == null and .[3].result == "check: grep for open locks" and (.[1].result | startswith("NOTHING TO LEARN"))' "$id_log" >/dev/null \
  && grep -qF -e "$rf_new" "$id_q/lessons.md"
id_t "idle: a quiet pass goes past a free run to the next, which needs the model, and logs both" $?
id_w; [[ "$rf_out" == *"reflections today: 1 of 6"*"waiting: 0"*" zzproj r2: check: grep for open locks" && "$rf_out" != *rclean* ]]
id_t "idle: the status counts no free one and shows the last results" $?

id_again() { rm "$id_q/reflections.jsonl"; : > "$rf_h/calls.jsonl"; cp "$RF/lessons.orig" "$id_q/lessons.md"; rm -rf "$id_proj"; }
id_again; WARCAMP_IDLE_DAILY=1 id_w pass; [ "$(rf_n '')" -eq 0 ] && [ "$(id_starts)" -eq 2 ]; id_t "idle: the daily limit stops the next one" $?
jq -nc '{at:"2001-01-01T00:00:00Z",event:"start"}' > "$id_log"; WARCAMP_IDLE_DAILY=1 id_w pass; [ "$(id_starts)" -eq 3 ]; id_t "idle: another day's reflections do not count, and a free one leaves room" $?
id_again; jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{at:$at,event:"start"}' > "$id_log"; WARCAMP_IDLE_DAILY=1 id_w pass
[ "$(rf_n '')" -eq 0 ] && [ "$(id_starts)" -eq 1 ]; id_t "idle: a start with no end counts" $?

id_reset; jq -nc '{run:"rclean",state:"done",failed:true,note:"claude exited 3"}' > "$id_q/reflections.jsonl"; jq -nc '{run:"r2",state:"done",failed:false}' >> "$id_q/reflections.jsonl"
id_w; [[ "$rf_out" == *"waiting: 0"* ]]; id_t "idle: one that ended on an error or finished is not picked again" $?

id_reset; mkdir -p "$id_wh/zzproj/bram"; cp "$id_q/agent.md" "$id_wh/zzproj/bram/agent.md"; cp "$RF/lessons.orig" "$id_wh/zzproj/bram/lessons.md"
jq -c 'if (.run // "") == "r2-i" then ., (.soldier = "bram") else . end' "$RF/log" > "$rf_p/.charles/dispatches.jsonl"
jq -nc '{run:"rclean",state:"done"}' > "$id_q/reflections.jsonl"; cp "$id_q/reflections.jsonl" "$id_wh/zzproj/bram/"
id_w pass; [ "$(id_starts)" -eq 1 ] && [ "$(cat "$id_wh"/zzproj/*/reflections.jsonl | jq -s 'map(select(.run == "r2" and .state == "running")) | length')" -eq 1 ]
id_t "idle: a run of two soldiers is one soldier at a time" $?
cp "$RF/log" "$rf_p/.charles/dispatches.jsonl"

id_bg() { # a pass whose reflection hangs; sets rf_bg (the pass) and rf_child (the fake claude)
  : > "$rf_h/calls.jsonl"; id_env bash "$WCS" idle pass > "$RF/out" 2>"$RF/err" & rf_bg=$!
  id_called; }
id_called() { for _ in {1..200}; do [ -s "$rf_h/calls.jsonl" ] && break; sleep 0.05; done; rf_child="$(jq -r .pid "$rf_h/calls.jsonl" | head -n 1)"; }
id_gone() { for _ in {1..40}; do kill -0 "$rf_child" 2>/dev/null || return 0; sleep 0.05; done; return 1; }
id_stopped() { # id_stopped LABEL WHY TRIES
  wait "$rf_bg"; rf_rc=$?
  [ "$rf_rc" -eq 0 ] && [ -n "$rf_child" ] && id_gone && cmp -s "$RF/lessons.orig" "$id_q/lessons.md" \
    && tail -n 1 "$id_log" | jq -e --arg w "$2" '.event == "end" and .run == "r2" and (.stopped // "" | startswith($w)) and .free != true' >/dev/null \
    && [ "$(jq -s 'map(select(.run == "r2" and .state == "running")) | length' "$id_q/reflections.jsonl")" -eq "$3" ]
  id_t "idle: $1" $?; }
id_hang() { id_reset "$1"; jq -nc '{run:"rclean",state:"done"}' > "$id_q/reflections.jsonl"; }
id_hang '.hang = "cause"'; id_bg
id_w pass; [ "$rf_rc" -eq 0 ] && [ "$(id_starts)" -eq 1 ] && [ "$(rf_n '')" -eq 1 ]; id_t "idle: a second pass at once does nothing" $?
mkdir -p "$id_proj/-tmp-reflect-x"; : > "$id_proj/-tmp-reflect-x/s.jsonl"; sleep 0.8; kill -0 "$rf_child" 2>/dev/null; id_t "idle: a reflection's own session files do not stop it" $?
: > "$id_proj/-home-x/s.jsonl"; id_stopped "a session that starts stops it, the model call is gone" "work started" 1
tail -n 1 "$id_q/reflections.jsonl" | jq -e '.failed == true and .note == "stopped by SIGTERM"' >/dev/null; id_t "idle: the record says stopped" $?
rm -rf "$id_proj"; id_bg; kill -TERM "$(ps -o ppid= -p "$(ps -o ppid= -p "$rf_child" | tr -d ' ')" | tr -d ' ')"; id_stopped "the next quiet pass tries it again; a SIGTERM to the pass stops it" "stopped by SIGTERM" 2
id_bg; id_turn running 1; id_stopped "a chat that starts is the third stop" "work started" 3
id_turn; : > "$rf_h/calls.jsonl"; id_w pass; [ "$(rf_n '')" -eq 0 ] && [ "$(id_starts)" -eq 3 ]; id_t "idle: after the third stop it is left alone" $?
id_hang '.hang = "cause"'; id_bg; id_w off; id_offrc=$rf_rc; id_stopped "off stops a pass that was started by hand" "stopped by SIGTERM" 1; [ "$id_offrc" -eq 0 ]; id_t "idle: and off says it worked" $?
id_reset; id_env timeout 60 python3 -I -B -c 'import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("idle", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
log = m.log
def work(event, project, run, **more):  # a session writes once, while the free run is on
    log(event, project, run, **more)
    if event == "start" and run == "rclean": open(sys.argv[2], "w").close()
m.log = work; sys.exit(m.one_pass())' "$(dirname "$WCS")/warcamp-idle.py" "$id_proj/-home-x/s.jsonl" > "$RF/out" 2>"$RF/err"; rf_rc=$?
[ "$rf_rc" -eq 0 ] && [ "$(rf_n '')" -eq 0 ] && [ "$(id_starts)" -eq 1 ]; id_t "idle: work that starts during a free run stops the pass before the next" $?
id_hang '.hang = "cause"'; id_bg; printf 'junk\n' > "$id_db"; id_stopped "records that stop being readable stop it" "cannot tell" 1
# the 40 minutes and the 20 seconds are not settings, so the module is loaded and they are shortened
id_hang '.freeze = "cause"'; id_t0=$SECONDS
id_env timeout 90 python3 -I -B -c 'import importlib.util, sys
spec = importlib.util.spec_from_file_location("idle", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.LONGEST, m.GRACE = 2, 1; sys.exit(m.one_pass())' "$(dirname "$WCS")/warcamp-idle.py" > "$RF/out" 2>"$RF/err" & rf_bg=$!
id_called; id_stopped "one that runs too long and ignores the stop is killed with its model call" "ran over" 1
[ $((SECONDS - id_t0)) -lt 30 ]; id_t "idle: and soon" $?

id_reset; : > "$id_wh/zzproj/queue.jsonl"; printf 'junk\n' > "$id_db"
id_hand() { rm -f "$id_wh/.handout.lock"; printf 'waiting: x  why\n' > "$id_wh/zzproj/waiting"; id_w pass; }
id_hand; [ "$rf_rc" -eq 0 ] && [ -e "$id_wh/.handout.lock" ] && ! [ -s "$id_wh/zzproj/waiting" ]; id_t "idle: something waiting is handed out, also while it is not quiet" $?
rm "$id_wh/.handout.lock"; id_w pass; [ ! -e "$id_wh/.handout.lock" ]; id_t "idle: nothing waiting, no hand-out" $?
jq -nc --arg at "$(date -u -d '30 minutes ago' +%Y-%m-%dT%H:%M:%SZ)" '{event:"failed",id:"x",at:$at}' > "$id_wh/zzproj/queue.jsonl"
id_hand; [ ! -e "$id_wh/.handout.lock" ] && [ -s "$id_wh/zzproj/waiting" ]; id_t "idle: not within an hour of a failed start" $?
sed -i 's/"at":"20../"at":"2001/' "$id_wh/zzproj/queue.jsonl"; id_hand; [ -e "$id_wh/.handout.lock" ]; id_t "idle: an older failed start does not hold it back" $?

id_reset; rm -f "$ID/bin/log"; id_u="$rf_h/.config/systemd/user"; id_w on
[ "$rf_rc" -eq 1 ] && [[ "$rf_out" == "FAILED: "*"does not exist"* ]] && [ ! -e "$id_u" ] && [ ! -e "$ID/bin/log" ]; id_t "idle on: refused without the warcamp link" $?
ln -s "$WCS" "$rf_h/.local/bin/warcamp"; id_w on; id_w on
[ "$rf_rc" -eq 0 ] && grep -qx 'Type=oneshot' "$id_u/warcamp-idle.service" && grep -qx 'TimeoutStartSec=90min' "$id_u/warcamp-idle.service" && grep -qx 'Nice=10' "$id_u/warcamp-idle.service" && grep -qx 'IOSchedulingClass=idle' "$id_u/warcamp-idle.service" \
  && grep -qxF "ExecStart=\"$rf_h/.local/bin/warcamp\" idle pass" "$id_u/warcamp-idle.service" && grep -qF "Environment=\"PATH=$ID/bin:$RF/bin:" "$id_u/warcamp-idle.service" \
  && grep -qx 'OnActiveSec=5min' "$id_u/warcamp-idle.timer" && grep -qx 'OnUnitActiveSec=5min' "$id_u/warcamp-idle.timer" \
  && [ "$(head -n 2 "$ID/bin/log")" = "$(printf -- '--user daemon-reload\n--user enable --now warcamp-idle.timer')" ] && { id_w; [[ "$rf_out" == "idle pass: on"* ]]; }
id_t "idle on, twice: the two units, reloaded and started" $?
: > "$ID/bin/log"; id_w off
[ "$rf_rc" -eq 0 ] && [ ! -e "$id_u/warcamp-idle.service" ] && [ ! -e "$id_u/warcamp-idle.timer" ] \
  && [ "$(cat "$ID/bin/log")" = "$(printf -- '--user disable --now warcamp-idle.timer\n--user stop warcamp-idle.service\n--user daemon-reload')" ] && { id_w off; [ "$rf_rc" -eq 0 ]; }
id_t "idle off, twice: stopped, disabled and removed" $?
: > "$ID/bin/broken"; id_w on; [ "$rf_rc" -eq 1 ] && [[ "$rf_out" == "FAILED: systemctl --user daemon-reload: no bus" ]]; id_t "idle: a failed systemctl says so" $?
rm "$ID/bin/broken"

# --- [queue] shipyard queue, handout (ho_): temp WARCAMP_HOME and C13 settings, stub j5 and gh, no network ------
HO="$BOX/ho_"; mkdir -p "$HO/bin" "$HO/home"; ho_wh="$HO/wh"; ho_p="$HO/proj"; ho_q="$ho_wh/proj/queue.jsonl"
cat > "$HO/bin/j5" <<'EOF2'
#!/usr/bin/env bash
d="$(dirname "$0")"
[ "$2" != list ] || { [ -e "$d/chats" ] && jq -sc . "$d/chats" || echo '[]'; exit 0; }
[[ " $* " == *" --reasoning "* ]] || { echo "needs a reasoning level, and none was given" >&2; exit 1; }
msg="$(cat)"; [ -z "${J5_SLOW:-}" ] || sleep "$J5_SLOW"
[ "${J5_MODE:-}" != kill-before ] || { kill -9 $PPID; exit 1; }
[ "${J5_MODE:-}" != fail ] || { echo "no such account" >&2; exit 1; }
[ "${J5_MODE:-}" != once ] || [ -e "$d/once" ] || { : > "$d/once"; echo "not yet" >&2; exit 1; }
t=""; prev=""; for a in "$@"; do [ "$prev" != --title ] || t="$a"; prev="$a"; done
jq -nc --arg t "$t" '{threadId:("id-"+$t),title:$t}' >> "$d/chats"; printf '%s\n' "$*" >> "$d/args"; printf '%s\n' "$msg" > "$d/msg"
[ "${J5_MODE:-}" != kill-after ] || { kill -9 $PPID; exit 1; }
echo '{"thread_id":"t1"}'
EOF2
printf '#!/usr/bin/env bash\necho "[]"\n' > "$HO/bin/gh"; chmod +x "$HO/bin/j5" "$HO/bin/gh"
ho_w() { env HOME="$HO/home" PATH="$HO/bin:$PATH" WARCAMP_HOME="$ho_wh" WARCAMP_C13_SETTINGS="$HO/settings.json" WARCAMP_J5="$HO/bin/j5" \
  WARCAMP_HANDOUT_LIMITS="${HO_LIMITS:-1 100 20}" T3CODE_THREAD_ID="${HO_THREAD-cap-1}" timeout 100 bash "$WCS" "$@" 2>&1; }
ho_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: ${ho_out:-}"; fail=$((fail+1)); fi; }
ho_has() { local label="$1" t rc=0; shift; for t in "$@"; do [[ "$ho_out" == *"$t"* ]] || rc=1; done; ho_t "$label" "$rc"; }
ho_new() { # a fresh repo with origin, one sailor ann, no list
  rm -rf "$ho_wh" "$ho_p" "$HO/origin" "$HO"/bin/{chats,args,msg,once}
  sl_git init -q --bare -b main "$HO/origin"; sl_git clone -q "$HO/origin" "$ho_p" 2>/dev/null
  mkdir -p "$ho_p/app"; echo x > "$ho_p/app/a"; sl_git -C "$ho_p" add -A; sl_git -C "$ho_p" commit -qm base; sl_git -C "$ho_p" push -q origin HEAD:main; sl_git -C "$ho_p" remote set-head origin main
  echo '{"providerInstances":{},"keep":1}' > "$HO/settings.json"
  printf '# ann\n\nName: Alan Turing (only a label)\n\nField: the app.\n\n## Yours\n- `app/**`\n' > "$HO/ann.md"; ho_w recruit "$ho_p" ann --agent-file "$HO/ann.md" >/dev/null
  echo '- a lesson' > "$ho_wh/proj/ann/lessons.md"
}
ho_piece() { jq -nc --arg i "$1" --arg f "$2" --argjson x "${3:-null}" '{id:$i,goal:("do "+$i),files:[$f],prove:["true"],sailor:"ann",aim:"small"} + ($x // {}) | with_entries(select(.value != null))'; }
ho_wait() { # until no pass is asked for and none runs; a new account alone takes a pass 30 seconds
  local end=$((SECONDS+100)); while [ "$SECONDS" -lt "$end" ]; do [ ! -e "$ho_wh/.handout.again" ] && { [ ! -e "$ho_wh/.handout.live" ] || flock -n "$ho_wh/.handout.live" flock -n "$ho_wh/.handout.lock" true; } && ! ho_passing && return 0; sleep 0.05; done; return 1; }
ho_passing() { # a pass of this home still runs: it writes the cards after it gives up its locks
  local p; for p in $(pgrep -f 'warcamp-handout\.py handout$'); do grep -qzxF "WARCAMP_HOME=$ho_wh" "/proc/$p/environ" 2>/dev/null && return 0; done; return 1; }
ho_queue() { # queue, wait for its detached pass, then print what that pass started and left waiting, in its words
  local n rc; n="$(wc -l < "$ho_q" 2>/dev/null || echo 0)"; ho_w queue "$@"; rc=$?; ho_wait || echo "the pass did not end"
  [ "$rc" -eq 0 ] || return "$rc"
  jq -rs --argjson n "$n" '. as $a | range($n; length) as $i | $a[$i] | select(.event == "seated") | .id as $id
    | ([$a[:$i][] | select(.event == "start" and .id == $id)] | last) as $s | "STARTED proj/\($id) \($s.sailor) \($s.branch)"' "$ho_q"
  sed 's#^waiting: #waiting: proj/#' "$ho_wh/proj/waiting" 2>/dev/null; return 0; }
ho_add() { ho_out="$(jq -sc . <<<"$*" | ho_queue "$ho_p" --file -)"; }
ho_chats() { wc -l < "$HO/bin/chats" 2>/dev/null || echo 0; }
ho_snap() { { find "$ho_wh" -type f ! -name .handout.lock ! -name .handout.live ! -name .list.lock -exec sha256sum {} + | sort; } 2>/dev/null; }
ho_age() { sed -i -E '/"event": "(start|failed)"/s/"at": "20[0-9]{2}/"at": "2001/g' "$ho_q"; } # the year only: the order stays

# R1
ho_new; ho_before="$(ho_snap)"; ho_bad=""
for ho_x in '{"id":"A"}' '{"goal":""}' '{"goal":"a\nb"}' '{"files":[]}' '{"files":["/etc/x"]}' '{"files":["a/../b"]}' '{"files":[".git/c"]}' '{"files":["a/*.py"]}' '{"files":["a\\b"]}' \
  '{"prove":[]}' '{"sailor":"nobody"}' '{"sailor":null}' '{"after":["gone"]}' '{"after":["one"]}' '{"brief":5}' '{"heavy":"yes"}' '{"extra":1}' '{"captain":"x"}' \
  '{"aim":null}' '{"aim":""}' '{"aim":"faster"}' '{"aim":"small:"}' '{"aim":"10x\nmore"}' '{"aim":10}'; do
  ho_out="$(jq -nc --argjson a "$(ho_piece ok app/z)" --argjson b "$(ho_piece one app/a)" --argjson x "$ho_x" '[$a, $b + $x | with_entries(select(.value != null))]' | ho_w queue "$ho_p" --file -)"
  [ $? -eq 1 ] && [[ "$ho_out" == "REFUSED: "* ]] || ho_bad="$ho_bad $ho_x=$ho_out"
done
ho_add "$(ho_piece a app/a '{"after":["b"]}')" "$(ho_piece b app/b '{"after":["a"]}')"; [[ "$ho_out" == "REFUSED: after makes a cycle"* ]] || ho_bad="$ho_bad cycle"
ho_add "$(ho_piece a app/a)" "$(ho_piece a app/b)"; [[ "$ho_out" == "REFUSED: "* ]] || ho_bad="$ho_bad twice"
HO_THREAD="" ho_add "$(ho_piece a app/a)"; [[ "$ho_out" == "REFUSED: T3CODE_THREAD_ID"* ]] || ho_bad="$ho_bad captain"
ho_out="$(echo nope | ho_w queue "$ho_p" --file -)"; [[ "$ho_out" == "REFUSED: "* ]] || ho_bad="$ho_bad json"
ho_out="$(ho_w queue "$ho_p" --drop nope)"; [[ "$ho_out" == "REFUSED: "* ]] || ho_bad="$ho_bad drop"
ho_out="$ho_bad"; [ -z "$ho_bad" ] && [ "$(ho_snap)" = "$ho_before" ]; ho_t "queue refuses each bad input and writes nothing" $?

# --- [queue-message: queue] shipyard queue: the aim and past mistakes in the message
# the aim on every piece
ho_new; ho_add "$(ho_piece one app/one '{"aim":null}')"; [ "$ho_out" = 'REFUSED: one: aim must be "small" or one line with a number, e.g. "aim": "200 files/s", "must": ["an empty file gives no rows"]' ]; ho_t "queue says what an aim must be" $?
# must: a piece that is not small has it
ho_before="$(ho_snap)"; ho_bad=""
for ho_x in null '[]' '"a"' '[""]' '["  "]' '["a","b\nc"]' '["a\n"]' '["a\u2028b"]' '[5]'; do
  ho_out="$(ho_piece one app/one '{"aim":"200 files/s"}' | jq -c --argjson v "$ho_x" '[. + (if $v == null then {} else {must:$v} end)]' | ho_w queue "$ho_p" --file -)"
  [ "$ho_out" = 'REFUSED: one: must lists one line per provable thing, unless aim is small, e.g. "aim": "200 files/s", "must": ["an empty file gives no rows"]' ] || ho_bad="$ho_bad $ho_x=$ho_out"
done
ho_add "$(ho_piece one app/one '{"must":[]}')"; [ "$ho_out" = 'REFUSED: one: must lists one line per provable thing, e.g. "aim": "200 files/s", "must": ["an empty file gives no rows"]' ] || ho_bad="$ho_bad small-empty=$ho_out"
ho_out="$ho_bad"; [ -z "$ho_bad" ] && [ "$(ho_snap)" = "$ho_before" ]; ho_t "queue refuses a piece that is not small without good must lines, with an example, and writes nothing" $?
ho_add "$(ho_piece one app/one)" "$(ho_piece two app/two '{"aim":"small: a typo"}')" "$(ho_piece three docs/x '{"aim":"200 files a second","must":["a"]}')"
ho_has "queue takes small, small with why and a numbered aim" "QUEUED proj: one, two, three"
ho_new; ho_add "$(ho_piece one app/one '{"aim":"200 files a second","must":["a"]}')"
[[ "$(cat "$HO/bin/msg")" == $'Goal: do one\nAim: 200 files a second\nThe goal is what must be done; the aim is how far to push the same line, in the same files, no new scope. Report the number you reached and what stopped you: an unclear goal, a missing check or a real limit.\n\nBuild against each requirement, and give a proof for each by its number in your report:\nR1 a\n\nChange only'* ]]
ho_t "handout: a numbered aim is in the message, under the goal" $?
ho_new; ho_add "$(ho_piece one app/one '{"aim":"Small : 1 typo"}')"; [[ "$(cat "$HO/bin/msg")" == $'Goal: do one\n\nChange only'* ]]; ho_t "handout: a small piece shows no aim" $?
ho_new; echo "$ho_p" > "$ho_wh/proj/path"
jq -nc '{event:"piece",at:"t",id:("one","two"),goal:"do it",files:["app/one"],prove:["true"],sailor:"ann",captain:"agent:j5:a2a:cap-1"}' > "$ho_q"
ho_out="$(ho_w handout)"; ho_has "handout: an old piece without aim starts, the next one waits" "STARTED proj/one ann " "waiting: proj/two  shares app/one with one"
! grep -q '^Aim:' "$HO/bin/msg" && ! grep -q 'requirement' "$HO/bin/msg"; ho_t "handout: and its message has no aim and no requirements" $?
ho_out="$(ho_w show proj --json)" && jq -e '.problems == []' <<<"$ho_out" >/dev/null; ho_t "show: rows without must are read" $?
ho_out="$(ho_w next "$ho_p")"; [ $? -eq 0 ] && [[ "$ho_out" != *Traceback* ]]; ho_t "next: rows without must are read" $?
ho_out="$(ho_queue "$ho_p" --drop one)"; ho_has "handout: an old piece drops, and the one after it starts" "DROPPED proj/one" "STARTED proj/two "

# the plan file of a piece, written by script
ho_m1='say "hi" to `ls` for $HOME $(id) \ é '\''q'\''  * '
ho_must="$(jq -nc --arg a "$ho_m1" '[$a,"second line"]')"
ho_goal='do "it" for $5 `now`, ann'\''s a\b \n'
ho_planned() { # a started piece `one` and its worktree $ho_t1
  ho_new; ho_add "$(ho_piece one app/one "$(jq -nc --argjson m "$ho_must" --arg g "$ho_goal" '{aim:"200 files/s",must:$m,goal:$g}')")"
  ho_t1="$HO/tree one é"; rm -rf "$ho_t1"; sl_git -C "$ho_p" worktree add -q -b s/ann-one "$ho_t1" origin/main
  ho_spec="$ho_t1/docs/specs/$(jq -r 'select(.event == "start") | .at[:10]' "$ho_q" | head -n 1)-one.md"; }
ho_plan() { ho_out="$(env HOME="$HO/home" WARCAMP_HOME="$ho_wh" bash "${WCS%/*}/warcamp-plan.sh" "${1-$ho_t1}" 2>&1)"; }
ho_planned
ho_out="$(ho_w next "$ho_p")"
mkdir -p "$ho_p/.charles"; jq -nc --arg d "$ho_t1" '({event:"start"},{event:"end"}) + {lane:"implement",run:"i1",dir:$d,soldier:"ann",branch:"s/ann-one",ts:"2026-01-01T00:00:00Z",rc:0}' > "$ho_p/.charles/dispatches.jsonl"
sl_git -C "$ho_t1" commit -q --allow-empty -m work
ho_out="$(ho_w next "$ho_p")"
ho_cmd="$(sed -n 's/^next: \(bash .*warcamp-plan\.sh .*\), commit everything, then .*/\1/p' <<<"$ho_out")"
[ -n "$ho_cmd" ] && [[ "$ho_out" == *"charles-plan: $ho_spec"* ]]; ho_t "next: prints the plan command and the file for a piece with must" $?
printf '%s\n' "$ho_cmd" | jq -Rc --arg d "$ho_p" '{tool:"Bash",input:{command:.},cwd:$d,background:false}' | python3 -I "${WCS%/*}/warcamp-block.py" --replay 2>&1 | grep -q '^pass'; ho_t "next: the captain block lets that command through" $?
ho_out="$(cd "$ho_p" && env HOME="$HO/home" WARCAMP_HOME="$ho_wh" bash -c "$ho_cmd" 2>&1)"; ho_rc=$?
[ "$ho_rc" -eq 0 ] && grep -qF -- "- spec: $ho_spec" "$ho_p"/.charles/runs/*/RUN.md && grep -qxF -- "- goal: $ho_goal" "$ho_p"/.charles/runs/*/RUN.md; ho_t "next: run as printed, it writes the plan and starts the run on it" $?
ho_want="$(printf '%s\n' '# one' '' "Goal: $ho_goal" 'Aim: 200 files/s' '' '## Requirements' '' "- [ ] **R1** $ho_m1" '- [ ] **R2** second line' '' '## Sign-off')"
[ "$(cat "$ho_spec")" = "$ho_want" ]; ho_t "plan: goal, aim, the must lines and Sign-off, character for character" $?
[ "$(grep -E '^R[0-9]+ ' "$HO/bin/msg")" = "$(sed -n 's/^- \[ \] \*\*\(R[0-9]*\)\*\* /\1 /p' "$ho_spec")" ] && [ "$(grep -cE '^R[0-9]+ ' "$HO/bin/msg")" -eq 2 ]; ho_t "plan: the R lines are the ones the sailor got" $?
[ -z "$(find "$ho_t1/docs/specs" -name '.tmp-*')" ]; ho_t "plan: leaves no half-written file" $?
echo '- [ ] **R3** the captain adds' >> "$ho_spec"; ho_x="$(cat "$ho_spec")"; ho_plan
[ "$ho_out" = "KEPT $ho_spec" ] && [ "$(cat "$ho_spec")" = "$ho_x" ]; ho_t "plan: a plan that is there is never written over" $?
sed -i 's/^- \[ \]/- [x]/; s/$/\r/' "$ho_spec"; ho_plan; [ "$ho_out" = "KEPT $ho_spec" ]; ho_t "plan: ticked boxes and Windows line ends are the same lines" $?
# a plan that is there must hold every queued line, whole
ho_bad=""; ho_r2='- [ ] **R2** second line'
for ho_x in '- [ ] **R2** easy line' "$ho_r2 and more" '- [ ] **R2** second' '- [ ] **R3** second line' "  > $ho_r2" '**R2** second line' ''; do
  printf '%s\n' "- [ ] **R1** $ho_m1" "$ho_x" > "$ho_spec"; ho_y="$(cat "$ho_spec")"; ho_plan; ho_rc=$?
  [ "$ho_rc" -eq 1 ] && [[ "$ho_out" == "REFUSED: the plan lacks R2: - [ ] **R2** second line"* ]] && [ "$(cat "$ho_spec")" = "$ho_y" ] || ho_bad="$ho_bad [$ho_x]=$ho_rc:$ho_out"
done
echo '- [ ] **R1** easy line' > "$ho_spec"; ho_plan; [[ "$ho_out" == "REFUSED: the plan lacks R1, R2: - [ ] **R1** say "* ]] || ho_bad="$ho_bad both=$ho_out"
ho_runs="$(ls "$ho_p/.charles/runs")"; (cd "$ho_p" && env HOME="$HO/home" WARCAMP_HOME="$ho_wh" bash -c "$ho_cmd" >/dev/null 2>&1) && ho_bad="$ho_bad went-on"
[ "$(ls "$ho_p/.charles/runs")" = "$ho_runs" ] || ho_bad="$ho_bad new-run"
ho_out="$ho_bad"; [ -z "$ho_bad" ]; ho_t "plan: a plan that is there without a queued line is refused, named and left alone" $?
ho_planned; sl_git -C "$ho_t1" switch -qc s/ann-one-two; ho_plan
[[ "$ho_out" == "REFUSED: no queued piece with must on branch s/ann-one-two"* ]] && [ ! -e "$ho_t1/docs" ]; ho_t "plan: a branch that only starts the same gets nothing" $?
sl_git -C "$ho_t1" switch -q s/ann-one; sl_git init -q -b s/ann-one "$HO/other/proj"; sl_git -C "$HO/other/proj" commit -q --allow-empty -m x; ho_plan "$HO/other/proj"
[[ "$ho_out" == "REFUSED: no queued piece with must"* ]] && [ ! -e "$HO/other/proj/docs" ]; ho_t "plan: another repo of the same name gets nothing" $?
rm -rf "$HO/other"; mkdir "$HO/outside"; ln -s "$HO/outside" "$ho_t1/docs"; ho_plan
[[ "$ho_out" == "REFUSED: "*"leads outside the worktree" ]] && [ -z "$(ls -A "$HO/outside")" ]; ho_t "plan: a link out of the worktree writes nothing" $?
rm "$ho_t1/docs"; mkdir -p "$ho_t1/docs"; : > "$ho_t1/docs/specs"; ho_plan; ho_rc=$?
[ "$ho_rc" -eq 1 ] && [[ "$ho_out" == "FAILED: "* ]]; ho_t "plan: a write that fails says so" $?
jq -c 'del(.must)' "$ho_q" > "$HO/h"; cp "$HO/h" "$ho_q"; rm "$ho_t1/docs/specs"; ho_plan
[[ "$ho_out" == "REFUSED: no queued piece with must"* ]] && ! ho_w plan --command "$ho_t1" >/dev/null; ho_t "plan: a piece without must is left to the captain" $?
rm -rf "$HO/outside"; sl_git -C "$ho_p" worktree remove --force "$ho_t1"

# past mistakes of the ship in the start message
ho_rec() { jq -nc --arg r "$1" --arg at "2026-01-$2T00:00:00Z" --arg w "$3" '{run:$r,at:$at,state:"done",wrong:$w}'; }
ho_msg() { ho_new; mkdir -p "$ho_wh/mate/bo"; echo fleet > "$ho_wh/proj/ship"; echo fleet > "$ho_wh/mate/ship"; printf 'Field: y\n' > "$ho_wh/mate/bo/agent.md"; "$@"; ho_add "$(ho_piece one app/one)"; }
ho_plain="$(printf '%s\n' 'Goal: do one' '' 'Change only these files (a path ending in / is a folder); nothing else may change:' '- app/one' '' 'Prove it with:' true '' \
  'Report to your captain, agent:j5:a2a:cap-1, with j5_send_message.' 'Read your lessons.md and check each line against your diff before you report.' 'Run only the tests for what you changed.')"
ho_msg true; [ "$(cat "$HO/bin/msg")" = "$ho_plain" ]; ho_t "handout: no past mistake, the message as before" $?
ho_recs() { { ho_rec a 01 'left the lamp on'; ho_rec b 03 'fed the cat twice'; } > "$ho_wh/proj/ann/reflections.jsonl"
  { ho_rec c 02 'lost the map'; ho_rec d 04 'left the lamp on'; } > "$ho_wh/mate/bo/reflections.jsonl"; }
ho_msg ho_recs
ho_want="$(printf '%s\n' 'Mistakes this crew made before: avoid them while building, and check your diff against them before you report.' '- left the lamp on' '- fed the cat twice' '- lost the map')"
[[ "$(cat "$HO/bin/msg")" == *$'true\n\n'"$ho_want"$'\n\nReport to your captain'* ]]; ho_t "handout: the ship's past mistakes, newest first, each once" $?
ho_bad_rec() { mkdir "$ho_wh/proj/ann/reflections.jsonl"; }
ho_msg ho_bad_rec; [ "$(cat "$HO/bin/msg")" = "$ho_plain" ] && [[ "$ho_out" == *"STARTED proj/one"* ]]; ho_t "handout: an unreadable record still starts the piece" $?
ho_bad_json() { printf '{"run":\n\377\n[1]\n' > "$ho_wh/proj/ann/reflections.jsonl"; }
ho_msg ho_bad_json; [ "$(cat "$HO/bin/msg")" = "$ho_plain" ] && [[ "$ho_out" == *"STARTED proj/one"* ]]; ho_t "handout: a broken record still starts the piece" $?

# --- [queue-row: queue] shipyard queue, show: the work-log row of a job ----------------------------------------------
ho_new; ho_before="$(ho_snap)"; ho_bad=""
for ho_x in '""' '"  "' '"a\nb"' '"a\n"' '"a\u2028b"' 5 null true '[]'; do
  ho_out="$(ho_piece one app/one | jq -c --argjson v "$ho_x" '[. + {row: $v}]' | ho_w queue "$ho_p" --file -)"
  [ "$ho_out" = "REFUSED: one: row must be one line" ] || ho_bad="$ho_bad $ho_x=$ho_out"
done
ho_out="$ho_bad"; [ -z "$ho_bad" ] && [ "$(ho_snap)" = "$ho_before" ]; ho_t "queue refuses a row that is not one line of text" $?
ho_row=' Zeile é \ "q"  7 '; ho_log="$ho_p/.charles/dispatches.jsonl"; mkdir -p "$ho_p/.charles/runs"
ho_job() { # ho_job RUN TS SAILOR BRANCH [SAILOR BRANCH...]: one review grades these sailors' turns; TS "now" or a day
  local r="$1" t="$2" i=0; shift 2; [ "$t" != now ] || t="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  while [ "$#" -gt 1 ]; do i=$((i+1))
    jq -nc --arg r "$r" --arg t "$t" --arg s "$1" --arg b "$2" --arg d "/ho/$r$i" '({event:"start",lane:"implement"},{event:"end",lane:"implement"},{event:"end",lane:"review",rc:0})
      | . + {ts:$t,run:($r+$s),soldier:$s,branch:$b,dir:$d,flow_run_id:$r}' >> "$ho_log"; shift 2; done
  mkdir -p "$ho_p/.charles/runs/$r"; printf '# Run %s\n\n- goal: g\n- started: %s\n' "$r" "$t" > "$ho_p/.charles/runs/$r/RUN.md"; }
ho_show() { ho_out="$(ho_w show proj --json)"; }
ho_rows() { jq -c '[.projects[0].soldiers[] | .name as $n | .missions[] | [$n, .run, .row]] | sort' <<<"$ho_out"; }
ho_is() { ho_show; [ "$(ho_rows)" = "$(jq -c sort <<<"$1")" ] && jq -e '.problems == []' <<<"$ho_out" >/dev/null; }
ho_add "$(ho_piece one app/one | jq -c --arg r "$ho_row" '. + {row:$r}')"; ho_job j now ann s/ann-one
ho_want="$(jq -nc --arg r "$ho_row" '[["ann","j",$r]]')"
ho_is "$ho_want"; ho_t "show: a mission under review has the row of its piece, character for character" $?
printf '\n## Outcome\n\nclosed: 2099-01-01T00:00:00Z\n' >> "$ho_p/.charles/runs/j/RUN.md"
ho_is "$ho_want"; ho_t "show: and after the close" $?
sl_git -C "$ho_p" commit -q --allow-empty -m 'one (#7)'; sl_git -C "$ho_p" push -q origin HEAD:main
jq -nc --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{event:"warcamp",action:"pushed",ts:$t,branch:"s/ann-one",pr:"https://x/pull/7"}' >> "$ho_log"
ho_w handout >/dev/null; ho_is "$ho_want" && jq -e '.projects[0].soldiers[0].missions[0].merged' <<<"$ho_out" >/dev/null; ho_t "show: and after the merge" $?
ho_out="$(ho_w queue "$ho_p" --drop one)"; [ "$ho_out" = "DROPPED proj/one" ] && ho_wait && ho_is "$ho_want"; ho_t "show: and after the piece has left the list" $?

# pieces and turns by hand
ho_new; mkdir -p "$ho_p/.charles/runs"; for n in ann-2 bob cy; do mkdir -p "$ho_wh/proj/$n"; echo 'Field: x' > "$ho_wh/proj/$n/agent.md"; done
ho_rec_piece() { jq -nc --arg i "$1" --argjson r "${2:-null}" '{event:"piece",id:$i,files:["app/a"]} + (if $r == null then {} else {row:$r} end)' >> "$ho_q"; }
ho_rec_start() { jq -nc --arg i "$1" --arg s "$2" --arg d "${3:-02}" '{event:"start",id:$i,sailor:$s,branch:("s/"+$s+"-"+$i),at:("2026-01-"+$d+"T00:00:00Z")}' >> "$ho_q"; }
: > "$ho_q"
ho_rec_piece a '"RA"'; ho_rec_start a ann; ho_rec_piece b '"RB"'; ho_rec_start b bob; ho_rec_piece n; ho_rec_start n bob; ho_rec_piece d '"RD"'; ho_rec_start d ann
ho_rec_piece 2-x '"R-ann"'; ho_rec_start 2-x ann; ho_rec_piece x '"R-two"'; ho_rec_start x ann-2
ho_rec_start a ann 09   # a resumed start is written again, later: the first one counts
ho_rec_piece five 5; ho_rec_start five ann; ho_rec_piece empty '""'; ho_rec_start empty ann
ho_rec_piece late '"RL"'; echo '{"event":"start","id":"late","sailor":"ann","branch":"s/ann-late"}' >> "$ho_q"   # no time
ho_t3() { ho_job "$1" 2026-01-03T00:00:00Z "${@:2}"; }
ho_t3 plain ann s/ann-a; ho_job before 2026-01-01T00:00:00Z ann s/ann-a; ho_job same 2026-01-02T00:00:00Z ann s/ann-a; ho_t3 other ann s/ann-a2; ho_t3 rowless bob s/bob-n
ho_t3 c1 ann s/ann-2-x; ho_t3 c2 ann-2 s/ann-2-x
ho_t3 pair ann s/ann-a bob s/bob-b; ho_t3 half ann s/ann-a bob s/bob-n; ho_t3 helped ann s/ann-a cy s/ann-a; ho_t3 two ann s/ann-a ann s/ann-d
ho_t3 five ann s/ann-five; ho_t3 empty ann s/ann-empty; ho_t3 late ann s/ann-late
ho_want='[["ann","plain","RA"],["ann","before",null],["ann","same","RA"],["ann","other",null],["bob","rowless",null],["ann","c1","R-ann"],["ann-2","c2","R-two"],
  ["ann","pair","RA"],["bob","pair","RB"],["ann","half","RA"],["bob","half",null],["ann","helped","RA"],["cy","helped",null],["ann","two",null],
  ["ann","five",null],["ann","empty",null],["ann","late",null]]'
ho_is "$ho_want"; ho_t "show: each job has the row of its own piece, else null or none" $?
ho_x="$(jq -c . <<<"$ho_out")"; cp "$ho_q" "$HO/q"
jq -c 'del(.row)' "$HO/q" > "$ho_q"; ho_show
[ "$(jq -c . <<<"$ho_out")" = "$(jq -c 'del(.projects[].soldiers[].missions[].row)' <<<"$ho_x")" ] && [ "$ho_out" != "" ]; ho_t "show: rows change nothing else" $?
ho_none="$(jq -c 'map(.[2] = null)' <<<"$ho_want")"
{ printf 'junk\n[1]\n\377\n{"event":"piece","id":["u"],"row":"Z"}\n{"event":"start","id":["u"]}\n{"event":"start","id":"gone","sailor":"ann","branch":"s/ann-a","at":"2000"}\n'; cat "$HO/q"; printf '{"event":"piece","id":"a","ro'; } > "$ho_q"
ho_is "$ho_want"; ho_t "show: broken lines of the queue are passed over" $?
: > "$ho_q"; ho_is "$ho_none"; ho_t "show: an empty queue file gives no row" $?
rm "$ho_q"; ho_is "$ho_none"; ho_t "show: a missing queue file gives no row" $?
mkdir "$ho_q"; ho_is "$ho_none"; ho_t "show: a queue file that cannot be read gives no row and no error" $?
rmdir "$ho_q"
# one run: ann's piece has a row, bob's own cannot be found
ho_rec_piece a '"RA"'; ho_rec_start a ann
printf '{"event":"piece","id":"cut","row":"RB\n' >> "$ho_q"; ho_rec_start cut bob
ho_rec_piece notime '"RB"'; echo '{"event":"start","id":"notime","sailor":"bob","branch":"s/bob-notime"}' >> "$ho_q"
ho_rec_piece young '"RB"'; ho_rec_start young bob 09
ho_want=""; for ho_x in cut unqueued notime young; do ho_t3 "u-$ho_x" ann s/ann-a bob "s/bob-$ho_x"; ho_want="$ho_want[\"ann\",\"u-$ho_x\",\"RA\"],[\"bob\",\"u-$ho_x\",null],"; done
ho_show; ho_x="$(jq -c 'map(select(.[1] | startswith("u-"))) | sort' <<<"$(ho_rows)")"
[ "$ho_x" = "$(jq -c sort <<<"[${ho_want%,}]")" ]; ho_t "show: a sailor whose own piece is not found takes no other's row" $?
# one run: ann's turn on her own piece, and ann's turn on a branch where no row of hers can be found
ho_rec_piece b '"RB"'; ho_rec_start b bob
printf '{"event":"piece","id":"cut","row":"RC\n' >> "$ho_q"; ho_rec_start cut ann
ho_rec_piece torn '"RC"'; printf '{"event":"start","id":"torn","sailor":"ann\n' >> "$ho_q"
ho_rec_piece notime '"RC"'; echo '{"event":"start","id":"notime","sailor":"ann","branch":"s/ann-notime"}' >> "$ho_q"
ho_rec_piece young '"RC"'; ho_rec_start young ann 09
ho_want=""; for ho_x in bob-b ann-cut ann-torn ann-unqueued ann-notime ann-young; do ho_t3 "m-$ho_x" ann s/ann-a ann "s/$ho_x"; ho_want="$ho_want[\"ann\",\"m-$ho_x\",null],"; done
ho_show; ho_x="$(jq -c 'map(select(.[1] | startswith("m-"))) | sort' <<<"$(ho_rows)")"
[ "$ho_x" = "$(jq -c sort <<<"[${ho_want%,}]")" ]; ho_t "show: one turn that is not matched leaves the job without a row" $?

# --- [idle-start: queue] handout: a sailor that comes up without tools
# a sailor that comes up without tools after a hand-out is listed, not lost
printf '#!/usr/bin/env bash\nexit 0\n' > "$HO/bin/socat"; cp "$HO/bin/socat" "$HO/bin/bwrap"
cat > "$HO/bin/claude" <<'EOF2'
#!/usr/bin/env bash
while IFS= read -r l; do [[ "$l" != *'"type": "user"'* ]] || echo '{"type":"result","subtype":"success","is_error":false,"result":"ok"}'; done
EOF2
chmod +x "$HO/bin/socat" "$HO/bin/bwrap" "$HO/bin/claude"
ho_chat() { # ho_chat DIR TEXT: ann's chat in DIR gets one message
  ln -sfn "${WCS%/*}/warcamp-claude.sh" "$ho_wh/proj/ann/claude"
  ho_out="$(jq -nc --arg t "$2" '{type:"user",message:{role:"user",content:[{type:"text",text:$t}]}}' \
    | (cd "$1" && env HOME="$HO/home" PATH="$HO/bin:$PATH" WARCAMP_HOME="$ho_wh" WARCAMP_C13_SETTINGS="$HO/settings.json" WARCAMP_J5="$HO/bin/j5" \
      WARCAMP_HANDOUT_LIMITS="1 100 20" "$ho_wh/proj/ann/claude" --output-format=stream-json --input-format=stream-json) 2>&1)"
  ho_wait; }   # the pass is asked for (.handout.again) before claude gets the message, so this cannot run ahead of it
ho_idles() { jq -rs 'map(select(.event == "idle")) | length' "$ho_q"; }
ho_new; ho_add "$(ho_piece one app/one)"; ho_msg1="$(cat "$HO/bin/msg")"; mkdir -p "$HO/box é" "$ho_p/.charles"
ho_chat "$HO/box é" "hello, no piece here"; [[ "$ho_out" == *'"result"'* ]] && [ "$(ho_idles)" = 0 ]; ho_t "idle start: a chat without the start message records nothing" $?
ho_chat "$HO/box é" "${ho_msg1/Goal: do one/Goal: do one more}"; [ "$(ho_idles)" = 0 ]; ho_t "idle start: a goal that only starts the same is not the piece" $?
ho_chat "$HO/box é" "${ho_msg1/cap-1,/cap-2,}"; [ "$(ho_idles)" = 0 ]; ho_t "idle start: another captain's message is not the piece" $?
cp "$ho_q" "$HO/q"; sed -i 's/"sailor": "ann", "at"/"sailor": "zed", "at"/' "$ho_q"
ho_chat "$HO/box é" "$ho_msg1"; [ "$(ho_idles)" = 0 ]; ho_t "idle start: another sailor's piece is not this chat's" $?
cp "$HO/q" "$ho_q"; ho_chat "$HO/box é" "$ho_msg1"; ho_chat "$HO/box é" "$ho_msg1"
ho_out="$(ho_w next "$ho_p")"; [ "$(ho_idles)" = 1 ] && [[ "$ho_out" == *"waiting: one  failed to start: no linked worktree of proj at $HO/box é"* ]]
ho_t "idle start: next lists the piece as failed to start, with the reason" $?
ho_w handout >/dev/null; ho_out="$(ho_w next "$ho_p")"; [[ "$ho_out" == *"waiting: one  failed to start: "* ]] && [ "$(ho_chats)" -eq 1 ]
ho_t "idle start: it stays listed after later passes, and no second chat is made" $?
# the same goal queued again: the mark goes to the newest piece that is still wanted
ho_again() { # ho_again EXTRA-JQ: pieces one and two, same goal and captain, two started last -> ho_out: "one two" marks
  cp "$HO/q" "$ho_q"; jq -c 'select(.id == "one" and (.event == "piece" or .event == "start")) | .id = "two"' "$HO/q" >> "$ho_q"; [ -z "$1" ] || jq -nc "$1" >> "$ho_q"
  ho_chat "$HO/box é" "$ho_msg1"; ho_out="$(jq -rs 'map(select(.event == "idle") | .id) | join(" ")' "$ho_q")"; }
# --- [idle-again: idle-start] idle start: the same goal queued again
ho_again '{event:"drop",id:"one"}'; [ "$ho_out" = two ]; ho_t "idle start: a dropped piece with the same goal does not take the mark" $?
ho_again ''; [ "$ho_out" = two ]; ho_t "idle start: of two matching pieces the newest start takes the mark" $?
ho_again '{event:"drop",id:"two"}'; [ "$ho_out" = one ]; ho_t "idle start: a dropped newer piece leaves the mark to the one still wanted" $?
# --- [idle-newest: idle-start] idle start: the newest start, and when the mark goes
ho_again '{event:"start",id:"one",sailor:"ann",branch:"s/ann-one",at:"2099-01-01T00:00:00Z"}'; [ "$ho_out" = one ]; ho_t "idle start: newest means started last, not listed last" $?
ho_chat "$HO/box é" "$ho_msg1"; ho_again '{event:"idle",id:"two",why:"x"}'; [ "$ho_out" = two ]; ho_t "idle start: a marked newest piece does not pass the mark to an older one" $?
cp "$HO/q" "$ho_q"; ho_chat "$HO/box é" "$ho_msg1"
echo '{"event":"start","lane":"implement","run":"i1","soldier":"ann","branch":"s/ann-one","dir":"'"$ho_p"'"}' >> "$ho_p/.charles/dispatches.jsonl"
ho_w handout >/dev/null; ! grep -q 'failed to start' "$ho_wh/proj/waiting"; ho_t "idle start: once a turn has run on the branch it is no longer listed" $?
ho_new; ho_add "$(ho_piece one app/one)"; ho_msg1="$(cat "$HO/bin/msg")"; mkdir -p "$HO/box é"; ho_chat "$HO/box é" "$ho_msg1"
grep -q 'failed to start' "$ho_wh/proj/waiting"; ho_t "idle start: the piece is listed before it is dropped" $?
ho_out="$(ho_queue "$ho_p" --drop one)"; ! grep -q 'failed to start' "$ho_wh/proj/waiting"; ho_t "idle start: a dropped piece is no longer listed" $?
jq -nc '({event:"idle",id:"one",why:"old"},{event:"failed",id:"one"},{event:"start",id:"one",sailor:"ann",branch:"b2"})' >> "$ho_q"
ho_out="$(python3 -I -B -c 'import importlib.util as u, sys; s = u.spec_from_file_location("h", sys.argv[1]); h = u.module_from_spec(s); s.loader.exec_module(h); h.roster.HOME = sys.argv[2]; print(repr(h.pieces("proj")["one"]["idle"]))' "${WCS%/*}/warcamp-handout.py" "$ho_wh")"
[ "$ho_out" = "''" ]; ho_t "idle start: a new start clears the old mark" $?
jq -nc '({event:"idle",id:"one",why:"old"},{event:"failed",id:"one"})' >> "$ho_q"
ho_out="$(python3 -I -B -c 'import importlib.util as u, sys; s = u.spec_from_file_location("h", sys.argv[1]); h = u.module_from_spec(s); s.loader.exec_module(h); h.roster.HOME = sys.argv[2]; print(repr(h.pieces("proj")["one"]["idle"]))' "${WCS%/*}/warcamp-handout.py" "$ho_wh")"
[ "$ho_out" = "''" ]; ho_t "idle start: a failed start clears the old mark" $?

# --- [handout-start: queue] handout: the first start, a deckhand, a recruit
# R5, R6: the first start, then a busy sailor gets a deckhand
ho_new; ho_add "$(ho_piece one app/one '{"brief":"mind the gap"}')"
ho_has "queue adds and the pass starts it on its sailor" "QUEUED proj: one" "STARTED proj/one ann s/ann-one"
ho_bad=""; for t in "do one" "- app/one" "nothing else may change" "mind the gap" "true" "agent:j5:a2a:cap-1" "j5_send_message" "lessons.md" "only the tests"; do grep -qF -e "$t" "$HO/bin/msg" || ho_bad="$ho_bad $t"; done
[ -z "$ho_bad" ] && [ "$(cat "$HO/bin/args")" = "thread start $ho_p - --title ann: one --provider soldier-ann --model claude-sonnet-5-6 --reasoning medium --worktree origin/main --branch s/ann-one --json" ]
ho_t "handout: the thread command and the message" $?
jq -se '[.[].event] == ["piece","start","seated"]' "$ho_q" >/dev/null && ! [ -s "$ho_wh/proj/waiting" ]; ho_t "handout: start before seated, nothing waits" $?
: > "$HO/bin/once"; rm "$HO/bin/once"; J5_MODE=once ho_add "$(ho_piece two app/two)"
ho_has "handout: a busy sailor gets deckhand ann-2, tried again until C13 reads its account" "STARTED proj/two ann-2 s/ann-2-two"
grep -q '^Name: .* (only a label)$' "$ho_wh/proj/ann-2/agent.md" && ! grep -q 'Alan Turing' "$ho_wh/proj/ann-2/agent.md" && cmp -s "$ho_wh/proj/ann/lessons.md" "$ho_wh/proj/ann-2/lessons.md" \
  && [ "$(cat "$ho_wh/proj/ann-2/rank")" = rookie ] && jq -e --arg n "$(sed -n 's/^Name: \(.*\) (only.*/\1/p' "$ho_wh/proj/ann-2/agent.md")" '.providerInstances["soldier-ann-2"].displayName == $n and .providerInstances["soldier-ann"].displayName == "Alan Turing" and .keep == 1' "$HO/settings.json" >/dev/null
ho_t "handout: the deckhand copies agent.md and lessons.md under its own name" $?
ho_add "$(ho_piece three docs/x '{"sailor":null,"field":"the docs."}')"; ho_has "handout: no sailor named recruits a person" "STARTED proj/three ferdinand-magellan s/ferdinand-magellan-three"
ho_x="$ho_wh/proj/ferdinand-magellan"
grep -qxF 'Field: the docs.' "$ho_x/agent.md" && grep -qxF -e '- `docs/x`' "$ho_x/agent.md" && grep -qxF 'The commands that prove a piece come with each piece.' "$ho_x/agent.md" && grep -q '^Name: Ferdinand Magellan (only what' "$ho_x/agent.md" \
  && jq -e '.providerInstances["soldier-ferdinand-magellan"].displayName == "Ferdinand Magellan"' "$HO/settings.json" >/dev/null && cmp -s "$ho_wh/proj/ann/lessons.md" "$ho_x/lessons.md" && grep -q '^Name: Sylvia Earle ' "$ho_wh/proj/ann-2/agent.md"
ho_t "handout: a recruit has its person's name and lessons; a twin's name comes from the end of the list" $?
ho_add "$(ho_piece four app/)"; ho_has "handout: a folder holds what is under it, and stays in waiting" "waiting: proj/four  shares app/ with one"
grep -qxF 'waiting: four  shares app/ with one' "$ho_wh/proj/waiting"; ho_t "handout: the waiting file" $?
ho_out="$(ho_w handout --replay)"; [ $? -eq 0 ] && [ "$ho_out" = "3 decisions, 0 differences" ]; ho_t "handout --replay decides the same" $?
sed -i '1s/"sailor": "ann"/"sailor": "zed"/2' "$ho_wh/handout.jsonl"; jq -c '.decision.starts = []' "$ho_wh/handout.jsonl" > "$HO/h" && cp "$HO/h" "$ho_wh/handout.jsonl"
ho_out="$(ho_w handout --replay)"; [ $? -eq 1 ] && [ "$ho_out" = "3 decisions, 3 differences" ]; ho_t "handout --replay counts differences and exits 1" $?
ho_out="$(ho_queue "$ho_p" --drop one)"; ho_has "drop takes a piece off and hands out again" "DROPPED proj/one"

# --- [handout-merged: queue] handout: merged and dropped pieces, a kill at each step
# R3: merged, dropped by a removed worktree, by hand, cannot list, cannot fetch
ho_new; ho_add "$(ho_piece one app/one)"; ho_add "$(ho_piece two app/two '{"after":["one"]}')"; ho_has "handout: after waits for the merge" "waiting: proj/two  after one, which is not merged"
sl_git -C "$ho_p" commit -q --allow-empty -m 'one (#7)'; sl_git -C "$ho_p" push -q origin HEAD:main; mkdir -p "$ho_p/.charles"
echo '{"event":"warcamp","action":"pushed","branch":"s/ann-one","pr":"https://x/pull/7"}' > "$ho_p/.charles/dispatches.jsonl"
ho_out="$(ho_w handout)"; ho_has "handout: a merged piece frees its sailor and what came after it" "STARTED proj/two ann "
echo "{\"event\":\"start\",\"lane\":\"implement\",\"soldier\":\"ann\",\"branch\":\"s/ann-two\",\"dir\":\"$HO/gone\"}" >> "$ho_p/.charles/dispatches.jsonl"
ho_add "$(ho_piece three app/two)"; ho_has "handout: a removed worktree drops its piece" "STARTED proj/three ann "
ho_new; sl_git -C "$ho_p" worktree add -q -b hand "$HO/hand" 2>/dev/null; mkdir -p "$HO/hand/lib"; echo y > "$HO/hand/lib/new"; mkdir -p "$ho_p/.charles"
echo "{\"event\":\"start\",\"lane\":\"implement\",\"run\":\"i1\",\"soldier\":\"ann\",\"branch\":\"hand\",\"dir\":\"$HO/hand\",\"ts\":\"2026-01-01T00:00:00Z\"}
{\"event\":\"end\",\"lane\":\"implement\",\"run\":\"i1\",\"rc\":0,\"dir\":\"$HO/hand\",\"soldier\":\"ann\"}" > "$ho_p/.charles/dispatches.jsonl"
ho_add "$(ho_piece one lib/)"; ho_has "handout: a piece started by hand holds the files it changed" "waiting: proj/one  shares lib/ with hand"
ho_add "$(ho_piece two app/two)"; ho_has "handout: and its sailor" "STARTED proj/two ann-2 "
printf '#!/usr/bin/env bash\nexit 1\n' > "$HO/bin/gh"; sl_git -C "$ho_p" remote set-url origin "$HO/nowhere"
ho_out="$(ho_w handout)"; ho_has "handout: a failed fetch starts nothing and says so" "waiting: proj/one  cannot fetch origin"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$HO/bin/gh"
ho_new; mkdir -p "$ho_p/.charles/dispatches.jsonl"; ho_add "$(ho_piece one app/one)"; ho_has "handout: when next cannot list, nothing starts" "waiting: proj/one  shipyard next cannot list pieces"

# R5: a kill at each step, a failure, two at once
ho_bad=""
for ho_mode in kill-before kill-after; do
  ho_new; J5_MODE=$ho_mode ho_add "$(ho_piece one lib/one '{"sailor":null,"field":"f"}')"; ho_age; ho_out="$(ho_w handout)"; ho_w handout >/dev/null
  [ "$(ho_chats)" -eq 1 ] && jq -se '.[-1].event == "seated"' "$ho_q" >/dev/null && [ -d "$ho_wh/proj/ferdinand-magellan" ] && [ ! -e "$ho_wh/proj/james-cook" ] || ho_bad="$ho_bad $ho_mode:$ho_out"
done
# killed between the record and the recruit, and halfway through the recruit
for ho_mode in record half; do
  ho_new; J5_MODE=kill-before ho_add "$(ho_piece one lib/one '{"sailor":null,"field":"f"}')"; ho_age
  if [ $ho_mode = record ]; then rm -rf "$ho_wh/proj/ferdinand-magellan"; else rm "$ho_wh/proj/ferdinand-magellan/claude"; fi
  jq 'del(.providerInstances["soldier-ferdinand-magellan"])' "$HO/settings.json" > "$HO/s" && cp "$HO/s" "$HO/settings.json"; ho_out="$(ho_w handout)"
  [ "$(ho_chats)" -eq 1 ] && [ -L "$ho_wh/proj/ferdinand-magellan/claude" ] && jq -e '.providerInstances["soldier-ferdinand-magellan"]' "$HO/settings.json" >/dev/null || ho_bad="$ho_bad $ho_mode:$ho_out"
done
ho_out="$ho_bad"; [ -z "$ho_bad" ]; ho_t "handout: killed at any step, a rerun gives one chat per piece" $?
ho_new; J5_MODE=fail ho_add "$(ho_piece one app/one)" "$(ho_piece two app/two '{"sailor":null,"field":"f"}')"
ho_has "handout: a failed start is recorded and ends the pass" "waiting: proj/one  start failed: no such account" "waiting: proj/two  a start failed in this pass"
ho_age; ho_out="$(ho_w handout)"; ho_has "handout: the next pass tries it again, after the others" "STARTED proj/two ferdinand-magellan" "STARTED proj/one ann "
# --- [handout-retry: queue] handout: a retry, two passes at once
ho_new; J5_MODE=fail ho_add "$(ho_piece one lib/one '{"sailor":null,"field":"f"}')"; ho_age; ho_out="$(ho_w handout)"
[[ "$ho_out" == *"STARTED proj/one ferdinand-magellan "* ]] && [ ! -e "$ho_wh/proj/james-cook" ]; ho_t "handout: a retry reuses the recruit the failed start made" $?
ho_new; J5_MODE=kill-before ho_add "$(ho_piece one app/one)"; ho_age
( J5_SLOW=1 ho_w handout >/dev/null ) & ho_w handout >/dev/null; wait; [ "$(ho_chats)" -eq 1 ]; ho_t "handout: two passes at once give one chat" $?

# --- [handout-held: queue] handout: a held pass
# one bad piece, project, chat or crash never stops the rest
ho_wrap() { mv "$HO/bin/j5" "$HO/bin/j5.real"; printf '#!/usr/bin/env bash\n%s\nexec "${0%%/*}/j5.real" "$@"\n' "$1" > "$HO/bin/j5"; chmod +x "$HO/bin/j5"; }
ho_unwrap() { mv "$HO/bin/j5.real" "$HO/bin/j5"; rm -f "$HO"/bin/{up,seen,held,go,gaveup}; }

# a pass held inside j5 until the test writes bin/go; bin/gaveup says something waited for it instead
ho_hold() { rm -f "$HO"/bin/{held,go,gaveup}; ho_wrap '[ "$2" = list ] || { d="${0%/*}"; echo $PPID > "$d/held"
  for i in $(seq 2400); do [ -e "$d/go" ] && break; sleep 0.05; done; [ -e "$d/go" ] || : > "$d/gaveup"; }'; }
ho_held() { local i; for i in $(seq 2400); do [ -s "$HO/bin/held" ] && return 0; sleep 0.05; done; return 1; }
ho_busy="a hand-out is running: it will do one more pass"
ho_new; ho_hold; ho_bad=""
ho_out="$(jq -sc . <<<"$(ho_piece one app/one)$(ho_piece two app/two)" | ho_w queue "$ho_p" --file -)"; ho_held || ho_bad="$ho_bad never-held"
[ "$ho_out" = "QUEUED proj: one, two" ] || ho_bad="$ho_bad first:$ho_out"
for ho_x in 1 2 3; do ho_out="$(ho_w handout)" && [ "$ho_out" = "$ho_busy" ] || ho_bad="$ho_bad busy:$ho_out"; done
ho_out="$(jq -sc . <<<"$(ho_piece three app/three)" | ho_w queue "$ho_p" --file -)"; [ "$ho_out" = "QUEUED proj: three" ] || ho_bad="$ho_bad queue:$ho_out"
ho_out="$(ho_w queue "$ho_p" --drop two)"; [ "$ho_out" = "DROPPED proj/two" ] || ho_bad="$ho_bad drop:$ho_out"
[ ! -e "$HO/bin/gaveup" ] || ho_bad="$ho_bad something-waited"
: > "$HO/bin/go"; ho_wait || ho_bad="$ho_bad no-end"
ho_out="$ho_bad"; [ -z "$ho_bad" ]; ho_t "handout: nothing waits for a held pass, not handout, queue or drop" $?
ho_out="$(cat "$ho_q")"; jq -se '[.[] | select(.event == "seated") | .id] == ["one","three"] and ([.[] | select(.id == "two") | .event] == ["piece","drop"])' "$ho_q" >/dev/null && [ "$(ho_chats)" -eq 2 ]
ho_t "handout: a piece dropped during a pass is not started, one queued during it is" $?
ho_unwrap

# --- [handout-killed: handout-held] handout: a killed pass
# a killed pass whose j5 lives on keeps the lock; what was asked meanwhile runs once j5 ends, with no further call
ho_new; ho_hold; ho_bad=""
jq -sc . <<<"$(ho_piece one app/one)" | ho_w queue "$ho_p" --file - >/dev/null; ho_held || ho_bad="$ho_bad never-held"
ho_x="$(cat "$HO/bin/held")"; kill -9 "$ho_x"; while kill -0 "$ho_x" 2>/dev/null; do sleep 0.05; done; ! flock -n "$ho_wh/.handout.lock" true || ho_bad="$ho_bad lock-free"
ho_out="$(jq -sc . <<<"$(ho_piece two app/two)" | ho_w queue "$ho_p" --file -)"
[ "$ho_out" = "QUEUED proj: two" ] && [ ! -e "$HO/bin/gaveup" ] && ! grep -q '"seated"' "$ho_q" || ho_bad="$ho_bad child:$ho_out"
: > "$HO/bin/go"; ho_wait || ho_bad="$ho_bad stuck"
jq -se 'any(.[]; .event == "seated" and .id == "two")' "$ho_q" >/dev/null || ho_bad="$ho_bad not-served"
ho_age; ho_w handout >/dev/null; jq -se '[.[] | select(.event == "seated") | .id] | sort == ["one","two"]' "$ho_q" >/dev/null && [ "$(ho_chats)" -eq 2 ] || ho_bad="$ho_bad after:$(cat "$ho_q")"
ho_out="$ho_bad"; [ -z "$ho_bad" ]; ho_t "handout: a killed pass blocks only while its j5 lives, nothing asked meanwhile is lost, one chat per piece" $?
ho_unwrap

# --- [handout-late: handout-held] handout: requests during a pass, crashes, late chats
# the marks and the list lock, with a pass that only counts
ho_out="$(WARCAMP_HOME="$HO/marks" timeout 60 python3 -I -B - "$WN_ROOT/scripts/warcamp-handout.py" 2>&1 <<'EOF2'
import contextlib, importlib.util, io, multiprocessing, sys
spec = importlib.util.spec_from_file_location("h", sys.argv[1]); h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
locked, passes = h.locked, []
def ask(n):
    for _ in range(n):
        with contextlib.redirect_stdout(io.StringIO()):
            assert h.handout() == 0
def during(lock):
    passes.append(1)
    if len(passes) == 1:
        ask(10)
h.one_pass = during; h.handout(); print("ten", len(passes))
# a request after the pass is done and before its lock is let go
@contextlib.contextmanager
def late(*a, **kw):
    with locked(*a, **kw) as fd:
        yield fd
        if a[:1] == (".handout.live",) and fd is not None and len(passes) == 1:
            ask(1)
passes.clear(); h.one_pass, h.locked = lambda lock: passes.append(1), late; h.handout(); print("late", len(passes))
def crash(lock):
    passes.append(1)
    if len(passes) == 1:
        ask(1)
        raise OSError("boom")
passes.clear(); h.one_pass, h.locked = crash, locked
with contextlib.redirect_stderr(io.StringIO()):
    h.handout()
print("crash", len(passes))
def dies(lock):
    passes.append(1)
    if len(passes) == 1:
        raise OSError("boom")
passes.clear(); h.one_pass, h.locked = dies, late
with contextlib.redirect_stderr(io.StringIO()):
    h.handout()
print("dies", len(passes))
h.locked = locked
def write(w):
    for i in range(40):
        h.add("p", {"event": "drop", "id": "w%d-%d" % (w, i)})
h.os.makedirs(h.os.path.join(h.roster.HOME, "p"))
ps = [multiprocessing.get_context("fork").Process(target=write, args=(w,)) for w in range(6)]
[p.start() for p in ps]; [p.join() for p in ps]
print("records", len(list(h.records(h.os.path.join(h.roster.HOME, "p", "queue.jsonl")))))
EOF2
)"; [ "$ho_out" = $'ten 2\nlate 2\ncrash 2\ndies 2\nrecords 240' ]; ho_t "handout: requests during a pass make one more, and writers lose no record" $?
ho_new; mkdir -p "$ho_wh/old"; echo /gone/old > "$ho_wh/old/path"
for ho_x in 1 2 3 4 5 6 7 8; do
  jq -nc --arg i "p$ho_x" '{event:"piece",at:"t",id:$i,files:["f"]}, {event:"start",at:"t",id:$i,sailor:"x",branch:("s/x-"+$i)}, {event:"seated",at:"t",id:$i}' >> "$ho_wh/old/queue.jsonl"
  mkdir -p "$ho_wh/.threads/$ho_x"; echo "/gone/$ho_x" > "$ho_wh/.threads/$ho_x/worktree"; echo '{"soldier":"x","branch":"b"}' > "$ho_wh/.threads/$ho_x/turn"
done
ho_add "$(ho_piece one app/one)"; ho_has "handout: a removed project and turns a crash left are not at work" "STARTED proj/one ann "
ho_new; for ho_x in 1 2 3 4 5 6 7 8; do mkdir -p "$ho_wh/.threads/$ho_x"; echo "$ho_p" > "$ho_wh/.threads/$ho_x/worktree"; echo '{"soldier":"x","branch":"b"}' > "$ho_wh/.threads/$ho_x/turn"; done
ho_add "$(ho_piece one app/one)"; ho_has "handout: eight live turns are" "waiting: proj/one  8 sailors are at work"
touch -d '3 hours ago' "$ho_wh"/.threads/*/turn; ho_out="$(ho_w handout)"; ho_has "handout: a turn older than two hours is not" "STARTED proj/one ann "
ho_new; ho_out="$(printf '[{"id":"bad","goal":"g","files":["app/x"],"prove":["true"],"aim":"small","field":"docs \\ud83d"}]' | ho_w queue "$ho_p" --file -)"; ho_x="$ho_out"
ho_add "$(ho_piece two app/two)"; [[ "$ho_x" == "REFUSED: the text holds half a character"* && "$ho_out" == *"STARTED proj/two "* ]]; ho_t "queue refuses half a character" $?
ho_new; ho_wrap '[ "$2" = list ] || { "${0%/*}/j5.real" "$@"; echo timeout >&2; exit 1; }'; ho_add "$(ho_piece one app/one)"; ho_unwrap
[[ "$ho_out" == *"STARTED proj/one ann "* ]] && ho_w handout >/dev/null && [ "$(ho_chats)" -eq 1 ]; ho_t "handout: j5 fails after it made the chat, and the chat is taken" $?
ho_new; J5_MODE=fail ho_add "$(ho_piece one app/one)"; ho_age; echo '{"threadId":"late","title":"ann: one"}' > "$HO/bin/chats"; ho_out="$(ho_w handout)"
[ "$(ho_chats)" -eq 1 ] && jq -se '.[-1] | .event == "seated" and .thread == "late"' "$ho_q" >/dev/null; ho_t "handout: a chat that shows up after the failure is taken" $?
ho_new; ho_wrap '[ "$2" = list ] || [ -e "${0%/*}/seen" ] || { : > "${0%/*}/seen"; kill -9 $PPID; sleep 0.3; }'
jq -nc '[{id:"one",goal:"g",files:["app/one"],prove:["true"],aim:"small",sailor:"ann",brief:("x"*200000)}]' > "$HO/big"; ho_queue "$ho_p" --file "$HO/big" >/dev/null; ho_unwrap
grep -q j5_send_message "$HO/bin/msg"; ho_t "handout: a kill does not cut the message short" $?
# --- [handout-failing: handout-held] handout: a piece that always fails
ho_new; ho_wrap 'case "$*" in *": one "*) echo bad >&2; exit 1;; *": two "*) [ -e "${0%/*}/up" ] || { echo down >&2; exit 1; };; esac'
ho_add "$(ho_piece one app/one)" "$(ho_piece two app/two)"; ho_age; ho_w handout >/dev/null; : > "$HO/bin/up"; ho_age; ho_w handout >/dev/null; ho_age; ho_w handout >/dev/null; ho_unwrap
[ "$(ho_chats)" -eq 1 ] && grep -q ': two' "$HO/bin/chats"; ho_t "handout: a piece that always fails does not hold back the others" $?
# --- [handout-decide: queue] handout: unfinished starts, slow chats, who gets which piece
ho_new; J5_MODE=kill-before ho_add "$(ho_piece one app/one)"; ho_age; ho_out="$(J5_MODE=fail ho_w handout)"; ho_has "handout: an unfinished start that fails says why" "waiting: proj/one  start failed: no such account"
# a deckhand Charles took the account from is left alone; a half-made one keeps its rank, and its lessons when the repair fails
ho_noacc() { jq --arg n "soldier-$1" 'del(.providerInstances[$n])' "$HO/settings.json" > "$HO/s" && cp "$HO/s" "$HO/settings.json"; }
ho_new; ho_add "$(ho_piece one app/one)" "$(ho_piece two app/two)"; ho_queue "$ho_p" --drop two >/dev/null; ho_noacc ann-2; ho_add "$(ho_piece three app/three)"
ho_has "handout: a deckhand without an account gets no piece" "STARTED proj/three ann-3 "
ho_new; J5_MODE=kill-before ho_add "$(ho_piece one lib/one '{"sailor":null,"field":"f"}')"; ho_age; ho_noacc ferdinand-magellan; ho_x="$ho_wh/proj/ferdinand-magellan"
echo '- hard won' > "$ho_x/lessons.md"; rm "$ho_x/rank"; mkdir "$ho_x/rank"; ho_out="$(ho_w handout)"
[[ "$ho_out" == *"start failed: cannot recruit ferdinand-magellan"* ]] && grep -q 'hard won' "$ho_x/lessons.md"; ho_t "handout: a repair that fails deletes nothing" $?
ho_new; J5_MODE=kill-before ho_add "$(ho_piece one lib/one '{"sailor":null,"field":"f"}')"; ho_age; ho_noacc ferdinand-magellan; echo sergeant > "$ho_x/rank"; ho_out="$(ho_w handout)"
[[ "$ho_out" == *"STARTED proj/one ferdinand-magellan "* ]] && [ "$(cat "$ho_x/rank")" = sergeant ]; ho_t "handout: a repair keeps the rank" $?
# C13 finishes the chat 10 s after j5 failed slowly, or after a second stop: still one chat
for ho_x in slow stopped; do
  rm -rf "$HO/late"; mkdir -p "$HO/late/p"; echo "$HO" > "$HO/late/p/path"
  ho_out="$(WARCAMP_HOME="$HO/late" python3 -I -B - "$WN_ROOT/scripts/warcamp-handout.py" $ho_x 2>&1 <<'EOF2'
import importlib.util, subprocess, sys, time
spec = importlib.util.spec_from_file_location("h", sys.argv[1]); h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
slow, clock, made = sys.argv[2] == "slow", [1.8e9], []
def pause(s):
    clock[0] += s
def j5(*a, **kw):
    pause(40 if slow else 2)
    made.append(clock[0] + 10 if slow or made else 1e12)  # the first stopped one never made a chat
    return subprocess.CompletedProcess(a, int(slow), "", "timeout")
time.time, time.sleep, h.run, h.default_branch = lambda: clock[0], pause, j5, lambda repo: "main"
h.now = lambda: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(clock[0]))
h.find_chat = lambda repo, title: "late" if any(clock[0] >= t for t in made) else ""
h.add("p", {"event": "piece", "id": "one", "goal": "g", "files": ["f"], "prove": ["true"], "sailor": "ann"})
start = {"event": "start", "id": "one", "sailor": "ann", "at": h.now(), "title": "ann: one", "branch": "s/ann-one"}
h.attempt(h.pieces("p")["one"], 0, start)
if slow:
    h.attempt(h.pieces("p")["one"], 0, start)
else:
    pause(60); h.attempt(h.pieces("p")["one"], 0); h.attempt(h.pieces("p")["one"], 0)
print(len(made) - (not slow), h.pieces("p")["one"]["seated"])
EOF2
)"; [ "${ho_out##*$'\n'}" = "1 True" ]; ho_t "handout: a chat finished late is taken ($ho_x)" $?
done
# a chat j5 is still making when it is stopped: the wait before the lookup counts from the stop
ho_out="$(WARCAMP_HOME="$HO/slow" python3 -I -B - "$WN_ROOT/scripts/warcamp-handout.py" 2>&1 <<'EOF2'
import importlib.util, os, subprocess, sys
spec = importlib.util.spec_from_file_location("h", sys.argv[1]); h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
os.makedirs(os.path.join(h.roster.HOME, "p"))
def stopped(*a, **kw):
    h.now = lambda: "2026-01-01T00:02:00Z"
    raise subprocess.TimeoutExpired("j5", 120)
h.run, h.default_branch, h.now = stopped, lambda repo: "main", lambda: "2026-01-01T00:00:00Z"
p = {"project": "p", "id": "one", "goal": "g", "files": ["f"], "prove": ["true"], "sailor": "ann"}
start = {"event": "start", "id": "one", "sailor": "ann", "title": "ann: one", "branch": "s/ann-one"}
h.add("p", dict(p, event="piece"), start)
try:
    h.seat("/r", p, start, 0)
except h.Unsure:
    print(h.pieces("p")["one"]["start"]["at"])
EOF2
)"; [ "$ho_out" = 2026-01-01T00:02:00Z ]; ho_t "handout: the wait counts from when j5 was stopped" $?

# R2, R4, R6: decide() itself
ho_out="$(python3 -I -B - "$WN_ROOT/scripts/warcamp-handout.py" 2>&1 <<'EOF2'
import copy, importlib.util, json, random, sys
spec = importlib.util.spec_from_file_location("h", sys.argv[1]); h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
def piece(i, files=None, sailor="ann", after=(), heavy=False, project="p"):
    return {"project": project, "id": i, "files": files or [i], "after": list(after), "sailor": sailor, "heavy": heavy}
def snap(pieces, sailors=("ann",), busy=(), **kw):
    s = {"load": 1, "free_gb": 100, "mem_gb": 20, "at_work": 0, "heavy_at_work": 0, "busy": {n: "x" for n in busy}, "taken": list(sailors),
         "projects": {"p": {"blocked": None, "sailors": list(sailors), "captain": 0, "merged": [], "dropped": [], "held": []}}, "pieces": pieces}
    for k, v in kw.items():
        (s if k in s else s["projects"]["p"])[k] = v
    return s
def got(s):
    d = h.decide(s)
    return [x["sailor"] for x in d["starts"]], [w["why"] for w in d["waiting"]]
two = [piece("a"), piece("b")]
assert got(snap(two, ("ann", "ann-2", "ann-3"))) == (["ann", "ann-2"], [])
assert got(snap(two, ("ann", "ann-10", "ann-3"), busy=("ann",))) == (["ann-3", "ann-10"], [])
assert got(snap(two, ("ann", "ann-2"), busy=("ann-2",))) == (["ann", "ann-3"], [])
assert got(snap(two, busy=("ann",), taken=["ann", "ann-2"])) == (["ann-3", "ann-4"], [])
assert got(snap([piece("a", ["d/"]), piece("b", ["d/x"]), piece("c", ["dx"]), piece("e", ["d"])])) == (["ann", "ann-2"], ["shares d/x with a", "shares d with a"])
assert got(snap([piece("a", ["d/x/y"])], held=[["d/", "z"]])) == ([], ["shares d/x/y with z"])
assert got(snap([piece("a", after=["z"]), piece("b")])) == (["ann"], ["after z, which is not merged"])
assert got(snap([piece("a", after=["z"])], merged=["z"])) == (["ann"], [])
assert got(snap([piece("a", after=["z"])], dropped=["z"])) == ([], ["after z, which was dropped"])
assert got(snap(two, at_work=7)) == (["ann"], ["8 sailors are at work"])
assert got(snap([piece("a", heavy=True), piece("b", heavy=True), piece("c")], heavy_at_work=1)) == (["ann", "ann-2"], ["2 heavy pieces are at work"])
assert got(snap(two, captain=1))[1] == []
assert got(snap(two, captain=2)) == ([], ["2 pieces wait for the captain"] * 2)
assert got(snap(two, load=32)) == ([], ["the load is 32 or more"] * 2)
assert got(snap(two, free_gb=4.9)) == ([], ["less than 5 GB free for worktrees"] * 2)
assert got(snap(two, mem_gb=5.5, busy=("ann",))) == (["ann-2"], ["no memory for a new sailor"])
assert got(snap(two, mem_gb=3)) == (["ann"], ["no memory for a new sailor"])
assert got(snap([piece("a", sailor=None)])) == (["deckhand-1"], [])
rng = random.Random(1)
for _ in range(200):
    projects = ["p", "q"]
    sailors = {p: [n for n in (p + "a", p + "a-2", p + "b") if rng.random() < 0.7] for p in projects}
    paths = ["a", "a/", "a/b", "a/b/c", "d", "d/e", "f"]
    s = {"load": rng.choice([1, 40]) if rng.random() < 0.1 else 1, "free_gb": 100, "mem_gb": rng.randint(3, 12), "at_work": rng.randint(0, 8),
         "heavy_at_work": rng.randint(0, 2), "busy": {n: "x" for v in sailors.values() for n in v if rng.random() < 0.3},
         "taken": sum(sailors.values(), []), "projects": {p: {"blocked": None, "sailors": sailors[p], "captain": rng.randint(0, 2), "merged": [], "dropped": [],
         "held": [[rng.choice(paths), "held"] for _ in range(rng.randint(0, 1))]} for p in projects}, "pieces": []}
    for i in range(rng.randint(1, 12)):
        p = rng.choice(projects)
        s["pieces"].append(piece("i%d" % i, rng.sample(paths, rng.randint(1, 2)), rng.choice(sailors[p] + [None]), heavy=rng.random() < 0.3, project=p))
    before = copy.deepcopy(s)
    d = h.decide(s)
    assert s == before and d == h.decide(json.loads(json.dumps(s)))
    assert len(d["starts"]) + len(d["waiting"]) == len(s["pieces"])
    names = [x["sailor"] for x in d["starts"]]
    assert len(names) == len(set(names)) and not set(names) & set(s["busy"])
    assert s["at_work"] + len(names) <= max(8, s["at_work"])
    started = {(x["project"], x["id"]) for x in d["starts"]}
    for p in projects:
        groups = [[f for f, _ in s["projects"][p]["held"]]] + [x["files"] for x in s["pieces"] if (p, x["id"]) in started]
        assert not any(h.overlap(f, g) for i, a in enumerate(groups) for b in groups[i + 1:] for f in a for g in b)
print("ok")
EOF2
)"; [ "$ho_out" = ok ]; ho_t "decide: orders of busy and free, overlap, after, each limit, 200 random snapshots" $?

# R6: the two limits a deckhand skips
ho_new; for ho_x in b c d e; do printf 'Field: f.\n## Yours\n- `%s/**`\n' $ho_x > "$HO/x.md"; ho_w recruit "$ho_p" s$ho_x --agent-file "$HO/x.md" >/dev/null; done
ho_out="$(ho_w recruit "$ho_p" sixth --agent-file "$HO/ann.md")"; ho_has "recruit keeps the limit of five" "REFUSED: proj already has five"
ho_add "$(ho_piece one app/one)" "$(ho_piece two app/two)"; ho_has "handout: a deckhand passes five sailors and a full overlap" "STARTED proj/two ann-2 "

ho_new; for ho_x in b c d; do printf 'Field: f.\n## Yours\n- `%s/**`\n' $ho_x > "$HO/x.md"; ho_w recruit "$ho_p" s$ho_x --agent-file "$HO/x.md" >/dev/null; done
mkdir -p "$ho_wh/proj/abel-tasman"; cp "$HO/ann.md" "$ho_wh/proj/abel-tasman/agent.md"
ho_out="$(ho_w recruit "$ho_p" fifth --agent-file <(printf 'Field: f.\n## Yours\n- `e/**`\n'))"; ho_t "recruit: a person's folder counts for no limit" $?

# a pass logged before recruits had names, as 3.18.0 wrote it
ho_new; mkdir -p "$ho_wh"; cat > "$ho_wh/handout.jsonl" <<'EOF2'
{"at": "2026-12-27T17:31:48Z", "snapshot": {"load": 1.0, "free_gb": 100.0, "mem_gb": 20.0, "at_work": 0, "heavy_at_work": 0, "busy": {}, "taken": ["ann"], "projects": {"proj": {"blocked": null, "sailors": ["ann"], "off": [], "captain": 0, "merged": [], "dropped": [], "held": []}}, "pieces": [{"project": "proj", "id": "one", "files": ["docs/x"], "after": [], "sailor": null, "again": "", "heavy": false, "fits": []}]}, "decision": {"starts": [{"project": "proj", "id": "one", "sailor": "deckhand-1", "new": true}], "waiting": []}}
EOF2
ho_out="$(ho_w handout --replay)"; [ $? -eq 0 ] && [ "$ho_out" = "1 decisions, 0 differences" ]; ho_t "handout --replay: a pass logged before this change decides the same" $?

# --- [queue-unnamed: queue] who gets a piece that names no sailor, a returning recruit, a switched-off account (ho_) ----------
ho_free() { ho_piece "$1" "$2" "$(jq -nc --arg f "${3:-the $1.}" --arg c "${4:-true}" '{sailor:null,field:$f,prove:[$c]}')"; }
ho_sailor() { mkdir -p "$ho_wh/proj/$1"; printf 'Field: f.\n## Yours\n%b' "$2" > "$ho_wh/proj/$1/agent.md"; echo "${3:-rookie}" > "$ho_wh/proj/$1/rank"
  jq --arg n "soldier-$1" '.providerInstances[$n] = {}' "$HO/settings.json" > "$HO/s" && cp "$HO/s" "$HO/settings.json"; }
ho_drop() { ho_w queue "$ho_p" --drop "$1" >/dev/null; }
ho_off() { jq --arg n "soldier-$1" '.providerInstances[$n].enabled = false' "$HO/settings.json" > "$HO/s" && cp "$HO/s" "$HO/settings.json"; }
ho_new; ho_sailor zed '- `app/**`\n' private; ho_sailor bea '- `app/**`\n'; ho_sailor part '- `app/*.py`\n' sergeant
for n in deckhand-10 deckhand-2; do ho_sailor $n '- `none/a`\n'; sed -i 's/^Field:.*/Field: The One/' "$ho_wh/proj/$n/agent.md"; done
cp "$ho_wh/proj/zed/agent.md" "$HO/zed.md"
ho_add "$(ho_free one app/)"
ho_has "handout: a free sailor who covers the piece gets it, highest rank first" "STARTED proj/one zed "
ho_out="$(tail -1 "$ho_wh/handout.jsonl" | jq -c '.snapshot.pieces[0].fits')"; [ "$ho_out" = '["zed","ann","bea","deckhand-2","deckhand-10"]' ]
ho_t "handout: fits are by files covered, rank, name with numbers as numbers, then the same area; a pattern for part of a folder is no fit" $?
cmp -s "$HO/zed.md" "$ho_wh/proj/zed/agent.md"; ho_t "handout: a captain's sailor keeps its agent.md" $?
ho_drop one; ho_add "$(ho_free two docs/x ' the one. ')"; ho_has "handout: with no files fit, the recruit of the same area, whatever the case and final dot" "STARTED proj/two deckhand-2 "
ho_add "$(ho_free three docs/y 'the one')"; ho_has "handout: then the next one" "STARTED proj/three deckhand-10 "
ho_add "$(ho_free four docs/z 'the one')"; ho_has "handout: and a new one when nobody is free" "STARTED proj/four ferdinand-magellan "
ho_drop one; ho_add "$(ho_piece five app/q '{"sailor":null,"field":"q","files":["app/q","docs/q"]}')"; ho_has "handout: a captain's sailor who covers only some of the files is no fit" "STARTED proj/five james-cook "
ho_out="$(ho_w handout --replay)"; [ $? -eq 0 ]; ho_t "handout --replay decides picks by fit the same" $?

# a captain's sailor by its area: folder name, a twin without its number, or the Field: text
ho_new; ho_sailor data-tools 'the data tools, in prose\n'; ho_sailor data-tools-2 'prose\n'; ho_sailor web 'prose\n' private
cp "$ho_wh/proj/data-tools/agent.md" "$HO/data.md"
ho_add "$(ho_free one docs/x 'Data-Tools.')"; ho_has "handout: a piece's field finds the sailor of that name" "STARTED proj/one data-tools "
cmp -s "$HO/data.md" "$ho_wh/proj/data-tools/agent.md"; ho_t "handout: picked by its field, its agent.md stays byte for byte" $?
ho_add "$(ho_free two docs/y 'data-tools')"; ho_has "handout: and its twin" "STARTED proj/two data-tools-2 "
ho_drop one; ho_drop two; ho_add "$(ho_free three docs/z 'F')"; ho_has "handout: and by the Field: text, highest rank first" "STARTED proj/three web "

# a recruit by its files: one is enough, the most covered first; 8 recruits and none more is made
ho_new; ho_sailor deckhand-1 '- `lib/a`\n' sergeant; ho_sailor deckhand-2 '- `lib/b`\n- `lib/c`\n'
ho_add "$(ho_piece one lib/a '{"sailor":null,"field":"q","files":["lib/a","lib/b","lib/c"]}')"; ho_has "handout: a recruit who covers some files gets it, most covered first" "STARTED proj/one deckhand-2 "
ho_new; for n in 1 2 3 4 5 6 7; do ho_sailor deckhand-$n 'prose\n'; done
ho_add "$(ho_free one docs/x odd)"; ho_has "handout: with 7 recruits an unknown area makes a new one" "STARTED proj/one ferdinand-magellan "
ho_add "$(ho_free two docs/y odder)"; ho_has "handout: with 8 it goes to one of them" "STARTED proj/two deckhand-1 "

# a returning recruit: an old deckhand, as the script left it
ho_new; ho_x="$ho_wh/proj/deckhand-1"; ho_sailor deckhand-1 ''
printf '# deckhand-1\n\nName: Zheng He (only a label)\n\nField: the docs.\n\n## Yours\n- `docs/x`\n\n## Test\n````sh\nprintf one\n## not a heading\n```\n````\n' > "$ho_x/agent.md"
cp "$ho_wh/proj/ann/agent.md" "$HO/ann.was"; cp "$ho_x/agent.md" "$HO/deck.was"
J5_MODE=kill-before ho_add "$(ho_free two lib/y 'THE DOCS' 'printf "\1 \g<0> two"')"; cp "$ho_x/agent.md" "$HO/deck.new"; ho_out="$(cat "$ho_x/agent.md")"
printf '# deckhand-1\n\nName: Zheng He (only a label)\n\nField: the docs.\n\n## Yours\n- `docs/x`\n- `lib/y`\n\n## Test\nThe commands that prove a piece come with each piece.\n' | cmp -s - "$ho_x/agent.md" && cmp -s "$HO/ann.was" "$ho_wh/proj/ann/agent.md"
ho_t "handout: a returning recruit gains the files and the fixed test line, and keeps its name and field" $?
cmp -s "$ho_wh/proj/ann/lessons.md" "$ho_x/lessons.md"; ho_t "handout: a recruit without lessons gets a copy" $?
cp "$HO/deck.was" "$ho_x/agent.md"; ho_age; ho_out="$(ho_w handout)"; [[ "$ho_out" == *"STARTED proj/two deckhand-1 "* ]] && cmp -s "$HO/deck.new" "$ho_x/agent.md"
ho_t "handout: a start cut off before the change makes it when resumed" $?
ho_drop two; echo '- hard won' > "$ho_x/lessons.md"; ho_add "$(ho_free three lib/y 'the docs')"
[[ "$ho_out" == *"STARTED proj/three deckhand-1 "* ]] && cmp -s "$HO/deck.new" "$ho_x/agent.md" && grep -q 'hard won' "$ho_x/lessons.md"
ho_t "handout: files it has already leave agent.md byte for byte, and its lessons stay" $?
ho_drop three; { sed -n '1,/^## Yours/p' "$HO/deck.new"; for n in $(seq 1 40); do printf -- '- `old/%s`\n' "$n"; done; printf '\n'; sed -n '/^## Test/,$p' "$HO/deck.new"; } > "$ho_x/agent.md"
ho_add "$(ho_piece four old/1 '{"sailor":null,"field":"f","files":["old/1","new/a"]}')"; ho_out="$(cat "$ho_x/agent.md")"
[ "$(grep -c '^- `' "$ho_x/agent.md")" -eq 40 ] && grep -qxF -e '- `old/1`' "$ho_x/agent.md" && grep -qxF -e '- `new/a`' "$ho_x/agent.md" && ! grep -qxF -e '- `old/2`' "$ho_x/agent.md" && grep -qxF -e '- `old/3`' "$ho_x/agent.md"
ho_t "handout: at most 40 paths, the oldest go, never one of the piece" $?

ho_new; ho_add "$(ho_free one docs/x)"; ho_drop one; ho_x="$ho_wh/proj/ferdinand-magellan"; ho_add "$(ho_piece two lib/y '{"sailor":"ferdinand-magellan"}')"; ho_out="$ho_out $(cat "$ho_x/agent.md")"
[[ "$ho_out" == *"STARTED proj/two ferdinand-magellan "* ]] && grep -qxF -e '- `lib/y`' "$ho_x/agent.md" && grep -qxF 'Field: the one.' "$ho_x/agent.md"
ho_t "handout: a recruit asked for by name gains the files too, and keeps its field" $?

# whose lessons: the area's sailor, else the highest rank; nobody's: none, and the start goes on
ho_new; ho_sailor docs 'prose\n'; ho_sailor boss 'prose\n' sergeant; echo '- docs lesson' > "$ho_wh/proj/docs/lessons.md"; echo '- boss lesson' > "$ho_wh/proj/boss/lessons.md"
ho_off docs; ho_off boss; ho_off ann; ho_add "$(ho_free one docs/x docs)"; ho_out="$(cat "$ho_wh/proj/ferdinand-magellan/lessons.md")"; [ "$ho_out" = '- docs lesson' ]; ho_t "handout: lessons come from the sailor of the piece's area" $?
ho_add "$(ho_free two lib/y other)"; ho_out="$(cat "$ho_wh/proj/james-cook/lessons.md")"; [ "$ho_out" = '- boss lesson' ]; ho_t "handout: else from the highest rank" $?
ho_new; rm "$ho_wh/proj/ann/lessons.md"; ho_add "$(ho_free one docs/x)"
[[ "$ho_out" == *"STARTED proj/one ferdinand-magellan "* ]] && [ ! -e "$ho_wh/proj/ferdinand-magellan/lessons.md" ]; ho_t "handout: no lessons anywhere, none is made" $?

# free names: none that any project's Name:, folder or account holds; a pass never gives one twice
ho_new; mkdir -p "$ho_wh/other/x" "$ho_wh/other/james-cook"; echo 'Name: Ferdinand Magellan (x)' > "$ho_wh/other/x/agent.md"
ho_add "$(ho_free one docs/x)"; ho_has "handout: a name in use and a folder's slug are skipped" "STARTED proj/one zheng-he "
ho_new; mkdir -p "$ho_wh/other"; n=0
while read -r ho_x; do n=$((n+1)); mkdir "$ho_wh/other/s$n"; echo "Name: $ho_x" > "$ho_wh/other/s$n/agent.md"; done < <(python3 -I -B -c 'import importlib.util,sys
s=importlib.util.spec_from_file_location("r",sys.argv[1]); r=importlib.util.module_from_spec(s); s.loader.exec_module(r); print("\n".join(r.NAMES[1:]))' "$WN_ROOT/scripts/warcamp-roster.py")
ho_add "$(ho_piece one app/a)" "$(ho_piece two app/two)" "$(ho_free three docs/x)"
[ "$(grep -h '^Name:' "$ho_wh"/proj/*/agent.md | grep -c 'Ferdinand Magellan')" -eq 1 ] && grep -q '^Name: Ferdinand Magellan ' "$ho_wh/proj/ferdinand-magellan/agent.md"
ho_t "handout: the last free name goes to the recruit, not to a twin of the same pass" $?

# a switched-off account
ho_new; ho_off ann; ho_add "$(ho_piece one app/one)"; ho_has "handout: a piece that names a switched-off sailor waits" "waiting: proj/one  the account of ann is switched off"
ho_add "$(ho_free two app/two)"; ho_has "handout: a switched-off sailor gets no work by fit" "STARTED proj/two ferdinand-magellan "
ho_drop two; ho_off ferdinand-magellan; ho_add "$(ho_free three app/three)"; ho_has "handout: its name stays taken" "STARTED proj/three james-cook "
ho_out="$(jq -c '[.providerInstances["soldier-ann", "soldier-ferdinand-magellan"].enabled]' "$HO/settings.json")"; [ "$ho_out" = '[false,false]' ]; ho_t "handout: the switch is never changed" $?
ho_new; J5_MODE=kill-before ho_add "$(ho_piece one app/one)"; ho_off ann; ho_age; ho_out="$(ho_w handout)"; ho_has "handout: a cut-off start is not resumed on a sailor switched off since" "waiting: proj/one  start failed: the account of ann is switched off"
[ ! -e "$HO/bin/chats" ]; ho_t "handout: and it gets no chat" $?
# the failed record by hand: a real failed start of a new sailor waits 30 s
ho_new; J5_MODE=kill-before ho_add "$(ho_free one docs/x)"; echo '{"event": "failed", "id": "one", "at": "2001-01-01T00:00:00Z"}' >> "$ho_q"; ho_off ferdinand-magellan; ho_out="$(ho_w handout)"
ho_has "handout: a switched-off recruit of a failed start is passed over" "STARTED proj/one james-cook "
ho_out="$(python3 -I -B - "$WN_ROOT/scripts/warcamp-handout.py" 2>&1 <<'EOF2'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("h", sys.argv[1]); h = importlib.util.module_from_spec(spec); spec.loader.exec_module(h)
def got(*pieces, busy=(), sailors=("a", "b", "c")):
    s = {"load": 1, "free_gb": 100, "mem_gb": 20, "at_work": 0, "heavy_at_work": 0, "busy": {n: "x" for n in busy}, "taken": ["a", "b", "c"],
         "projects": {"p": {"blocked": None, "sailors": list(sailors), "captain": 0, "merged": [], "dropped": [], "held": []}},
         "pieces": [dict(dict(project="p", id="i%d" % n, files=["f%d" % n], after=[], sailor=None, heavy=False), **p) for n, p in enumerate(pieces)]}
    return [x["sailor"] for x in h.decide(s)["starts"]]
assert got({"fits": ["gone", "b", "a"]}, {"fits": ["b", "a"]}, {"fits": ["b", "a"]}) == ["b", "a", "deckhand-1"]
assert got({"fits": ["b", "a"]}, busy=["b"]) == ["a"]
s_ = ["a", "b", "deckhand-4"]
assert got({"fits": ["b"], "again": "deckhand-4"}, sailors=s_) == ["deckhand-4"]
assert got({"fits": ["b"], "again": "a"}, sailors=s_) == ["b"]
assert got({}) == ["deckhand-1"]
s_ = ["a", "b", "abel-tasman"]
assert got({"fits": ["b"], "again": "abel-tasman"}, sailors=s_) == ["abel-tasman"]
def new(free, named=None, taken=()):
    one = {"project": "p", "files": ["f"], "after": [], "sailor": named, "heavy": False}
    s = {"load": 1, "free_gb": 100, "mem_gb": 20, "at_work": 0, "heavy_at_work": 0, "busy": {"ann": "x"}, "taken": ["ann", *taken], "free": free,
         "projects": {"p": {"blocked": None, "sailors": ["ann"], "captain": 0, "merged": [], "dropped": [], "held": []}},
         "pieces": [dict(one, id="i", files=["f"]), dict(one, id="j", files=["g"])]}
    return [x["sailor"] for x in h.decide(s)["starts"]]
assert new(["abel-tasman", "james-cook"]) == ["abel-tasman", "james-cook"]
assert new(["abel-tasman", "james-cook"], taken=["abel-tasman"]) == ["james-cook", "deckhand-1"]
assert new([]) == ["deckhand-1", "deckhand-2"]
assert new(["abel-tasman"], "ann") == ["ann-2", "ann-3"]
print("ok")
EOF2
)"; [ "$ho_out" = ok ]; ho_t "decide: the fits in order, after the deckhand of a failed start" $?

# --- [soldier-sync] soldier sync (R10): real git in a temp repo; no network, no claude ----------------------
SY_SH="$(cd "$(dirname "$0")/.." && pwd)/scripts/soldier-sync.sh"
sy_git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE git -c user.name=t -c user.email=t@example.invalid "$@"; }
sy_new() { # sy_new NAME: repo, linked worktree $SYW, its copy $SYC
  SY="$BOX/sy/$1"; SYW="$SY/wt"; SYC="$SY/wt.soldier"; mkdir -p "$SY"
  sy_git init -q -b main "$SY/main"
  printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n' > "$SY/main/a.txt"; printf 'b\n' > "$SY/main/b.txt"; printf '*.log\nprivate.cfg\n' > "$SY/main/.gitignore"
  sy_git -C "$SY/main" add -A; sy_git -C "$SY/main" commit -qm base
  sy_git -C "$SY/main" worktree add -q -b feat "$SYW"
  cp -a "$SYW" "$SYC"
}
sy() { sy_out="$(bash "$SY_SH" "$1" "$SYW" "$SYC" 2>"$SY/err")"; sy_rc=$?; }
sy_ok() { sy "$1"; [ "$sy_rc" -eq 0 ] && [ -z "$sy_out" ] || sy_bad="$sy_bad [$1 rc=$sy_rc $sy_out $(head -3 "$SY/err")]"; }
sy_no() { sy "$1"; [ "$sy_rc" -eq 1 ] && [ "$(wc -l <<<"$sy_out")" -eq 1 ] && grep -qF -- "$2" <<<"$sy_out" || sy_bad="$sy_bad [want $1 refusal '$2': rc=$sy_rc $sy_out]"; }
sy_is() { [ "$(cat "$1" 2>/dev/null)" = "$2" ] || sy_bad="$sy_bad [${1#"$BOX"/sy/} is '$(cat "$1" 2>/dev/null)' want '$2']"; }
sy_both() { sy_is "$SYW/$1" "$2"; sy_is "$SYC/$1" "$2"; }
sy_t() { "${@:2}" || sy_bad="$sy_bad [$1]"; }
sy_done() { if [ -z "$sy_bad" ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1:$sy_bad"; fail=$((fail+1)); fi; sy_bad=""; }
sy_line() { sed -i "s/^$2\$/$3/" "$1/a.txt"; }
sy_bad=""

sy_new edits; sy_ok in
sy_line "$SYC" 1 soldier; sy_line "$SYW" 9 commander; sy_ok out
sy_is "$SYW/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\ncommander'; sy_is "$SYC/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\n9'
sy_ok out; sy_is "$SYW/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\ncommander'; sy_is "$SYC/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\n9'
sy_ok in; sy_both a.txt $'soldier\n2\n3\n4\n5\n6\n7\n8\ncommander'
sy_line "$SYW" soldier again; sy_ok in; sy_both a.txt $'again\n2\n3\n4\n5\n6\n7\n8\ncommander'
printf 'same\n' > "$SYW/b.txt"; printf 'same\n' > "$SYC/b.txt"; sy_ok out; sy_both b.txt same
sy_done "sync: edits from both sides and the same edit land, out twice is a no-op, the commander's later edit reaches the copy"

sy_new conflict; sy_ok in
sy_line "$SYC" 1 soldier; sy_line "$SYW" 1 commander; printf 's\n' > "$SYC/new.txt"
sy_no out a.txt; sy_is "$SYW/a.txt" $'commander\n2\n3\n4\n5\n6\n7\n8\n9'; sy_is "$SYC/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\n9'
sy_t 'refused out wrote a file' test ! -e "$SYW/new.txt"
sy_no in a.txt; sy_is "$SYC/a.txt" $'soldier\n2\n3\n4\n5\n6\n7\n8\n9'
sy_line "$SYW" commander soldier; sy_ok out; sy_both a.txt $'soldier\n2\n3\n4\n5\n6\n7\n8\n9'; sy_both new.txt s
sy_done "sync: a conflict names the file and changes nothing, then lands once resolved"

sy_new kinds; printf 'old\n' > "$SYW/old.txt"; printf 'gone\n' > "$SYW/gone.txt"; printf 'x\n' > "$SYW/run.sh"; cp "$SYW"/{old.txt,gone.txt,run.sh} "$SYC"; sy_ok in
mv "$SYC/old.txt" "$SYC/renamed.txt"; rm "$SYC/gone.txt"; printf '\0\1\2\377' > "$SYC/bin.dat"; chmod +x "$SYC/run.sh"; ln -s a.txt "$SYC/link"
mkdir "$SYC/sub dir"; printf 'sp\n' > "$SYC/sub dir/with space"; printf 'nl\n' > "$SYC/new"$'\n'"line"
sy_ok out
for sy_d in "$SYW" "$SYC"; do
  sy_is "$sy_d/renamed.txt" old; sy_is "$sy_d/sub dir/with space" sp; sy_is "$sy_d/new"$'\n'"line" nl
  sy_t 'renamed or deleted file still there' test ! -e "$sy_d/old.txt" -a ! -e "$sy_d/gone.txt"
  sy_t binary [ "$(od -An -tx1 "$sy_d/bin.dat" | tr -d ' \n')" = 000102ff ]
  sy_t exec test -x "$sy_d/run.sh"; sy_t symlink [ "$(readlink "$sy_d/link")" = a.txt ]
done
printf 'c\n' > "$SYW/from commander"; rm "$SYW/bin.dat"; sy_ok in; sy_both "from commander" c; sy_t 'delete not carried to the copy' test ! -e "$SYC/bin.dat"
sy_done "sync: new, deleted, renamed, binary, executable, symlink and odd-named files, both ways"

sy_new inway; sy_ok in
printf 'mine\n' > "$SYW/private.cfg"; printf 'theirs\n' > "$SYC/private.cfg"; printf 'w\n' > "$SYC/work.txt"; sed -i '/^private/d' "$SYC/.gitignore"
sy_no out private.cfg; sy_is "$SYW/private.cfg" mine; sy_is "$SYC/private.cfg" theirs; sy_is "$SYW/.gitignore" $'*.log\nprivate.cfg'
sy_t 'refused out wrote a file' test ! -e "$SYW/work.txt"
rm "$SYW/private.cfg"; sy_ok in; sy_ok out; sy_both private.cfg theirs; sy_both work.txt w
sy_ok in; sy_both work.txt w
sy_done "sync: an ignored file in the way refuses the landing; after the next in and out the soldier's work still lands"

sy_new folder; mkdir "$SYW/d" "$SYC/d"; printf 'f\n' > "$SYW/d/f"; printf 'f\n' > "$SYC/d/f"; sy_ok in
sy_k="keep a"$'\n'"b.log"; printf 'keep\n' > "$SYW/d/$sy_k"
rm -r "$SYC/d"; printf 'file\n' > "$SYC/d"
sy_no out 'keep'; sy_is "$SYW/d/f" f; sy_is "$SYW/d/$sy_k" keep; sy_is "$SYC/d" file
rm "$SYW/d/$sy_k"; sy_ok out; sy_both d file
printf 'mine\n' > "$SYC/x.log"; printf 'c\n' > "$SYW/x.log"; sed -i '/log/d' "$SYW/.gitignore"
sy_no in x.log; sy_is "$SYC/x.log" mine; sy_is "$SYW/x.log" c
sy_done "sync: a folder holding an ignored file is not replaced, and the copy's ignored files are kept too"

sy_new ignore; printf 'n\n' > "$SYC/n.txt"; sy_ok out
printf 'a.txt\nn.txt\n' >> "$SYC/.gitignore"; sy_ok out
sy_t 'synced files were deleted' test -f "$SYW/a.txt" -a -f "$SYW/n.txt"
sy_ok in; sy_ok out; sy_both n.txt n; sy_t 'a.txt deleted later' test -f "$SYW/a.txt" -a -f "$SYC/a.txt"
sy_done "sync: ignoring an already synced file does not delete it"

sy_new nested; sy_ok in
printf '#!/bin/sh\ntouch "%s"\n' "$SY/pwned" > "$SY/fsm"; chmod +x "$SY/fsm"
sy_git init -q "$SYC/inner"; printf 'w\n' > "$SYC/inner/f"; sy_git -C "$SYC/inner" add f; sy_git -C "$SYC/inner" commit -qm c; sy_git -C "$SYC/inner" config core.fsmonitor "$SY/fsm"
printf 's\n' > "$SYC/b.txt"
sy_no out 'git repo inside'; sy_no in 'git repo inside'; sy_is "$SYW/b.txt" b; sy_is "$SYC/inner/f" w
sy_t 'nested fsmonitor ran' test ! -e "$SY/pwned" -a ! -e "$SYW/inner"
sy_done "sync: a nested repo in the copy is refused and its fsmonitor never runs"

sy_new branch; sy_ok in; printf 'c\n' > "$SYW/c.txt"; sy_git -C "$SYW" add c.txt; sy_git -C "$SYW" commit -qm mid; printf 's\n' > "$SYC/b.txt"; sy_ok out; sy_both b.txt s; sy_is "$SYW/c.txt" c
sy_ok in; printf 's2\n' > "$SYC/b.txt"; sy_git -C "$SYW" checkout -q -b other; sy_no out 'branch'; sy_is "$SYW/b.txt" s; sy_is "$SYC/b.txt" s2
sy_ok in; sy_ok out; sy_both b.txt s2
sy_git -C "$SYW" checkout -q --detach; sy_ok in; sy_git -C "$SYW" checkout -q feat; sy_no out 'branch'
sy_done "sync: a commit during the turn is fine, a branch switch refuses out and the work carries to the next one"

sy_new quiet
printf '#!/bin/sh\ntouch "%s"\n' "$SY/ran" > "$SY/hook"; chmod +x "$SY/hook"
for sy_h in post-checkout post-index-change reference-transaction pre-auto-gc; do cp "$SY/hook" "$SY/main/.git/hooks/$sy_h"; done
sy_git -C "$SY/main" config core.fsmonitor "$SY/hook"
sy_q() { sy_git -C "$SYW" -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }
printf 'staged\n' > "$SYW/b.txt"; sy_q add b.txt; printf 'unstaged\n' >> "$SYW/b.txt"; cp "$SYW/b.txt" "$SYC/b.txt"
sy_idx="$(sy_q ls-files -s)"; sy_head="$(sy_q rev-parse HEAD)"; rm -f "$SY/ran"
sy_ok in; sy_line "$SYC" 1 soldier; printf 'n\n' > "$SYC/n"; sy_ok out; sy_ok in
sy_t 'a hook or fsmonitor ran' test ! -e "$SY/ran"
sy_t 'index changed' [ "$(sy_q ls-files -s)" = "$sy_idx" ]; sy_t 'HEAD moved' [ "$(sy_q rev-parse HEAD)" = "$sy_head" ]
sy_both b.txt $'staged\nunstaged'; sy_is "$SYW/n" n
sy_done "sync: the user's index and HEAD are untouched and no hook or fsmonitor runs"

sy_new private; mkdir -p "$SYW/.claude"; printf 'c\n' > "$SYW/.claude/s"; printf 'm\n' > "$SYW/.mcp.json"
sy_git -C "$SYW" add -f .claude/s .mcp.json; sy_git -C "$SYW" commit -qm cfg
mkdir -p "$SYC/.claude" "$SYC/.charles" "$SYC/sub/.claude"
for sy_f in .claude/s .claude/new .charles/x .mcp.json; do printf 'evil\n' > "$SYC/$sy_f"; done; printf 'deep\n' > "$SYC/sub/.claude/s"
sy_ok out; sy_is "$SYW/.claude/s" c; sy_is "$SYW/.mcp.json" m; sy_is "$SYW/sub/.claude/s" deep
sy_t 'private files landed' test ! -e "$SYW/.claude/new" -a ! -e "$SYW/.charles/x"
sy_ok in; sy_is "$SYC/.claude/s" evil; sy_is "$SYC/.mcp.json" evil; sy_is "$SYW/.claude/s" c
for sy_i in '.charles/' '.charles/ .claude/ .mcp.json' '.claude/new .charles/*'; do
  printf '%s\n' $sy_i > "$SYW/.gitignore"; printf '%s\n' "$sy_i" > "$SYC/work.txt"; mkdir -p "$SYW/.charles"; printf 'log\n' > "$SYW/.charles/log"
  sy_ok in; sy_ok out; sy_both work.txt "$sy_i"; sy_is "$SYW/.claude/s" c; sy_is "$SYW/.mcp.json" m; sy_t 'private files landed' test ! -e "$SYW/.claude/new" -a ! -e "$SYW/.charles/x"
done
sy_done "sync: .charles, .claude and .mcp.json at the top never land, ignored by the repo or not"

sy_new recover
sy_ok recover; sy_is "$SYW/b.txt" b
sy_from="$(sy_git -C "$SYW" rev-parse 'HEAD^{tree}')"
printf 'B\n' > "$SYW/b.txt"; sy_line "$SYW" 1 one; printf 'n\n' > "$SYW/n"; rm "$SYW/.gitignore"; mkdir "$SYW/d"; printf 'd\n' > "$SYW/d/f"
sy_git -C "$SYW" add -A; sy_to="$(sy_git -C "$SYW" write-tree)"; sy_git -C "$SYW" reset -q --hard
sy_gd="$(sy_git -C "$SYW" rev-parse --absolute-git-dir)"
sy_cut() { sy_git -C "$SYW" update-ref refs/worktree/warcamp-from "$sy_from"; sy_git -C "$SYW" update-ref refs/worktree/warcamp-to "$sy_to"; printf '%s\n' "$1" > "$sy_gd/warcamp-landing"; }
sy_cut worktree; printf 'B\n' > "$SYW/b.txt"; printf 'n\n' > "$SYW/n"; : > "$SYW/a.txt"; printf 'mine\n' > "$SYW/untouched"
sy_ok recover
sy_is "$SYW/b.txt" B; sy_is "$SYW/a.txt" $'one\n2\n3\n4\n5\n6\n7\n8\n9'; sy_is "$SYW/n" n; sy_is "$SYW/d/f" d; sy_is "$SYW/untouched" mine
sy_t 'deletion not finished' test ! -e "$SYW/.gitignore"
sy_t 'before lacks the found state' [ "$(sy_git -C "$SYW" show refs/worktree/warcamp-before:untouched)" = mine ]
sy_t 'refs left' [ -z "$(sy_git -C "$SYW" for-each-ref refs/worktree/warcamp-from refs/worktree/warcamp-to)" ]
sy_cut copy; printf 'n\n' > "$SYC/n"; sy_ok in; sy_is "$SYC/b.txt" B; sy_is "$SYC/d/f" d
sy_done "sync: a landing cut short is finished by recover, in the worktree or the copy"
sy_git -C "$SYW" add -A; sy_git -C "$SYW" commit -qm landed; sy_ok in; sy_from="$(sy_git -C "$SYW" rev-parse 'HEAD^{tree}')"
printf 'late\n' > "$SYW/b.txt"; sy_git -C "$SYW" add -A; sy_to="$(sy_git -C "$SYW" write-tree)"; sy_git -C "$SYW" reset -q --hard
sy_git -C "$SYW" checkout -q -b elsewhere; sy_cut worktree
for sy_v in out in recover; do sy_no "$sy_v" 'switch back'; sy_is "$SYW/b.txt" B; done
sy_git -C "$SYW" checkout -q feat; sy_ok recover; sy_is "$SYW/b.txt" late
sy_done "sync: a landing cut short never finishes on another branch"

sy_new signal; sy_ok in; mkdir "$SY/bin"
printf '#!/usr/bin/env bash\ncase " $* " in *" read-tree -m -u "*) : > "%s"; sleep 1 ;; esac\nexec "%s" "$@"\n' "$SY/landing" "$(command -v git)" > "$SY/bin/git"; chmod +x "$SY/bin/git"
for sy_s in TERM INT HUP; do
  printf '%s\n' "$sy_s" > "$SYC/b.txt"; rm -f "$SY/landing"
  PATH="$SY/bin:$PATH" setsid -w bash -c 'printf "%s\n" $$ > "$1"; exec bash "$2" out "$3" "$4"' _ "$SY/pid" "$SY_SH" "$SYW" "$SYC" > "$SY/out" 2>&1 &
  for _ in {1..200}; do [ -e "$SY/landing" ] && break; sleep 0.05; done
  kill "-$sy_s" -- "-$(cat "$SY/pid")"; wait $!; sy_rc=$?
  sy_t "$sy_s cut the landing (rc=$sy_rc $(cat "$SY/out"))" [ "$sy_rc" -eq 0 ]; sy_both b.txt "$sy_s"
done
sy_done "sync: TERM, INT and HUP to the process group do not cut a landing"

sy_new late; sy_ok in; mkdir "$SY/bin"; printf 's\n' > "$SYC/b.txt"
printf '#!/usr/bin/env bash\ncase " $* " in *" read-tree -n -m -u "*) printf "late\\n" > "%s" ;; esac\nexec "%s" "$@"\n' "$SYW/b.txt" "$(command -v git)" > "$SY/bin/git"; chmod +x "$SY/bin/git"
PATH="$SY/bin:$PATH" sy_no out 'git would not write'; sy_is "$SYW/b.txt" late; sy_is "$SYC/b.txt" s
sy_t 'landing record left' [ -z "$(sy_git -C "$SYW" for-each-ref refs/worktree/warcamp-from refs/worktree/warcamp-to)" ]
printf 'b\n' > "$SYW/b.txt"; sy_ok out; sy_both b.txt s
sy_done "sync: a file edited while the landing starts is not overwritten, and the work lands next time"

sy_new gc; sy_ok in; printf 's\n' > "$SYC/b.txt"; sy_ok out; sy_git -C "$SY/main" gc -q --prune=now
sy_line "$SYC" 1 later; sy_ok out; sy_is "$SYW/a.txt" $'later\n2\n3\n4\n5\n6\n7\n8\n9'; sy_both b.txt s
bash "$SY_SH" nope "$SYW" "$SYC" >/dev/null 2>&1; sy_t usage [ "$?" -eq 2 ]
bash "$SY_SH" out "$SYW" >/dev/null 2>&1; sy_t 'usage args' [ "$?" -eq 2 ]
sy_done "sync: out still works after gc --prune=now; bad usage exits 2"

# --- [cards: queue shipyard-next] one card per piece, the target block, WARCAMP_CARDS (cd_): made-up names, no network ---------
cd_card() { ho_w card "$@"; }
cd_dir() { echo "$1/.state/proj"; }  # a home's machine folder, by the rule and not by the code
cd_block='{"aim":"200 files/s","must":["a"],"settle_for":"50 files/s","target":"500 files/s, 20 today","must_not_break":"order é \"q\"","proof":"count the files","floor":"one disk read"}'
cd_five="settle_for, target, must_not_break, proof, floor"

# R5, R6: the switch
ho_new; ho_add "$(ho_piece one app/one '{"aim":"200 files/s","must":["a"]}')"
ho_has "cards off: a bigger piece without answers is queued and starts" "QUEUED proj: one" "STARTED proj/one"
ho_plain="$(cat "$HO/bin/msg")"; [[ "$ho_plain" != *"Aim this high"* ]]; ho_t "cards off: and its message has no target block" $?
ho_new; ho_before="$(ho_snap)"; ho_bad=""
for cd_k in ${cd_five//,/}; do
  for cd_v in null '""' '"a\nb"' 5; do
    ho_out="$(ho_piece one app/one "$cd_block" | jq -c --arg k "$cd_k" --argjson v "$cd_v" '[. + {($k):$v} | with_entries(select(.value != null))]' | WARCAMP_CARDS=on ho_w queue "$ho_p" --file -)"
    [ "$ho_out" = "REFUSED: one: missing answers: $cd_k. A piece whose aim is not small gives each in one line" ] || ho_bad="$ho_bad $cd_k=$cd_v:$ho_out"
  done
done
ho_out="$(ho_piece one app/one '{"aim":"200 files/s","must":["a"]}' | jq -c '[.]' | WARCAMP_CARDS=1 ho_w queue "$ho_p" --file -)"; [[ "$ho_out" == "REFUSED: one: missing answers: $cd_five. "* ]] || ho_bad="$ho_bad all:$ho_out"
ho_out="$ho_bad"; [ -z "$ho_bad" ] && [ "$(ho_snap)" = "$ho_before" ]; ho_t "cards on: each missing or unusable answer is refused by name, and nothing is written" $?
ho_out="$(jq -sc . <<<"$(ho_piece one app/one)" | WARCAMP_CARDS=on ho_queue "$ho_p" --file -)"; ho_has "cards on: a small piece needs none" "STARTED proj/one"
! grep -q 'Aim this high' "$HO/bin/msg" && [[ "$(cd_card one "$ho_p")" != *"missing answers"* ]]; ho_t "cards: a small piece has no target block and misses nothing" $?
ho_new; ho_out="$(jq -sc . <<<"$(ho_piece one app/one "$cd_block")" | WARCAMP_CARDS=on ho_queue "$ho_p" --file -)"; ho_has "cards on: a bigger piece with all five is queued" "STARTED proj/one"
[[ "$(cat "$HO/bin/msg")" == *$'Aim this high, never wider: no extra features, no more spend.\nsettle_for: 50 files/s\ntarget: 500 files/s, 20 today\nmust_not_break: order é "q"\nproof: count the files\nfloor: one disk read\nEnd your report with the number you reached and, if it is short of the target, which stopped you: unclear goal, missing check or real limit.\n'* ]]
ho_t "cards: the sailor's message shows the five answers and asks for the number and the reason" $?
[[ "$(cat "$HO/bin/msg")" == *$'no new scope.\n'* && "$(cat "$HO/bin/msg")" != *"Report the number you reached"* ]]; ho_t "cards: with a target block the number and the reason are asked once" $?
ho_before="$(ho_snap)"; ho_out="$(ho_piece two app/two '{"order":["x"]}' | jq -c '[.]' | ho_w queue "$ho_p" --file -)"
[ "$ho_out" = "REFUSED: two: order must be text" ] && [ "$(ho_snap)" = "$ho_before" ]; ho_t "queue refuses an order that is not text" $?

# R8, R5: a list from before cards, and the one line of next
ho_new; echo "$ho_p" > "$ho_wh/proj/path"
jq -nc '{event:"piece",at:"t",id:("one","two"),goal:"do it",aim:"9 files",files:["app/one"],prove:["true"],sailor:"ann",captain:"agent:j5:a2a:cap-1"}' > "$ho_q"
for cd_v in "" on; do
  ho_out="$(WARCAMP_CARDS=$cd_v ho_w next "$ho_p")"; [ "$(grep -c '^targets missing: ' <<<"$ho_out")" = 1 ] && grep -qxF "targets missing: one ($cd_five); two ($cd_five)" <<<"$ho_out" && [[ "$ho_out" != *REFUSED* ]]
  ho_t "cards ${cd_v:-off}: next names an old list's missing answers in one line" $?
  ho_out="$(WARCAMP_CARDS=$cd_v ho_w handout)"; [[ "$ho_out" == *"one"* && "$ho_out" != *REFUSED* ]]; ho_t "cards ${cd_v:-off}: and its pieces keep moving" $?
  ho_wait
done
ho_out="$(cd_card two "$ho_p")"; ho_has "cards: a piece waiting for another has a card that says so" "stage: queued, waiting: shares app/one with one" "next: nothing to run: the hand-out starts it when it can (shipyard handout)"

# R1, R2, R7: what a fresh card holds
ho_new; ho_add "$(ho_piece one app/one | jq -c '. + {order:"make it\nfast \u001b[31m"}')"
ho_out="$(cd_card one "$ho_p")"; ho_has "card: goal, order, files, proof commands, sailor and next step" "piece proj/one  (as of 2" "goal: do one" "ordered with: make it fast  [31m" "files: app/one" $'proof commands:\n  - true' "sailor: ann" "stage: started, no result yet" "next: wait for ann: call t3_thread_wait on its thread" "open findings: none"
[[ "$ho_out" != *$'\e'* ]]; ho_t "card: no escape reaches the terminal" $?
[ "$(jq -r .id "$(cd_dir "$ho_wh")/.cards/one.json")" = one ]; ho_t "card: queueing writes it to disk" $?
ho_out="$(ho_w queue "$ho_p" --drop one)"; ho_wait; ho_out="$(cd_card one "$ho_p")"; ho_has "card: a dropped piece says so" "stage: dropped" "holds it: nobody"
rm -r "$(cd_dir "$ho_wh")/.cards"; ho_out="$(cd_card one "$ho_p")"; ho_has "card: one queued before cards is made when asked for" "stage: dropped"
ho_out="$(cd_card nope "$ho_p")"; [ $? -eq 1 ] && [[ "$ho_out" == "REFUSED: nope is not on the list"* ]]; ho_t "card: an unknown id is refused" $?
ho_out="$(cd_card one "$HO")"; [ $? -eq 1 ] && [[ "$ho_out" == "REFUSED: "* ]]; ho_t "card: outside a repository is refused" $?
sl_git init -q -b main "$HO/other dir/proj"; sl_git -C "$HO/other dir/proj" commit -q --allow-empty -m x; ho_out="$(cd_card one "$HO/other dir/proj")"; [ $? -eq 1 ] && [[ "$ho_out" == "REFUSED: "* ]]; ho_t "card: another repo of the same name gets nothing" $?
rm -rf "$HO/other dir"

# R3: damaged, half written, two writers
cd_f="$(cd_dir "$ho_wh")/.cards/one.json"
for cd_v in '{"id":"one","goal":' '[]' '{"id":"one-more"}' ''; do
  printf '%s' "$cd_v" > "$cd_f"; ho_out="$(cd_card one "$ho_p")"; cd_rc=$?; ho_n="$(ho_w next "$ho_p")"; ho_w handout >/dev/null; ho_wait
  [ "$cd_rc" -eq 1 ] && [[ "$ho_out" == "FAILED: cannot read card one: "* && "$ho_n" == *"cannot read card one: "*"left as it is"* ]] && [ "$(cat "$cd_f")" = "$cd_v" ]
  ho_t "card: a damaged one '$cd_v' is reported and left as it is" $?
done
rm "$cd_f"; echo '{"id":"on' > "$(cd_dir "$ho_wh")/.cards/.tmp-left"; ho_out="$(cd_card one "$ho_p")"; ho_has "card: a leftover half-written file does not count" "goal: do one"
ho_new; ho_add "$(ho_piece one app/one)"; mkdir -p "$HO/f a" "$HO/f b"
for cd_v in a b; do printf '%s\0' "state $cd_v $(printf '%0100000d' 0)" "step $cd_v" /w s/ann-one h "" "" ann > "$HO/f $cd_v/card.1"; done
# a reader that keeps looking while the writers run, for at most 60 s
rm -f "$HO/reader.stop"
python3 -I - "$(cd_dir "$ho_wh")/.cards/one.json" "$HO/reader" <<'EOF2' &
import json, os, sys, time
card, mark, bad = sys.argv[1], sys.argv[2], 0
end = time.time() + 60
while not os.path.exists(mark + ".stop") and time.time() < end:
    try:
        bad += json.load(open(card))["id"] != "one"
    except FileNotFoundError:
        pass
    except (ValueError, KeyError):
        bad += 1
open(mark, "w").write(str(bad))
EOF2
cd_r=$!
for i in $(seq 8); do
  cd_w=""; for cd_v in a b; do WARCAMP_HOME="$ho_wh" python3 -I "${WCS%/*}/warcamp-card.py" refresh "$ho_p" --facts "$HO/f $cd_v" & cd_w="$cd_w $!"; done
  wait $cd_w
done
: > "$HO/reader.stop"; wait "$cd_r"; cd_bad="$(cat "$HO/reader")"; [ "$cd_bad" != 0 ] || cd_bad=""
ho_out="$cd_bad $(jq -r '.stage[:7] + "|" + .next' "$(cd_dir "$ho_wh")/.cards/one.json")"; [ -z "$cd_bad" ] && [[ "$ho_out" =~ "state a|step a" || "$ho_out" =~ "state b|step b" ]]; ho_t "card: two writers at once leave one whole card" $?

# the aim: from the card alone, the next step in each state, as `next` works it out
cd_new() { # wn_new's piece, queued as `parser`
  wn_new "cd-$1"; echo "$W/proj" > "$W/wh/proj/path"
  jq -nc '({event:"piece",id:"parser",goal:"read every row",aim:"small",files:["src/"],prove:["true"],sailor:"rex",captain:"cap"},
    {event:"start",id:"parser",sailor:"rex",branch:"feat",at:"2026-01-01T00:00:00Z"},{event:"seated",id:"parser"})' > "$W/wh/proj/queue.jsonl"
}
cd_has() { # cd_has LABEL NEXT-TEXT CARD-TEXT...: the card's next step is next's own, and holds NEXT-TEXT
  local label="$1" step="$2" t rc=0 said card; shift 2
  wn_next; said="$(sed -n '/^next: /,$p' <<<"$wc_out" | sed '/^targets missing: /,$d')"
  card="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/wt" 2>&1)"
  [[ -n "$said" && "$(sed -n '/^next: /,$p' <<<"$card")" == "$said" && "$said" == *"$step"* ]] || rc=1
  for t in "$@"; do [[ "$card" == *"$t"* ]] || rc=1; done
  wc_out="$card"; wc_t "card names the next step: $label" "$rc"
}
cd_new working; wn_start "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cd_has "1 sailor working" "wait for rex" "stage: soldier working" "holds it: rex" "commit: $(wc_head)"
cd_new dirty; echo x > "$W/wt/new.txt"; cd_has "2 uncommitted work" "git -C $W/wt add -A" "stage: uncommitted work" "holds it: captain (cap)"
cd_new noreview; wn_drop '/"lane":"review"/d'; cd_has "3 never reviewed, the whole prompt" "charles-base: origin/main" "stage: never reviewed"
cd_new running; wc_add start review rv2 r1 "{ts:\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"; cd_has "4 review running" "wait for the reviewer" "holds it: the reviewer"
cd_new open; sed -i 's/1 proven, 0 dropped; open: 0/1 proven, 0 dropped; open: 1/; s/^## Open items/&\n- [x] **DEFERRED** — no cache — resolved: one reader only/' "$W/proj/.charles/runs/r1/RUN.md"
jq -nc '{kind:"review",run:"rv1",flow_run_id:"r1",findings:[{severity:"Required",title:"empty row é",file:"src/a b.txt",line:3},{severity:"Nit",title:"spacing",file:"x",line:1}]}' > "$W/proj/.charles/records.jsonl"
cd_has "5 findings open" "send every proven finding to rex" $'open findings:\n  - Required: empty row é (src/a b.txt:3)\ndecided:\n  - review 1: 1 proven, 0 dropped; open: 1\n  - [x] DEFERRED — no cache — resolved: one reader only'
[[ "$wc_out" != *spacing* ]]; wc_t "card: a nit is not an open finding" $?
cd_new unrec; wc_add start review rv2 r1; wc_add end review rv2 r1 '{rc:0}'
jq -nc '{kind:"review",run:("rv1","rv2"),flow_run_id:"r1",findings:[{severity:"Critical",title:"lost row",file:"src/a",line:null}]}' > "$W/proj/.charles/records.jsonl"
cd_has "6 a review not recorded" "review \"0 proven, 0 dropped; open: 0\"" "Critical: lost row (src/a:None)"
cd_new unpushed; cd_has "7 reviewed, not pushed" "shipyard push $W/wt" "open findings: none" "stage: reviewed and not pushed"
cd_new green; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; cd_has "8 checks passed" "scripts/ship.sh $W/proj 7" "stage: pull request #7 open, checks passed"
cd_new merged; wn_pr MERGED "$(wc_head)"; cd_has "9 merged, run open" "run-state.sh close $W/wt" "stage: merged (#7), run still open"
printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wn_next; wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/wt" 2>&1)"
[[ "$wc_out" == *"stage: done"*"next: nothing: this piece is done" ]]; wc_t "card names the next step: 10 done" $?
cd_new kept; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED FAILURE)]"; wn_next; ho_w_out="$(env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/wt")"
wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/wt" 2>&1)"; [[ "$wc_out" == *"stage: pull request #7 open, checks failed (build)"* ]]; wc_t "card: a pass without next's facts keeps the stage next found" $?

# review 1: what is open, one time for one state, and what the card script may print
cd_pass() { env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/wt" "$@"; }
cd_show() { wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/wt" 2>&1)"; }
cd_review() { # cd_review OPEN-COUNT TITLE...: records review $cd_n of run r1 as `open: OPEN-COUNT`, with these Required findings
  local open="$1"; shift; cd_n=$((cd_n+1))
  sed -i "s/^## Open items/- [00:3${cd_n}Z] review\n  \`\`\`\n  0 proven, 0 dropped; open: $open\n  \`\`\`\n\n&/" "$W/proj/.charles/runs/r1/RUN.md"
  jq -nc --arg r "rv$cd_n" '{kind:"review",run:$r,flow_run_id:"r1",findings:[$ARGS.positional[]|{severity:"Required",title:.,file:"a",line:1}]}' --args "$@" >> "$W/proj/.charles/records.jsonl"
}
cd_open() { sed -n '/^open findings/,/^decided/{/^  - /p}' <<<"$wc_out"; }
cd_found() { # cd_found LABEL WANTED: after next's pass the card's open findings are exactly these lines
  wn_next; cd_show; [ "$(cd_open)" = "$2" ]; wc_t "card: $1" $?
}
cd_new counts; cd_n=1; : > "$W/proj/.charles/records.jsonl"
jq -nc '{kind:"review",run:"rv1",flow_run_id:"r1",findings:[{severity:"Required",title:"lost row",file:"a",line:1}]}' >> "$W/proj/.charles/records.jsonl"
sed -i 's/open: 0/open: 1/' "$W/proj/.charles/runs/r1/RUN.md"
cd_review 1
cd_found "an open finding the last review did not restate still shows" $'  - 1 open; from an earlier review:\n  - Required: lost row (a:1)'
cd_review 1 "lost row" "no such fault"
cd_found "one of two refuted is said by count, not shown as both open" $'  - 1 open of these 2 reported\n  - Required: lost row (a:1)\n  - Required: no such fault (a:1)'
cd_review 3 "lost row"
cd_found "fewer listed than open is said" $'  - 3 open; the last list names only 1\n  - Required: lost row (a:1)'
cd_review 0; cd_found "nothing is open after open: 0" ""

cd_new time; sed -i 's/open: 0/open: 1/' "$W/proj/.charles/runs/r1/RUN.md"; wn_next; cd_f="$(cd_dir "$W/wh")/.cards/parser.json"
cd_was="$(jq -S . "$cd_f")"; sleep 1; sed -i 's/open: 1/open: 0/' "$W/proj/.charles/runs/r1/RUN.md"; cd_pass
wc_out="$(jq -S . "$cd_f")"; [ "$wc_out" = "$cd_was" ]; wc_t "card: a pass without next's facts keeps stage, findings, decisions and time together" $?
sed -i 's/open: 0/open: 1/' "$W/proj/.charles/runs/r1/RUN.md"; wn_next; cd_was="$(jq -r .updated "$cd_f")"; sleep 1; wn_next
wc_out="$cd_was $(jq -r .updated "$cd_f")"; [[ "$(jq -r .updated "$cd_f")" > "$cd_was" ]]; wc_t "card: next gives an unchanged card a new time" $?
jq -nc '{kind:"review",run:"rv1",flow_run_id:"r1",findings:[{severity:"Required",title:"lost row",file:"a",line:1}]}' > "$W/proj/.charles/records.jsonl"; wn_next
cp "$W/wh/proj/queue.jsonl" "$W/q"; cd_head="$(wc_head)"
echo '{"event":"drop","id":"parser"}' >> "$W/wh/proj/queue.jsonl"; cd_pass; cd_pass; cd_show
[[ "$wc_out" == *"stage: dropped"*"commit: $cd_head"*"Required: lost row"* ]]; wc_t "card: a dropped piece keeps its commit and open findings" $?
cp "$W/q" "$W/wh/proj/queue.jsonl"; sed -i 's/"lane":"implement",/"lane":"implement","branch":"feat",/' "$W/proj/.charles/dispatches.jsonl"; wn_next; sl_git -C "$W/proj" worktree remove --force "$W/wt"
for cd_v in 1 2; do env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/proj"; done
wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/proj" 2>&1)"
[[ "$wc_out" == *"stage: its worktree is gone"*"commit: $cd_head"*"Required: lost row"* ]]; wc_t "card: a gone worktree keeps its commit and open findings" $?

# review 2: merged stays merged; an older next does not write over a newer card
cd_gone() { # the worktree goes, then two passes of the hand-out
  sed -i 's/"lane":"implement",/"lane":"implement","branch":"feat",/' "$W/proj/.charles/dispatches.jsonl"
  sl_git -C "$W/proj" worktree remove --force "$W/wt"; local i
  for i in 1 2; do env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/proj"; done
  wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/proj" 2>&1)"
}
cd_new done-gone; wn_pr MERGED "$(wc_head)"; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wn_next
cd_f="$(cd_dir "$W/wh")/.cards/parser.json"; [ "$(jq -r .stage "$cd_f")" = done ] && cd_gone
[[ "$wc_out" == *"stage: done: merged"*"next: nothing: this piece is done" ]]; wc_t "card: done stays done once the worktree is gone" $?
cd_new open-gone; wn_pr MERGED "$(wc_head)"; wn_next; cd_f="$(cd_dir "$W/wh")/.cards/parser.json"; [[ "$(jq -r .stage "$cd_f")" == "merged (#7)"* ]] && cd_gone
[[ "$wc_out" == *"stage: done: merged"*"next: nothing: this piece is done" ]]; wc_t "card: merged with the run open stays merged once the worktree is gone" $?
cd_new done-unread; wn_pr MERGED "$(wc_head)"; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; wn_next; touch "$W/gh-fail"; wn_next
wc_out="$(env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/wt" 2>&1)"; [[ "$wc_out" == *"stage: done"* ]]; wc_t "card: a GitHub that cannot be read does not undo done" $?
cd_new unsure-gone; wn_next; cd_gone
[[ "$wc_out" == *"stage: its worktree is gone"*"next: first find out whether it merged (gh pr list --head feat --state all) or is still worked on"* ]]; wc_t "card: a gone worktree asks to check before a redo" $?
cd_new older; wn_next; cd_f="$(cd_dir "$W/wh")/.cards/parser.json"; cd_was="$(cat "$cd_f")"; mkdir "$W/old-facts"
printf '%s\0' "soldier working" "wait for rex" "$W/wt" feat h r1 "" rex > "$W/old-facts/card.1"; touch -d '2000-01-01' "$W/old-facts/card.1"
env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/wt" --facts "$W/old-facts"
wc_out="$(cat "$cd_f")"; [ "$wc_out" = "$cd_was" ]; wc_t "card: facts older than the card leave it" $?
touch "$W/old-facts/card.1"; sleep 1; env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/wt" --facts "$W/old-facts"
wc_out="$(cat "$cd_f")"; [ "$(jq -r .stage "$cd_f")" = "soldier working" ] && [ "$(jq -r .updated "$cd_f")" = "$(date -u -r "$W/old-facts/card.1" +%Y-%m-%dT%H:%M:%SZ)" ]; wc_t "card: newer facts are taken, dated when next read them" $?

ho_new; ho_add "$(ho_piece one app/one)"; rm -r "$(cd_dir "$ho_wh")/.cards"; : > "$(cd_dir "$ho_wh")/.cards"; cd_bad=""
for cd_v in "next $ho_p" "handout" "queue $ho_p --drop one"; do
  ho_out="$(env HOME="$HO/home" PATH="$HO/bin:$PATH" WARCAMP_HOME="$ho_wh" WARCAMP_C13_SETTINGS="$HO/settings.json" WARCAMP_J5="$HO/bin/j5" \
    WARCAMP_HANDOUT_LIMITS="1 100 20" T3CODE_THREAD_ID=cap-1 timeout 100 bash "$WCS" $cd_v 2>/dev/null)"; [[ "$ho_out" != *"cards not written"* && "$ho_out" != *"File exists"* ]] || cd_bad="$cd_bad stdout:$cd_v"
  ho_wait
done
for cd_v in "next $ho_p" "handout" "queue $ho_p --drop one"; do
  ho_out="$(ho_w $cd_v)"; [[ "$ho_out" == *"cards not written"* ]] || cd_bad="$cd_bad unsaid:$cd_v"
  ho_wait
done
ho_out="$cd_bad"; [ -z "$cd_bad" ]; ho_t "cards: a card script that fails says so on stderr, never on stdout" $?

# a card script that kills whoever runs it, and notes whether the hand-out lock was held
rm -rf "$HO/k"; cp -r "$WN_ROOT/scripts" "$HO/k"; cp -r "$WN_ROOT/.claude-plugin" "$WN_ROOT/rules" "$HO/" 
cat > "$HO/k/warcamp-card.py" <<'EOF2'
import fcntl, os, signal
seen = []
for name in (".handout.lock", ".handout.live"):
    fd = os.open(os.path.join(os.environ["WARCAMP_HOME"], name), os.O_RDWR | os.O_CREAT)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB); seen.append("free")
    except BlockingIOError:
        seen.append("held")
open(os.path.join(os.environ["WARCAMP_HOME"], "lock-seen"), "a").write(" ".join(seen) + "\n")
os.kill(os.getppid(), signal.SIGKILL)
EOF2
ho_new; cd_w="$WCS"; WCS="$HO/k/warcamp.sh"; ho_out="$(ho_piece one app/one | jq -c '[.]' | ho_w queue "$ho_p" --file -)"; ho_wait; WCS="$cd_w"
[ "$(ho_chats)" -eq 1 ]; ho_t "cards: queue killed while writing cards still starts the piece" $?
rm -f "$ho_wh/lock-seen"; WCS="$HO/k/warcamp.sh"; ho_w handout >/dev/null; WCS="$cd_w"
ho_out="$(cat "$ho_wh/lock-seen")"; [ "$ho_out" = "free free" ]; ho_t "cards: a pass writes them without either hand-out lock" $?

# R10: this machine's folder; a card left in the synced one by 3.39.0 is read once and never written
cd_old() { # cd_old STAGE [BRANCH]: the piece's worktree is gone, only an old card says STAGE
  cd_new "old-$((cd_k+=1))"; sed -i 's/"lane":"implement",/"lane":"implement","branch":"feat",/' "$W/proj/.charles/dispatches.jsonl"
  sl_git -C "$W/proj" worktree remove --force "$W/wt"; mkdir -p "$W/wh/proj/.cards"; cd_was="$W/wh/proj/.cards/parser.json"
  jq -nc --arg s "$1" '{id:"parser",branch:"feat",stage:$s,next:"nothing: this piece is done",commit:"abc123",run:"r1",source:"next",updated:"2999-01-01T00:00:00Z"}' > "$cd_was"
}
cd_k=0
cd_says() { # cd_says LABEL JQ: after a pass, the card of this machine is this
  cd_pass2; wc_out="$(cat "$(cd_dir "$W/wh")/.cards/parser.json" 2>&1)"; jq -e "$2" <<<"$wc_out" >/dev/null 2>&1; wc_t "card: $1" $?
}
cd_pass2() { env WARCAMP_HOME="$W/wh" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/proj" >"$W/cd.said" 2>&1; }
cd_old_snap() { find "$W/wh/proj/.cards" -printf '%y %p %s %T@\n' | sort; find "$W/wh/proj/.cards" -type f -exec sha256sum {} + | sort; }
cd_old done; cd_says "a finished piece with only an old card stays finished, with its commit and run" '.stage == "done: merged" and .commit == "abc123" and .run == "r1"'
jq -c '.commit = "fff999"' "$cd_was" > "$W/q"; cp "$W/q" "$cd_was"; cd_says "a new card wins over the old one" '.commit == "abc123"'
cd_old done; echo '{"event":"drop","id":"parser"}' >> "$W/wh/proj/queue.jsonl"; cd_says "a dropped piece keeps the old card's commit and run" '.stage == "dropped" and .commit == "abc123" and .run == "r1"'
cd_new old-later; mkdir -p "$W/wh/proj/.cards"; jq -nc '{id:"parser",branch:"feat",stage:"done",next:"x",source:"next",updated:"2999-01-01T00:00:00Z"}' > "$W/wh/proj/.cards/parser.json"; wn_next
wc_out="$(cat "$(cd_dir "$W/wh")/.cards/parser.json" 2>&1)"; jq -e '.stage == "reviewed and not pushed"' <<<"$wc_out" >/dev/null 2>&1; wc_t "card: an old card dated later does not stop next writing the new one" $?
cd_old done; echo '{"id":' > "$cd_was"; cd_says "a damaged old card counts as none" '.stage == "its worktree is gone"'
[[ "$(cat "$W/cd.said")" != *"cannot read"* ]]; wc_t "card: and is not reported as a damaged card" $?
cd_old done; jq -c '.commit = 5' "$cd_was" > "$W/q"; cp "$W/q" "$cd_was"; cd_says "an old card with a wrong kind of value counts as none" '.stage == "its worktree is gone"'
cd_old done; cd_pass2; cp "$(cd_dir "$W/wh")/.cards/parser.json" "$cd_was"; rm "$(cd_dir "$W/wh")/.cards/parser.json"; cd_says "an old card equal to the new one is still written here" '.commit == "abc123"'
if [ "$(id -u)" -eq 0 ]; then echo "  SKIP  card: an unreadable old card: root reads it anyway"
else cd_old done; chmod 000 "$cd_was"; cd_says "an unreadable old card counts as none" '.stage == "its worktree is gone"'; chmod 600 "$cd_was"
fi
cd_old done; mv "$cd_was" "$W/wh/proj/.cards/parser.conflict-box-1.json"; cd_says "a sync copy of an old card is not read" '.stage == "its worktree is gone"'
cd_old done; cd_before="$(cd_old_snap)"; wn_next "$W/proj"; env WARCAMP_HOME="$W/wh" bash "$WCS" card parser "$W/proj" >/dev/null 2>&1
[ "$(cd_old_snap)" = "$cd_before" ] && [ -f "$(cd_dir "$W/wh")/.cards/parser.json" ] && [ -f "$(cd_dir "$W/wh")/mover.jsonl" ]; wc_t "card: after next the old folder is byte for byte the same" $?
cd_new own-home; mkdir "$W/home"; cd_h="$HOME"; export HOME="$W/home"; wn_next; export HOME="$cd_h"
[ ! -e "$W/home/.local/state/warcamp" ] && [ -f "$(cd_dir "$W/wh")/.cards/parser.json" ] && [ ! -e "$W/wh/proj/.cards" ]; wc_t "card: with its own WARCAMP_HOME the real folder is not touched" $?
cp -r "$W/wh" "$W/home/.warcamp"; rm -rf "$W/home/.warcamp/.state"
for cd_v in "" "$W/home/.warcamp"; do
  env HOME="$W/home" WARCAMP_HOME="$cd_v" python3 -I "$WN_ROOT/scripts/warcamp-card.py" refresh "$W/wt"
  [ -f "$W/home/.local/state/warcamp/proj/.cards/parser.json" ] && [ ! -e "$W/home/.warcamp/proj/.cards" ] && [ ! -e "$W/home/.warcamp/.state" ]; wc_t "card: the usual home (WARCAMP_HOME='${cd_v##*/}') puts cards in this machine's state folder" $?
done

# --- [mover: cards] the next steps written down and never done (mv_): made-up names, no network ---------
mv_line() { jq -sc --arg i "${1:-parser}" 'map(select(.id == $i)) | last' "$(cd_dir "$W/wh")/mover.jsonl" 2>/dev/null; }
mv_n() { wc -l < "$(cd_dir "$W/wh")/mover.jsonl"; }
mv_is() { # mv_is LABEL JQ: after next's pass, the last line of the card is this
  wn_next; wc_out="$(mv_line)"; jq -e "$2" <<<"$wc_out" >/dev/null 2>&1; wc_t "mover: $1" $?
}
mv_step() { mv_is "$1" ".kind == \"step\" and .act == \"$2\" and ((.filled // .command) | contains(\"$3\"))"; }
mv_ask() { mv_is "$1" ".kind == \"captain\" and .judged and ((.question + \" \" + (.lines | join(\" \"))) | contains(\"$2\"))"; }
mv_facts() { jq -j --arg w "$W/wt" --arg h "$(wc_head)" '[.stage, .next, $w, "feat", $h, .run, "", "rex"] | map(. + "\u0000") | add' "$(cd_dir "$W/wh")/.cards/parser.json" > "$W/facts/card.1"; }
mv_py() { env WARCAMP_HOME="$W/wh" PATH="$W/bin:$PATH" python3 -I "$WN_ROOT/scripts/warcamp-mover.py" "$@" 2>&1; }

# R1, R3, R8: each stage `next` names
cd_new mv-working; wn_start "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; mv_step "a working sailor is waited for, in next's own words" wait "wait for rex: call t3_thread_wait on its thread"
[ "next: $(jq -r .command <<<"$wc_out")" = "$(wn_next; grep '^next: ' <<<"$wc_out")" ]; wc_t "mover: the command is next's line itself" $?
wc_out="$(mv_line)"; jq -e --arg h "$(wc_head)" '.id == "parser" and .stage == "soldier working" and .commit == $h and (.time | test("^2.*Z$"))' <<<"$wc_out" >/dev/null; wc_t "mover: card id, stage, commit and time" $?
[ "$(mv_n)" = 1 ]; wc_t "mover: the same state seen twice is one line" $?
cd_new mv-dirty; echo x > "$W/wt/src/new é.txt"; mv_step "uncommitted work inside the piece is committed" commit "git -C $W/wt add -A"
echo x > "$W/wt/stray.txt"; mv_ask "a changed file outside the piece" "stray.txt"
cd_new mv-noreview; wn_drop '/"lane":"review"/d'; mv_step "never reviewed" review "charles-base: origin/main"
rm -r "$W/proj/.charles/runs/r1"; mv_ask "a review that needs a plan written" "blank only you can fill"
cd_new mv-late; wn_seen; wc_commit src/late.txt; mv_step "a commit moved after the review" review "cstack:claude-reviewer"
jq -e --arg h "$(wc_head)" '.commit == $h and (.stage | contains("changed after the last review"))' <<<"$(mv_line)" >/dev/null; wc_t "mover: and the line names the new commit" $?
cd_new mv-running; wc_add start review rv2 r1 "{ts:\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"; mv_step "a running review" wait "wait for the reviewer"
cd_new mv-open; sed -i 's/open: 0/open: 2/' "$W/proj/.charles/runs/r1/RUN.md"; mv_step "open findings go to the sailor" send "send every proven finding to rex"
sed -i 's/0 dropped; open: 2/1 dropped; open: 2/' "$W/proj/.charles/runs/r1/RUN.md"; mv_ask "a dropped finding is a dispute" "dropped"
cd_new mv-rework; sed -i 's/open: 0/open: 1/' "$W/proj/.charles/runs/r1/RUN.md"; wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; mv_ask "the sailor answered open findings" "dispute"
cd_new mv-after; wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; mv_step "sailor work after a clean review" review "cstack:claude-reviewer"
cd_new mv-third; wn_third; mv_ask "the third round" "stop patching"
cd_new mv-unrec; wc_add start review rv2 r1; wc_add end review rv2 r1 '{rc:0}'; mv_ask "a review not recorded, its list not kept" "proven"
jq -nc '{kind:"review",run:("rv1","rv2"),flow_run_id:"r1",findings:[{severity:"Required",title:"empty row",file:"src/a",line:3}]}' > "$W/proj/.charles/records.jsonl"
mv_is "its findings are to be sent on, beside next's own line" '.kind == "captain" and (.filled | contains("every Critical and Required finding of run r1"))'
[ "next: $(jq -r .command <<<"$wc_out")" = "$(wn_next; grep '^next: ' <<<"$wc_out")" ]; wc_t "mover: unrecorded review, the command is the line of next" $?
wc_add end implement im2 r1 '{soldier:"rex",rc:0}'; mv_ask "the sailor answered an unrecorded review" "dispute"
cd_new mv-unpushed; mv_step "reviewed, not pushed" push "shipyard push $W/wt --title 'read every row' --body-file"
jq -e --arg h "$(wc_head)" '. as $l | all("id", "branch", "dir", "run", "head", "kind", "act", "command", "filled", "time"; . as $k | $l | has($k)) and .head == $h' <<<"$(mv_line)" >/dev/null; wc_t "mover: the line keeps the fields a later count needs" $?
bash -n <<<"$(jq -r .filled <<<"$wc_out")"; wc_t "mover: the push command is whole shell" $?
cd_new mv-pending; wn_pr OPEN "$(wc_head)" "[$(wn_check build IN_PROGRESS)]"; mv_ask "checks running: the merge is the captain's" "is a revert enough to undo this?"
mv_is "and its ship.sh line leaves the reason open" '.lines | any(contains("ship.sh") and contains("--commander \"<why a revert puts everything back>\""))'
cd_new mv-red; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED FAILURE)]"; mv_ask "a red test" "checks failed (build)"
cd_new mv-green; wn_pr OPEN "$(wc_head)" "[$(wn_check build COMPLETED SUCCESS)]"; mv_ask "checks passed: the merge is the captain's" "is a revert enough to undo this?"
cd_new mv-nochecks; wn_pr OPEN "$(wc_head)"; mv_step "no checks yet" wait "shipyard next"
cd_new mv-merged; wn_pr MERGED "$(wc_head)"; mv_ask "merged, run open" "by hand before the run is closed"
printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; mv_step "done: nothing to do" none "this piece is done"
cd_new mv-stopped; wn_start 2026-01-01T00:09:00Z; mv_ask "a stopped sailor" "soldier stopped"
cd_new mv-nothing; sl_git -C "$W/wt" reset -q --hard origin/main; sed -i '/"lane":"review"/d' "$W/proj/.charles/dispatches.jsonl"; mv_ask "no commits" "no commits beyond"
cd_new mv-gh; : > "$W/gh-fail"; mv_is "what next cannot read is not judged" '.kind == "captain" and (.judged | not) and (.command // "") != ""'
rm "$W/gh-fail"

cd_new mv-long; sed -i 's/open: 0/open: 1/' "$W/proj/.charles/runs/r1/RUN.md"; wc_add end implement im2 r1 '{soldier:"rex",rc:0}'
jq -nc '{kind:"review",run:"rv1",flow_run_id:"r1",findings:[range(20) | {severity:"Required",title:("row \(.)" + (if . == 0 then " " + "x" * 2100 else "" end)),file:"src/a",line:1}]}' > "$W/proj/.charles/records.jsonl"
mv_is "a cut list and a cut line say so" '(.lines | length) == 13 and (.lines[-1] | contains("more lines: shipyard card parser")) and any(.lines[]; endswith("(cut: shipyard card parser)"))'
cd_new mv-two; : > "$W/gh-fail"; wn_next; rm "$W/gh-fail" "$(cd_dir "$W/wh")/mover.jsonl"; mkdir "$W/none"
exec {mv_fd}< "$(cd_dir "$W/wh")"; flock "$mv_fd"   # another writer holds the log
mv_py log "$W/proj" --facts "$W/none" {mv_fd}<&- >/dev/null & mv_p=$!
sleep 1; [ ! -e "$(cd_dir "$W/wh")/mover.jsonl" ] && kill -0 "$mv_p"; wc_t "mover: a second writer waits its turn" $?
flock -u "$mv_fd"; exec {mv_fd}<&-; wait "$mv_p"; [ "$(mv_n)" = 1 ]; wc_t "mover: and then writes its line" $?

cd_new mv-broken; mkdir -p "$(cd_dir "$W/wh")/mover.jsonl"; wn_has "a log that cannot be written is said, and next goes on" "next: shipyard push" "next steps not logged" "FAILED: "

# fix round 1: one check for each of these, at every stage
cd_new mv-gone-file; rm "$W/wt/src/api.txt"; mv_ask "an uncommitted deletion is the captain's" "about deleting"
cd_new mv-loose-name; echo x > "$W/wt/src/password.txt"; mv_ask "an uncommitted file name is read too" "about sign-in"
cd_new mv-past; wc_add start review rv2 r1 "{ts:\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"; wn_seen; wc_commit src/mailer.txt; mv_ask "a commit past the reviewed one is read too" "about messages to people"
cd_new mv-drop-moved; wn_seen; sed -i "s/0 dropped; open: 0/1 dropped; open: 0/" "$W/proj/.charles/runs/r1/RUN.md"; wc_commit src/late.txt; mv_ask "a dropped finding and a moved commit" "dispute"
cd_new mv-drop-push; sed -i "s/0 dropped; open: 0/1 dropped; open: 0/" "$W/proj/.charles/runs/r1/RUN.md"; mv_ask "a dropped finding before the push" "dispute"
cd_new mv-drop-unrec; sed -i "s/0 dropped; open: 0/1 dropped; open: 0/" "$W/proj/.charles/runs/r1/RUN.md"; wc_add start review rv2 r1; wc_add end review rv2 r1 '{rc:0}'; mv_ask "a dropped finding and an unrecorded review" "dispute"
mv_out="$(python3 -I -B - "$WN_ROOT/scripts/warcamp-mover.py" <<'EOF2'
import importlib.util as u, sys
s = u.spec_from_file_location("m", sys.argv[1]); m = u.module_from_spec(s); s.loader.exec_module(m)
print("".join("[%s]" % w for w in ("add OAuth2 callback", "emailing every member", "mail the buyer", "purchase the domain", "move rows to sqlite") if not m.about([w])), end="")
for stage in ("soldier working", "review running", "findings open"):
    r = m.judge({"stage": stage, "next": "send every proven finding to <who>"}, "")
    if r["kind"] != "captain":
        print("[blank: %s]" % stage, end="")
EOF2
)"; wc_out="$mv_out"; [ -z "$mv_out" ]; wc_t "mover: word stems, and no step with a blank at any stage" $?
if [ "$(id -u)" -eq 0 ]; then echo "  SKIP  mover: a card that was not refreshed: root writes it anyway"
else cd_new mv-stale; wn_seen; wn_next; wc_commit src/late.txt; chmod 555 "$(cd_dir "$W/wh")/.cards"; wn_next; chmod 755 "$(cd_dir "$W/wh")/.cards"; wc_out="$(mv_line)"; jq -e '.kind == "captain" and (.judged | not)' <<<"$wc_out" >/dev/null; wc_t "mover: a card that was not refreshed is not judged" $?
fi
cd_new mv-locked; echo x > "$W/wt/src/new.txt"; wn_next; mkdir "$W/facts"; mv_facts
jq -nc '({event:"piece",id:"other",goal:"count",aim:"small",files:["src/"],prove:["true"],sailor:"rex",captain:"cap"})' >> "$W/wh/proj/queue.jsonl"
mkdir "$(cd_dir "$W/wh")/.cards/other.json"; rm "$(cd_dir "$W/wh")/mover.jsonl"; : > "$(cd_dir "$W/wh")/.tmp-mover-left"; : > "$(cd_dir "$W/wh")/.tmp-other"
printf '#!/bin/sh\necho "$*" >> "%s/git.log"\nexec "%s" "$@"\n' "$W" "$(command -v git)" > "$W/bin/git"; chmod +x "$W/bin/git"
exec {mv_fd}< "$(cd_dir "$W/wh")"; flock "$mv_fd"
mv_py log "$W/proj" --facts "$W/facts" {mv_fd}<&- >/dev/null & mv_p=$!
for i in $(seq 100); do grep -q x01 "$W/git.log" 2>/dev/null && break; sleep 0.1; done
kill -0 "$mv_p" && grep -q x01 "$W/git.log"; wc_t "mover: git is read before the lock is taken" $?
flock -u "$mv_fd"; exec {mv_fd}<&-; wait "$mv_p"; rm "$W/bin/git"
wc_out="$(mv_line other)"; jq -e '.judged | not' <<<"$wc_out" >/dev/null && [ -n "$(mv_line parser)" ]; wc_t "mover: one card that cannot be read does not stop the others" $?
wc_out="$(ls -A "$(cd_dir "$W/wh")")"; [[ "$wc_out" != *.tmp-mover-* && "$wc_out" == *.tmp-other* ]]; wc_t "mover: its own leftovers are cleaned, nobody else's" $?

# the captain's own words in a goal are no blank to fill
cd_new mv-angle; jq -c 'if .event == "piece" then .goal = "read every <id>" | .must = ["keep <name>"] else . end' "$W/wh/proj/queue.jsonl" > "$W/q"; cp "$W/q" "$W/wh/proj/queue.jsonl"; mv_step "a goal with <id> in it still makes a whole push" push "--title 'read every <id>'"

# the stages that need no worktree, and the rest
mv_q() { jq -c "$1" "$W/wh/proj/queue.jsonl" > "$W/q"; cp "$W/q" "$W/wh/proj/queue.jsonl"; }
mv_ghost='if .event == "start" then .branch = "ghost" else . end'
cd_new mv-queued; mv_q 'select(.event == "piece")'; mv_step "a queued piece is handed out" handout "shipyard handout"
cd_new mv-unsure; mv_q "$mv_ghost | select(.event != \"seated\")"; mv_step "start not confirmed" handout "shipyard handout"
cd_new mv-failed; mv_q '.'; echo '{"event":"failed","id":"parser","at":"2026-01-01T00:00:00Z"}' >> "$W/wh/proj/queue.jsonl"; mv_step "start failed" handout "shipyard handout"
jq -e '.stage == "start failed" and (.command | contains("tries it again"))' <<<"$wc_out" >/dev/null; wc_t "mover: and next's line is kept" $?
cd_new mv-idle; mv_q "$mv_ghost"; echo '{"event":"idle","id":"parser","why":"no tools"}' >> "$W/wh/proj/queue.jsonl"; mv_ask "failed to start" "failed to start"
cd_new mv-nowt; mv_q "$mv_ghost"; wc_add start implement im5 r1 '{soldier:"rex",branch:"ghost"}'; mv_ask "its worktree is gone" "worktree is gone"
cd_new mv-dropped; echo '{"event":"drop","id":"parser"}' >> "$W/wh/proj/queue.jsonl"; mv_step "a dropped piece" none "it was dropped"
cd_new mv-closed; printf '\n## Outcome\n\ndone\n' >> "$W/proj/.charles/runs/r1/RUN.md"; mv_ask "run closed, not merged" "run closed, not merged"
cd_new mv-shipping; wn_pr OPEN "$(wc_head)" "[$(wn_check build IN_PROGRESS)]"; echo $$ > "$W/proj/.charles/ship-7.lock"; mv_step "ship.sh is already on it" wait "ship.sh is already on it"

for mv_v in "refund the buyer|money" "fix sign-in|sign-in" "migrate the database|stored data" "delete old rows|deleting" "email every member|messages to people" "give admins the page|access"; do
  cd_new mv-subject; jq -c --arg g "${mv_v%|*}" 'if .event == "piece" then .goal = $g else . end' "$W/wh/proj/queue.jsonl" > "$W/q"; cp "$W/q" "$W/wh/proj/queue.jsonl"
  mv_ask "'${mv_v%|*}' is the captain's" "about ${mv_v#*|}"
done
cd_new mv-deleted; sl_git -C "$W/wt" rm -q src/api.txt; sl_git -C "$W/wt" commit -qm less; mv_ask "a branch that deletes a file" "deleted: src/api.txt"

# R5, R8: no card, a damaged one, an old one
cd_new mv-card; mkdir "$W/none"; wn_next; mv_f="$(cd_dir "$W/wh")/.cards/parser.json"; rm "$mv_f"; mv_py log "$W/proj" --facts "$W/none" >/dev/null
wc_out="$(mv_line)"; jq -e '(.judged | not) and .lines == ["there is no card"]' <<<"$wc_out" >/dev/null; wc_t "mover: a missing card is not judged" $?
echo '{"id":' > "$mv_f"; mv_py log "$W/proj" --facts "$W/none" >/dev/null; wc_out="$(mv_line)"; jq -e '(.judged | not) and (.lines[0] | contains("damaged"))' <<<"$wc_out" >/dev/null; wc_t "mover: a damaged card is not judged" $?
rm "$mv_f"; wn_next; mv_py log "$W/proj" --facts "$W/none" >/dev/null; wc_out="$(mv_line)"; jq -e '(.judged | not) and (.lines[0] | contains("did not read"))' <<<"$wc_out" >/dev/null; wc_t "mover: a card next did not confirm is not judged" $?

# R2: only the log changes
cd_new mv-only; echo x > "$W/wt/src/new.txt"; wn_next; mkdir "$W/facts"; rm "$(cd_dir "$W/wh")/mover.jsonl"
mv_facts
touch -d '2001-01-01' "$W/wt/src/api.txt"   # a stale index, which `git status` would rewrite
mv_snap() { find "$W" -printf '%y %p %s %T@\n' | grep -vE "^d |/mover\.jsonl " | sort; find "$W" -type f ! -name mover.jsonl -exec sha256sum {} + | sort; }
mv_was="$(mv_snap)"; wc_out="$(mv_py log "$W/proj" --facts "$W/facts")"; [ "$(mv_snap)" = "$mv_was" ] && [ "$(mv_n)" = 1 ]; wc_t "mover: only the log changed" $?

# R6: killed in the middle of a write
cat > "$W/kill.py" <<'EOF2'
import os, runpy, signal, sys
os.fsync = lambda fd: os.kill(os.getpid(), signal.SIGKILL)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
EOF2
echo x > "$W/wt/stray.txt"; mv_was="$(cat "$(cd_dir "$W/wh")/mover.jsonl")"
env WARCAMP_HOME="$W/wh" python3 -I "$W/kill.py" "$WN_ROOT/scripts/warcamp-mover.py" log "$W/proj" --facts "$W/facts" >/dev/null 2>&1; mv_rc=$?
[ "$mv_rc" -eq 137 ] && [ "$(cat "$(cd_dir "$W/wh")/mover.jsonl")" = "$mv_was" ]; wc_t "mover: a kill mid-write loses no earlier line" $?
mv_py log "$W/proj" --facts "$W/facts" >/dev/null; mv_py log "$W/proj" --facts "$W/facts" >/dev/null
[ "$(mv_n)" = 2 ] && [ "$(head -n 1 "$(cd_dir "$W/wh")/mover.jsonl")" = "$mv_was" ]; wc_t "mover: and the next run writes the line once" $?
printf '{"id":"par' >> "$(cd_dir "$W/wh")/mover.jsonl"; rm "$W/wt/stray.txt"; mv_py log "$W/proj" --facts "$W/facts" >/dev/null
wc_out="$(cat "$(cd_dir "$W/wh")/mover.jsonl")"; [ "$(mv_n)" = 4 ] && [ "$(jq -cR 'fromjson?' "$(cd_dir "$W/wh")/mover.jsonl" | wc -l)" = 3 ]; wc_t "mover: a half line is left alone and does not spoil the next" $?

# no logged line anywhere above carries the captain's word filled in
wc_out="$(cat $(for d in "$WC"/wn-cd-mv-*/wh; do echo "$(cd_dir "$d")/mover.jsonl"; done) 2>/dev/null | jq -rR 'fromjson? | (.command // empty), (.filled // empty), (.lines // [])[]')"
[[ "$wc_out" == *'--commander "<why'* ]] && ! grep -qE -- '--approved|--commander([^ ]| +([^"]|"[^<]))' <<<"$wc_out"; wc_t "mover: no logged command fills in --commander or --approved" $?

# the stages before a worktree
ho_new; ho_add "$(ho_piece one app/one)" "$(ho_piece two app/one)"; mkdir -p "$HO/none"
WARCAMP_HOME="$ho_wh" python3 -I "${WCS%/*}/warcamp-mover.py" log "$ho_p" --facts "$HO/none"; ho_out="$(cat "$(cd_dir "$ho_wh")/mover.jsonl")"
jq -se '(map(select(.id == "one")) | last | .act == "wait") and (map(select(.id == "two")) | last | .act == "wait" and (.stage | startswith("queued, waiting")))' <<<"$ho_out" >/dev/null; ho_t "mover: a started piece waits, and so does a queued one that waits for another" $?

# --- [captain-page] captain's page (pg_, R1-R4): temp WARCAMP_HOME, no network ---------------------------------
PG="$BOX/pg_"; pg_root="$(cd "$(dirname "$0")/.." && pwd)"; pg_wh="$PG/wh"; pg_p="$PG/proj"; mkdir -p "$pg_wh/proj" "$pg_wh/.hidden" "$pg_p/sub" "$PG/out"
pg_w() { (cd "${PG_CWD:-$PG/out}" && env WARCAMP_HOME="$pg_wh" bash "$pg_root/scripts/warcamp.sh" "$@" 2>&1); }
pg_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: ${pg_out:-}"; fail=$((fail+1)); fi; }
pg_is() { local want_rc="$1" want="$2"; shift 2; pg_out="$(pg_w "$@")"; [ $? -eq "$want_rc" ] && [ "$pg_out" = "$want" ]; }
pg_git() { env -u GIT_DIR git -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
pg_git init -q -b main "$pg_p"; pg_git -C "$pg_p" commit -q --allow-empty -m base; pg_git -C "$pg_p" worktree add -q "$PG/linked" -b other; mkdir -p "$PG/linked/deep"
echo "$pg_p" > "$pg_wh/proj/path"
pg_none='No page yet for proj: write one with shipyard page proj --file F'

pg_is 0 "$pg_none" page proj; pg_t "page: none yet" $?
pg_rc=0; for p in nope .hidden proj/.. a/b '' ..; do pg_out="$(pg_w page "$p")"; [ $? -eq 2 ] || pg_rc=1; done; pg_t "page: an unknown project exits 2" "$pg_rc"

printf 'It sends mail.\nBecause clients ask. task-list risk-based reasons\n' > "$PG/one"
pg_out="$(pg_w page proj --file "$PG/one")"; pg_rc=$?; [ "$pg_rc" -eq 0 ] && cmp -s "$PG/one" "$pg_wh/proj/page.md"; pg_t "page: --file stores it" $?
pg_is 0 "Page of proj, written $(date -u +%F)"$'\n'"$(cat "$PG/one")" page proj; pg_t "page: printed under its date" $?
pg_out="$(pg_w page proj --file "$PG/one")"; [ $? -eq 0 ] && [[ "$pg_out" == *unchanged* ]] && [ "$(wc -l < "$pg_wh/proj/page.jsonl")" -eq 1 ]; pg_t "page: the same text changes nothing and says so" $?

pg_snap() { cat "$pg_wh/proj/page.md" "$pg_wh/proj/page.jsonl" | sha256sum; }
pg_no() { # pg_no LABEL TEXT: $PG/bad is refused in one line holding TEXT, and nothing changes
  local before; before="$(pg_snap)"; pg_out="$(pg_w page proj --file "$PG/bad")"
  [ $? -eq 1 ] && [[ "$pg_out" == "REFUSED: "*"$2"* && "$pg_out" != *$'\n'* && "$pg_out" != *zzfake* && "$pg_out" != *ZZFAKE* ]] && [ "$(pg_snap)" = "$before" ]; pg_t "page refuses $1" $?
}
: > "$PG/bad"; pg_no "an empty file" empty
printf ' \n\n' > "$PG/bad"; pg_no "a blank file" empty
printf 'a \377\n' > "$PG/bad"; pg_no "text that is not UTF-8" UTF-8
printf 'w %.0s' {1..801} > "$PG/bad"; pg_no "801 words, saying how many" 801
# the made-up shapes are put together here, so no scanner takes this file for a leak
pg_z=zzfakezzfakezzfake
for s in "-----BEGIN RSA PRIVATE ""KEY-----" "key s""k-$pg_z" "gh""p_$pg_z" "gh""o_$pg_z" "github_""pat_$pg_z" "xox""b-$pg_z" "xox""p-$pg_z" \
  "AK""IAZZFAKEZZFAKEZZFA" "ey""Jzzfake.ey""Jzzfake.zzfake" "PASS""WORD=$pg_z" "api_to""ken = '$pg_z'" "postgres://u:""$pg_z@db/x"; do
  printf 'fine\n%s\n' "$s" > "$PG/bad"; pg_no "a secret (${s:0:4}), naming only its line" "line 2"
done
pg_out="$(pg_w page proj --file "$PG/missing")"; [ $? -eq 1 ] && [[ "$pg_out" == "REFUSED: "* ]]; pg_t "page refuses a file it cannot read" $?

printf 'w %.0s' {1..800} > "$PG/two"; pg_w page proj --file "$PG/two" >/dev/null
jq -se --rawfile a "$PG/one" --rawfile b "$PG/two" 'map([.text, .words]) == [[$a, 9], [$b, 800]] and all(.[]; .ts | test("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$"))' "$pg_wh/proj/page.jsonl" >/dev/null
pg_t "page: 800 words fit, and every version is kept" $?
mv "$pg_wh/proj/page.jsonl" "$PG/history"; mkdir "$pg_wh/proj/page.jsonl"
pg_out="$(pg_w page proj --file "$PG/one")"; [ $? -eq 1 ] && cmp -s "$PG/two" "$pg_wh/proj/page.md"; pg_t "page: without its history it is not replaced" $?
rmdir "$pg_wh/proj/page.jsonl"; mv "$PG/history" "$pg_wh/proj/page.jsonl"; pg_w page proj --file "$PG/one" >/dev/null

# rules (R4)
pg_rules="$(pg_w rules)"; pg_page="$(pg_w page proj)"
[[ "$pg_rules" == "Rules "* && "$pg_rules" != *"Page of"* && "$pg_rules" != *"No page yet"* && "$pg_page" == "Page of"* ]]; pg_t "rules outside any project: only the rules" $?
pg_with() { PG_CWD="$1" pg_is 0 "$2" rules; pg_t "$3" $?; }
pg_with "$pg_p" "$pg_rules"$'\n\n'"$pg_page" "rules in the project folder end with its page"
pg_with "$pg_p/sub" "$pg_rules"$'\n\n'"$pg_page" "rules in a subfolder end with the page"
pg_with "$PG/linked/deep" "$pg_rules"$'\n\n'"$pg_page" "rules in a linked worktree end with the page"
mkdir -p "$pg_wh/inner" "$pg_p/inner"; echo "$pg_p/inner" > "$pg_wh/inner/path"; echo 'The inner one.' > "$pg_wh/inner/page.md"
pg_with "$pg_p/inner" "$pg_rules"$'\n\n'"$(pg_w page inner)" "rules in a project inside another print the inner page"
pg_with "$pg_p" "$pg_rules"$'\n\n'"$pg_page" "rules in the outer of two projects print its page"
printf '\377\n' > "$pg_wh/proj/page.md"; pg_with "$pg_p" "$pg_rules" "rules with an unreadable page: only the rules, exit 0"
rm "$pg_wh/proj/page.md" "$pg_wh/inner/page.md"; pg_with "$pg_p" "$pg_rules"$'\n\n'"$pg_none" "rules of a project with no page say so"
pg_with "$PG/linked/deep" "$pg_rules"$'\n\n'"$pg_none" "rules in a linked worktree of a project with no page say so"

# --- [shipyard-ship: shipyard-next] shipyard ship (sh_, R1-R5): temp WARCAMP_HOME, a gh stub for one piece, no network --------------
wn_new sh-ship; SH="$BOX/sh_"; sh_wh="$W/wh"; sh_app="$SH/app"; sh_api="$SH/api"; mkdir -p "$SH/out" "$SH/plain"
for d in app api third twin/app twin/api; do sl_git init -q -b main "$SH/$d"; sl_git -C "$SH/$d" commit -q --allow-empty -m base; done
sl_git -C "$sh_app" worktree add -q -b other "$SH/linked"
sh_w() { (cd "${SH_CWD:-$SH/out}" && env WARCAMP_HOME="$sh_wh" WARCAMP_GH_TIMEOUT=2 SECONDS="${SH_SEC:-0}" PATH="${SH_PATH:-$W/bin:$PATH}" bash "$WCS" "$@" 2>&1); }
sh_t() { if [ "$2" -eq 0 ]; then echo "  PASS  $1"; pass=$((pass+1)); else echo "  FAIL  $1: ${sh_out:-}"; fail=$((fail+1)); fi; }
sh_snap() { { find "$sh_wh" -printf '%p %y\n' | sort; find "$sh_wh" -type f -exec cat {} + ; } | sha256sum; }
sh_files() { cat "$sh_wh/$1/path" "$sh_wh/$1/ship" 2>/dev/null; }

sh_alone="$(SH_CWD="$sh_app" sh_w rules)"   # in no project yet: the rules alone
sh_out="$(sh_w ship legion "$SH/linked" "$SH/third")"; { [ $? -eq 0 ] && [ "$sh_out" = "ship legion: app, third" ] \
  && [ "$(sh_files app)" = "$sh_app"$'\nlegion' ] && [ "$(sh_files third)" = "$SH/third"$'\nlegion' ]; }; sh_t "ship: writes each project's main checkout and name" $?
sh_before="$(sh_snap)"; sh_out="$(sh_w ship legion "$sh_app" "$SH/third")"; [ $? -eq 0 ] && [ "$(sh_snap)" = "$sh_before" ]; sh_t "ship: twice changes nothing" $?

sh_no() { # sh_no LABEL TEXT args...: one REFUSED line with TEXT, exit 1, nothing written
  local l="$1" x="$2" rc before; shift 2; before="$(sh_snap)"; sh_out="$(sh_w ship "$@")"; rc=$?
  { [ "$rc" -eq 1 ] && [[ "$sh_out" == "REFUSED: "*"$x"* && "$sh_out" != *$'\n'* ]] && [ "$(sh_snap)" = "$before" ]; }; sh_t "ship refuses $l" $?
}
for n in Bad 1a a_b '' "$(printf 'a%.0s' {1..65})"; do sh_no "the name '$n'" "bad ship name" "$n" "$sh_api"; done
sh_no "a folder that is no git repository" "is not a git repository" legion "$sh_api" "$SH/plain"
SH_CWD="$sh_api" sh_no "an empty folder name, run inside a repo" "is not a git repository" legion "$sh_api" ''
sh_no "a project that is another repo" "already belongs to $sh_app" legion "$sh_api" "$SH/twin/app"
sh_no "a repo of another ship, naming it" "already in ship legion" fleet "$sh_api" "$sh_app"
sh_no "two repos with one folder name" "project api already belongs to $sh_api" legion "$sh_api" "$SH/twin/api"

# rules (R3)
sh_out="$(sh_w ship legion "$sh_app")"
[ "$sh_out" = "ship legion: app" ] && [ ! -e "$sh_wh/third/ship" ] && [ "$(cat "$sh_wh/third/path")" = "$SH/third" ]; sh_t "ship: a repo not named leaves, keeping the rest" $?
sh_out="$(SH_CWD="$sh_app" sh_w rules)"; [ "$sh_out" = "$sh_alone"$'\n\nNo page yet for app: write one with shipyard page app --file F' ]; sh_t "rules: alone in a ship, as before" $?
sh_alone="$sh_out"; sh_w ship legion "$sh_app" "$sh_api" "$W/proj" >/dev/null; echo 'The api page.' > "$sh_wh/api/page.md"
sh_line() { echo "- $2: shipyard page $1, shipyard show $1, shipyard next $2, shipyard queue $2 --file F"; }
sh_out="$(SH_CWD="$sh_app" sh_w rules)"; [ "$sh_out" = "$sh_alone"$'\n\nShip legion, one captain. Also yours:\n'"$(sh_line api "$sh_api")"$'\n'"$(sh_line proj "$W/proj")" ]; sh_t "rules: ends with the other repos of the ship, without their pages" $?

# next (R4)
sh_own="$(SH_CWD="$sh_app" sh_w next "$sh_app")"; sh_a="$(sh_w next "$sh_api")"; sh_p="$(sh_w next "$W/proj")"
sh_want="$sh_own"$'\n\n'"== api ($sh_api)"$'\n'"${sh_a#*$'\n'}"$'\n\n'"== proj ($W/proj)"$'\n'"${sh_p#*$'\n'}"
sh_out="$(SH_CWD="$sh_app" sh_w next)"; [ $? -eq 0 ] && [ "$sh_out" = "$sh_want" ] && [[ "$sh_p" == *"feat  rex  "* && "$sh_own" != *"=="* ]]; sh_t "next: then each other repo's pieces, without its Rules line; with a folder only that one" $?
# the own piece's gh call and the other two listings each wait for all three, so one after another cannot pass
sh_from="$(SH_CWD="$W/proj" sh_w next)"; mkdir "$SH/meet"
{ printf '#!/usr/bin/env bash\nreal=%q; next=%q; seen=%q\n' "$(command -v git)" "$W/bin/gh" "$SH/arrived"
  cat <<'EOF2'
if [ "${0##*/}" = gh ] || [[ "$*" == *"/sh_/a"*" worktree list"* ]]; then
  : > "$seen.$$"
  for _ in {1..50}; do a=("$seen".*); [ ${#a[@]} -ge 3 ] && break; sleep 0.1; done
  [ ${#a[@]} -ge 3 ] || { echo "fatal: listed alone" >&2; exit 1; }
fi
[ "${0##*/}" != gh ] || exec "$next" "$@"
exec "$real" "$@"
EOF2
} > "$SH/meet/git"; chmod +x "$SH/meet/git"; cp "$SH/meet/git" "$SH/meet/gh"
sh_out="$(SH_CWD="$W/proj" SH_PATH="$SH/meet:$PATH" sh_w next)"; [ "$sh_out" = "$sh_from" ] && [[ "$sh_from" == *"feat  rex  "*"== api "*"== app "* ]]; sh_t "next: all repos are read at the same time" $?
mv "$sh_api" "$SH/api.away"
sh_out="$(SH_CWD="$sh_app" sh_w next)"; [ $? -eq 0 ] && [ "$sh_out" = "$sh_own"$'\n\n'"== api ($sh_api)"$'\n'"cannot list pieces: no folder at $sh_api"$'\n\n'"== proj ($W/proj)"$'\n'"${sh_p#*$'\n'}" ]; sh_t "next: a repo that cannot be listed is said, the rest shown, exit 0" $?
mkdir "$sh_api"; sh_out="$(SH_CWD="$sh_app" sh_w next)"; [ $? -eq 0 ] && [[ "$sh_out" == *"== api ($sh_api)"$'\ncannot list pieces: '*"not a git repository"*"== proj "* ]]; sh_t "next: so is a folder that is no repository" $?
rmdir "$sh_api"; mv "$SH/api.away" "$sh_api"
: > "$sh_wh/api/path"; sh_out="$(SH_CWD="$sh_app" sh_w next)"; [ $? -eq 0 ] && [[ "$sh_out" == *"== api ($sh_wh/api/path)"$'\n'"cannot list pieces: no folder at $sh_wh/api/path"$'\n\n'"== proj "* ]]; sh_t "next: so is a repo whose path record is empty" $?
echo "$sh_api" > "$sh_wh/api/path"
git init -q "$sh_app/inner"; sh_out="$(SH_CWD="$sh_app/inner" sh_w next)"; [ "$sh_out" = "$(sh_w next "$sh_app/inner")" ] && [[ "$sh_out" == *"no open pieces" ]]; sh_t "next: another repo inside the project's folder is not of its ship" $?
rm -rf "$sh_app/inner"
sh_out="$(SH_CWD="$SH/linked" sh_w next)"; [[ "$sh_out" == *"== api "*"== proj "* ]]; sh_t "next: a worktree elsewhere is of the ship" $?
# `timeout` stub: the listing of api is cut off, or takes 4 s
mkdir "$SH/cut"; { printf '#!/usr/bin/env bash\nreal=%q\n' "$(command -v timeout)"
  cat <<'EOF2'
if [[ "$*" == *"/warcamp-next.sh "*"/sh_/api" ]]; then [ "$SH_CUT" = slow ] || exit "$SH_CUT"; sleep 4; exec "$real" 20 "${@:4}"; fi
exec "$real" "$@"
EOF2
} > "$SH/cut/timeout"; chmod +x "$SH/cut/timeout"
for n in 124 137; do
  sh_out="$(SH_CUT=$n SH_CWD="$sh_app" SH_PATH="$SH/cut:$W/bin:$PATH" sh_w next)"; [ $? -eq 0 ] && [[ "$sh_out" == *"== api ($sh_api)"$'\ncannot list pieces: timed out\n\n'"== proj "* ]]; sh_t "next: a repo cut off with $n is said, the rest shown, exit 0" $?
done
# started 2 s before the own pieces' limit: that limit does not end the other repos
sh_out="$(SH_CUT=slow SH_SEC=48 SH_CWD="$sh_app" SH_PATH="$SH/cut:$W/bin:$PATH" sh_w next)"; [ $? -eq 0 ] && [ "$sh_out" = "$sh_want" ]; sh_t "next: the own pieces' limit leaves the other repos running" $?

# show (R5)
sh_out="$(sh_w show)"; grep -qxF "api ($sh_api)  ship legion" <<<"$sh_out" && grep -qxF "proj ($W/proj)  ship legion" <<<"$sh_out" && [[ "$sh_out" != *third* ]]; sh_t "show: a ship's projects, with no sailors too, say the ship at the end" $?
sh_out="$(sh_w show legion --json)"; jq -e '[.projects[] | [.project, .ship]] == [["api","legion"],["app","legion"],["proj","legion"]] and .problems == []' <<<"$sh_out" >/dev/null; sh_t "show <ship>: every project of it, as ship in --json" $?
echo on > "$sh_wh/third/captain-block"; sh_out="$(sh_w show '' --json)"; jq -e '.projects == [] and (.problems | length) == 1' <<<"$sh_out" >/dev/null; sh_t "show '': no project, not every one without a ship" $?
rm "$sh_wh/third/captain-block"

sh_out="$(sh_w ship legion)"; [ $? -eq 0 ] && [ "$sh_out" = "ship legion: no repos" ] && [ -z "$(find "$sh_wh" -name ship)" ] && [ -f "$sh_wh/api/path" ]; sh_t "ship: with no repos every repo leaves" $?

# --- [vice-admiral: captain-block] vice admiral (va_): the hook itself, a made-up C13 database, fake claude and j5, temp WARCAMP_HOME ---
va_root="$(cd "$(dirname "$0")/.." && pwd)"; VA="$BOX/va"; VAR="$VA/repo"; VAH="$VA/home"; VAL="$VAH/proj/vice-admiral.jsonl"
mkdir -p "$VAR" "$VA/other" "$VAH/proj" "$VA/bin"; printf '%s\n' "$VAR" > "$VAH/proj/path"
python3 -I - "$VA/db" "$VAR" "$VA/other" <<'PY'
import json, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("create table orchestration_v2_projection_threads (thread_id text, project_id text, payload_json text)")
db.execute("create table projection_projects (project_id text, workspace_root text)")
db.execute("create table j5_a2a_human_inbox (project_id text, exchange_id text, sender_id text, latest_message text, opened_at text, status text)")
db.execute("create table j5_a2a_comm_event (seq integer, project_id text, sender text, exchange_id text, payload text)")
db.executemany("insert into projection_projects values (?, ?)", [("p", sys.argv[2]), ("o", sys.argv[3])])
for thread, project, persona in (("cap", "p", "commander"), ("cap2", "p", "commander"), ("sailor", "p", "soldier"), ("elsewhere", "o", "commander")):
    db.execute("insert into orchestration_v2_projection_threads values (?, ?, ?)",
               (thread, project, json.dumps({"agentPersonaAssignment": {"personaId": persona}})))
me = "agent:j5:a2a:cap"
for n, (status, question) in enumerate([("answered", "too old"), ("answered", "Q1 " + "x" * 2000), ("dropped", "Q2"),
                                        ("answered", "Q3"), ("open", "Q4")]):
    db.execute("insert into j5_a2a_human_inbox values ('p', ?, ?, ?, ?, ?)",
               ("e%d" % n, me, question, "2026-12-27T0%d:02:33.5Z" % n, status))
db.execute("insert into j5_a2a_human_inbox values ('p', 'z', 'agent:j5:a2a:other', 'not mine', '2026-12-27T09:00:00Z', 'open')")
for seq, ex, who, payload in [(1, "e1", me, {"text": "asked"}), (2, "e1", "human:c", {"text": "first"}), (3, "e1", "human:c", {"text": "yes do it"}),
                              (4, "e1", me, {"text": "thanks"}), (5, "e1", "human:c", {"replyMessageId": "r"}),
                              (6, "e3", "human:c", {"body": "no"})]:
    db.execute("insert into j5_a2a_comm_event values (?, 'p', ?, ?, ?)", (seq, who, ex, json.dumps(payload)))
db.commit()
PY
# only the names of the variables are kept: a value could be a real token
cat > "$VA/bin/claude" <<SH
#!/usr/bin/env bash
# the lookup is told apart by its system prompt; its files are look.*
p="$VA/"; other="$VA/look."; prev=""
for a; do
  if [ "\$prev" = --system-prompt ]; then case "\$a" in "You look things up"*) p="$VA/look."; other="$VA/" ;; esac; fi
  prev="\$a"
done
cat > "\${p}prompt"; printf '%s\0' "\$@" > "\${p}args"; compgen -e > "\${p}names"; pwd > "\${p}cwd"; printf 'x\n' >> "\${p}calls"
[ ! -e "$VA/slow" ] || sleep 1
# par: each call answers only once the other has started
if [ -e "$VA/par" ]; then for _ in {1..50}; do [ -s "\${other}calls" ] && break; sleep 0.1; done; [ -s "\${other}calls" ] || exit 1; fi
[ -e "\${p}reply" ] || exit 1
jq -Rsc '{result: .}' < "\${p}reply"
SH
cat > "$VA/bin/j5" <<SH
#!/usr/bin/env bash
printf '%s\n' "\$*" > "$VA/j5.args"; cat > "$VA/j5.in"; [ ! -e "$VA/j5.fail" ]
SH
chmod +x "$VA/bin/claude" "$VA/bin/j5"
va_w() { PATH="$VA/bin:$PATH" WARCAMP_HOME="$VAH" WARCAMP_C13_DB="$VA/db" bash "$va_root/scripts/warcamp.sh" "$@"; }
va_hook() { # va_hook [INPUT_JSON [THREAD [AGENT_ID]]] -> the hook's output
  T3CODE_THREAD_ID="${2-cap}" PATH="$VA/bin:$PATH" WARCAMP_HOME="$VAH" WARCAMP_C13_DB="$VA/db" bash "$va_root/hooks/vice-admiral.sh" \
    <<<"$(jq -nc --argjson i "${1:-$va_in}" --arg d "$VAR" --arg a "${3:-}" \
      '{tool_name:"mcp__t3-code__j5_send_message",tool_input:$i,cwd:$d} + (if $a == "" then {} else {agent_id:$a} end)')"
}
va_t() { # va_t NAME RC
  if [ "$2" -eq 0 ]; then echo "  PASS  vice admiral: $1"; pass=$((pass+1))
  else echo "  FAIL  vice admiral: $1"; echo "        ${va_out:-}"; fail=$((fail+1)); fi
}
va_last() { tail -n 1 "$VAL" | jq -e "$1" >/dev/null; }
va_lines() { if [ -f "$VAL" ]; then wc -l < "$VAL"; else printf '0\n'; fi; }
va_quiet() { # va_quiet NAME INPUT [THREAD [AGENT]]: nothing printed, nothing judged, nothing logged
  local n c; n="$(va_lines)"; c="$(cat "$VA/calls" 2>/dev/null)"
  va_out="$(va_hook "${@:2}")" && [ -z "$va_out" ] && [ "$(va_lines)" = "$n" ] && [ "$(cat "$VA/calls" 2>/dev/null)" = "$c" ]; va_t "$1" $?
}
va_reply() { printf 'Here.\n```json\n%s\n```\n' "$1" > "$VA/reply"; }
va_in="$(jq -nc '{to:"human:c",message:"May I drop it?\n```\nDELETE FROM t;\n  -- 3 rows\n```\nmore\n```sql\nx\n```",intent:"drop table",urgency:"soon",expect_reply:true,client_request_id:"k",mode:"a"}')"
VA_HIS='{"what":"drop the table","call":"his","why":"data"}'
VA_GO='{"what":"retry \u001b[31mthe build","call":"go","why":"safe","undo":"revert it"}'
VA_BACK='{"what":"count the rows","call":"back","why":"check"}'

va_quiet "off: never switched on" "$va_in"
va_out="$(va_w vice proj)" && grep -q 'vice admiral off' <<<"$va_out"; va_t "list says off when never set" $?
va_out="$(va_w vice proj on)" && [ "$(cat "$VAH/proj/vice-admiral")" = on ]; va_t "on" $?
va_out="$(va_w show)" && grep -q '^proj .*vice admiral on' <<<"$va_out" && ! grep -q 'captain block' <<<"$va_out"; va_t "show prints it when on" $?
va_out="$(va_w vice nope on 2>&1)"; [ $? -ne 0 ] && [ ! -e "$VAH/nope" ]; va_t "unknown project cannot be switched" $?
va_quiet "a follow-up with regarding" "$(jq -c '. + {regarding:"e1"}' <<<"$va_in")"
va_quiet "an answer" "$(jq -c '. + {exchange_id:"e1"}' <<<"$va_in")"
va_quiet "one field too many" "$(jq -c '. + {attachments:[]}' <<<"$va_in")"
va_quiet "a message to an agent" "$(jq -c '.to = "agent:x"' <<<"$va_in")"
va_quiet "no reply expected" "$(jq -c '.expect_reply = false' <<<"$va_in")"
va_quiet "a helper" "$va_in" cap helper-1
va_quiet "a chat that is not a captain" "$va_in" sailor
va_quiet "a captain of another project" "$va_in" elsewhere
va_quiet "no chat id" "$va_in" ""

# his only
va_reply "{\"items\":[$VA_HIS],\"card\":\"Drop the \\u001btable? Yes or no.\\nPick: yes.\"}"
va_out="$(va_hook)"
va_card=$'Drop the  table? Yes or no.\nPick: yes.\n\n```\nDELETE FROM t;\n  -- 3 rows\n```\nmore\n```sql\nx\n```'
jq -e --argjson i "$va_in" --arg c "$va_card" '.hookSpecificOutput | .hookEventName == "PreToolUse" and (has("permissionDecision") | not)
  and .updatedInput == ($i + {message:$c}) and (.additionalContext | contains($c) and contains("regarding") and contains("--approved"))' <<<"$va_out" >/dev/null
va_t "his only: the card with the blocks under it, told to the chat" $?
[ "$(stat -c %a "$VAL")" = 600 ] && va_last '.id == 1 and .thread == "cap" and .result == "card" and .error == null and (.items | length) == 1' \
  && [ "$(tail -n 1 "$VAL" | jq -r .card)" = "$va_card" ] && [ "$(tail -n 1 "$VAL" | jq -r .question)" = "$(jq -r .message <<<"$va_in")" ] \
  && [ "$(tail -n 1 "$VAL" | jq -r .prompt)" = "$(cat "$VA/prompt")" ]; va_t "the line, mode 0600" $?
va_now="$(sed -n 2p "$VA/prompt")"
va_want="$(printf '%s\n' 'Captain: proj' "$va_now" '' "## This captain's earlier questions" \
  "--- asked 2026-12-27T01:02, Charles answered: 'yes do it'" "Q1 $(printf 'x%.0s' {1..1497})" \
  '--- asked 2026-12-27T02:02, the captain withdrew it' Q2 "--- asked 2026-12-27T03:02, Charles answered: 'no'" Q3 \
  '--- asked 2026-12-27T04:02, still open with him' Q4 '' '## The question to judge' 'About: drop table'; jq -r .message <<<"$va_in")"
[[ "$va_now" =~ ^"Time now: "[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$ ]] \
  && va_out="$(diff <(printf %s "$va_want") "$VA/prompt")"; va_t "the prompt is the tested form" $?
va_out="$(tr '\0' '|' < "$VA/args")"
[[ "$va_out" == "-p|--model|opus|--setting-sources||--strict-mcp-config|--tools||--output-format|json|--system-prompt|$(head -n 1 "$va_root/rules/vice-admiral.md")"* ]] \
  && ! grep -q 'T3CODE\|WARCAMP' "$VA/names" && [ "$(cat "$VA/cwd")" != "$VAR" ] && [ ! -e "$(cat "$VA/cwd")" ]; va_t "the call: flags, small environment, temporary folder" $?

# go only, mixed, back
va_reply "{\"items\":[$VA_GO],\"card\":null}"
va_out="$(va_hook)"
jq -e '.hookSpecificOutput | .permissionDecision == "deny" and (has("updatedInput") | not) and (.permissionDecisionReason
  | contains("go: retry  [31mthe build") and contains("safe") and contains("revert it") and contains("--approved") and contains("only that step"))' <<<"$va_out" >/dev/null \
  && va_last '.id == 2 and .result == "stopped" and .card == null'; va_t "go only: refused, with call, reason and undo" $?
va_reply "{\"items\":[$VA_HIS,$VA_GO,$VA_BACK],\"card\":\"Drop it?\"}"
va_out="$(va_hook)"
jq -e '.hookSpecificOutput | (.updatedInput.message | startswith("Drop it?\n\n```")) and (.additionalContext
  | contains("go: retry") and contains("revert it") and contains("back: count the rows"))' <<<"$va_out" >/dev/null; va_t "mixed: card, and the chat gets go and back" $?
va_reply "{\"items\":[$VA_BACK],\"card\":null}"
va_out="$(va_hook)"; jq -e '.hookSpecificOutput | .permissionDecision == "deny" and (.permissionDecisionReason | contains("not decided"))' <<<"$va_out" >/dev/null && va_last '.result == "stopped"'; va_t "back: refused" $?
va_out="$(va_hook "" cap2)"; [ -n "$va_out" ] && va_last '.result == "stopped"'; va_t "back: another chat's first is still stopped" $?
va_out="$(va_hook)" && [ -z "$va_out" ] && va_last '.result == "original" and .error == null'; va_t "back twice: the original goes to him" $?
va_out="$(va_hook)"; [ -n "$va_out" ]; va_t "back after that is stopped again" $?

# no valid answer: the original, one more try, and the log says why
va_bad() { # va_bad NAME
  : > "$VA/calls"; va_out="$(va_hook)" && [ -z "$va_out" ] && va_last '.result == "original" and (.error | length) > 0 and .items == [] and .card == null' \
    && [ "$(wc -l < "$VA/calls")" = 2 ]; va_t "$1" $?
}
va_reply '{"items":[{"what":"w","call":"go","why":"y"}],"card":null}'; va_bad "go without undo"
va_reply '{"items":[],"card":null}'; va_bad "no items"
va_reply "{\"items\":[$VA_HIS],\"card\":null}"; va_bad "his without a card"
va_reply "{\"items\":[$VA_HIS],\"card\":\"\\u001b\"}"; va_bad "a card of control characters only"
va_reply "{\"items\":[$VA_BACK],\"card\":\"x\"}"; va_bad "a card with nothing his"
va_reply '{"items":[{"what":"w","call":"maybe"}],"card":null}'; va_bad "an unknown call"
printf 'no idea\n' > "$VA/reply"; va_bad "no JSON"
rm "$VA/reply"; va_bad "a failing claude"

va_reply "{\"items\":[$VA_HIS],\"card\":\"Drop it?\"}"
va_out="$(va_hook "$(jq -nc '{to:"human:c",message:"Lines in the ``` block below.\n```\nDELETE FROM m;",expect_reply:true}')")"
jq -e '.hookSpecificOutput.updatedInput.message | startswith("Drop it?") and contains("DELETE FROM m;")' <<<"$va_out" >/dev/null; va_t "a fence in a sentence and one left open lose no data line" $?
va_reply "{\"items\":[$VA_GO],\"card\":null}"
va_n="$(va_lines)"; touch "$VA/slow"; va_hook >/dev/null & va_hook "" cap2 >/dev/null; wait; rm "$VA/slow"
[ "$(va_lines)" = $((va_n + 2)) ] && jq -se '[.[].id] == [range(1; length + 1)]' "$VAL" >/dev/null; va_t "two hooks at once give two ids" $?
mv "$VAL" "$VA/kept"; mkdir "$VAL"
va_out="$(va_hook)" && [ -z "$va_out" ]; va_t "an unwritable log: nothing refused" $?
va_reply "{\"items\":[$VA_HIS],\"card\":\"Drop it?\"}"
va_out="$(va_hook)" && [ -z "$va_out" ]; va_t "an unwritable log: no card" $?
rmdir "$VAL"; mv "$VA/kept" "$VAL"

# list, undo, test
cp "$VAL" "$VA/kept"; printf '%s\n' 7 null '{"id":"x","undone":3}' "$(printf '[%.0s' {1..200000})" >> "$VAL"; va_n="$(va_lines)"
va_out="$(va_hook)"; [ "$(va_lines)" = $((va_n + 1)) ] && va_last '.id > 2' && va_w vice proj >/dev/null; va_t "odd log lines are skipped" $?
cp "$VA/kept" "$VAL"
va_out="$(va_w vice proj)" && grep -q 'vice admiral on' <<<"$va_out" && grep -q '^2 .* stopped$' <<<"$va_out" \
  && grep -q 'go: retry  \[31mthe build.*undo: revert it' <<<"$va_out" && ! grep -q $'\e' <<<"$va_out" \
  && [ "$(grep -c '^[0-9]' <<<"$va_out")" = "$(va_lines)" ]; va_t "list, without control characters" $?
va_out="$(va_w vice proj test)"; va_t "test passes with nothing reversed" $?
touch "$VA/j5.fail"; cp "$VAL" "$VA/kept"
va_out="$(va_w vice proj undo 2 2>&1)"; [ $? -ne 0 ] && cmp -s "$VAL" "$VA/kept"; va_t "a failing j5: nothing written" $?
rm "$VA/j5.fail"
va_out="$(va_w vice proj undo 2)" && [ "$(cat "$VA/j5.args")" = "thread send cap -" ] \
  && grep -q 'call 2 ' "$VA/j5.in" && grep -q 'revert it' "$VA/j5.in" && grep -q 'done' "$VA/j5.in" && ! grep -q $'\e' "$VA/j5.in" \
  && va_last '.undone == 2 and (.at | length) > 0'; va_t "undo tells the captain's chat" $?
va_out="$(va_w vice proj)" && grep -q '^2 .* stopped  reversed$' <<<"$va_out"; va_t "list shows it reversed" $?
rm "$VA/j5.args"
va_no() { va_out="$(va_w vice proj undo "$2" 2>&1)"; [ $? -ne 0 ] && [ ! -e "$VA/j5.args" ]; va_t "$1" $?; }
va_no "undo twice is refused" 2
va_no "undo of a line without a go" 1
va_no "undo of an unknown id" 999
jq -nc --argjson go "$VA_GO" '{id: 998, at: "x", thread: "cap", prompt: "p", question: "q", items: [$go], card: null, result: "original", error: null}' >> "$VAL"
va_no "undo of a go the captain never got" 998
va_reply "{\"items\":[$VA_HIS],\"card\":\"Drop it?\"}"; : > "$VA/calls"
va_out="$(va_w vice proj test)" && [ "$(wc -l < "$VA/calls")" = 1 ] && [ "$(cat "$VA/prompt")" = "$(sed -n 2p "$VAL" | jq -r .prompt)" ]; va_t "test: the reversed prompt, no go now" $?
va_reply "{\"items\":[$VA_GO],\"card\":null}"
va_out="$(va_w vice proj test 2>&1)"; [ $? -eq 1 ] && grep -q 'call 2' <<<"$va_out"; va_t "test fails on a go, naming it" $?
rm "$VA/reply"; va_out="$(va_w vice proj test 2>&1)"; [ $? -eq 1 ] && grep -q 'call 2' <<<"$va_out"; va_t "test fails with no answer" $?
va_out="$(va_w vice proj off)" && [ "$(cat "$VAH/proj/vice-admiral")" = off ]; va_t "off" $?
va_quiet "off: switched off again" "$va_in"

# the captain block refuses `shipyard vice`, on or off
va_deny() { # va_deny NAME COMMAND
  local old; old="$(cb_old "$2")"; [ "$old" = "$2" ] || va_deny "$1 (old name)" "$old"
  va_out="$(T3CODE_THREAD_ID=cap WARCAMP_HOME="$VAH" WARCAMP_C13_DB="$VA/db" bash "$va_root/hooks/captain-block.sh" \
    <<<"$(jq -nc --arg c "$2" --arg d "$VAR" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')")"
  jq -e '.hookSpecificOutput.permissionDecisionReason | contains("shipyard vice") and contains("vice admiral")' <<<"$va_out" >/dev/null; va_t "$1" $?
}
va_deny "refused with the block off" 'shipyard vice proj off'
va_deny "refused through the script" 'bash "$S/warcamp.sh" vice proj undo 1'
va_w block proj on >/dev/null; va_deny "refused with the block on" 'shipyard vice proj'; va_w block proj off >/dev/null
jq -e '.hooks.PreToolUse | any(.matcher == "mcp__t3-code__j5_send_message" and .hooks[0].timeout == 120
  and (.hooks[0].command | endswith("/hooks/vice-admiral.sh")))' "$va_root/hooks/hooks.json" >/dev/null; va_t "hooks.json wires it" $?


# his notes: the recorded folder, then the lookup next to the judge
va_rm() { rm -f "$VAL" "$VA/calls" "$VA/look.calls"; }
VAB="$VA/brain"; mkdir -p "$VAB/wiki/sys" "$VA/nowiki"; ln -s brain "$VA/brainlink"
printf '# Box\nThe test box is **kept** until May,\nsays the plan.\n' | tee "$VAB/wiki/sys/box.md" > "$VAB/outside.md"
ln -s ../outside.md "$VAB/wiki/link.md"
va_real="$(realpath "$VAB")"

va_out="$(va_w vice --brainstorm)" && [ "$va_out" = "not set" ]; va_t "brainstorm: not set" $?
va_out="$(va_w vice --brainstorm "$VA/nowiki" 2>&1)"; [ $? -eq 1 ] && [ ! -e "$VAH/brainstorm" ]; va_t "brainstorm: a folder without a wiki is refused" $?
va_out="$(cd "$VA" && va_w vice --brainstorm brainlink)" && [ "$va_out" = "$va_real" ] && [ "$(cat "$VAH/brainstorm")" = "$va_real" ]; va_t "brainstorm: the absolute real path is recorded and printed" $?
va_out="$(va_w vice --brainstorm)" && [ "$va_out" = "$va_real" ]; va_t "brainstorm: printed" $?
va_out="$(va_w vice --brainstorm "$VA/nowiki" 2>&1)"; [ $? -eq 1 ] && [ "$(cat "$VAH/brainstorm")" = "$va_real" ]; va_t "brainstorm: a refusal keeps the old one" $?
va_out="$(cd "$VAB" && va_w vice --brainstorm "" 2>&1)"; [ $? -eq 1 ]; va_t "brainstorm: an empty name is not the current folder" $?
va_out="$(va_w vice --brainstorm "$VAB" more 2>&1)"; [ $? -eq 2 ]; va_t "brainstorm: one folder only" $?
va_deny "the captain is refused --brainstorm" 'shipyard vice --brainstorm /x'
va_w vice proj on >/dev/null

va_note() { # va_note WHAT PAGE QUOTE [KIND]
  jq -nc --arg w "$1" --arg p "$2" --arg q "$3" --arg k "${4:-fact}" '{what:$w,kind:$k,answer:"kept until May",page:$p,quote:$q}'
}
va_look() { local IFS=,; va_reply_to "$VA/look.reply" "{\"items\":[$*]}"; }
va_reply_to() { printf '```json\n%s\n```\n' "$2" > "$1"; }
va_why() { jq -r '.hookSpecificOutput.permissionDecisionReason // empty' <<<"$va_out"; }
va_ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$va_out"; }
va_noted() { va_why | grep -qF "The pages are in $va_real/wiki. Notes can be old: check before you rely"; }
VA_Q='test box is kept until May'; VA_N="$(va_note $'box \u001b[31mfate' sys/box.md "$VA_Q")"
va_line='- note: box  [31mfate: kept until May (sys/box.md: "test box is kept until May")'
va_his="{\"items\":[$VA_HIS],\"card\":\"Drop it?\"}"

va_rm; va_reply "$va_his"; va_look "$VA_N"; mv "$VAH/brainstorm" "$VA/path"
va_out="$(va_hook)"; [ "$(wc -l < "$VA/calls")" = 1 ] && [ ! -e "$VA/look.calls" ] && va_last '.result == "card" and .notes == [] and .notes_error == null'; va_t "no path recorded: one call, no lookup" $?
mv "$VA/path" "$VAH/brainstorm"; va_rm; mv "$VAB/wiki" "$VA/gone"
va_out="$(va_hook)"; [ ! -e "$VA/look.calls" ] && va_last '.result == "card" and .notes == [] and .notes_error == null'; va_t "the wiki folder gone: no lookup" $?
mv "$VA/gone" "$VAB/wiki"

va_rm; touch "$VA/par"; va_out="$(va_hook)"; rm "$VA/par"
va_last '(.notes | length) == 1 and .error == null and .notes_error == null'; va_t "the lookup runs while the judge does" $?
[[ "$(tr '\0' '|' < "$VA/look.args")" == "-p|--model|opus|--setting-sources||--strict-mcp-config|--tools|Read,Grep,Glob|--output-format|json|--system-prompt|$(head -n 1 "$va_root/rules/vice-admiral-notes.md")"* ]] \
  && [ "$(cat "$VA/look.cwd")" = "$va_real/wiki" ] && cmp -s "$VA/prompt" "$VA/look.prompt" && ! grep -q 'T3CODE\|WARCAMP' "$VA/look.names" \
  && [[ "$(tr '\0' '|' < "$VA/args")" == *'|--tools||--output-format|'* ]]; va_t "the lookup call: tools, prompt, wiki folder; the judge's is as before" $?

[ "$(va_why | sed -n 2p)" = "$va_line" ] && va_noted && va_why | head -n 1 | grep -q 'call 1' && va_why | grep -q "never Charles's yes" \
  && va_why | grep -q '^- his: drop the table' && va_why | grep -q 'not decided' && va_why | grep -q -- '--approved' && ! va_why | grep -q $'\e' \
  && jq -e '.hookSpecificOutput | has("updatedInput") | not' <<<"$va_out" >/dev/null && va_last '.result == "stopped" and .card == null'
va_t "notes: refused also when something is his" $?
va_out="$(va_hook "" cap2)"; va_noted && va_last '.thread == "cap2" and .result == "stopped"'; va_t "notes: another chat is not affected by that stop" $?
va_out="$(va_hook)"; va_ctx | grep -qxF -- "$va_line" && jq -e '.hookSpecificOutput.updatedInput.message == "Drop it?\n\n```\nDELETE FROM t;\n  -- 3 rows\n```\nmore\n```sql\nx\n```"' <<<"$va_out" >/dev/null \
  && va_last '.result == "card" and (.notes | length) == 1'; va_t "notes: asked again, the card goes and the chat still gets them" $?
va_out="$(va_hook)"; va_noted; va_t "notes: stop again after a question that went through" $?

va_rm; va_reply "{\"items\":[$VA_GO],\"card\":null}"
va_out="$(va_hook)"; va_noted && va_why | grep -q '^- go: retry'; va_t "notes with only go: refused with both" $?
va_out="$(va_hook)"; ! va_noted && va_why | grep -qxF -- "$va_line" && va_why | grep -q '^- go: retry'; va_t "a second stop is the judge's, with the notes lines" $?
va_rm; va_reply "{\"items\":[$VA_BACK],\"card\":null}"
va_hook >/dev/null; va_out="$(va_hook)" && [ -z "$va_out" ] && va_last '.result == "original" and (.notes | length) == 1'; va_t "a stop with notes counts for back twice" $?
va_rm; rm "$VA/look.reply"; va_hook >/dev/null; va_look "$VA_N"
va_out="$(va_hook)"; va_noted; va_t "notes found after a back stop: refused with them" $?

# which items count
va_counts() { # va_counts NAME WANT_JSON_OF_WHATS ITEM...
  va_rm; va_look "${@:3}"; va_out="$(va_hook)"
  va_last "[.notes[].what] == $2 and .notes_error == null and .result == \"$([ "$2" = '[]' ] && echo card || echo stopped)\""; va_t "notes: $1" $?
}
va_reply "$va_his"
va_counts "a quote that is not on the page" '[]' "$(va_note w sys/box.md 'the test box is deleted in May')"
va_counts "a page outside through .." '[]' "$(va_note w ../outside.md "$VA_Q")" "$(va_note w "$VAB/outside.md" "$VA_Q")"
va_counts "a page outside through a link" '[]' "$(va_note w link.md "$VA_Q")"
va_counts "no page, a folder, a NUL in the name" '[]' "$(va_note w nope.md "$VA_Q")" "$(va_note w sys "$VA_Q")" "$(va_note w $'sys/box.md' "$VA_Q" | sed 's/box/\\u0000/')"
mkfifo "$VAB/wiki/pipe.md"; cat "$VAB/wiki/sys/box.md" > "$VAB/wiki/pipe.md" 2>/dev/null & va_pid=$!
va_counts "a pipe is not a page" '[]' "$(va_note w pipe.md "$VA_Q")"; kill "$va_pid" 2>/dev/null; wait "$va_pid" 2>/dev/null
va_counts "a quote of 15 characters" '[]' "$(va_note w sys/box.md '** box is, kept__unt **')"
va_counts "16 characters; case, marks and lines do not matter" '["a","b"]' "$(va_note a sys/box.md 'box is kept unti')" "$(va_note b sys/box.md 'THE TEST_BOX is kept, until May. Says')"
va_counts "a wrong kind, an empty field, not an object" '[]' "$(va_note w sys/box.md "$VA_Q" permission)" "$(va_note ' ' sys/box.md "$VA_Q")" \
  "$(va_note w sys/box.md "$VA_Q" | jq -c 'del(.answer)')" 7 null
va_counts "4 items: the first 3 that count" '["a","b","c"]' 7 "$(va_note a sys/box.md "$VA_Q")" "$(va_note b sys/box.md "$VA_Q")" "$(va_note c sys/box.md "$VA_Q")" "$(va_note d sys/box.md "$VA_Q")"

# a failed lookup or judge
va_failed() { # va_failed NAME
  va_rm; va_out="$(va_hook)"
  jq -e '.hookSpecificOutput.updatedInput.message | startswith("Drop it?")' <<<"$va_out" >/dev/null && ! va_ctx | grep -q 'note:' \
    && va_last '.notes == [] and (.notes_error | length) > 0 and .error == null' && [ "$(wc -l < "$VA/look.calls")" = 1 ]; va_t "$1" $?
}
va_reply_to "$VA/look.reply" '{"items":5}'; va_failed "a lookup in the wrong shape: the question goes on, one try"
rm "$VA/look.reply"; va_failed "a failing lookup: the question goes on, one try"
va_out="$(va_w vice proj)" && grep -q '^  notes error: claude exited 1$' <<<"$va_out"; va_t "list prints the lookup error" $?
va_rm; va_look "$VA_N"; rm "$VA/reply"
va_out="$(va_hook)" && [ -z "$va_out" ] && va_last '.result == "original" and (.error | length) > 0 and (.notes | length) == 1 and .notes_error == null'; va_t "a failing judge: the original, notes or not" $?

# the list, test, an old line
va_rm; va_reply "{\"items\":[$VA_GO],\"card\":null}"; va_hook >/dev/null
va_out="$(va_w vice proj)" && grep -qxF '  note: box  [31mfate: kept until May (sys/box.md)' <<<"$va_out" && ! grep -q $'\e' <<<"$va_out" \
  && ! grep -q 'notes error' <<<"$va_out"; va_t "list prints the notes" $?
va_w vice proj undo 1 >/dev/null; rm -f "$VA/calls" "$VA/look.calls"
va_w vice proj test >/dev/null 2>&1; [ "$(wc -l < "$VA/calls")" = 1 ] && [ ! -e "$VA/look.calls" ]; va_t "test judges only, without the lookup" $?
va_rm; jq -nc --argjson b "$VA_BACK" '{id: 1, at: "x", thread: "cap", prompt: "p", question: "q", items: [$b], card: null, result: "stopped", error: null}' > "$VAL"
va_out="$(va_w vice proj)" && grep -q '^1 x stopped$' <<<"$va_out" && grep -q 'back: count the rows' <<<"$va_out"; va_t "an old line still prints" $?
va_reply "{\"items\":[$VA_BACK],\"card\":null}"; rm "$VA/look.reply"
va_out="$(va_hook)" && [ -z "$va_out" ]; va_t "an old back stop still counts" $?

# shipyard rules vice
printf 'Page of proj.\n' > "$VAH/proj/page.md"
va_ver="$(jq -r .version "$va_root/.claude-plugin/plugin.json")"; va_sha="$(sha256sum "$va_root/rules/vice-chat.md" | cut -c1-8)"
va_out="$(cd "$VAR" && va_w rules vice)" && [ "$va_out" = "$(printf 'Rules %s %s\n' "$va_ver" "$va_sha"; cat "$va_root/rules/vice-chat.md")" ] \
  && (cd "$VAR" && va_w rules) | grep -q 'Page of proj'; va_t "rules vice: the chat's rules, no project page" $?
va_out="$(va_w rules nope 2>&1)"; [ $? -eq 2 ] && { va_out="$(va_w rules vice more 2>&1)"; [ $? -eq 2 ]; }; va_t "rules with another word is a usage error" $?
[ "$(wc -w < "$va_root/rules/vice-chat.md")" -le 700 ]; va_t "the chat's rules are at most 700 words" $?
grep -qF "Name it after a famous person of the project's field, no longer alive, that no captain or sailor has" "$va_root/rules/vice-chat.md" && grep -qxF "Say captain and sailor; commands keep the old names." "$va_root/rules/vice-chat.md"; va_t "the vice admiral says sailor and names a captain after a famous person of the field" $?

# aim big: every role carries it, short, with its brake
ab_part() { awk -v h="## $2" '$0 == h { f = 1; next } /^## / { f = 0 } f' "$va_root/$1" | tr -s '[:space:]' ' '; }
ab_has() { # LABEL TEXT PHRASE...
  local l="$1" t="$2" p ok=0; shift 2
  [ "$(wc -w <<<"$t")" -le 160 ] || ok=1
  for p in "$@"; do grep -qF -- "$p" <<<"$t" || ok=1; done; va_t "$l" "$ok"
}
ab_has "a captain aims ten times further, never wider, with a proof" "$(ab_part rules/commander.md 'Aim for the big version, and prove it')" \
  'His ask is the floor: less is failure' 'A small fix stays small' 'ten times past his ask' 'Never wider: nothing he did not ask for, no more spend, no rule on this page skipped' \
  '`prove` checks his ask and what may not break' 'load `be-delusional` and `be-superintelligent` when installed' 'his message approved the mission' '`aim` goes on every piece with its number, `small` on a small fix; missing it never blocks a piece' 'is the first piece' 'why not today?' 'Keep waits set by him, this page or outsiders' 'Report how far past his ask' 'Never lower a check'
ab_has "a sailor delivers full strength inside its files, honestly" "$(ab_part agents/claude-implementer.md Aim)" \
  'full strength' 'same requirements, same files' 'name the check' 'a trivial change needs none' 'report the number you reached' 'a weakened check is not'
ab_has "the vice admiral never makes the ask smaller" "$(grep -F 'Never make his ask smaller' "$va_root/rules/vice-chat.md")" \
  'larger than a small fix' '`be-delusional` and `be-superintelligent`, when installed' 'aim with a number' 'never wider; you add no scope' 'why not today?' 'keep the waits he set' 'send at once what waits for nobody'

# --- [fleet-sweep] shipyard sweep (sw_, R2-R7): a temp HOME and WARCAMP_HOME, a fake gh, no network ---------------------
SW="$BOX/sw_"; sw_wcs="$WCS"; sw_h="$SW/home"; sw_wh="$SW/wh"; sw_p="$SW/proj"; sw_w="$SW/trees/job"; sw_c="$sw_w.soldier"
sw_g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
sw_prs() { # sw_prs FILE HOURS-AGO
  jq -nc --arg h "$(sw_g -C "$sw_w" rev-parse HEAD)" --arg at "$(date -u -d "$2 hours ago" +%Y-%m-%dT%H:%M:%SZ)" \
    '[{number:7,state:"MERGED",headRefOid:$h,commits:[{oid:$h}],mergedAt:$at}]' > "$SW/$1"; }
sw_new() {
  rm -rf "$SW"; mkdir -p "$SW/bin" "$sw_h" "$sw_wh/proj" "$sw_wh/.threads/1" "$sw_p/src" "$sw_p/docs/specs"
  cat > "$SW/bin/gh" <<'EOF2'
#!/usr/bin/env bash
st="$(dirname "$0")/.."; [ ! -e "$st/gh-fail" ] || { printf 'HTTP 502: bad gateway\n' >&2; exit 1; }
if [[ "$*" == *--search* ]]; then f=found; else f=prs; fi; cat "$st/$f" 2>/dev/null || printf '[]\n'
EOF2
  chmod +x "$SW/bin/gh"
  sw_g -C "$sw_p" init -q; printf 'one\n' > "$sw_p/src/a.txt"; printf '# plan\n' > "$sw_p/docs/specs/p.md"; sw_g -C "$sw_p" add -A; sw_g -C "$sw_p" commit -qm one
  sw_g -C "$sw_p" worktree add -q -b s/rex-job "$sw_w"; printf 'two\n' > "$sw_w/src/a.txt"; sw_g -C "$sw_w" commit -qam two
  cp -a "$sw_w" "$sw_c"
  printf '%s\n' "$sw_p" > "$sw_wh/proj/path"; printf '%s\n' "$sw_w" > "$sw_wh/.threads/1/worktree"; : > "$sw_wh/.threads/1/lock"
  printf '{"event":"start","id":"job","sailor":"rex","branch":"s/rex-job"}\n' > "$sw_wh/proj/queue.jsonl"
  mkdir -p "$sw_p/.charles/runs/r1" "$sw_w/.charles"; printf 'note\n' > "$sw_w/.charles/note"; head -c 1100000 /dev/zero > "$sw_w/.charles/big.log"
  printf -- '- spec: %s/docs/specs/p.md\n\n## Outcome\n\ndone\n' "$sw_w" > "$sw_p/.charles/runs/r1/RUN.md"
  sw_prs prs 48
}
sw_run() { sw_out="$(env HOME="$sw_h" WARCAMP_HOME="$sw_wh" PATH="$SW/bin:$PATH" timeout 60 bash "$sw_wcs" sweep "$@" 2>&1)"; sw_rc=$?; }
sw_t() { if [ "$2" -eq 0 ]; then printf '  PASS  sweep: %s\n' "$1"; pass=$((pass+1)); else printf '  FAIL  sweep: %s: rc=%s %s\n' "$1" "${sw_rc:-}" "${sw_out:-}"; fail=$((fail+1)); fi; }
sw_kept() { # sw_kept LABEL REASON: the pair is still there and the line says why
  sw_run; [ "$sw_rc" -eq 0 ] && [ -d "$sw_w/src" ] && [ -e "$sw_c" ] && [[ "$sw_out" == *"kept: $sw_w  "*"$2"* ]] && [ ! -e "$sw_wh/sweep.jsonl" ]; sw_t "$1" $?; }
sw_gone() { sw_run; [ "$sw_rc" -eq 0 ] && [ ! -e "$sw_w" ] && [ ! -e "$sw_c" ] && [[ "$sw_out" == "removed: $sw_w and its copy (branch s/rex-job, #7)" ]]; sw_t "$1" $?; }
sw_snap() { find "$SW" -printf '%p %y %s %T@\n' | sort; }

sw_new; sw_before="$(sw_snap)"; sw_run --dry-run; sw_dry="$sw_out"
[ "$sw_rc" -eq 0 ] && [ "$(sw_snap)" = "$sw_before" ] && [[ "$sw_dry" == "removed: $sw_w and its copy "*"dry run: nothing changed" ]]; sw_t "a dry run says the same and changes nothing" $?
sw_gone "a merged, closed, idle, saved pair is removed"
[ "${sw_dry%$'\n'*}" = "$sw_out" ] && sw_g -C "$sw_p" rev-parse -q --verify s/rex-job >/dev/null && [ "$(sw_g -C "$sw_p" worktree list | wc -l)" = 1 ]
sw_t "the dry run's line was that one; the branch stays" $?
[ "$(cat "$sw_wh/proj/kept/s-rex-job.charles/note")" = note ] && [ ! -e "$sw_wh/proj/kept/s-rex-job.charles/big.log" ] \
  && jq -se 'length == 1 and .[0].branch == "s/rex-job" and (.[0].folders | length) == 2' "$sw_wh/sweep.jsonl" >/dev/null; sw_t "the run records are saved without big logs, the removal logged" $?
sw_run; [ "$sw_rc" -eq 0 ] && [ -z "$sw_out" ] && [ "$(wc -l < "$sw_wh/sweep.jsonl")" = 1 ]; sw_t "a second run does nothing" $?

# --- [sweep-kept: fleet-sweep] shipyard sweep: which pairs are kept, and why
sw_new; mv "$SW/prs" "$SW/found"; sw_gone "merged through another branch's pull request"
sw_new; sw_prs prs 23; sw_kept "merged less than 24 hours ago" "less than 24 hours"
sw_new; printf '[]\n' > "$SW/prs"; sw_kept "not merged" "no merged pull request"
sw_new; touch "$SW/gh-fail"; sw_kept "GitHub cannot be read" "cannot read GitHub"
sw_new; printf 'junk\n' > "$SW/prs"; sw_kept "GitHub answers junk" "unreadable reply"
sw_new; sed -i '/^## Outcome/d' "$sw_p/.charles/runs/r1/RUN.md"; sw_kept "an open run" "not closed"
sw_new; rm -r "$sw_p/.charles/runs"; sw_kept "no run" "no run found"
sw_new; : > "$sw_wh/proj/queue.jsonl"; sw_kept "a branch no sailor's job started" "no sailor's job"
for sw_d in "$sw_w" "$sw_c"; do
  sw_new; (cd "$sw_d/src" && exec sleep 30) & sw_bg=$!; sleep 0.2; sw_kept "a live process in ${sw_d##*/}" "process $sw_bg is using it"; kill "$sw_bg"
done
sw_new; sleep 30 < "$sw_c/src/a.txt" & sw_bg=$!; sleep 0.2; sw_kept "an open file in the copy" "process $sw_bg is using it"; kill "$sw_bg"
sw_new; flock -o "$sw_wh/.threads/1/lock" sleep 60 & sw_bg=$!; sleep 0.2; sw_run --dry-run; [[ "$sw_out" == *"kept: $sw_w  a live session"* ]]; sw_t "a dry run sees a live session" $?
sw_kept "a live session's lock" "a live session"; kill "$sw_bg"
sw_new; printf '{"branch":"s/rex-job"}\n' > "$sw_wh/.threads/1/turn"; sw_kept "a running turn" "a chat turn is running"
sw_new; : > "$sw_wh/.threads/1/unlanded"; sw_kept "the unlanded mark" "never landed"
sw_new; rm "$sw_wh/.threads/1/worktree"; sw_kept "a copy without state" "no state"
sw_new; printf 'three\n' > "$sw_w/src/a.txt"; sw_kept "an unsaved code file" "unsaved: src/a.txt"
sw_new; printf 'three\n' > "$sw_c/src/new.txt"; sw_kept "an unsaved file in the copy" "unsaved: src/new.txt"
sw_new; sw_g -C "$sw_w" update-index --assume-unchanged src/a.txt; printf 'three\n' > "$sw_w/src/a.txt"; sw_kept "a change the index hides" "unsaved: src/a.txt"
sw_new; printf 'three\n' > "$sw_w/src/a.txt"; sw_g -C "$sw_w" add src/a.txt; printf 'two\n' > "$sw_w/src/a.txt"; sw_kept "content only in the index" "(staged)"
sw_new; printf 'other\n' > "$sw_w/docs/specs/q.md"; sw_kept "another plan file is not the job's plan" "unsaved: docs/specs/q.md"
sw_new; printf 'one\n' > "$sw_w/src/old.txt"; printf 'one\n' > "$sw_c/src/a.txt"; sw_gone "content that a branch has is not unsaved"
sw_new; printf 'outcome of the run\n' >> "$sw_w/docs/specs/p.md"; printf 'sailor note\n' >> "$sw_c/docs/specs/p.md"
sw_before="$(sw_snap)"; sw_run --dry-run; [ "$(sw_snap)" = "$sw_before" ]; sw_t "a dry run saves no patch" $?
mkdir -p "$sw_wh/proj/kept"; printf 'earlier\n' > "$sw_wh/proj/kept/s-rex-job.patch"
sw_gone "an unsaved plan does not keep the pair"
grep -qx '+outcome of the run' "$sw_wh/proj/kept/s-rex-job.2.patch" && grep -qx '+sailor note' "$sw_wh/proj/kept/s-rex-job.copy.patch" \
  && [ "$(cat "$sw_wh/proj/kept/s-rex-job.patch")" = earlier ] && sw_g -C "$sw_p" apply --check "$sw_wh/proj/kept/s-rex-job.2.patch"; sw_t "and is saved as patches, an earlier one left alone" $?
sw_new; printf 'x\n' >> "$sw_w/docs/specs/p.md"; : > "$sw_wh/proj/kept"; sw_kept "a patch that cannot be saved" "cannot tell"
sw_new; mv "$sw_c" "$SW/elsewhere"; ln -s "$SW/elsewhere" "$sw_c"; sw_kept "a symlinked copy" "a link"
[ -f "$SW/elsewhere/src/a.txt" ]; sw_t "and what it points at is untouched" $?
sw_new; rm "$sw_c/.git"; sw_kept "a folder that is not the copy" "not this worktree's copy"
sw_new; printf 'kept-out/\n' >> "$sw_p/.git/info/exclude"; sw_g -C "$sw_p" worktree add -q -b other "$sw_w/kept-out/in"; sw_kept "another worktree inside" "lies inside"
sw_new; sw_g -C "$sw_p" worktree lock "$sw_w"; sw_kept "a locked worktree" "locked"

# --- [sweep-files: captain-block fleet-sweep] shipyard sweep: ignored files, the lock, processes, the idle pass
# ignored files (R9)
sw_ex() { printf '%s\n' "$@" >> "$sw_p/.git/info/exclude"; }
for sw_d in "$sw_w" "$sw_c"; do
  sw_new; sw_ex .env; printf 'S=1\n' > "$sw_d/.env"; sw_kept "an ignored file in ${sw_d##*/}" "unsaved: .env (ignored)"
done
sw_run --dry-run; [[ "$sw_out" == *"unsaved: .env (ignored)"* ]]; sw_t "a dry run says so too" $?
sw_new; sw_ex cache/; mkdir -p "$sw_w/cache/node_modules/m"; printf 'x\n' > "$sw_w/cache/node_modules/m/i"; printf 'S=1\n' > "$sw_w/cache/.env"; sw_kept "an ignored file beside a rebuilt folder" "unsaved: cache/.env (ignored)"
rm "$sw_w/cache/.env"; sw_gone "a rebuilt folder inside an ignored one is not kept for"
sw_new; sw_ex data dist 'gen/' node_modules; mkdir -p "$sw_w/data" "$sw_p/data" "$sw_c/x/gen/schemas"
printf 'two\n' > "$sw_w/data/in-a-branch"; printf 'mine\n' | tee "$sw_w/data/in-main" > "$sw_p/data/in-main"
printf 's\n' > "$sw_c/x/gen/schemas/s"; ln -s "$SW" "$sw_w/node_modules"; sw_gone "ignored: in a branch, same in the main folder, rebuilt, or a link named so"
[ -d "$SW/bin" ]; sw_t "and the link is not followed" $?
sw_new; sw_ex dist; printf 'x\n' > "$sw_w/dist"; sw_kept "a file that only bears a rebuilt folder's name" "unsaved: dist (ignored)"
sw_new; sw_ex data; mkdir "$sw_w/data"; printf 'mine\n' > "$sw_w/data/f"; ln -s "$sw_w/data" "$sw_p/data"; sw_run --dry-run; [[ "$sw_out" == *"unsaved: data/f (ignored)"* ]]; sw_t "a dry run sees through such a link" $?; sw_kept "the main folder only links back to it" "unsaved: data/f (ignored)"

# submodule and index.lock (R12)
sw_new; : > "$(sw_g -C "$sw_w" rev-parse --absolute-git-dir)/index.lock"; sw_kept "an index.lock" "index.lock"
sw_new; sw_g -C "$sw_w" update-index --add --cacheinfo "160000,$(sw_g -C "$sw_w" rev-parse HEAD),sub"; sw_g -C "$sw_w" commit -qm sub; mkdir "$sw_w/sub" "$sw_c/sub"; sw_prs prs 48
sw_run --dry-run; [[ "$sw_out" == *"kept: $sw_w  it has a submodule"* ]]; sw_t "a submodule, in a dry run" $?
sw_kept "a submodule" "it has a submodule"; [ ! -e "$sw_wh/proj/kept" ]; sw_t "and nothing is saved first" $?

# GitHub without the lock, then everything again under it (R10)
sw_new; printf '#!/bin/bash\nflock -n %q true && touch %q\ncat %q\n' "$sw_wh/.handout.lock" "$SW/free" "$SW/prs" > "$SW/bin/gh"; sw_gone "a pair is removed after GitHub"; [ -e "$SW/free" ]; sw_t "GitHub is asked without the hand-out's lock" $?
sw_new; printf '#!/bin/bash\n[ -e %q ] || { touch %q; cd %q; echo n > src/b; git add src; git -c user.name=t -c user.email=t@t commit -qm n; }\ncat %q\n' "$SW/once" "$SW/once" "$sw_w" "$SW/prs" > "$SW/bin/gh"; sw_kept "HEAD moved while GitHub was asked" "it changed while"
sw_git() { printf '#!/bin/bash\ncase "$*" in *"%s"*) %s ;; esac\nexec %q "$@"\n' "$1" "$2" "$(command -v git)" > "$SW/bin/git"; chmod +x "$SW/bin/git"; }
sw_back() { [ -f "$sw_w/src/a.txt" ] && [ -f "$sw_c/src/a.txt" ] && [ ! -e "$sw_w.sweeping" ] && [ ! -e "$sw_c.sweeping" ] && sw_g -C "$sw_w" status >/dev/null && [ "$(sw_g -C "$sw_p" worktree list | grep -c sweeping)" = 0 ]; }
sw_new; sw_git 'worktree move' "echo late > $(printf %q "$sw_c")/src/late.txt"; sw_kept "a file written after the first look" "unsaved: src/late.txt"
sw_back && [ "$(cat "$sw_c/src/late.txt")" = late ]; sw_t "both get their old names back, with the file" $?
rm "$SW/bin/git" "$sw_c/src/late.txt"; sw_gone "the next run removes it"
[ "$(ls -d "$sw_wh"/proj/kept/*.charles | wc -l)" = 1 ] && jq -se --arg f "$sw_w/.charles/big.log" '.[0].left_out == [$f]' "$sw_wh/sweep.jsonl" >/dev/null; sw_t "the earlier save of the records is used again, the big log is named (R13)" $?
sw_new; sw_git 'worktree move' "echo more >> $(printf %q "$sw_w")/.charles/note"; sw_kept "a record written after its save" "changed during"
sw_new; sw_git 'worktree move' "(cd $(printf %q "$sw_c") && exec sleep 5 >/dev/null 2>&1) & sleep 0.3"; sw_kept "a process that came after the first look" "is using it"; sw_back; sw_t "and the names are back" $?
sw_new; flock "$sw_wh/.sweep.lock" sleep 3 & sw_bg=$!; sleep 0.2; sw_run; [ "$sw_out" = "another sweep is running" ] && [ -d "$sw_w" ]; sw_t "two sweeps never run at once" $?; wait "$sw_bg"

# a sweep that stops half way (R11)
sw_die() { sw_git "$1" "$2 kill -9 \$PPID; exit 1"; sw_run; rm "$SW/bin/git"; }
sw_real="$(command -v git)"
sw_new; sw_die 'worktree move' "$(printf '%q' "$sw_real") \"\$@\";"; [ -d "$sw_w.sweeping" ] && [ ! -e "$sw_w" ]; sw_t "killed after the rename" $?
touch "$SW/gh-fail"; sw_kept "the next run puts it back" "put back"; sw_back; sw_t "as it was" $?
sw_new; sw_die 'worktree remove' ""; [ ! -e "$sw_w.sweeping" ] && [ ! -e "$sw_c.sweeping" ] && [ ! -e "$sw_wh/sweep.jsonl" ]; sw_t "killed with git's entry left" $?
sw_g -C "$sw_p" worktree add -q -b gone "$SW/trees/gone"; rm -rf "$SW/trees/gone"
sw_run; [[ "$sw_out" == "removed: $sw_w (finished"* ]] && [ "$(wc -l < "$sw_wh/sweep.jsonl")" = 1 ] && [ "$(sw_g -C "$sw_p" worktree list | grep -c -e sweeping -e '\[gone\]')" = 1 ] && [ -z "$(ls "$sw_wh/.sweeping")" ]; sw_t "is finished, others' entries stay" $?
sw_new; sw_die 'worktree move' "$(printf '%q' "$sw_real") \"\$@\";"
sw_f="$(echo "$sw_wh"/.sweeping/*.json)"; jq -c '.stage = "checked"' "$sw_f" > "$SW/j" && cp "$SW/j" "$sw_f"; mv "$sw_c" "$sw_c.sweeping"; rm -r "$sw_w.sweeping/src"
sw_run; [ ! -e "$sw_w.sweeping" ] && [ ! -e "$sw_c.sweeping" ] && [ "$(wc -l < "$sw_wh/sweep.jsonl")" = 1 ]; sw_t "a checked pair with half its files gone is deleted to the end" $?
sw_new; sw_git 'worktree remove' "cp $(printf %q "$sw_wh")/.sweeping/*.json $(printf %q "$SW")/j; echo no >&2; exit 1"; sw_run; rm "$SW/bin/git"
[[ "$sw_out" == "unfinished: $sw_w  "* ]] && [[ "$sw_out" != *kept:* ]]; sw_t "a removal that cannot finish never says kept" $?
sw_run; cp "$SW/j" "$sw_wh/.sweeping/again.json"; sw_run; [ "$(wc -l < "$sw_wh/sweep.jsonl")" = 1 ] && [ -z "$(ls "$sw_wh/.sweeping")" ]; sw_t "and its log line is written once" $?
sw_new; sw_ex node_modules; for sw_d in "$sw_w" "$sw_c"; do mkdir -p "$sw_d/node_modules/ro"; touch "$sw_d/node_modules/ro/f"; chmod 555 "$sw_d/node_modules/ro"; done; sw_gone "read-only folders in both"
[ ! -e "$sw_w.sweeping" ] && [ ! -e "$sw_c.sweeping" ]; sw_t "leave nothing behind" $?

# processes that cannot be looked into (R14)
sw_new; python3 -c 'import ctypes,time; ctypes.CDLL(None).prctl(4,0); time.sleep(20)' "--dir=$sw_c" & sw_bg=$!; sleep 0.5; sw_kept "a closed process that names the copy" "process $sw_bg is using it"; kill "$sw_bg"
sw_new; python3 -c 'import ctypes,os,time
if os.fork() == 0: ctypes.CDLL(None).prctl(4,0); os._exit(0)
time.sleep(60)' & sw_bg=$!; sleep 0.5; sw_gone "a closed zombie keeps nothing"; kill "$sw_bg"
sw_out="$(python3 -I -B - "$(dirname "$WCS")/warcamp-sweep.py" 2>&1 <<'EOF2'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("s", sys.argv[1]); s = importlib.util.module_from_spec(spec); spec.loader.exec_module(s)
ours = "1 0 259:7 / /data rw - ext4 d rw\n2 1 259:7 /wt /data/wt rw shared:1 - ext4 d rw\n3 0 0:22 / /proc rw - proc proc rw\n"
def got(row): return s.bound(row + "\n", ours, ["/data/wt/job", "/data/wt/job.soldier"])
assert got("9 8 259:7 /wt/job /app rw - ext4 d rw")
assert got("9 8 259:7 /wt/job.soldier/src /s rw master:1 - ext4 d rw")
assert not got("9 8 259:7 /wt/job2 /app rw - ext4 d rw")
assert not got("9 8 259:7 /wt /app rw - ext4 d rw")
assert not got("9 8 8:1 /wt/job /app rw - ext4 d rw")
assert not got("9 8 0:99 / / rw - overlay overlay rw\n10 9 0:22 / /proc rw - proc proc rw")
def held(row):
    s.roster.read = lambda path: ours + row + "\n"
    s.os.listdir = lambda path: []  # no process: only the mounts speak
    try: s.in_use(["/data/wt/job", "/data/wt/job.soldier"])
    except s.Keep as e: return str(e) == "something is mounted inside it"
assert held("9 8 8:1 /mine /data/wt/job/data rw - ext4 e rw")
assert held("9 8 8:1 / /data/wt/job.soldier/a\\040b rw - ext4 e rw")
assert not held("9 8 8:1 /mine /data/wt/job2 rw - ext4 e rw")
import io, os, tempfile
plain = "1 0 259:4 / / rw - ext4 d rw\n"  # a disk mounted whole
assert s.bound("9 8 259:4 /wt/job /mnt rw - ext4 d rw\n", plain, ["/wt/job"])
assert not s.bound(plain, plain, ["/wt/job"])
# a sandbox that can be looked into, but knows the copy as /mnt
s.roster.read = lambda path: plain
listdir, readlink, lstat = os.listdir, os.readlink, os.lstat
s.os.listdir = lambda path: ["1"] if path == "/proc" else []
s.os.readlink = lambda path: "/mnt"
s.open = lambda path, mode: io.BytesIO(b"9 8 259:4 /wt/job.soldier /mnt rw - ext4 d rw\n")
try: s.in_use(["/wt/job", "/wt/job.soldier"]); assert False
except s.Keep as e: assert str(e) == "process 1 is using it"
s.os.listdir, s.os.readlink = listdir, readlink
# another user's folder, also in one that tools rebuild
with tempfile.TemporaryDirectory() as d:
    os.makedirs(d + "/node_modules/x"); s.walked(d)
    s.os.lstat = lambda path: os.stat_result((*(st := lstat(path))[:4], st[4] + str(path).endswith("/x"), *st[5:]))
    try: s.walked(d); assert False
    except s.Keep as e: assert str(e) == "another user's folder inside it: node_modules/x"
    finally: s.os.lstat = lstat
print("ok")
EOF2
)"; [ "$sw_out" = ok ]; sw_t "a mount of either folder, or inside one, is told from others; so is another user's folder" $?

# what the second review found (R17-R22)
for sw_d in "$sw_w" "$sw_c"; do
  sw_new; sw_g init -q "$sw_d/src"; printf 'only here\n' > "$sw_d/src/n"; sw_g -C "$sw_d/src" add n; sw_g -C "$sw_d/src" commit -qm x; rm "$sw_d/src/n"
  sw_kept "a repository in a tracked folder of ${sw_d##*/}" "a repository inside it: src"
done
sw_new; sw_ex node_modules; mkdir -p "$sw_w/node_modules/m/.git"; sw_gone "a repository in a rebuilt folder keeps nothing"
sw_new; sw_g -C "$sw_p" worktree add -q -b old "$SW/trees/shared"; rm -rf "$SW/trees/shared"; sw_g init -q "$SW/r2"; sw_g -C "$SW/r2" commit -q --allow-empty -m x; sw_g -C "$SW/r2" worktree add -q -b mine "$SW/trees/shared"
cp "$SW/trees/shared/.git" "$SW/was"; sw_git 'worktree move' "touch $(printf %q "$sw_c")/src/late.txt"; sw_run; sw_back && [ -e "$sw_c/src/late.txt" ] && cmp -s "$SW/was" "$SW/trees/shared/.git"; sw_t "putting a pair back leaves another project's worktree alone" $?
sw_new; sw_die 'worktree move' "mv $(printf '%q %q' "$sw_w" "$sw_w.sweeping");"; [ -d "$sw_w.sweeping" ] && touch "$SW/gh-fail" && sw_run && sw_back; sw_t "killed between the rename and git's note of it: put back" $?
sw_new; sw_die 'worktree move' "$(printf '%q' "$sw_real") \"\$@\";"; mv "$sw_w.sweeping" "$sw_w" && touch "$SW/gh-fail" && sw_run && sw_back; sw_t "killed while putting back, before git's note of it: put back" $?
printf '#!/bin/bash\ncd "$1"; g=(%q -c user.name=t -c user.email=t@t); "${g[@]}" checkout -q --detach; printf "n\\n" > src/a.txt; "${g[@]}" commit -qam n\n' "$sw_real" > "$BOX/sw-detach"
sw_new; sw_git 'worktree move' "bash $(printf '%q %q' "$BOX/sw-detach" "$sw_w")"; sw_kept "a commit on no branch, made during the sweep" "sweep"; sw_back; sw_t "and the names are back" $?
sw_new; sw_g -C "$sw_p" worktree move "$sw_w" "$sw_w.sweeping"; sw_run; [ -d "$sw_w.sweeping" ] && [[ "$sw_out" == "kept: $sw_w.sweeping  its name ends in .sweeping"* ]]; sw_t "a folder that only bears the name of one set aside is told" $?
sw_new; sw_cond="$(sed -n '/w.sweeping" \]/s/ || continue$//p' "$(dirname "$WCS")/warcamp-claude.sh")"; mv "$sw_w" "$sw_w.sweeping"
(w="$sw_w"; n=0; [() { n=$((n+1)); if builtin [ "$n" = 3 ]; then mv "$w.sweeping" "$w"; fi; builtin [ "$@"; }; if eval "$sw_cond"; then exit 1; else builtin [ "$n" = 4 ]; fi); sw_t "a worktree put back between two looks of the launcher is not called gone" $?
sw_out="$(python3 -I - "$(dirname "$WCS")/warcamp-sweep.py" <<'EOF2'
import re, sys
print(*(w.strip('"(') for w in re.findall(r'os\.sync|"move"|"checked"\n|finish\(progress, job\)  #', open(sys.argv[1]).read())), sep="|")
EOF2
)"; [ "$(tr -d '\n"' <<<"$sw_out")" = 'os.sync|move|checked|os.sync|finish(progress, job)  #' ]; sw_t "saves reach the disk before the rename, the last check before the deletion" $?

# the idle pass (R6)
sw_idle() { sw_out="$(env HOME="$sw_h" WARCAMP_HOME="$sw_wh" PATH="$SW/bin:$PATH" WARCAMP_C13_DB="$SW/no-db" WARCAMP_C13_SETTINGS="$SW/no.json" WARCAMP_J5=/bin/false timeout 60 bash "$sw_wcs" idle pass 2>&1)"; sw_rc=$?; }
sw_new; sw_idle; [ "$sw_rc" -eq 0 ] && [ ! -e "$sw_w" ] && [ ! -e "$sw_c" ] && [ -s "$sw_wh/sweep.jsonl" ]; sw_t "the idle pass removes and logs" $?
sw_new; : > "$sw_wh/.sweep"; sw_idle; [ -d "$sw_w" ]; sw_t "the idle pass sweeps at most once an hour" $?
touch -d '61 minutes ago' "$sw_wh/.sweep"; sw_idle; [ ! -e "$sw_w" ]; sw_t "and again after it" $?
# held until the kernel lists the sweep as waiting for this very lock: slowness alone cannot pass it
sw_new; exec 8> "$sw_wh/.handout.lock"; flock 8; sw_ino="$(stat -c %i "$sw_wh/.handout.lock")"
sw_run 8>&- & sw_bg=$!; sw_waits=1
while kill -0 "$sw_bg" 2>/dev/null; do grep -q -- "-> .*:$sw_ino " /proc/locks && { sw_waits=0; break; }; sleep 0.05; done
[ "$sw_waits" -eq 0 ] && [ -e "$sw_w" ]; sw_ok=$?; exec 8>&-; wait "$sw_bg"
[ "$sw_ok" -eq 0 ] && [ ! -e "$sw_w" ]; sw_t "a removal waits for the hand-out's lock" $?
sw_new; printf 'waiting: x  why\n' > "$sw_wh/proj/waiting"; : > "$sw_wh/proj/queue.jsonl"
cp -r "$(dirname "$WCS")" "$SW/scripts"; printf 'raise SystemExit("boom")\n' > "$SW/scripts/warcamp-sweep.py"; sw_wcs="$SW/scripts/warcamp.sh"; sw_idle; sw_wcs="$WCS"
[ "$sw_rc" -eq 0 ] && [[ "$sw_out" == *boom* ]] && [ ! -s "$sw_wh/proj/waiting" ]; sw_t "a failed sweep does not stop the hand-out" $?

# the captain block (R7)
cb_w block proj on >/dev/null
for sw_cmd in 'shipyard sweep' 'bash ~/.local/bin/shipyard sweep' 'shipyard idle pass'; do cb_deny "refused: $sw_cmd" "$CB_PUSH" cap Bash "$(cb_cmd "$sw_cmd")"; done
cb_deny "refused: the script run by itself" claude-checker cap Bash "$(cb_cmd "python3 $(dirname "$WCS")/warcamp-sweep.py")"
cb_yes 'shipyard sweep --dry-run'
cb_w block proj off >/dev/null; cb_silent "passes with the block off: shipyard sweep" cap Bash "$(cb_cmd 'shipyard sweep')"
sw_out="$(bash "$WCS" help 2>&1)"; [[ "$sw_out" == *"sweep [--dry-run]"* ]] && grep -q 'shipyard sweep \[--dry-run\]' "$(dirname "$WCS")/../README.md"; sw_t "help and the README name it" $?

# --- [inspector] shipyard inspector (in_, R1-R7): temp WARCAMP_HOME, claude review box only, no network -------------
in_root="$(cd "$(dirname "$0")/.." && pwd)"; IN="$BOX/in_"; in_wh="$IN/wh"; in_app="$IN/app"; in_api="$IN/api"
mkdir -p "$in_wh" "$IN/tmp" "$IN/stub" "$IN/sleep" "$IN/nopy"
for d in app api solo twin/app; do
  env -u GIT_DIR git init -q -b main "$IN/$d"; env -u GIT_DIR git -C "$IN/$d" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -q --allow-empty -m base
  printf '.charles/\n' >> "$IN/$d/.git/info/exclude"; printf 'x\n' > "$IN/$d/change.txt"
done
printf 'plan\n' > "$IN/plan.md"
env -u GIT_DIR git -C "$in_app" worktree add -q -b side "$IN/linked"; mkdir -p "$IN/linked/deep"; printf 'y\n' > "$IN/linked/deep/change.txt"
in_w() { WARCAMP_HOME="$in_wh" bash "$in_root/scripts/warcamp.sh" "$@" 2>&1; }
in_t() { if [ "$2" -eq 0 ]; then echo "  PASS  inspector: $1"; pass=$((pass+1)); else echo "  FAIL  inspector: $1: ${in_out:-}"; fail=$((fail+1)); fi; }
in_is() { local rc="$1" want="$2"; shift 2; in_out="$(in_w inspector "$@")"; [ $? -eq "$rc" ] && [ "$in_out" = "$want" ]; }
in_snap() { { find "$in_wh" -printf '%p %y\n' | sort; find "$in_wh" -type f -exec cat {} + ; } | sha256sum; }
in_no() { # in_no LABEL TEXT args...: one REFUSED line with TEXT, exit 1, nothing written
  local l="$1" x="$2" before rc; shift 2; before="$(in_snap)"; in_out="$(in_w inspector "$@")"; rc=$?
  [ "$rc" -eq 1 ] && [[ "$in_out" == "REFUSED: "*"$x"* && "$in_out" != *$'\n'* ]] && [ "$(in_snap)" = "$before" ]; in_t "refuses $l" $?
}

# R1
in_w ship fleet "$in_app" "$in_api" >/dev/null; in_w ship lone "$IN/solo" >/dev/null
in_is 0 none app; in_t "none yet" $?
in_no "a project with no folder" "nope" nope "Ida Quill"
in_no "a path for a project" "app/.." app/.. "Ida Quill"
in_no "an empty name" name app ""
in_no "a blank name" name app "   "
in_no "61 characters" name app "$(printf 'a%.0s' {1..61})"
in_no "a name that is not printable" name app $'Ida\eQuill'
in_w inspector app "Ida Quill" >/dev/null && [ "$(cat "$in_wh/app/inspector")" = "Ida Quill" ] && in_is 0 "Ida Quill" app && in_is 0 "Ida Quill" api; in_t "set, shown by each repo of the ship" $?
in_no "a second one on the ship, naming the repo" "app" api "Bo Fenn"
in_is 0 none solo; in_t "another ship has none" $?
in_w inspector app "Ida Q" >/dev/null && in_is 0 "Ida Q" app; in_t "the own project's name can be replaced" $?
in_w inspector app off >/dev/null && [ ! -e "$in_wh/app/inspector" ] && in_is 0 none api && in_w inspector app off >/dev/null; in_t "off removes it, twice is fine" $?
in_w inspector api "$(printf 'b%.0s' {1..60})" >/dev/null && in_is 0 "$(printf 'b%.0s' {1..60})" app; in_t "60 characters fit, and a mate's counts" $?
in_w inspector app off >/dev/null; in_is 0 "$(printf 'b%.0s' {1..60})" app; in_t "off leaves a mate's file" $?
in_w inspector api off >/dev/null; in_w inspector app "Ida Quill" >/dev/null

# R2, R3: the review
in_run() { # in_run DIR -> in_out, in_rc, in_box, in_id
  in_out="$(env PATH="${in_path:-$PATH}" TMPDIR="$IN/tmp" WARCAMP_HOME="$in_wh" CHARLES_STATE_DIR="$IN/state" \
    bash "$in_root/scripts/codex-run.sh" --lane review --engine claude --dir "$1" --plan "$IN/plan.md" "check it" 2>&1)"; in_rc=$?
  in_box="$(sed -n 's/^charles-box: //p' <<<"$in_out")"; in_id="$(sed -n 's/^charles-run: //p' <<<"$in_out")"
}
in_start() { jq -cR --arg r "$in_id" 'fromjson? | select(.run == $r and .event == "start")' "$1/.charles/dispatches.jsonl"; }
in_heads() { sed -n 's/^\(charles-[a-z]*\):.*/\1/p' <<<"$in_out" | tr '\n' ' '; }
in_plain() { # the review as it was before there were inspectors
  [ "$in_rc" -eq 0 ] && [ "$(LC_ALL=C ls -A "$in_box" | tr '\n' ' ')" = ".charles-review-box changes.diff plan.md " ] \
    && [ "$(in_heads)" = "charles-run charles-dir charles-box " ] && in_start "$in_app" | jq -se 'length == 1 and (.[0] | has("inspector") | not)' >/dev/null
}
mkdir -p "$in_wh/app/ada" "$in_wh/api/bo"; printf 'Field: x\n' > "$in_wh/app/ada/agent.md"; printf 'Field: y\n' > "$in_wh/api/bo/agent.md"
in_rec() { jq -nc --arg r "$1" --arg at "$2" --arg w "$3" '{run:$r,at:$at,state:"done",wrong:$w}'; }
in_run "$in_app"; [ "$in_rc" -eq 0 ] && [ ! -e "$in_box/past.md" ] && [ "$(sed -n 's/^charles-inspector: //p' <<<"$in_out")" = "Ida Quill" ]; in_t "no past line: the header, no past.md" $?
{ for i in 01 02 03 04 05 06 07; do in_rec "a$i" "2026-01-${i}T00:00:00Z" "made-up slip $i"; done
  echo 'not json'; echo '[1]'; printf '{"run":"nul","at":"2026-01-30T00:00:00Z","state":"done","wrong":null}\n'
  in_rec dup 2026-01-20T00:00:00Z "made-up slip 09"; in_rec ctl 2026-01-21T00:00:00Z $'tab\there\e'; } > "$in_wh/app/ada/reflections.jsonl"
{ for i in 08 09 10 11 12 13 14; do in_rec "b$i" "2026-01-${i}T00:00:00Z" "made-up slip $i"; done
  in_rec long 2026-01-22T00:00:00Z "$(printf 'z%.0s' {1..120})"; } > "$in_wh/api/bo/reflections.jsonl"
in_want="$(printf -- '- %s\n' "$(printf 'z%.0s' {1..90})" 'tab here' 'made-up slip 09' 'made-up slip 14' 'made-up slip 13' 'made-up slip 12' 'made-up slip 11' 'made-up slip 10' 'made-up slip 08' 'made-up slip 07' 'made-up slip 06' 'made-up slip 05')"
in_run "$in_app"; [ "$(cat "$in_box/past.md")" = "$in_want" ]; in_t "past.md: newest 12 different lines of the whole ship, cleaned" $?
[ "$(in_heads)" = "charles-run charles-dir charles-box charles-inspector " ]; in_t "one more header line" $?
in_start "$in_app" | jq -se '.[0].inspector == "Ida Quill"' >/dev/null; in_t "the start event names it" $?
jq -nc --arg p "$(sed -n '/^PROMPT:$/,$p' <<<"$in_out" | sed 1d)" '{tool_name:"Agent",tool_input:{subagent_type:"cstack:claude-reviewer",prompt:$p}}' \
  | TMPDIR="$IN/tmp" bash "$in_root/hooks/claude-lane-receipt.sh"
jq -se --arg r "$in_id" 'map(select(.run == $r and .event == "end")) | length == 1 and .[0].inspector == "Ida Quill"' "$in_app/.charles/dispatches.jsonl" >/dev/null && [ ! -e "$in_box" ]; in_t "the receipt hook's end event carries it" $?
in_run "$IN/linked/deep"; [ "$(cat "$in_box/past.md")" = "$in_want" ] && [[ "$in_out" == *$'\ncharles-inspector: Ida Quill\n'* ]]; in_t "a linked worktree counts as its project" $?
touch "$IN/linked/.charles.toml"
jq -nc --arg d "$IN/linked" --arg p "charles-dir: $IN/linked
charles-plan: $IN/plan.md

check it" '{tool_name:"Agent",cwd:$d,tool_input:{subagent_type:"cstack:claude-reviewer",prompt:$p}}' > "$IN/hook.json"
in_out="$(env TMPDIR="$IN/tmp" WARCAMP_HOME="$in_wh" CHARLES_STATE_DIR="$IN/state" CHARLES_ENGINE=claude bash "$in_root/hooks/claude-lane-dispatch.sh" < "$IN/hook.json" | jq -r '.hookSpecificOutput.updatedInput.prompt')"
[[ "$in_out" == *$'\ncharles-inspector: Ida Quill\n'* ]]; in_t "the dispatch hook's rewritten prompt keeps the header" $?
rm "$IN/linked/.charles.toml"
in_run "$IN/twin/app"; [ "$in_rc" -eq 0 ] && [ ! -e "$in_box/past.md" ] && [[ "$in_out" != *charles-inspector* ]]; in_t "another repo with the same folder name gets nothing" $?
# other lanes and engines
in_out="$(env WARCAMP_HOME="$in_wh" CHARLES_STATE_DIR="$IN/state" bash "$in_root/scripts/codex-run.sh" --lane explore --engine claude --dir "$in_app" look 2>&1)"; in_id="$(sed -n 's/^charles-run: //p' <<<"$in_out")"
in_start "$in_app" | jq -se 'length == 1 and (.[0] | has("inspector") | not)' >/dev/null && [[ "$in_out" != *charles-inspector* ]]; in_t "an explore lane gets no inspector" $?
printf '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && echo ok > "$2"; [ "$1" = -C ] && ls "$2" > "%s"; shift; done\n' "$IN/codex-box" > "$IN/stub/codex"; chmod +x "$IN/stub/codex"
env PATH="$IN/stub:$PATH" TMPDIR="$IN/tmp" WARCAMP_HOME="$in_wh" CHARLES_STATE_DIR="$IN/state" bash "$in_root/scripts/codex-run.sh" --lane review --engine terra --dir "$in_app" --plan "$IN/plan.md" t >/dev/null 2>&1
[ "$(tr '\n' ' ' < "$IN/codex-box")" = "changes.diff plan.md " ] && ! tail -2 "$in_app/.charles/dispatches.jsonl" | grep -q inspector; in_t "a codex review gets neither past.md nor the field" $?

# R4
in_show() { in_out="$(in_w show fleet --json)"; }
in_run "$IN/linked/deep"; in_show
jq -e '.projects[] | select(.project == "app") | .reviewing | any(.branch != null and .inspector == "Ida Quill")' <<<"$in_out" >/dev/null; in_t "show --json: a real review of a linked worktree is listed" $?
in_ts() { date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ; }
in_ev() { jq -nc --arg e "$1" --arg l "$2" --arg r "$3" --arg ts "$(in_ts "$4")" '{event:$e,lane:$l,run:$r,ts:$ts} + (if $e == "start" then {branch:("br-" + $r),flow_run_id:("flow-" + $r),inspector:"Ida Quill"} else {} end)'; }
{ echo 'broken'; echo '[]'; in_ev start review live '1 hour ago'; in_ev start review old '121 minutes ago'; in_ev start review over '1 minute ago'; in_ev end review over now
  in_ev start implement work now; printf '{"event":"start","lane":"review","run":"bare","ts":"%s"}\n' "$(in_ts now)"; } > "$in_app/.charles/dispatches.jsonl"
in_show; jq -e '.problems == [] and (.projects | map(.inspector) == ["Ida Quill","Ida Quill"])
  and (.projects[] | select(.project == "app") | .reviewing | length == 2
       and (.[0] | .branch == "br-live" and .run == "flow-live" and .inspector == "Ida Quill" and (.at | type == "string"))
       and (.[1] | .branch == null and .run == null and .inspector == null and (.at | type == "string")))
  and (.projects[] | select(.project == "api") | has("reviewing") | not)' <<<"$in_out" >/dev/null; in_t "show --json: inspector and the running reviews only" $?
in_out="$(in_w show fleet)"; [ "$(grep -c '^[a-z].*inspector Ida Quill' <<<"$in_out")" -eq 2 ]; in_t "show names it on each project's line" $?
: > "$in_app/.charles/dispatches.jsonl"; in_w inspector app off >/dev/null; in_show
jq -e '.projects | length == 2 and all(.[]; (has("inspector") or has("reviewing")) | not)' <<<"$in_out" >/dev/null; in_t "show: both keys left out when empty" $?

# R6
in_run "$in_app"; in_plain; in_t "no inspector set: box, prompt and events as before" $?
in_w inspector app "Ida Quill" >/dev/null
printf '#!/usr/bin/env bash\nexit 127\n' > "$IN/nopy/python3"; printf '#!/usr/bin/env bash\nsleep 40\n' > "$IN/sleep/python3"; chmod +x "$IN/nopy/python3" "$IN/sleep/python3"
in_path="$IN/nopy:$PATH"; in_run "$in_app"; in_plain; in_t "python missing: a normal review" $?
in_path="$IN/sleep:$PATH"; in_t0=$SECONDS; in_run "$in_app"; in_plain && [ $((SECONDS - in_t0)) -le 20 ]; in_t "over 10 seconds: a normal review, not late" $?
unset in_path
rm "$in_wh/app/ada/reflections.jsonl"; mkdir "$in_wh/app/ada/reflections.jsonl"
in_run "$in_app"; in_plain; in_t "an unreadable record: a normal review" $?
rmdir "$in_wh/app/ada/reflections.jsonl"; printf '{"run":\n\377\n' > "$in_wh/app/ada/reflections.jsonl"; : > "$in_wh/api/bo/reflections.jsonl"
in_run "$in_app"; [ "$in_rc" -eq 0 ] && [ ! -e "$in_box/past.md" ]; in_t "broken JSON: the review runs, no past.md" $?

# R5, R7
grep -q 'past\.md' "$in_root/agents/claude-reviewer.md" && grep -qi 'every case' "$in_root/agents/claude-reviewer.md"; in_t "the reviewer is told about past.md" $?
grep -q 'shipyard inspector <project>' "$in_root/README.md" && grep -q 'past\.md' "$in_root/README.md" && grep -q '^#   shipyard .*inspector' "$in_root/scripts/warcamp.sh" \
  && [[ "$(bash "$in_root/scripts/warcamp.sh" help 2>&1)" == *'inspector <project>'* ]]; in_t "the README, the header and the usage line name it" $?
[ "$(grep -c '`warcamp` is the old name' "$in_root/README.md")" -eq 1 ]; in_t "the README says once that warcamp still works" $?
in_v="$(jq -r .version "$in_root/.claude-plugin/plugin.json")"
[[ "$in_v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && jq -e --arg v "$in_v" '.metadata.version == $v and .plugins[0].version == $v' "$in_root/.claude-plugin/marketplace.json" >/dev/null; in_t "one version in all three places" $?

# --- [fault-cases] past runs into fault cases: fault-cases.py ------------------
FC="$BOX/fc é"; FCR="$FC/repo"; FCO="$FC/out"; FCS="$REPO_ROOT/scripts/fault-cases.py"; mkdir -p "$FC/bin" "$FC/tmp" "$FC/chats/p/subagents"
fc_git() { sl_git -C "$FCR" "$@"; }
fc_t() { if [ "$2" -eq 0 ]; then echo "  PASS  fault-cases: $1"; pass=$((pass+1)); else echo "  FAIL  fault-cases: $1: $(tail -c 1500 <<<"$fc_out")"; fail=$((fail+1)); fi; }
sl_git init -q -b main "$FCR"; mkdir -p "$FCR/docs"; printf '.charles/\nprivate/\n' > "$FCR/.gitignore"
echo base > "$FCR/app"; echo '# plan é' > "$FCR/docs/p q.md"; fc_git add -A; fc_git commit -qm base; fc_base="$(fc_git rev-parse HEAD)"
echo broken > "$FCR/app"; fc_git commit -qam work; fc_head="$(fc_git rev-parse HEAD)"
echo fixed > "$FCR/app"; echo '# later plan' > "$FCR/docs/p q.md"; fc_git commit -qam fix; fc_merge="$(fc_git rev-parse HEAD)"
fc_git update-ref refs/remotes/origin/main "$fc_base"
fc_run() { # fc_run ID [PROOF] [MERGE]
  mkdir -p "$FCR/.charles/runs/$1"
  { printf '# Run %s\n\n- flow: feature\n- spec: docs/p q.md\n\n## Phases\n\n' "$1"
    [ -z "${2:-}" ] || printf -- '- [00:20Z] review\n  ```\n%s\n  ```\n' "$2"
    [ -z "${3:-}" ] || printf -- '- [00:30Z] ship\n  ```\nmerge commit: %s\n  ```\n' "$3"
    printf '\n## Open items\n'; } > "$FCR/.charles/runs/$1/RUN.md"
}
fc_ev() { # fc_ev FLOW REVIEW-RUN HEAD RC [FINDINGS-JSON]: a review's start and end
  jq -nc --arg f "$1" --arg r "$2" --arg h "$3" --arg d "$FCR" --argjson rc "$4" --argjson x "${5:-null}" \
    '{ts:"2026-01-01T00:00:00Z",event:"start",lane:"review",run:$r,dir:$d,flow_run_id:$f} + (if $h == "" then {} else {head:$h} end)
     | ., (. + {event:"end",rc:$rc} + (if $x == null then {} else {review:{verdict:"GAPS FOUND",findings:$x}} end))' >> "$FCR/.charles/dispatches.jsonl"
}
fc_f() { jq -nc --arg t "$1" --arg r "$2" --arg f "${3:-app}" '{severity:"Required",title:$t,file:$f,line:1,repro:$r}'; }
fc_all="[$(fc_f 'é real' '`grep -q fixed app`' "$FCR/app:9"),$(fc_f passes true app:7 | jq -c '.line = null'),$(fc_f 'always fails' false),$(fc_f none 'none (by eye)'),$(fc_f slow 'sleep 30'),$(fc_f missing 'grep -q fixed app || no-such-command-fc'),{\"severity\":\"Nit\",\"title\":\"nit\",\"file\":null,\"line\":null,\"repro\":null}]"
fc_run r-ok '1 proven, 0 dropped; open: 0' "$fc_merge"
printf '{"base":"%s","merge_commit":null}\n' "$fc_base" > "$FCR/.charles/runs/r-ok/mission.json"
fc_ev r-ok rv-ok "$fc_head" 0 "$fc_all"
fc_run r-saved; jq -nc --arg h "$fc_head" --argjson x "[$(fc_f saved false)]" '{kind:"review",run:"rv-saved",flow_run_id:"r-saved",commit:$h,rc:0,ts:"t",findings:$x}' > "$FCR/.charles/records.jsonl"
echo '{"kind":"review","run":"rv-f","flow_run_id":"s-failed","rc":1,"findings":[]}' >> "$FCR/.charles/records.jsonl"
printf '{"torn' >> "$FCR/.charles/records.jsonl"
sed -i "s|^- spec: .*|- spec: $FCR/docs/p q.md|" "$FCR/.charles/runs/r-saved/RUN.md"
printf '{"merge_commit":"%s"}\n' "$fc_merge" > "$FCR/.charles/runs/r-saved/mission.json"
jq -nc --arg h "$fc_base" '{ts:"t",event:"start",lane:"implement",run:"i",flow_run_id:"r-saved",head:$h}' >> "$FCR/.charles/dispatches.jsonl"
fc_run r-chat; fc_ev r-chat rv-chat "$fc_head" 0
fc_report="$(printf 'Report.\n\n```json\n{"verdict":"GAPS FOUND","findings":[%s]}\n```' "$(fc_f 'from chat' false)")"
{ jq -nc '{type:"user",message:{role:"user",content:"charles-run: rv-chat\ncharles-dir: /x"}}'
  jq -nc --arg t "$fc_report" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; printf '{"torn'; } > "$FC/chats/p/subagents/agent-1.jsonl"
# a run whose id only starts the same, and a report cut before its block ends
fc_run r-cut; fc_ev r-cut rv-chat-2 "$fc_head" 0
{ jq -nc '{type:"user",message:{role:"user",content:[{type:"text",text:"charles-run: rv-chat-2"}]}}'
  jq -nc --arg t "$fc_report"$'\n```json\n{' '{type:"assistant",message:{role:"assistant",content:$t}}'; } > "$FC/chats/p/subagents/agent-2.jsonl"
{ jq -nc '{type:"user",message:{role:"user",content:"charles-run: rv-nowhere"}}'
  jq -nc --arg t "$fc_report" '{type:"assistant",message:{role:"assistant",content:$t}}'; } > "$FC/chats/p/subagents/agent-3.jsonl"
echo '{"event":"end","lane":"review","rc":0,"flow_run_id":"r-saved"}' >> "$FCR/.charles/dispatches.jsonl"
fc_run s-none; fc_run s-md 'clean; open: 0'
fc_run s-failed; fc_ev s-failed rv-f "$fc_head" 1
fc_run s-nohead; fc_ev s-nohead rv-n "" 0 '[]'
fc_run s-gone; fc_ev s-gone rv-g 0123456789abcdef 0 '[]'
fc_ev ../evil rv-e "$fc_head" 0 '[]'
fc_ev soldier:rex rv-s "$fc_head" 1
fc_hash() { find "$FCR" "$FC/chats" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum; }
printf '#!/usr/bin/env bash\necho "$*" >> "%s/bwrap.log"\nwhile [ $# -gt 0 ]; do case "$1" in --chdir) cd "$2"; shift 2 ;; --) shift; break ;; *) shift ;; esac; done\nexec "$@"\n' "$FC" > "$FC/bin/bwrap"; chmod +x "$FC/bin/bwrap"
fc_py() { fc_out="$(PATH="$FC/bin:$PATH" TMPDIR="$FC/tmp" python3 "$FCS" "$@" 2>&1)"; fc_rc=$?; }
fc_before="$(fc_hash)"
fc_py --out "$FCO" --chats "$FC/chats" "$FCR"; fc_sum="$fc_out"
fc_want='cases: 4
cases with a real finding: 0
skipped runs: 6
  RUN.md names a review, but there is no review event or saved review: 1
    repo/s-md
  no review: 1
    repo/s-none
  no review finished: 1
    repo/s-failed
  no reviewed commit recorded: 1
    repo/s-nohead
  reviewed commit is not in the repo: 1
    repo/s-gone
  unsafe run id: 1
    repo/../evil
past runs: 10
reviews outside any run (not counted): 1
log lines that cannot be read or name no review run: 2
chat reports of a review that no log names: 1'
[ "$fc_rc" -eq 0 ] && [ "$fc_sum" = "$fc_want" ]; fc_t "every run is a case or listed with its reason, and they add up" $?
fc_case() { echo "$FCO"/repo-*/"$1"; }
# a copy that loses one run on the way must still count it
mkdir -p "$FC/lossy"; cp "$REPO_ROOT"/scripts/{warcamp-reflect.py,warcamp-roster.py} "$FC/lossy/"
sed 's/skipped.setdefault("unsafe run id", \[\]).append(label)/pass/' "$FCS" > "$FC/lossy/fault-cases.py"
fc_out="$(python3 "$FC/lossy/fault-cases.py" --out "$FC/lost" "$FCR" 2>&1)"; grep -qx 'skipped runs: 5' <<<"$fc_out" && grep -qx 'past runs: 10' <<<"$fc_out"; fc_t "past runs counts the runs there are, so a lost one shows" $?
# squash-merged: the branch stood on work that reached main as another commit, and main moved on
FCS2="$FC/squash"; fc_sq() { sl_git -C "$FCS2" "$@"; }
sl_git init -q -b main "$FCS2"; echo base > "$FCS2/app"; fc_sq add -A; fc_sq commit -qm base; fc_sq checkout -qb w
echo earlier-work > "$FCS2/earlier"; fc_sq add -A; fc_sq commit -qm earlier; fc_sqb="$(fc_sq rev-parse HEAD)"
echo reviewed-work > "$FCS2/app"; fc_sq commit -qam piece; fc_sqh="$(fc_sq rev-parse HEAD)"
fc_sq checkout -q main; fc_sq merge -q --squash w >/dev/null; fc_sq commit -qm squashed; echo later-work > "$FCS2/later"; fc_sq add -A; fc_sq commit -qm later
fc_sq update-ref refs/remotes/origin/main HEAD; mkdir -p "$FCS2/.charles/runs/sq"; printf '{"base":"%s"}\n' "$fc_sqb" > "$FCS2/.charles/runs/sq/mission.json"
jq -nc --arg h "$fc_sqh" '{kind:"review",run:"rv-sq",flow_run_id:"sq",commit:$h,rc:0,ts:"t",findings:[]}' > "$FCS2/.charles/records.jsonl"
fc_py --out "$FC/sqout" "$FCS2"; fc_out="$(cat "$FC"/sqout/squash-*/sq/case.json)"
jq -e '.diff | contains("+reviewed-work") and (contains("earlier-work") or contains("later-work") | not)' <<<"$fc_out" >/dev/null; fc_t "a squash-merged run's diff is only the reviewed work, from its own base" $?
fc_out="$(python3 -I -B - "$FCS" "$FCS2" "$fc_sqb" "$fc_sqh" 2>&1 <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("f", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
repo, base, head = sys.argv[2:]
size = len(m.diff_for(repo, base, head))
m.reflect.MAX_DIFF = size
assert m.diff_for(repo, base, head) is not None
m.reflect.MAX_DIFF = size - 1
assert m.diff_for(repo, base, head) is None
PY
)"; fc_t "a diff from the base is kept at the size limit and left out one past it" $?
# without a mission base, only a lane that stood before the reviewed commit can give one
fc_sq checkout -q w; echo after-review > "$FCS2/after"; fc_sq add -A; fc_sq commit -qm after; fc_sqd="$(fc_sq rev-parse HEAD)"; fc_sq checkout -q main
fc_late() { # fc_late RUN [TS HEAD]...: a reviewed run with implement lanes at those heads
  local r="$1"; shift; mkdir -p "$FCS2/.charles/runs/$r"
  jq -nc --arg r "$r" --arg h "$fc_sqh" '{kind:"review",run:("rv-" + $r),flow_run_id:$r,commit:$h,rc:0,ts:"t",findings:[]}' >> "$FCS2/.charles/records.jsonl"
  while [ $# -gt 1 ]; do jq -nc --arg r "$r" --arg t "$1" --arg h "$2" '{ts:$t,event:"start",lane:"implement",run:"i",flow_run_id:$r,head:$h}' >> "$FCS2/.charles/dispatches.jsonl"; shift 2; done
}
fc_late same 1 "$fc_sqh"; fc_late child 1 "$fc_sqd"; fc_late aside 1 "$(fc_sq rev-parse main)"; fc_late short 1 "${fc_sqh:0:12}"
fc_late mixed 1 "$fc_sqh" 2 "$fc_sqb"
# mission.json copies its base from a lane, so it passes the same check
fc_late mnull; fc_late mlane 1 "$fc_sqb"
printf '{"base":"%s"}\n' "$fc_sqh" > "$FCS2/.charles/runs/mnull/mission.json"; printf '{"base":"%s"}\n' "$fc_sqd" > "$FCS2/.charles/runs/mlane/mission.json"
fc_py --out "$FC/late" "$FCS2"; fc_out="$(cat "$FC"/late/squash-*/{same,child,aside,short,mixed,mnull,mlane}/case.json)"
jq -se --arg b "$fc_sqb" 'length == 7 and all(.[0:4][]; .base == null and (.diff | contains("+reviewed-work") and (contains("after-review") or contains("later-work") | not)))
  and .[4].base == $b and .[5].base == null and .[6].base == $b' <<<"$fc_out" >/dev/null; fc_t "a lane's head or mission base is used only when it is a strict ancestor of the reviewed commit" $?
mkdir -p "$FCS2/.charles/runs/lost"
for fc_k in "rv-l1 0123456789abcdef 0 1 lost-fault" "rv-l2 $fc_sqh 0 2" "rv-l3 $fc_sqh 1 3 half-done"; do read -r fc_r fc_h fc_c fc_ts fc_title <<<"$fc_k"
  jq -nc --arg r "$fc_r" --arg h "$fc_h" --argjson c "$fc_c" --arg ts "$fc_ts" --arg t "$fc_title" \
    '{kind:"review",run:$r,flow_run_id:"lost",commit:$h,rc:$c,ts:$ts,findings:(if $t == "" then [] else [{severity:"Required",title:$t}] end)}' >> "$FCS2/.charles/records.jsonl"
done
fc_py --out "$FC/lost2" "$FCS2"; fc_out="$(cat "$FC"/lost2/squash-*/lost/case.json)"
jq -e --arg h "$fc_sqh" '.reviewed == $h and ([.findings[] | [.title, .reviewed]] == [["lost-fault","0123456789abcdef"]]) and .unread_reviews == ["rv-l3"]' <<<"$fc_out" >/dev/null
fc_t "a finding stays when its review's commit is gone, and an unfinished review is named" $?
fc_q() { fc_out="$(cat "$(fc_case "$1")/case.json")"; jq -e --arg b "$fc_base" --arg h "$fc_head" --arg m "$fc_merge" --arg repo "$FCR" "$2" <<<"$fc_out" >/dev/null; }
fc_q r-ok '.repo == $repo and .run == "r-ok" and .base == $b and .reviewed == $h and .merge_commit == $m and .plan == {path:"docs/p q.md",text:"# plan é\n"}
  and (.diff | contains("+broken")) and .proof == ["1 proven, 0 dropped; open: 0"] and (.findings | length) == 7 and all(.findings[]; .state == "unknown")
  and (.findings[0] | .severity == "Required" and .title == "é real" and .file == "app" and .line == 1 and .repro == "`grep -q fixed app`")
  and (.findings[1] | .file == "app" and .line == 7) and .findings[6].severity == "Nit" and .unread_reviews == []'; fc_t "a case holds the commits, the plan at the reviewed commit and every finding, states unknown" $?
fc_q r-saved '.findings[0].title == "saved" and .base == $b and .merge_commit == $m and .plan == {path:"docs/p q.md",text:"# plan é\n"}' \
  && fc_q r-chat '.findings[0].title == "from chat" and .base == null and .merge_commit == null and (.diff | contains("+broken"))' \
  && fc_q r-cut '.findings == null and .unread_reviews == ["rv-chat-2"]'; fc_t "saved reviews and chats are read; a cut report is unread, not empty" $?
fc_py --out "$FC/nochat" "$FCR"; fc_out="$(cat "$FC"/nochat/repo-*/r-chat/case.json)"; jq -e '.findings == null' <<<"$fc_out" >/dev/null; fc_t "chats are read only with --chats" $?
[ "$(fc_hash)" = "$fc_before" ]; fc_t "the first builds changed no source" $?
fc_git worktree add -q "$FC/wt 2" "$fc_head"; fc_py --out "$FC/fromwt" --chats "$FC/chats" "$FC/wt 2" "$FCR"
fc_out="$(diff -r "$FCO" "$FC/fromwt" 2>&1)"; fc_t "a linked worktree is read as its main checkout, once" $?; fc_git worktree remove "$FC/wt 2"; fc_before="$(fc_hash)"
cp -r "$FCO" "$FC/first"; fc_py --out "$FCO" --chats "$FC/chats" "$FCR"; fc_out="$(diff -r "$FC/first" "$FCO" 2>&1)"; fc_t "two runs on the same data give the same bytes" $?
[ "$(fc_hash)" = "$fc_before" ] && [ ! -e "$FC/bwrap.log" ]; fc_t "no source changed and no repro ran" $?
# R3
fc_no() { fc_py --out "$1" "$FCR"; [ "$fc_rc" -eq 2 ] && [[ "$fc_out" == *"nothing was written"* ]]; }
ln -s "$FCR/docs" "$FC/link"; mkdir -p "$FCR/private/kept"; echo x > "$FCR/private/kept/f"; fc_git add -f private/kept/f
fc_no "$FCR/cases" && fc_no "$FCR" && fc_no "$FCR/.git/cases" && fc_no "$FC/link/cases" && fc_no "$FCR/private/kept" \
  && [ ! -e "$FCR/cases" ] && [ ! -e "$FCR/.git/cases" ] && [ ! -e "$FCR/docs/cases" ] && [ "$(ls "$FCR/private/kept")" = f ]; fc_t "an --out that git does not ignore is refused and nothing is written" $?
fc_no "$FCR/.charles/runs" && fc_no "$FCR/.charles" && fc_no "$FCR/.charles/new" && [ ! -e "$FCR/.charles/new" ] \
  && [ -z "$(find "$FCR/.charles" -name case.json)" ]; fc_t "an --out inside the source's .charles is refused" $?
fc_git rm -qf private/kept/f; fc_py --out "$FCR/private/new é" "$FCR"; [ "$fc_rc" -eq 0 ] && [ -d "$FCR/private/new é" ]; fc_t "an ignored folder in a repo is accepted" $?
rm -rf "$FCR/private"
mkdir -p "$FC/trap/$(basename "$(dirname "$(fc_case r-ok)")")"; ln -s "$FCR/docs" "$FC/trap/$(basename "$(dirname "$(fc_case r-ok)")")/r-ok"
fc_py --out "$FC/trap" "$FCR"; [ "$fc_rc" -eq 2 ] && [ ! -e "$FCR/docs/case.json" ]; fc_t "a link inside --out is not written through" $?
# R5
fc_before="$(fc_hash)"; fc_py --recheck "$(fc_case r-ok)" --timeout 2
[ "$fc_rc" -eq 0 ] && [ "$(grep -o '^finding [0-9]: [a-z]*' <<<"$fc_out" | awk '{print $3}' | tr '\n' ' ')" = "real unknown unknown unknown unknown unknown unknown " ]
fc_t "recheck: real only when the repro fails at the reviewed commit and passes at the merge" $?
fc_q r-ok '[.findings[].state] == ["real","unknown","unknown","unknown","unknown","unknown","unknown"]' \
  && grep -q 'over the time or output limit' "$(fc_case r-ok)/recheck-5.txt" && grep -q 'exit 127' "$(fc_case r-ok)/recheck-6.txt" && [ ! -e "$(fc_case r-ok)/recheck-4.txt" ]; fc_t "recheck: states and output are saved" $?
fc_out="$(cat "$FC/bwrap.log")"; [[ "$fc_out" == *"--unshare-all --die-with-parent --new-session --ro-bind / / "*"--tmpfs /run"* ]]; fc_t "recheck: every repro is run without network on a read-only disk" $?
fc_out="$(ls -A "$FC/tmp")"; [ -z "$fc_out" ] && [ "$(fc_hash)" = "$fc_before" ]; fc_t "recheck: its checkouts are removed and the source is untouched" $?
cp "$(fc_case r-ok)/case.json" "$FC/rechecked.json"; fc_py --out "$FCO" --chats "$FC/chats" "$FCR"
cmp -s "$FC/rechecked.json" "$(fc_case r-ok)/case.json" && grep -qx 'cases with a real finding: 1' <<<"$fc_out"; fc_t "a later run keeps what a recheck proved" $?
fc_print() { # fc_print BYTES -> the saved output of a repro that prints that many
  jq --arg r "head -c $1 /dev/zero; false" '.findings = [.findings[0] | .repro = $r]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  fc_py --recheck "$(fc_case r-ok)"; fc_out="$(head -n 2 "$(fc_case r-ok)/recheck-1.txt" | tr -d '\0')"
}
fc_print 100000; [[ "$fc_out" != *"[cut:"* ]] && fc_print 100001 && [[ "$fc_out" == *"[cut: the first 1 bytes are not kept]"* ]]; fc_t "recheck: output over the limit says it was cut" $?
fc_big() { # fc_big BYTES STATE: a repro that prints that many where the fault shows ends in that state
  jq --arg r "grep -q fixed app || { head -c $1 /dev/zero; false; }" '.findings = [.findings[0] | .repro = $r]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  fc_py --recheck "$(fc_case r-ok)"; [[ "$fc_out" == "finding 1: $2 "* ]]
}
fc_big 49999999 real && fc_big 50000001 unknown && [ "$(stat -c %s "$(fc_case r-ok)/recheck-1.txt")" -lt 200000 ]; fc_t "recheck: a repro stopped at the output limit is unknown, one under it is judged" $?
fc_tick() { # fc_tick REPRO -> recheck says real
  jq --arg r "$1" '.findings = [.findings[0] | .repro = $r]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  fc_py --recheck "$(fc_case r-ok)"; [[ "$fc_out" == "finding 1: real "* ]]
}
fc_tick 'grep -q fixed `echo app`' && fc_tick '`echo grep` -q fixed `echo app`' && fc_tick '  `grep -q fixed app` '; fc_t "recheck: backticks are taken off only when one pair wraps the whole command" $?
# bwrap is process 1 inside the sandbox and a repro can read its environment: it must be started without the caller's
fc_out="$(FC_SECRET=made-up-secret python3 -I -B - "$FCS" "$FC/env.log" 2>&1 <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("f", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.run_repro(["env"], 10, sys.argv[2])
out = open(sys.argv[2]).read()
assert out.startswith("PATH=") and "made-up-secret" not in out, "the child got the caller's environment"
PY
)"; fc_t "recheck: the started child does not get the caller's environment" $?
# a made-up home with made-up keys, and one tool on PATH
FCH="$FC/home é"; mkdir -p "$FCH/.claude" "$FCH/.ssh" "$FCH/bin" "$FCH/keys/bin" "$FCH/k1" "$FCH/k2" "$FCH/k3" "$FCH/k4" "$FCH/k5" "$FCH/k6"
for fc_k in .claude/.credentials.json .ssh/id_rsa keys/bin/server.pem k1/.git-credentials k2/.pgpass k3/id_ed25519_work k4/prod.env k5/.envrc k6/secrets.json; do echo made-up-secret > "$FCH/$fc_k"; done
printf '#!/bin/sh\necho tool-ran\n' > "$FCH/bin/fc-tool"; chmod +x "$FCH/bin/fc-tool"
fc_out="$(HOME="$FCH" PATH="$FCH/bin:$FCH/keys/bin:$FCH/k1:$FCH/k2:$FCH/k3:$FCH/k4:$FCH/k5:$FCH/k6:$FCH/.ssh:$FCH:/usr/bin:/bin" python3 -I -B - "$FCS" "$FCH" 2>&1 <<'PY'
import importlib.util, os, pwd, sys
spec = importlib.util.spec_from_file_location("f", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
home, real = os.path.realpath(sys.argv[2]), os.path.realpath(pwd.getpwuid(os.getuid()).pw_dir)
a = m.sandbox("/x/side", "/x/objects")
hidden = [a[i + 1] for i, v in enumerate(a) if v == "--tmpfs"]
bound = [a[i + 2] for i, v in enumerate(a) if v in ("--ro-bind", "--bind")]
assert home in hidden and real in hidden, hidden
assert [b for b in bound if b.startswith(home)] == [home + "/bin"], bound
assert a.index(home) < a.index(home + "/bin") and a.index(real) < a.index("/x/side"), a
PY
)"; fc_t "recheck: the sandbox hides the home folder and gives back only tool folders with no key file" $?
jq '.findings = [.findings[0] | .repro = "echo $$ > \"'"$FC"'/pid\"; sleep 60"]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
PATH="$FC/bin:$PATH" TMPDIR="$FC/tmp" python3 "$FCS" --recheck "$(fc_case r-ok)" >/dev/null 2>&1 & fc_bg=$!
for _ in $(seq 200); do [ -s "$FC/pid" ] && break; sleep 0.05; done
kill -TERM "$fc_bg"; wait "$fc_bg"; fc_rc=$?
fc_out="rc=$fc_rc $(ls -A "$FC/tmp")"; [ -s "$FC/pid" ] && [ "$fc_rc" -eq 143 ] && [ -z "$(ls -A "$FC/tmp")" ] && [[ "$(ps -o stat= -p "$(cat "$FC/pid")")" != [!Z]* ]]; fc_t "recheck: a stop leaves no child and no checkout" $?
printf '#!/usr/bin/env bash\nexit 1\n' > "$FC/bin/bwrap"; rm -f "$(fc_case r-saved)/recheck.json"
fc_py --recheck "$(fc_case r-saved)"; [ "$fc_rc" -eq 2 ] && [[ "$fc_out" == *"nothing was run"* ]] && [ ! -e "$(fc_case r-saved)/recheck.json" ]; fc_t "recheck: no sandbox, nothing runs" $?
if bwrap --unshare-all --ro-bind / / true >/dev/null 2>&1; then
  fc_net='python3 -c "import socket; socket.create_connection((\"1.1.1.1\", 53), 3)" || echo no-net; touch "'"$FCR"'/hit"; echo x >> "'"$FCR"'/app"; echo tried; false'
  jq --arg r "$fc_net" '.findings = [.findings[0] | .repro = $r]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  # a path under /tmp or the home folder is an empty stand-in inside the sandbox, so a write there may succeed: the real source is what counts
  fc_before="$(fc_hash)"; fc_out="$(python3 "$FCS" --recheck "$(fc_case r-ok)" 2>&1; cat "$(fc_case r-ok)/recheck-1.txt")"
  grep -q '^no-net$' <<<"$fc_out" && grep -q '^tried$' <<<"$fc_out" && [ ! -e "$FCR/hit" ] && [ "$(fc_hash)" = "$fc_before" ]; fc_t "recheck: the real sandbox has no network and cannot write the source" $?
  jq --arg r 'fc-tool; cat "'"$FCH"'/.claude/.credentials.json" "'"$FCH"'/.ssh/id_rsa" "'"$FCH"'/keys/bin/server.pem"; false' '.findings = [.findings[0] | .repro = $r]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  HOME="$FCH" PATH="$FCH/bin:$FCH/keys/bin:$PATH" python3 "$FCS" --recheck "$(fc_case r-ok)" >/dev/null 2>&1; fc_out="$(cat "$(fc_case r-ok)/recheck-1.txt")"
  grep -q '^tool-ran$' <<<"$fc_out" && ! grep -q made-up-secret <<<"$fc_out"; fc_t "recheck: a repro cannot read the home folder's keys, and can run a tool from it" $?
  jq '.findings = [.findings[0] | .repro = "cat /proc/1/environ; echo; echo env-read; false"]' "$FC/rechecked.json" > "$(fc_case r-ok)/case.json"
  FC_SECRET=made-up-secret python3 "$FCS" --recheck "$(fc_case r-ok)" >/dev/null 2>&1; fc_out="$(tr '\0' '\n' < "$(fc_case r-ok)/recheck-1.txt")"
  grep -q '^env-read$' <<<"$fc_out" && ! grep -q made-up-secret <<<"$fc_out"; fc_t "recheck: process 1 of the sandbox does not hold the caller's environment" $?
else
  echo "  SKIP  fault-cases: bwrap cannot make a sandbox here; the real no-network check did not run"
fi

# --- [self-test-parts] every test belongs to a listed part ---------------------
SP="$BOX/sp"; mkdir -p "$SP/scripts"; cp "$0" "$SP/scripts/selftest.sh"
sp_t() { if [ "$2" -eq 0 ]; then echo "  PASS  parts: $1"; pass=$((pass+1)); else echo "  FAIL  parts: $1: $sp_out"; fail=$((fail+1)); fi; }
sp_run() { sp_out="$(bash "$SP/scripts/selftest.sh" "$@" 2>&1)"; sp_rc=$?; }
sp_all() { # sp_all FILE: every mark is named once, needs an earlier part only, and no test is outside the listed parts
  bash "$1" --list | awk '
    NR == FNR { if ($1 in from) bad = bad " twice:" $1; split($2, r, "-"); from[$1] = r[1]; if (FNR == 1) first = r[1]; last = r[2]
                for (i = 4; i <= NF; i++) if (!($i in from) || $i == $1) bad = bad " needs:" $i; next }
    /^# --- / && !/^# --- \[[a-z0-9-]+(: [a-z0-9 -]+)?\] / { bad = bad " unnamed:" FNR }
    /pass=\$\(\(pass\+1\)\)/ && (FNR < first || FNR > last) { bad = bad " outside:" FNR }
    END { print bad; exit bad != "" || !first }' - "$1"
}
sp_out="$(sp_all "$0")"; sp_t "every test in this file belongs to a listed part" $?
sed 's/^# --- \[end\]/# --- a part with no name ---\n&/' "$0" > "$SP/unnamed.sh"; sp_out="$(sp_all "$SP/unnamed.sh")"; [ $? -ne 0 ] && [[ "$sp_out" == " unnamed:"* ]]; sp_t "a part added without a name is found" $?
{ cat "$0"; echo 'pass=$((pass+1))'; } > "$SP/outside.sh"; sp_out="$(sp_all "$SP/outside.sh")"; [ $? -ne 0 ] && [[ "$sp_out" == " outside:"* ]]; sp_t "a test after the last part is found" $?
# the copy has no hooks beside it, so [shebangs] fails there and [symlinks] passes
sp_run --only symlinks; [ "$sp_rc" -eq 0 ] && [ "$(tail -n 1 <<<"$sp_out")" = "PARTIAL, not the whole self-test (symlinks): 1 passed, 0 failed" ]; sp_t "a green part says PARTIAL and exits 0" $?
sp_run --only shebangs symlinks; [ "$sp_rc" -eq 1 ] && [ "$(tail -n 1 <<<"$sp_out")" = "PARTIAL, not the whole self-test (symlinks shebangs): 2 passed, 1 failed" ]; sp_t "a red part says PARTIAL and exits 1" $?
sp_run --only symlinks nope; [ "$sp_rc" -eq 2 ] && [[ "$sp_out" == "no such part: nope"*"symlinks "* && "$sp_out" != *PASS* ]]; sp_t "an unknown part is refused with the list" $?
# four small parts behind the same head: c needs b, b needs a, d forgets to name a
{ sed '/^# --- \[setup\]/,$d' "$0"; printf '%s\n' '# --- [setup] s' '# --- [a] a' 'a_t() { echo "$1"; }' '# --- [b: a] b' 'a_t b' '# --- [c: b] c' 'a_t c' '# --- [d] d' 'a_t d' '# --- [end] e' 'echo "$only"'; } > "$SP/scripts/selftest.sh"
sp_run --only c; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = $'b\nc\na b c' ]; sp_t "a part runs with the parts it needs and what those need, nothing else" $?
sp_run --only d; [ "$sp_rc" -ne 0 ] && [[ "$sp_out" == *"a_t: command not found"* && "$sp_out" != *$'\nd' ]]; sp_t "a part that does not name a part it needs is not green" $?
# side by side: a small file behind the same head, with part b needing a and each given body
sp_fake() { # sp_fake BODY-OF-B
  { sed '/^# --- \[setup\]/,$d' "$0"
    printf '%s\n' '# --- [setup] s' 'pass=0; fail=0' 'ok() { echo "  PASS  $1"; pass=$((pass + 1)); }' '# --- [a] a' 'ok one' '# --- [b: a] b' "$1" '# --- [c] c' 'ok three' \
      '# --- [end] e' 'echo "${only:+PARTIAL, not the whole self-test ($only): }$pass passed, $fail failed"' '[ "$fail" -eq 0 ]'; } > "$SP/scripts/selftest.sh"
}
sp_fake 'ok two'
sp_run; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = "3 passed, 0 failed" ]; sp_t "side by side: green prints the total, a needed part counted once" $?
sp_run --serial; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = $'  PASS  one\n  PASS  two\n  PASS  three\n3 passed, 0 failed' ]; sp_t "--serial runs the file in one go" $?
sp_red() { # sp_red LABEL BODY-OF-B WHY [LINE]
  sp_fake "$2"; sp_run
  [ "$sp_rc" -eq 1 ] && [[ "$sp_out" == *"RED b: $3"* && "$sp_out" == *"${4:-}"* && "$sp_out" == *"bash scripts/selftest.sh --only b"* && "$sp_out" != *"RED a"* && "$sp_out" != *"RED c"* ]]; sp_t "side by side: $1" $?
}
sp_red "a failed check is printed with the line that runs its part" 'echo "  FAIL  two broke"; fail=$((fail + 1))' "its process exited 1" $'\n  FAIL  two broke\n'
sp_red "a FAIL line nobody counted is red" 'ok two; echo "  FAIL  uncounted"' "it printed a FAIL line"
sp_red "a process that exits non-zero" 'ok two; exit 3' "its process exited 3; no total line"
sp_red "a killed process" 'ok two; kill -KILL $$' "its process exited 137; no total line"
sp_red "a process with no total line" 'ok two; exit 0' "no total line"
sp_red "a part with no result" ':' "no result"
sp_fake 'echo "  SKIP  b: no tool"'
sp_run; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = $'  SKIP  b: no tool\n2 passed, 0 failed' ]; sp_t "side by side: a part that only reports a SKIP is green, and the line is shown" $?
sp_run --only b; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = $'  PASS  one\n  SKIP  b: no tool\nPARTIAL, not the whole self-test (a b): 1 passed, 0 failed' ]; sp_t "--only: a part that only reports a SKIP is green" $?
sp_fake 'ok two; echo "  SKIP  b: one case"'
sp_run; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = $'  SKIP  b: one case\n3 passed, 0 failed' ]; sp_t "side by side: a SKIP beside checks is shown and not counted" $?
sp_fake ':'; sed -i 's/^ok one$/echo "  SKIP  a: no tool"/' "$SP/scripts/selftest.sh"
sp_run; [ "$sp_rc" -eq 1 ] && [[ "$sp_out" == *"RED b: no result"* && "$sp_out" != *"RED a"* && "$sp_out" == *$'\n  SKIP  a: no tool\n1 passed, 0 failed, RED parts: 1' ]]; sp_t "side by side: the SKIP of a needed part is not this part's result" $?
sp_red "a SKIP does not stand in for the total line" 'echo "  SKIP  b: no tool"; exit 0' "no total line"
sp_red "a line that only starts like a SKIP is no result" 'echo "  SKIPPED: b"' "no result"
sp_fake 'ok two'; sed -i 's/print s\[i\]; done\[s\[i\]\] = 1 }; /&done["b"] = 1; /' "$SP/scripts/selftest.sh"
sp_run; [ "$sp_rc" -eq 1 ] && [[ "$sp_out" == *"RED b: it ran in no process"* && "$sp_out" == *"--only b"* ]]; sp_t "side by side: a part that is in no process" $?
sp_fake 'ok two'; sed -i 's/^# --- \[c\] c$/# --- [b] later/' "$SP/scripts/selftest.sh"
sp_run; [ "$sp_rc" -eq 1 ] && [ "$sp_out" = "RED: more than one part is named: b" ]; sp_t "side by side: a name used by two parts is red" $?
sp_fake 'ok "two${SELFTEST_LOG:-}"'; rm -f "$SP/log"; SELFTEST_LOG="$SP/log" bash "$SP/scripts/selftest.sh" >/dev/null 2>&1; sp_out="$(cat "$SP/log" 2>/dev/null)"
grep -qx '  PASS  two' <<<"$sp_out" && grep -qx '  PASS  three' <<<"$sp_out"; sp_t "side by side: SELFTEST_LOG keeps every part's output, and no part sees it" $?
# what a part leaves running ends with that part, also a process that ignores TERM
rm -rf "$SP/pids"; mkdir "$SP/pids"
sp_fake 'sleep 60 >/dev/null 2>&1 & echo $! > "$SP_PIDS/1"; (trap "" TERM; : > "$SP_PIDS/deaf"; exec sleep 60 >/dev/null 2>&1) & echo $! > "$SP_PIDS/2"; while [ ! -e "$SP_PIDS/deaf" ]; do sleep 0.02; done; ok two'
SP_PIDS="$SP/pids" sp_run
sp_alive() { local f; sp_left=""; for f in "$SP"/pids/[0-9]; do # a zombie has ended; it only waits to be collected
  [[ "$(ps -o stat= -p "$(cat "$f")")" == [!Z]* ]] && sp_left="$sp_left $(cat "$f")"; done; }
sp_alive; [ "$sp_rc" -eq 0 ] && [ "$sp_out" = "3 passed, 0 failed" ] && [ -s "$SP/pids/2" ] && [ -z "$sp_left" ]; sp_t "side by side: what a finished part left running is stopped:$sp_left" $?
# a stop: TERM and Ctrl-C end the part, its child, a child in its own session and one that ignores TERM
sp_fake 'sleep 60 & echo $! > "$SP_PIDS/1"; setsid sleep 60 & echo $! > "$SP_PIDS/2"; (trap "" TERM INT; : > "$SP_PIDS/deaf"; exec sleep 60) & echo $! > "$SP_PIDS/3"; while [ ! -e "$SP_PIDS/deaf" ]; do sleep 0.02; done; : > "$SP_PIDS/up"; wait'
# a shell starts `cmd &` with INT ignored, and bash can never trap what was ignored when it started. So however this
# test was started, the run to be stopped gets INT and TERM at default, which a shell cannot do for itself.
sp_heard='import os, signal, sys; [signal.signal(s, signal.SIG_DFL) for s in (signal.SIGINT, signal.SIGTERM)]; os.execvp(sys.argv[1], sys.argv[1:])'
for sp_sig in TERM INT; do
  rm -rf "$SP/pids" "$SP/tmp"; mkdir "$SP/pids" "$SP/tmp"
  SP_PIDS="$SP/pids" TMPDIR="$SP/tmp" python3 -I -c "$sp_heard" bash "$SP/scripts/selftest.sh" > "$SP/stop.log" 2>&1 & sp_bg=$!
  while [ ! -e "$SP/pids/up" ] && kill -0 "$sp_bg" 2>/dev/null; do sleep 0.05; done # no give-up: a run that never gets there ends by itself
  kill "-$sp_sig" "$sp_bg"; wait "$sp_bg"; sp_rc=$?
  sp_alive
  sp_out="rc=$sp_rc left:$sp_left temp: $(ls -A "$SP/tmp") $(cat "$SP/stop.log")"
  [ -e "$SP/pids/up" ] && [ "$sp_rc" -eq "$([ $sp_sig = TERM ] && echo 143 || echo 130)" ] && [ -z "$sp_left" ] && [ -z "$(ls -A "$SP/tmp")" ]; sp_t "side by side: $sp_sig stops all it started and removes its temp folder" $?
done

# --- [end] --------------------------------------------------------------------
echo "${only:+PARTIAL, not the whole self-test ($only): }$pass passed, $fail failed"
[ "$fail" -eq 0 ]
