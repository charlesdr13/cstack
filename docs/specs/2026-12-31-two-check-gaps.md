# Nothing merges on a review of older code, and every flow name is held to its checks

Goal: every merge path in `scripts/ship.sh` holds when the reviewed commit is not the code being merged, or when a later review did not pass; and every flow name in use has its phase names and review text checked. Checks only get stricter, never looser.

## Requirements

- [x] **R1** The normal merge path (no `--commander`, no `--chat-built`) compares the reviewed commit with the pull request through the same `review_covers` the other two paths use, reading `.head` of the start event of the last passing review the same way. No second copy of the logic.
- [x] **R2** On the normal path a review without a recorded commit holds, with a plain reason that says to review again.
- [x] **R3** `fast-flow` means `fast` everywhere in `run-state.sh`, decided in one place.
- [x] **R4** `chat` is a known flow name with the phase-name check and the `open: <n>` check on the review text. Only the builder's receipt is left out for it, by design; nothing else, and for no other flow.
- [x] **R5** `init` refuses an unknown flow name and prints the known names. What the existing unknown-name test proves stays proven.
- [x] **R6** Every run already open, under any name, can still be closed.
- [x] **R7** The cases listed as not covered at the end of `docs/specs/2026-12-31-chat-built-merge.md` have tests. A real fault found there is reported, not fixed silently.
- [x] **R8** Every merge path holds when a later review of the same run started, or ended with an error, after the review that passed.
- [x] **R9** The version goes up one minor step in both `.claude-plugin` files.
- [x] **R10** No existing test is weakened or removed, and nothing that held before now passes.
- [x] **R11** Every flow text (README, the skill, the commands) gives the one order the merge check accepts: commit, review that commit, then push. A fix after a review is committed and reviewed again.
- [x] **R12** A review log with a line that cannot be read holds the merge; the message names the file and the line number and says to review again.
- [x] **R13** Every merge path holds when a finished review was not recorded: the last review record names the last review that passed, under any flow name. `run-state.sh` takes at most one record for each passing review of a run that has review rows, and refuses one when no passing review is waiting. Recording an earlier review late, then the later one, works.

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

Commit 015f353. Fifth review: satisfies the plan, three nits. The touched parts of the self-test pass; the whole one last ran on 6256806 (2412 passed, 0 failed) and runs again on the pull request.

- [x] **R1** `ship-later`: the normal path calls the shared `review_covers`; a merge of code the review did not see holds.
- [x] **R2** `ship-later`: a review without a commit holds with "review again".
- [x] **R3** `flow-graph`: `fast-flow` gets the phase names and review text check of `fast`.
- [x] **R4** `ship-chat`, `flow-graph`: `chat` skips only the builder's receipt; a `fast-flow` run nobody built records none.
- [x] **R5** `flow-graph`; every flow name the commands, rules and hand-out text use was tried and accepted, a made-up one refused.
- [x] **R6** `flow-graph`: runs under old names close.
- [x] **R7** `ship-chat`: the listed cases have tests; no real fault found in them.
- [x] **R8** `ship-later`, `ship-commander`, `ship-chat`: a later review that failed or did not finish holds on all three paths, also when another run has an end row with the same id.
- [x] **R9** 3.34.0 in both files.
- [x] **R10** All check names of `ship-run` are still there; the review found no weaker assertion and no path that newly passes.
- [x] **R11** README, the skill and `commands/fast-flow.md` say commit, review, push.
- [x] **R12** `ship-record`: torn, cut-off and unreadable lines hold with file and line number.
- [x] **R13** `ship-record`; on copies of real records every sailor-built finished job tried (6 of 6) is still accepted, and a whole job acted out ends in a merge.

Left for later: recording an earlier review after a later one ended names the later one in both records, so the text of the last record decides; `read_review` counts passing reviews a second time; three message checks also pass on empty output.
