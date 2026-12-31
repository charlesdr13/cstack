# A captain's reviewed work merges in a repo with a no-mistakes remote

Goal: a captain with a passed review of ours can merge in a repo that also has a git remote named `no-mistakes`. Today `ship.sh` holds on the remote alone, whatever was reviewed.

This changes the merge guard: nothing merges or gets installed before the owner's own yes.

## Requirements
- [ ] **R1** With `--commander`, and a passed captain review by the rules `commander_gate` already applies (last review passed, a sailor built it, the review covers the code at the PR head), the remote causes no hold. Those checks are shared, not copied.
- [ ] **R2** In every other case with that remote it holds as before with the same text: no `--commander`, no review, a failed review, code after the review, a missing, empty or broken receipt, and `--chat-built`.
- [ ] **R3** Every other hold still runs after it, unchanged. Tests show that a red, a missing and a pending test result still hold in such a repo.
- [ ] **R4** Nothing changes in a repo without that remote.
- [ ] **R5** The existing r8a case keeps its meaning; no existing test is weakened, renamed or removed. New cases cover both sides: merges, and still held.
- [ ] **R6** SKILL.md, fast-flow.md and README.md change only where they say such a repo is always held.
- [ ] **R7** Version 3.32.0 in the plugin files.
- [ ] **R8** Where SKILL.md tells such a repo to skip our review, it says that a captain's piece still gets it; otherwise R1 can never apply to someone who follows the text.

## Not in scope
- A later review that crashed (its lane ended with an error, no verdict) after a passed one. `commander_gate` ignores it in every repo today, and so does this branch; the passed review must still cover the PR head. Holding on it everywhere is a job of its own.
- A test that the captain still passes the "merging deploys" stop in a repo with this remote. It was written, then removed on the owner's choice: its setup line is a deploy line in a file CI runs, and `ship.sh` holds every pull request that adds one. The same pass without the remote stays tested.
- Changing `--chat-built`, the captain block, the question check, the vice admiral, the ranks, run-state.sh or flow.json.

## Sign-off
- [x] **R1** `selftest.sh --only captain-remote`: 75 passed, 0 failed; the merge cases pass. That a second passed review merges too was run by hand, not kept as a test. The checks sit in one function that `commander_gate` also calls.
- [x] **R2** Same part: every listed case holds with the old text; undoing its one condition lets it merge. Removing the review check, the head check or the `--commander` check each turns cases red.
- [x] **R3** Same part: red, missing and pending test results hold. `commander_gate` runs again on the final head before the merge.
- [x] **R4** Checker compared `commander_gate` before and after: same checks, order and texts without the remote.
- [x] **R5** The self-test diff only adds lines; r8a is untouched.
- [x] **R6** Second review: met.
- [x] **R7** 3.32.0; `doctor.sh`: 20 ok, 0 failing.
- [x] **R8** Second review: met.

Whole self-test on 14bc87b: 2288 passed, 0 failed. After it only the captain-remote test block and this plan changed; GitHub runs the whole test on the final commit.
