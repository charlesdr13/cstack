---
description: Fast flow — the lean loop on a small or medium ask, one worktree implement lane, one review
---

Run the **lean loop** from the `charles-flow` skill on: $ARGUMENTS

A named command always runs the full loop: `run-state.sh init`, an implement lane in a linked worktree (or step 4's chat-built route), one isolated review, verify, sign-off, ship. Only an auto-triggered skill may skip it for a small ask.

For a small or medium ask. No `.charles.toml`: run `"$SCRIPTS/init-repo.sh" "$(pwd)"`
(`SCRIPTS` as below), say so in one line and carry on; ask for the green command only
if it came out empty. If a run is already open, offer `/cstack:resolve`.

```bash
SCRIPTS="$(dirname "$(readlink -f "$(command -v codex-run)")")"
```

1. **Classify and baseline.** `debug`, `build`, or route out: UI/UX to
   `/cstack:ui`; 2+ chunks, flow machinery, or money/auth/concurrency
   work to `/cstack:feature` or `:debug`. Run `"$SCRIPTS/green.sh" "$(pwd)"`;
   red baseline means stop and offer `:debug`.
2. **Understand.** Read the code yourself. Only if the area is unfamiliar, one
   explore lane in a Bash call with `run_in_background: true`:
   `CHARLES_FAST_MODE=1 codex-run --lane explore --dir "$(pwd)" --timeout 2700 "<brief>"`.
   For a bug, confirm the cause against source yourself.
3. **Plan.** `docs/specs/YYYY-MM-DD-<topic>.md`, at most six `- [ ] **R#**`
   requirements, scope, green command. Open the run:
   `"$SCRIPTS/run-state.sh" init "$(pwd)" fast "<goal>" --spec docs/specs/<plan>.md`.
   For a small job this chat writes itself (step 4), use flow `chat` in place of `fast`.
   No `.chunks.json`; if it needs 2+ chunks, route to `:feature`.
4. **Implement.** A chat may write a small job itself in a new linked worktree on the PR's branch
   (`git worktree add -b <branch> <new folder> origin/<default>`, flow `chat`): commit,
   review with `--dir <new folder> --base origin/<default>`, and after a clean review merge
   with `ship.sh ... --chat-built`; keep that worktree until the merge. Otherwise one implement lane (`cstack:claude-implementer`; `run-state.sh phase review`
   is refused without its worktree receipt) in a worktree (`treehouse get --lease --lease-holder fast-flow`, or
   `git worktree add .claude/worktrees/fast-<ts> HEAD`), via a Bash call with
   `run_in_background: true`, no `--run` (the worktree has no run directory):
   `CHARLES_FAST_MODE=1 codex-run --lane implement --dir "$WT" --plan "$(pwd)/<plan>" --req <all R IDs> --timeout 2700 "<brief naming ponytail>"`.
   Then `"$SCRIPTS/verify-receipt.sh" "$WT" --lane implement --since 2700`, and merge:
   `git -C "$WT" add -A && git -C "$WT" diff --cached HEAD | git apply --index`.
   The root must be clean first (apart from the plan); a dirty root or failed
   `apply` is a `FAILED` item and the diff stays in the worktree. Keep the
   worktree until green; return it after (`treehouse return --force "$WT"`, or
   `git worktree remove --force "$WT"`).
5. **Commit, then review once.** Commit on a feature branch first: the review records `HEAD`, and code
   committed after it holds the merge. `CHARLES_FAST_MODE=1 codex-run --lane review --dir "$(pwd)" --plan "$(pwd)/<plan>" --base origin/<default> --timeout 540 "<focus>"`
   (foreground, outer timeout 600; background with `--timeout 2700` for a heavy
   diff). Exit 3 is an empty diff: a `FAILED` item. Verify findings against source;
   run one more implement cycle in the same worktree only for verified gaps, then commit before reviewing again.
6. **Green, sign off, commit, ship, close.** `"$SCRIPTS/green.sh" "$(pwd)"`, complete
   `## Sign-off`, commit the plan, push, open the PR, run
   `"$SCRIPTS/ship.sh" "$(pwd)" <pr> --run <id>` in the background. Close only after it
   returns: `MERGE` then `"$SCRIPTS/run-state.sh" close "$(pwd)" "<outcome>" --spec docs/specs/<plan>.md`,
   `HOLD` then stop with its one line; if the user says wait, kill it. The plan writes
   `merge: hold <reason>` when told not to merge yet, to show someone first, or the repo is theirs.
   No-mistakes repos keep their own path, bar a captain's reviewed `--commander` merge.
   At most two implement/review/green cycles, then a `FAILED` item and a report.

Record `run-state.sh phase` at implement, review (proof is `<n> proven, <m> dropped; open: <n>`, and must end `open: <n>`, else refused; unfixed Critical plus unfixed proven Required) and verify (the green run). Any lane failure,
non-zero `verify-receipt.sh`, or review exit 3 records
`"$SCRIPTS/run-state.sh" item "$(pwd)" FAILED "<what failed>"` and stops; never
rescue a failed lane inline. Never pass `--fast` or `--effort` to a luna lane
here; `CHARLES_FAST_MODE=1` keeps codex `fast_mode` on for luna (terra stays off).
