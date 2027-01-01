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

Checked on 16e8d22 by a separate checker in fresh clones, unless a line names 732d790, the commit before the one review fix.

- [x] **R1** `must` is taken and checked; nine odd lines (quotes, backticks, `$(...)`, 3000 characters, accents) are kept as written and nothing in them ran.
- [x] **R2** A new piece that is not small is refused without `must` or `aim`, with a valid example in the refusal; small needs neither (732d790, and the self-test on 16e8d22).
- [x] **R3** On a copy of six real queues `show` and `show --json` are byte-identical to the base, and `next` differs only in the Rules line.
- [x] **R4** The message shows R1..Rn and asks for a proof per line (732d790, and the self-test on 16e8d22).
- [x] **R5** The script writes the plan and never changes one that exists. A plan that lacks a queued line is refused with that line named; ticked boxes and added lines are kept.
- [x] **R6** `next` prints the whole command. Run on a plan with an easier line it stops and starts no run. `run-state.sh` and the review lane are unchanged.
- [x] **R7** The R lines in the message and in the plan are identical for the nine odd lines (`cmp`).
- [x] **R8** Only the JSON example and step 2 changed in `rules/commander.md`; the word limit check passes.
- [x] **R9** 3.36.0 in both files.

Whole self-test: 2487 passed, 0 failed, 176 s. With `omp` and `gitleaks` hidden, as on GitHub: 2454 passed, 0 failed, 171 s, two SKIP lines.
Reviews: two. The first found one fault (a plan without the queued lines was accepted), fixed in 16e8d22. The second named a compiled Python file that was a leftover in the folder and never in a commit; removed.

Left for later: the script does not compare the goal, the aim or a second line with the same number in a plan that exists; it refuses a line that lost only a trailing space; `next` does not show why the plan script failed.
