# reviewer-score-9

Goal: Every review is tied to a named reviewer, and every finding ends as proven, wrong or missed, in a file a score can be counted from
Aim: 100% of new reviews have a reviewer name and an outcome for every Critical and Required finding, up from 0%

## Requirements

- [ ] **R1** Every finished review records the reviewer's name. No named reviewer: a fixed name for the plain one.
- [ ] **R2** The captain can record an outcome per finding, proven or wrong, next to today's count line. The count line keeps working unchanged, and a missing outcome shows as unknown, never as wrong or proven.
- [ ] **R3** A missed fault is tied to the review that passed it: (a) the merged change was reverted; (b) the run was reopened; (c) a later round proves a finding on lines that an earlier round had already seen and that did not change since. Nothing else counts as missed.
- [ ] **R4** The same event read twice counts once. A record that cannot be read is said out loud and never scored.
- [ ] **R5** Nothing about when a push or merge is allowed changes. Do not touch ship.sh, the merge guard, the question check or its log, or the vice admiral.

- [ ] **R6** The version is one higher than on master in every file that carries it.

## Accepted limits

- An outcome exists only when the captain writes the line `finding <n>: proven` or `finding <n>: wrong`. Without it the outcome is unknown. The hook tells the captain this when a review starts and when it ends; the skill and the rules text do not mention it yet.
- Reviews from before this version have no reviewer name and no list of what they saw: their reviewer is unknown and they get no missed fault from a later round.
- A revert after the run was closed shows only when `warcamp-roster.py reviews <repo>` runs again with origin fetched.
- A line that was changed and then changed back counts as unchanged.
- Only Claude reviews are kept, as before. Reviews by other engines are not in the file.
- A fault found by a later round is missed only when it is Critical or Required. If any earlier round that saw the line reported it, or that cannot be told, nobody is blamed for that fault. That holds for the whole fault, not only for that round.
- A revert counts only for a merge that ship.sh recorded in that run. It is tied to the last review before the first such record. A merge made another way ties to nobody and is named under problems.
- When the last review before a revert or reopen did not pass or is not on record, nobody is blamed and it is named under problems.
- At a run close the line that the score step was skipped or ran too long is not shown; a run by hand shows it. The file can be written again at any time.
- A kept review that ended with an error is not listed: it graded nothing.
- RUN.md does not hold the place of a reopen, so a reopen is compared by time. A review whose record cannot be read takes its time from its id.
- An outcome line in another form than `finding <n>: proven` or `finding <n>: wrong` leaves the finding unknown. It is named under problems when it holds the word finding, a number and proven or wrong.
- An earlier finding counts as about something else only with exactly the file the round saw and another file or lines that do not overlap. Overlapping lines count as reported. Everything else, also a finding without a line, cannot be told: nobody is blamed, one problem line.
- A run with no kept review at all is not in the file.
- The same fault proven by two later rounds with different start lines can count twice.
- Nothing reads the file yet to choose, rank or judge anyone. That is the next job.

## Verification

- `bash scripts/selftest.sh` whole, with the real home, and once with `omp` and `gitleaks` hidden: 0 failed.
- `warcamp-roster.py reviews` on a copy of this server's real records: every kept review is listed or named under problems, a second run gives the same file, and nothing else on disk changes.
- On the real records the number of proven and wrong findings never goes above what the count lines say.
- `run-state.sh phase`, `shipyard push` and `ship.sh` read a review proof with outcome lines the same way as one without.
- No deploy word in the new lines of `scripts/selftest.sh`; gitleaks clean.

## Sign-off
