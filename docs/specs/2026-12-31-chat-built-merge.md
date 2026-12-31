# The merge tool can merge a small job that one normal chat wrote

Goal: `ship.sh` holds any run without a builder's receipt, so a small job that one chat wrote itself always stops for the owner. The owner approved one named way past that single hold. A clean separate review and passing tests on that exact version stay.

- [ ] **R1** `ship.sh ... --chat-built` replaces only the hold "no implement-lane receipt from a worktree". Without the flag every case behaves as before, with the same texts.
- [ ] **R2** With the flag it holds, each with its own reason, unless the run's last review passed, ran in a linked worktree of this repo, graded the PR's branch, and covers the code at the PR head by the check the commander gate uses.
- [ ] **R3** A sailor's piece can never use it: it holds for an `s/` branch, for any sailor or builder receipt on the reviewed folder, and together with `--commander`.
- [ ] **R4** A missing, empty or broken receipt file, or a review receipt without a head, holds.
- [ ] **R5** All later holds still run: open items, plan and sign-off, workflows and risky paths, tests on the head commit, the exact-commit merge.
- [ ] **R6** The merge line and the run's record say that this way was used.
- [ ] **R7** The flow docs say when a chat may use it, and the lines that say the opposite are gone. The usage text names the flag.
- [ ] **R8** The commander gate, the captain block, the question check, the vice admiral, the ranks, `run-state.sh` and `flow.json` behave as before.

Accepted limits:
- R3 recognises a sailor's or builder's work by its folder, branch or commits as they are on record. Work that left no such trace is not recognised: copied by hand into new commits (cherry-pick, rebase), or made on a detached HEAD in a worktree that is gone. The review, sign-off and tests still apply to it.
- A chat's worktree with the same git name as a removed builder's worktree holds.
- The reviewed worktree must still exist when the job merges.
- The tool cannot measure "small"; the chat must ask for this way by name.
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
