# Nothing merges on a review of older code, and every flow name is held to its checks

Goal: every merge path in `scripts/ship.sh` holds when the reviewed commit is not the code being merged, or when a later review did not pass; and every flow name in use has its phase names and review text checked. Checks only get stricter, never looser.

## Requirements

- [ ] **R1** The normal merge path (no `--commander`, no `--chat-built`) compares the reviewed commit with the pull request through the same `review_covers` the other two paths use, reading `.head` of the start event of the last passing review the same way. No second copy of the logic.
- [ ] **R2** On the normal path a review without a recorded commit holds, with a plain reason that says to review again.
- [ ] **R3** `fast-flow` means `fast` everywhere in `run-state.sh`, decided in one place.
- [ ] **R4** `chat` is a known flow name with the phase-name check and the `open: <n>` check on the review text. Only the builder's receipt is left out for it, by design; nothing else, and for no other flow.
- [ ] **R5** `init` refuses an unknown flow name and prints the known names. What the existing unknown-name test proves stays proven.
- [ ] **R6** Every run already open, under any name, can still be closed.
- [ ] **R7** The cases listed as not covered at the end of `docs/specs/2026-12-31-chat-built-merge.md` have tests. A real fault found there is reported, not fixed silently.
- [ ] **R8** Every merge path holds when a later review of the same run started, or ended with an error, after the review that passed.
- [ ] **R9** The version goes up one minor step in both `.claude-plugin` files.
- [ ] **R10** No existing test is weakened or removed, and nothing that held before now passes.
- [ ] **R11** Every flow text (README, the skill, the commands) gives the one order the merge check accepts: commit, review that commit, then push. A fix after a review is committed and reviewed again.
- [ ] **R12** A review log with a line that cannot be read holds the merge; the message names the file and the line number and says to review again.
- [ ] **R13** Every merge path holds when a finished review was not recorded: the last review record names the last review that passed, under any flow name. `run-state.sh` takes at most one record for each passing review of a run that has review rows, and refuses one when no passing review is waiting. Recording an earlier review late, then the later one, works.

## Accepted limits

- A run whose review was recorded before this version has no name in the record: it holds until one more review is run and recorded.
- A torn or removed end row of a review that was already recorded: the run has more records than receipts, the hold and `run-state.sh` say so, and the way out is a new run (two more reviews and one record would also clear it). The same for an older run that already has more records than receipts.
- One unreadable line in a repo's review log holds every merge in that repo until it is removed. On purpose: the line may be a later review that did not pass.
- A chat-built run left half-way needs `--force` to close.

- A review record without a run id cannot be tied to a run, so a later one of those does not hold a merge.
- `flow-status.sh` and `runs-sweep.sh` still print "no guidance" for old open runs named `fast-flow`: a message only, no check depends on it.
- Old open runs under other unknown names accept any phase, so that they can be finished. No new one can be started.
- When `flow.json` cannot be read, `init` still goes on, as before.
- README's text for recording a no-mistakes review has no `open: <n>` and is refused; this was already so for the other flows.

## Not asked

The captain block, the check on captains' questions and its log, the vice admiral switches, the ranks.

## Verification

`bash scripts/selftest.sh`

## Sign-off
