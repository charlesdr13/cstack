# The merge tool can merge a small job that one normal chat wrote

Goal: `ship.sh` holds any run without a builder's receipt, so a small job that one chat wrote itself always stops for the owner. The owner approved one named way past that single hold. What protects the default branch stays: a clean separate review that covers the code at the PR head, and passing tests on that head.

- [ ] **R1** `ship.sh ... --chat-built` replaces only the hold "no implement-lane receipt from a worktree". Without the flag every case behaves as before, with the same texts.
- [ ] **R2** With the flag it holds, each with its own reason, unless the run's last review passed, ran in a linked worktree of this repo that still exists, graded the PR's branch, and covers the code at the PR head by the check the commander gate uses. A later review of the run that did not finish holds.
- [ ] **R3** It is not a way around the commander gate: it holds for an `s/` branch, for a sailor or builder receipt, in the main log or the reviewed worktree's own log, whose folder is the reviewed worktree or inside it, and together with `--commander`.
- [ ] **R4** A missing, empty or broken receipt file, a review receipt without a head, or a command that fails inside one of these checks, holds.
- [ ] **R5** All later holds still run: open items, plan and sign-off, workflows and risky paths, tests on the head commit, the exact-commit merge. A commit pushed while the tests are awaited is checked for review coverage again.
- [ ] **R6** The merge line and the run's record say that this way was used.
- [ ] **R7** The flow docs say when a chat may use it and what it needs: flow `chat`, a new worktree on the PR's branch, kept until the merge. The lines that say the opposite are gone. The usage text names the flag.
- [ ] **R8** The commander gate, the captain block, the question check, the vice admiral, the ranks, `run-state.sh` and `flow.json` behave as before.

Accepted limits:
- R3 stops a mistake, not somebody hiding a sailor's work. Work that was moved, renamed, copied or checked out elsewhere is not recognised as a sailor's. It still needs the clean review of that exact code, the sign-off and the tests.
- The tool cannot measure "small"; the chat must ask for this way by name.
- A review that started before the passing one and never ended does not hold; the log cannot tell a running review from a crashed one.
- `run-state.sh phase review` refuses a run without a builder's receipt for the flows named in `flow.json`. A chat-written run is opened with the flow name `chat`, which is not listed there, so its phase names are not checked. The merge tool still checks the review, its coverage, the sign-off and the tests itself.

## Sign-off

- [ ] **R1**
- [ ] **R2**
- [ ] **R3**
- [ ] **R4**
- [ ] **R5**
- [ ] **R6**
- [ ] **R7**
- [ ] **R8**
