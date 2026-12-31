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

Code at aa4eaa6: the fifth isolated review found nothing blocking; the merge parts of the self-test, run by the builder, 526 passed, 0 failed. A separate checker took out each new hold on the commit before it (bca0b79).

- [x] **R1** compared with master: only the usage line prints something new without the flag
- [x] **R2** each hold has a case that goes red when the hold is taken out, except the ones under "Not covered"
- [x] **R3** cases for an `s/` branch, a receipt on the folder, inside it and in a nested worktree, and `--commander`
- [x] **R4** cases for missing, empty, broken and unterminated logs, a review without a head, and failing commands
- [x] **R5** case "a commit pushed while the tests are awaited" goes red without the coverage check
- [x] **R6** cases for the merge line and the ship record
- [x] **R7** the checker compared README, fast-flow and charles-flow with the code: nothing promised that is not there
- [x] **R8** the commander gate decides and prints the same; the other files are not in the diff

Not covered by a case of their own: the failing `jq` and `realpath` reads, the reviewed worktree's own log when the main log lacks the receipt, a receipt of this run without a folder, "cannot record", and the marker's removal.
