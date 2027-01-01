# The checklist comes before the work

Goal: the captain writes the checklist before the sailor starts; the sailor builds against it, and a script turns the same list into the plan file the reviewer grades.

Aim: 100% of new pieces that are not small start with a checklist and a target, and 0 plan files are written by hand for them.

## Requirements

- [ ] **R1** A queued piece takes a new field `must`: a list of non-empty lines, each one thing a test or command can prove, including what may not break.
- [ ] **R2** `shipyard queue` refuses a new piece that is not small and has no `must` or no `aim`, and the refusal shows one short example. `aim` small needs neither.
- [ ] **R3** Rows already in a queue file without `must` keep working: start, show, drop, next.
- [ ] **R4** The sailor's message shows the lines as R1..Rn and asks for a proof per line in the report.
- [ ] **R5** A script writes the plan file `docs/specs/<date>-<id>.md` in the piece's worktree from the queued row: goal, aim, `- [ ] **R1** ...` lines with the same words, and `## Sign-off`. It never overwrites a plan that exists. A captain can still add lines before the review.
- [ ] **R6** `shipyard next` prints the exact command for that, with `run-state.sh init` using the file, at the moment a captain writes the plan by hand today. `run-state.sh` and the review lane do not change.
- [ ] **R7** The reviewer gets the same words the sailor got: a test shows that the R lines in the message and in the plan file are identical, including quotes, backticks and dollar signs.
- [ ] **R8** `rules/commander.md`: `must` is in the JSON example, step 2 of Check and review names the script, within the word limit the self-test checks. No other rule changes.
- [ ] **R9** The version goes up one minor step in both `.claude-plugin` files.

## Accepted limits

- Pieces queued before this version, small pieces without `must` and a worktree moved to another branch still get a plan written by hand. `shipyard next` prints the old command for them.
- `rules/commander.md` says a missing `aim` never blocks a piece. The code already refused one before this change. That line is corrected in its own job.

## Not asked

What a review checks, the merge guard, the captain block, the question check, the vice admiral switches, the ranks.

## Verification

`bash scripts/selftest.sh`

## Sign-off
