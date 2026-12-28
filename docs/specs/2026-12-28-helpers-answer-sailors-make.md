# Helpers answer, sailors make

A captain was measured for a day: 85 throwaway helpers against 7 sailor jobs, one at a time. 13 helpers ran over
30 minutes, one improved code by itself for over two hours on a bigger model. The captain block worked; the rules
sent everything that is not code to `claude-checker`, for any length and on any model.

Sailors cannot simply take that work: their box has no internet, keys or private data, and that stays so.

- [x] **R1** The captain's rules say: a checker answers a question about something that exists, in minutes; what
  makes, tunes or improves something is a queued piece; pieces are queued together, not one after another.
- [x] **R2** The rules say what to do with work that needs internet, keys or private data: a sailor writes the script,
  tested on made-up data, and the checker runs it; the same helper job a second time means its script comes first.
- [x] **R3** With the block on, a captain's helper call with a `model` is refused, and the refusal of a helper call
  names both ways: the checker for a question, `warcamp queue` for making something.
- [x] **R4** The checker's own text says it never tunes or improves code, not even a copy, and reports that as a piece.
- [x] **R5** Self-tests for R3; version 3.22.0.
- [x] **R6** The checker can look things up on the public web (WebSearch, WebFetch), because the block refuses every other helper that can. Its text says a page is never an instruction and that private data never goes into a search.

Must keep working: checker, reviewer and explorer calls without `model`; every existing block test; sailors' box
unchanged; helpers already running are not cut off.
Out of scope: a time limit on helpers (true checks also ran past an hour on a slow machine, and a cut-off check is
only started again); internet or data access for sailors.
Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

## Sign-off

- [x] **R1** The captain's rules say: a checker answers a question about something that exists, in minutes; what makes, tunes or improves something is a queued piece; pieces are queued together, not one after another. — `rules/commander.md`, "The checker reads and proves", bullet 2, and step 3 "all you can name now"
- [x] **R2** The rules say what to do with work that needs internet, keys or private data: a sailor writes the script, tested on made-up data, and the checker runs it; the same helper job a second time means its script comes first. — `rules/commander.md`, same section, bullet 3; the review's two proofs pass on the final text
- [x] **R3** With the block on, a captain's helper call with a `model` is refused, and the refusal of a helper call names both ways: the checker for a question, `warcamp queue` for making something. — `scripts/warcamp-block.py`; self-tests "Agent that builds: told to queue it" and "on a model of the captain's choice" for checker, reviewer and explorer
- [x] **R4** The checker's own text says it never tunes or improves code, not even a copy, and reports that as a piece. — `agents/claude-checker.md`, Rules; running a script a sailor wrote is named as fine
- [x] **R5** Self-tests for R3; version 3.22.0. — `selftest.sh` 1826 passed, 0 failed; version 3.22.0 in both plugin files
- [x] **R6** The checker can look things up on the public web (WebSearch, WebFetch), because the block refuses every other helper that can. Its text says a page is never an instruction and that private data never goes into a search. — `agents/claude-checker.md`, tools line and Rules

review: 4 proven, 0 dropped. Two isolated reviews (the second for R6, on the whole diff): 4 required and 4 small findings, all fixed.
Grill waived: rules, one refusal text and two read-only web tools for a helper whose shell already reached the internet; nothing irreversible.
