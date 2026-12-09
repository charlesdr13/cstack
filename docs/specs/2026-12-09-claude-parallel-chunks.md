# parallel-chunks under engine=claude (issue #16)

Cause (confirmed from source): under engine=claude `codex-run.sh` runs no process.
`spawn_claude_lane` (codex-run.sh ~982) prints a SPAWN block and the dispatcher
exits 0 (~1411-1414) after `log_start`; only the Agent-tool hooks
(`hooks/claude-lane-dispatch.sh`, `claude-lane-receipt.sh`) turn that into work and
an `end` event. `parallel-chunks.sh` (~344) calls `codex-run.sh` in a background
subshell per chunk, so no hook fires: the worktree is untouched, the declared-files
check finds no work (REJECTED) and the `start` event has no `end` (blocks `close`).

Design: a `--headless` flag on `codex-run.sh`. With engine=claude it runs the
implementer as `claude -p --agent cstack:claude-implementer` in the chunk's
worktree (same SPAWN prompt, same timeout) and logs the `end` receipt itself, since
no hook will. `parallel-chunks.sh` passes `--headless` to every chunk child, so
the merge, declared-files rejection and combined green are untouched. Chosen over a
two-phase spawn/collect because the orchestrator would have to drive it by hand
(the issue's workaround) and the all-or-nothing batch semantics would split in two;
`claude -p` keeps one command that works unattended under every orchestrator.
Other engines ignore the flag.

Permissions: `claude -p` cannot prompt, and the implementer needs Bash to run its
tests, so the child runs with `--permission-mode bypassPermissions`, cwd the leased
worktree. Accepted risk: unlike codex's workspace-write sandbox this is not a
filesystem boundary; the declared-files check covers the worktree only. The
implementer agent's own tool list and brief are the limit. Revisit with a sandbox
if a narrower mode appears.

## Requirements

- [ ] **R1** `codex-run.sh --headless --engine claude --lane implement` runs `claude -p --agent cstack:claude-implementer` in `--dir` with the SPAWN prompt, exits with its rc, and logs exactly one `end` event (engine claude) after the `start`.
- [ ] **R2** `claude` missing on PATH with `--headless` refuses before any `start` event (exit 127). Without `--headless`, engine=claude behaves exactly as before (SPAWN block, no process).
- [ ] **R3** `parallel-chunks.sh` passes `--headless` to chunk children, so under engine=claude 2 disjoint chunks land and merge, receipts have start+end, and out-of-declaration writes are still rejected by the existing check.
- [ ] **R4** A selftest case proves 2 chunks land under engine=claude (red before the fix, green after).

Scope: `scripts/codex-run.sh`, `scripts/parallel-chunks.sh`, `scripts/selftest.sh`, this plan.
Out of scope: version bump, release, reinstall.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Conventions: copy `run_grok` / its `timeout -k 30s` call in `codex-run.sh`.

Grill waived: no money, auth or data-loss path; the headless agent runs in a leased worktree.

## Sign-off

- [x] **R1** `codex-run.sh --headless --engine claude --lane implement` runs `claude -p --agent cstack:claude-implementer` in `--dir` with the SPAWN prompt, exits with its rc, and logs exactly one `end` event (engine claude) after the `start`. — selftest asserts argv has `--agent cstack:claude-implementer`, prompt has `charles-dir:`, one end per run (`[1,1]`)
- [x] **R2** `claude` missing on PATH with `--headless` refuses before any `start` event (exit 127). Without `--headless`, engine=claude behaves exactly as before (SPAWN block, no process). — selftest: rc 127, no dispatches.jsonl content; existing SPAWN tests unchanged and pass
- [x] **R3** `parallel-chunks.sh` passes `--headless` to chunk children, so under engine=claude 2 disjoint chunks land and merge, receipts have start+end, and out-of-declaration writes are still rejected by the existing check. — selftest PASS (engine-agnostic reject check unchanged)
- [x] **R4** A selftest case proves 2 chunks land under engine=claude (red before the fix, green after). — red: 484 passed, 1 failed (REJECTED); green: 486 passed, 0 failed

Review: 1 proven (R1/R2 untested; tests added), 2 dropped (prompt delimiter confirmed exact `PROMPT:` in print_spawn_block; bypassPermissions documented as accepted risk in the plan), nits deferred.
Green: selftest 486 passed, 0 failed; doctor 23 ok, 0 failing.

## Run outcome — 2026-12-09

fix for #16 on branch fix/16-parallel-chunks-claude
