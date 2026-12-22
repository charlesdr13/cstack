---
description: Feature flow — the lean loop (plan, implement, one review, green, close) for something new
---

Run the **lean loop** from the `charles-flow` skill on: $ARGUMENTS

A named command always runs the full loop: `run-state.sh init`, an implement lane in a linked worktree, one isolated review, verify, sign-off, ship. Only an auto-triggered skill may skip it for a small ask.

Differs from the default only here: write the plan first (grill only for money,
auth/security, migrations or 10+ requirements). Implementation follows the skill's
Parallel section: `parallel-chunks.sh` for a valid `.chunks.json` with
`parallel_min_chunks` or more entries, otherwise one implement lane in a Bash call
with `run_in_background: true`:

```bash
codex-run --lane implement --dir <repo> --req <R1,A3> --timeout 2700 "<task>"
```

Open the run with `run-state.sh init ... --spec docs/specs/<plan>.md`; defer
mid-flow discoveries with `run-state.sh defer <dir> "<text>"`.

No `.charles.toml`: run `"$SCRIPTS/init-repo.sh" "$(pwd)"` (`SCRIPTS="$(dirname "$(readlink -f "$(command -v codex-run)")")"`), say so in one line and carry on; ask for the green command only if it came out empty.
