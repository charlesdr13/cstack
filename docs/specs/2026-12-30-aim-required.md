# Every job names its bigger aim, and the queue refuses one without it

Asked: "make be-delusional and be-superintelligent be used now, and reinstall."
Why: the captain's page only advises a bigger aim. Of 161 pieces queued in two days, 2 had a goal with a clear big number. Nothing asks for it, so it is skipped.
Merge: when CI is green and the review passed.

- [x] **R1** `warcamp queue` needs a new key `aim` on every new piece: one line that is either `small` or `small: <why>` (a small fix), or a target holding at least one digit. Anything else is refused as `<id>: aim must be "small" or one line with a number` and nothing is written. The number is only asked for, never judged. Pieces already on the list are never checked again and still start, wait, drop and resume without an `aim`.
- [x] **R2** The message a sailor gets shows a line `Aim: <aim>` under the goal when the piece has an aim that is not small, followed by one line: the goal is what must be done; the aim is how far to push the same line, in the same files, no new scope; report the number reached and what stopped it (an unclear goal, a missing check or a real limit). A small piece, or an old piece without the key, gets the message it gets today.
- [x] **R3** `rules/commander.md`, "Aim for the big version": before splitting anything larger than a small fix, load the skills `be-delusional` and `be-superintelligent` when installed, answer their questions yourself and do not stop for a go they ask for: his message approved the mission. `aim` goes on every piece with its number, `small` on a small fix; not reaching the aim never blocks a piece. Both example pieces and the field list show `aim`. The page stays at most 1647 words: cut words, never a rule.
- [x] **R4** `rules/vice-chat.md`, the point about never making his ask smaller: use the same two skills, when installed, to write the mission's aim with a number. The page stays inside its own word limit.
- [x] **R5** Self-tests: missing aim, aim without a digit, aim of two lines and aim that is not text are refused and nothing is written; `small`, `small: why` and a numbered aim are taken; the sailor's message holds the aim for a numbered piece and not for a small one; a queue file with an old piece without `aim` still starts it. Every fixture that queues a piece gets an `aim`.
- [x] **R6** Version 3.26.0 in every place the release check compares.

Must keep working: `bash scripts/selftest.sh` and `bash scripts/doctor.sh`. No client, repository or person names anywhere in the change.
Files: `scripts/warcamp-handout.py`, `scripts/selftest.sh`, `rules/commander.md`, `rules/vice-chat.md`, `README.md` if it lists the keys of a piece, the version files.
Convention to copy: `check()` and `message()` in `scripts/warcamp-handout.py`, and the `ho_` tests in `scripts/selftest.sh`.
Grill waived: one new required key; no money, sign-in or stored data.

## Sign-off

review: 0 proven, 0 dropped (1 round, 5 wording notes, 4 taken)

Doctor 0 failing. The whole self-test is the check on the pull request.

- [x] **R1** `warcamp queue` needs a new key `aim` on every new piece: one line that is either `small` or `small: <why>` (a small fix), or a target holding at least one digit. Anything else is refused as `<id>: aim must be "small" or one line with a number` and nothing is written. The number is only asked for, never judged. Pieces already on the list are never checked again and still start, wait, drop and resume without an `aim`. — "queue refuses each bad input and writes nothing" (missing, empty, no digit, "small:", two lines, a number type), "queue says what an aim must be", "queue takes small, small with why and a numbered aim" and "an old piece without aim starts" pass
- [x] **R2** The message a sailor gets shows a line `Aim: <aim>` under the goal when the piece has an aim that is not small, followed by one line: the goal is what must be done; the aim is how far to push the same line, in the same files, no new scope; report the number reached and what stopped it (an unclear goal, a missing check or a real limit). A small piece, or an old piece without the key, gets the message it gets today. — "a numbered aim is in the message, under the goal", "a small piece shows no aim" and "its message has no aim" pass
- [x] **R3** `rules/commander.md`, "Aim for the big version": before splitting anything larger than a small fix, load the skills `be-delusional` and `be-superintelligent` when installed, answer their questions yourself and do not stop for a go they ask for: his message approved the mission. `aim` goes on every piece with its number, `small` on a small fix; not reaching the aim never blocks a piece. Both example pieces and the field list show `aim`. The page stays at most 1647 words: cut words, never a rule. — "a captain aims ten times further, never wider, with a proof" passes with each rule pinned; the page is 1647 words, the section 160
- [x] **R4** `rules/vice-chat.md`, the point about never making his ask smaller: use the same two skills, when installed, to write the mission's aim with a number. The page stays inside its own word limit. — "the vice admiral never makes the ask smaller" passes; the page is 689 words of 700
- [x] **R5** Self-tests: missing aim, aim without a digit, aim of two lines and aim that is not text are refused and nothing is written; `small`, `small: why` and a numbered aim are taken; the sailor's message holds the aim for a numbered piece and not for a small one; a queue file with an old piece without `aim` still starts it. Every fixture that queues a piece gets an `aim`. — hand-out and aim tests 55 of 55 on the final code; the new tests fail 75 times against the old code
- [x] **R6** Version 3.26.0 in every place the release check compares. — the self-test's version check passes
