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
- Changing `--chat-built`, the captain block, the question check, the vice admiral, the ranks, run-state.sh or flow.json.

## Sign-off
