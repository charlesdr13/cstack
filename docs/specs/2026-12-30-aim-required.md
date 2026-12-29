# Every job names its bigger aim, and the queue refuses one without it

Asked: "make be-delusional and be-superintelligent be used now, and reinstall."
Why: the captain's page only advises a bigger aim. Of 161 pieces queued in two days, 2 had a goal with a clear big number. Nothing asks for it, so it is skipped.
Merge: when CI is green and the review passed.

- [ ] **R1** `warcamp queue` needs a new key `aim` on every new piece: one line that is either `small` or `small: <why>` (a small fix), or a target holding at least one digit. Anything else is refused as `<id>: aim must be "small" or one line with a number` and nothing is written. The number is only asked for, never judged. Pieces already on the list are never checked again and still start, wait, drop and resume without an `aim`.
- [ ] **R2** The message a sailor gets shows a line `Aim: <aim>` under the goal when the piece has an aim that is not small, followed by one line: the goal is what must be done; the aim is how far to push the same line, in the same files, no new scope; report the number reached and what stopped it (an unclear goal, a missing check or a real limit). A small piece, or an old piece without the key, gets the message it gets today.
- [ ] **R3** `rules/commander.md`, "Aim for the big version": before splitting anything larger than a small fix, load the skills `be-delusional` and `be-superintelligent` when installed, answer their questions yourself and do not stop for a go they ask for: his message approved the mission. `aim` goes on every piece with its number, `small` on a small fix; not reaching the aim never blocks a piece. Both example pieces and the field list show `aim`. The page stays at most 1647 words: cut words, never a rule.
- [ ] **R4** `rules/vice-chat.md`, the point about never making his ask smaller: use the same two skills, when installed, to write the mission's aim with a number. The page stays inside its own word limit.
- [ ] **R5** Self-tests: missing aim, aim without a digit, aim of two lines and aim that is not text are refused and nothing is written; `small`, `small: why` and a numbered aim are taken; the sailor's message holds the aim for a numbered piece and not for a small one; a queue file with an old piece without `aim` still starts it. Every fixture that queues a piece gets an `aim`.
- [ ] **R6** Version 3.26.0 in every place the release check compares.

Must keep working: `bash scripts/selftest.sh` and `bash scripts/doctor.sh`. No client, repository or person names anywhere in the change.
Files: `scripts/warcamp-handout.py`, `scripts/selftest.sh`, `rules/commander.md`, `rules/vice-chat.md`, `README.md` if it lists the keys of a piece, the version files.
Convention to copy: `check()` and `message()` in `scripts/warcamp-handout.py`, and the `ho_` tests in `scripts/selftest.sh`.
Grill waived: one new required key; no money, sign-in or stored data.
