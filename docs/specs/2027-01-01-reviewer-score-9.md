# reviewer-score-9

Goal: Every review is tied to a named reviewer, and every finding ends as proven, wrong or missed, in a file a score can be counted from
Aim: 100% of new reviews have a reviewer name and an outcome for every Critical and Required finding, up from 0%

## Requirements

- [x] **R1** Every finished review records the reviewer's name. No named reviewer: a fixed name for the plain one.
- [x] **R2** The captain can record an outcome per finding, proven or wrong, next to today's count line. The count line keeps working unchanged, and a missing outcome shows as unknown, never as wrong or proven.
- [x] **R3** A missed fault is tied to the review that passed it: (a) the merged change was reverted; (b) the run was reopened; (c) a later round proves a finding on lines that an earlier round had already seen and that did not change since. Nothing else counts as missed.
- [x] **R4** The same event read twice counts once. A record that cannot be read is said out loud and never scored.
- [x] **R5** Nothing about when a push or merge is allowed changes. Do not touch ship.sh, the merge guard, the question check or its log, or the vice admiral.

- [x] **R6** The version is one higher than on master in every file that carries it.

## Accepted limits

- An outcome exists only when the captain writes the line `finding <n>: proven` or `finding <n>: wrong`. Without it the outcome is unknown. The hook tells the captain this when a review starts and when it ends; the skill and the rules text do not mention it yet.
- Reviews from before this version have no reviewer name and no list of what they saw: their reviewer is unknown and they get no missed fault from a later round.
- A revert after the run was closed shows only when `warcamp-roster.py reviews <repo>` runs again with origin fetched.
- A line that was changed and then changed back counts as unchanged.
- Only Claude reviews are kept, as before. Reviews by other engines are not in the file.
- A fault found by a later round is missed only when it is Critical or Required, and only the latest earlier round that saw every one of its lines as they are now can be blamed. Nobody is blamed for a fault, and it is named under problems, when any earlier round of the run cannot be judged (its record was lost, or another engine did it), saw only part of the lines and has a finding in that file, or has a doubtful finding while it saw any of the lines. A round that reported it clears everyone, without a problem line.
- A revert counts only for a merge that ship.sh recorded in that run. It is tied to the last review before the first such record. A merge made another way is not counted and not named; a captain cannot merge another way.
- When the last review before a revert or reopen did not pass or is not on record, nobody is blamed and it is named under problems.
- At a run close the line that the score step was skipped or ran too long is not shown; a run by hand shows it. The file can be written again at any time.
- A kept review that ended with an error is not listed: it graded nothing.
- RUN.md does not hold the place of a reopen, so a reopen is compared by time. A review whose record was lost takes its time from its end event, or from its id when there is none.
- An outcome line in another form than `finding <n>: proven` or `finding <n>: wrong` leaves the finding unknown. It is named under problems when it holds the word finding, a number and proven or wrong.
- A finding is doubtful when its file is not exactly one that round saw, or when it is in the same file without a readable line. A line is readable only as a whole number or `a-b` with a not above b. A finding in another file that round saw is about something else, with or without a line. Doubt makes some real misses count for nobody; that is meant.
- A file renamed between two rounds counts as not seen: nobody is blamed and it is not named.
- A review recorded again after a reopen can be tied to that reopen.
- What an earlier round saw is kept as the id of a git file version, not as text. When the branch is gone and git has cleaned that version up, by default after two weeks or more, a miss that was counted becomes "cannot be judged" in the next run of the count and is named under problems. Nothing reads the counts before then: the next piece, reviewer-crew-11, keeps those versions, and it is ordered before the first reader, reviewer-ranks-11.
- A round that reported the same fault a few lines away from where it was proven is taken as having reported something else.
- Two proven faults of one review that start on the same line count as one miss.
- A rare case that is not listed here and blames the wrong review is fixed in a later piece: nothing reads the blame yet.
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

- [x] **R1** Self-test part reviewer-score; the seventh review traced the name into the kept record.
- [x] **R2** Only the exact line sets an outcome; the proof reader answers the same with and without the lines, also with `open: 2`.
- [x] **R3** On a copy of real records: revert and reopen go to the right review; on two real runs 8 of 8 later-round blames are right, five of them checked by hand.
- [x] **R4** Two runs over 27 reviews and 200 findings give the same file, 0 problems; a record that cannot be read is named.
- [x] **R5** scripts/ship.sh has no diff; a run close ends as before when the new step fails, hangs or has no `timeout`.
- [x] **R6** 3.41.0 to 3.42.0 in plugin.json and both places of marketplace.json.

Whole self-test: 2843 passed, 0 failed; with omp and gitleaks hidden 2810 passed, 0 failed. Review 7: satisfies plan.
