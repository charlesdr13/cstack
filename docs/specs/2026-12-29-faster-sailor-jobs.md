# Faster sailor jobs: known mistakes up front, findings straight to the sailor

## Why

Measured over a week of jobs, from a sailor's first line to the push: about a quarter of the time is
building, half is checking. Two waits in the checking buy little:

- After each review the captain has a helper run every `Repro:`, waits, then sends the proven findings
  on. Most findings are proven (about 4 in 5), and the sailor has to run them again anyway to fix them.
- The helper reads the whole diff and runs the proof commands first, and only then the review starts,
  though neither needs the other.

And a sailor meets the crew's known mistakes only when the inspector finds them again.

## What must be true when done

- [x] **R1** The message a piece starts with (`message` in `scripts/warcamp-handout.py`) carries the ship's past mistakes: the same newest 12 different `wrong` lines that `inspect` in `scripts/warcamp-roster.py` prints, from one shared function there, over all repos of the ship, whether or not the ship has an inspector. One bullet each, under one line saying these are mistakes this crew made before, to avoid while building and to check the diff against before reporting. No such line: the message is exactly as before. Any failure while reading them starts the piece without them, never a failed or late start. `inspect` prints exactly what it printed before.
- [x] **R2** `warcamp next`, a finished review nobody recorded: the state text stays `a finished review is not recorded`; the next step says, in this order: with nothing Critical or Required in it, record `0 proven, 0 dropped; open: 0`; else send every Critical and Required finding to the sailor at once, word for word (j5_send_message), with the instruction to run each Repro before touching the code, where it shows the fault to write a test that fails and then fix it, and where it does not to change nothing and send back the command and its output; when it answers, have `cstack:claude-checker` run only the Repros the sailor calls wrong and every one on money, sign-in or data loss; then record `<n> proven, <m> dropped; open: <k>`, k being the proven ones not fixed. Both record commands are printed in full, as today's one is.
- [x] **R3** That state comes before `soldier work after the last review`, so a sailor who has answered does not hide the missing record. A running, failed or stopped review is still told first, and `soldier working` before all.
- [x] **R4** The brake after three rounds holds in the new order: when two or more reviews are already recorded and one more is not, the send step of R2 asks the sailor to rebuild that part another way or cut it, and not to patch. The `findings open` state (a record with open findings) keeps its two texts for under and from 3 rounds, except that "every proven finding" goes with the same instruction as R2.
- [x] **R5** `warcamp next`, uncommitted work: check with `git status` that only the piece's files changed, then the commit command. No helper reads the diff before the review. Every step that starts a review adds: in the same step have `cstack:claude-checker` run the piece's proof commands, unless it is a small fix.
- [x] **R6** `rules/commander.md`, "Check and review", says the same in its own short words: `git status` first; the review and the checker (proof commands, does the diff do what the piece asked) start side by side in one step; findings and failed proofs go to the soldier together, at once and word for word; the soldier runs each Repro first; the checker runs only those the soldier calls wrong and every one on money, sign-in or data loss; record after the answer. It keeps: telling Charles after 3 failed tries, the wait for the turn to end, the headers of the review, the record command, 2 rounds as the aim.
- [x] **R7** The same file says what a small fix is and what it skips: one area, nothing on money, sign-in or stored data; one piece, no comparison of wiki and code, no checker, one review, then push. The file as a whole has no more words than before (1,647 by `wc -w`): shorten what the change makes redundant.
- [x] **R8** `README.md` (the `queue`/`handout` and `next` paragraphs, and the paragraph on `past.md`) matches; version 3.25.0 wherever 3.23.0 stands as the plugin's version.

## Files

`scripts/warcamp-roster.py`, `scripts/warcamp-handout.py`, `scripts/warcamp-next.sh`,
`rules/commander.md`, `scripts/selftest.sh`, `README.md`, the version files in `.claude-plugin/`.
`agents/claude-checker.md` only if a sentence in it becomes false.

## Must keep working

- Every gate stays as it is: `charles_review_passed`, `warcamp push`, `ship.sh`, `run-state.sh` and the
  captain block are not touched. Sailor work after a review still needs a new review.
- A mission under way when this is installed: a review already recorded with open findings gets a
  sensible next step.
- `bash scripts/selftest.sh && bash scripts/doctor.sh`, with the default temp folder.
- Tests use made-up names and mistakes only: this repo is public.

## Not in this slice

- Reviews that start by themselves when a sailor lands.
- Skipping the second review when a sailor changed nothing after a finding.

Grill waived: no gate, data or money path changes; 8 requirements.

merge: green CI and a passed review

## Sign-off

review: 1 proven, 0 dropped (fixed)

self-test: 1941 passed, 0 failed; doctor: 20 ok, 0 failing

- [x] **R1** The message a piece starts with (`message` in `scripts/warcamp-handout.py`) carries the ship's past mistakes: the same newest 12 different `wrong` lines that `inspect` in `scripts/warcamp-roster.py` prints, from one shared function there, over all repos of the ship, whether or not the ship has an inspector. One bullet each, under one line saying these are mistakes this crew made before, to avoid while building and to check the diff against before reporting. No such line: the message is exactly as before. Any failure while reading them starts the piece without them, never a failed or late start. `inspect` prints exactly what it printed before. — `handout: the ship's past mistakes, newest first, each once`, `no past mistake, the message as before`, `an unreadable record still starts the piece`, `a broken record still starts the piece`, and all `inspector:` tests of `past.md` pass
- [x] **R2** `warcamp next`, a finished review nobody recorded: the state text stays `a finished review is not recorded`; the next step says, in this order: with nothing Critical or Required in it, record `0 proven, 0 dropped; open: 0`; else send every Critical and Required finding to the sailor at once, word for word (j5_send_message), with the instruction to run each Repro before touching the code, where it shows the fault to write a test that fails and then fix it, and where it does not to change nothing and send back the command and its output; when it answers, have `cstack:claude-checker` run only the Repros the sailor calls wrong and every one on money, sign-in or data loss; then record `<n> proven, <m> dropped; open: <k>`, k being the proven ones not fixed. Both record commands are printed in full, as today's one is. — `next: a finished review nobody recorded` and `then only the disputed and the dangerous Repros, then the record` pass
- [x] **R3** That state comes before `soldier work after the last review`, so a sailor who has answered does not hide the missing record. A running, failed or stopped review is still told first, and `soldier working` before all. — `a sailor's answer does not hide the missing record, and is not asked for twice` and `a running review is told before an unrecorded one` pass (the first is the review's proven finding, fixed)
- [x] **R4** The brake after three rounds holds in the new order: when two or more reviews are already recorded and one more is not, the send step of R2 asks the sailor to rebuild that part another way or cut it, and not to patch. The `findings open` state (a record with open findings) keeps its two texts for under and from 3 rounds, except that "every proven finding" goes with the same instruction as R2. — `two rounds recorded and one not: rebuild or cut`, `and no patching`, `open findings go to the soldier`, `from the third round, stop patching` pass
- [x] **R5** `warcamp next`, uncommitted work: check with `git status` that only the piece's files changed, then the commit command. No helper reads the diff before the review. Every step that starts a review adds: in the same step have `cstack:claude-checker` run the piece's proof commands, unless it is a small fix. — `uncommitted work` and `no helper reads the diff before the review` pass; the review step names the checker beside it, except for a small fix (`warcamp-next.sh:85`)
- [x] **R6** `rules/commander.md`, "Check and review", says the same in its own short words: `git status` first; the review and the checker (proof commands, does the diff do what the piece asked) start side by side in one step; findings and failed proofs go to the soldier together, at once and word for word; the soldier runs each Repro first; the checker runs only those the soldier calls wrong and every one on money, sign-in or data loss; record after the answer. It keeps: telling Charles after 3 failed tries, the wait for the turn to end, the headers of the review, the record command, 2 rounds as the aim. — read in "Check and review", steps 1, 3 and 4; `captain block passes every command in the commander rules` passes
- [x] **R7** The same file says what a small fix is and what it skips: one area, nothing on money, sign-in or stored data; one piece, no comparison of wiki and code, no checker, one review, then push. The file as a whole has no more words than before (1,647 by `wc -w`): shorten what the change makes redundant. — `rules/commander.md:49` says what a small fix is and skips; `wc -w` is 1646 and `the commander rules are at most 1647 words` passes
- [x] **R8** `README.md` (the `queue`/`handout` and `next` paragraphs, and the paragraph on `past.md`) matches; version 3.25.0 wherever 3.23.0 stands as the plugin's version. — README lines on `past.md`, `handout` and `next` read; `inspector: version 3.25.0` passes
