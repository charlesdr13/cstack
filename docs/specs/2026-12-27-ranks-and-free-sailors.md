# Five ranks, and free sailors first

Goal (from the prompt Charles approved, 2026-12-26): "deckhand, sailor, bosun, second mate, first mate. Ranks come from proven work only. A higher rank gets harder missions, never the right to skip a review." and "free sailor who fits first, new deckhand if nobody fits." and "Nobody [...] changes their own rank, access or tests."

## Facts this rests on
- A piece that names no sailor always gets a new deckhand (`decide` in `warcamp-handout.py`), even with a free one there: 4 of the first 15 records in `handout.jsonl`.
- Every sailor already works on one piece at a time: an open piece puts its sailor in `busy`. "One piece at a time until 3 pass" needs no code.
- `enlist` counts script recruits in its limit of five and in its 70% check, so a captain can no longer recruit a specialist in legion-knowledge (nine sailors, six of them made by the script).
- A rank is a file with one word. Only `warcamp rank` writes it, by hand: `data-tools` has 50 points and is still `private`. No rank decides anything today.
- Two places know the rank words: `warcamp-roster.py` and the push log in `warcamp.sh`. The installed Code13 prints a word it does not know as it is.
- `agent.md` goes whole into the sailor's prompt (`warcamp-claude.sh`), so a deckhand on a second piece would read the first piece's field and test.
- `accounts()` looks at names only: a sailor whose account Charles switched off is still given work, and its start fails.

Script recruit: a sailor called `deckhand-<n>`, or `<other sailor of the project>-<n>`.

## Requirements
- [x] **R1** Fifth rank `first mate`, reached at 100 points, known to `warcamp-roster.py` and to the push log in `warcamp.sh`. The stored words of the other four stay. `warcamp show` (text) prints deckhand, sailor, bosun, second mate, first mate; `--json` keeps the stored words. `warcamp rank` and `recruit --rank` take stored words and sea names and store the stored word. An unknown word in a rank file still counts as `rookie`.
- [x] **R2** Every hand-out pass ends by raising, one step, each sailor whose points reach the next rank, with a line in its `ranks.jsonl` (`"reason": "points: <n>"`) and one printed line. It never lowers a rank. When the newest line of `ranks.jsonl` lowered the rank, the sailor stays there until somebody raises it by hand. A problem in one project stops neither the others nor the pass.
- [x] **R3** A piece that names no sailor goes to, in this order: the deckhand its failed start made (as today); a free sailor whose `## Yours` covers every file of the piece, highest rank first, then name; a free `deckhand-<n>` of the project, lowest number first; a new deckhand. A piece that names a sailor: as today.
- [x] **R4** `decide` stays pure. The names of R3 come in the snapshot as a new key of the piece; a record without that key is decided as before, so `warcamp handout --replay` over records written by 3.16.0 says 0 differences.
- [x] **R5** Before its chat starts, a `deckhand-<n>` that gets another piece has its `Field:` and `## Test` set to the piece's and the piece's files added to `## Yours`. Name and lessons stay. More than 40 paths: the oldest go, never one of this piece. No other sailor's `agent.md` changes. A pass killed in between gives the same result when it runs again.
- [x] **R6** A sailor whose C13 account has `"enabled": false` gets no work, and nothing here ever changes that switch. Its name stays taken. A piece that names it waits with a reason that says the account is switched off.
- [x] **R7** `enlist` counts only sailors that are not script recruits for the limit of five, and compares the 70% only with those.
- [x] **R8** README describes ranks and the order of hand-out in a few lines. Selftest covers R1 to R7, with fakes, no network, under 30 seconds more in total; each new test fails when its code is taken out.

## Files
`scripts/warcamp-roster.py`, `scripts/warcamp-handout.py`, `scripts/warcamp.sh`, `scripts/selftest.sh`, `README.md`, version 3.17.0 in both manifests.

## Out of scope
- **Resting deckhands (14 days without work).** Its own slice. None can be due before 2027-01-10, and with R3 a project has at most as many deckhands as it once had pieces at work together. It needs a mark of its own, apart from the switch in C13, and a way for a captain's message to wake the sailor.
- A "hard" mark on a piece: rank only decides who is asked first. Ranks that allow or forbid anything. Reflection of captains (3.18.0), reviews that start by themselves (3.19.0), screens (part 5), deleting any sailor.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. Copy the style of the code around each change.

Undo: `warcamp rank` by hand, or revert the merge.

merge: normal cstack path.

## Grill verdict — 2026-12-27

- Rounds: 1 (self) + 0 (user)
- Attacks raised: 10 — resolved from source: 0, changed the plan: 10, escalated: 0
- Plan changes: resting taken out (attacks 1, 2, 3, 6: the C13 switch as the only state would undo a switch Charles made, a message to a resting sailor fails for good, two writers of the settings file can erase each other, "not merged" cannot be told after a squash); ranks are raised by every hand-out pass, not by the idle pass alone (4); the new order depends on a new snapshot key (5); the push log learns the fifth rank (7); a switched-off sailor gets no work (8); a reused deckhand gets the new field and test, and never loses a path of its piece (9); six script recruits, not five (10)
- Accepted risks: a sailor a captain named `api-2` next to `api` counts as a script recruit and so escapes the limit of five; a named sailor that got a piece by fit is busy when a piece names it, so a twin is made, as today; what a `## Yours` line says after " except " is not read, so a sailor can be picked for a file it leaves to another (the piece lists its exact files and its captain chose them).
- Unresolved: none

## Sign-off

- [x] **R1** Fifth rank `first mate`, reached at 100 points, known to `warcamp-roster.py` and to the push log in `warcamp.sh`. The stored words of the other four stay. `warcamp show` (text) prints deckhand, sailor, bosun, second mate, first mate; `--json` keeps the stored words. `warcamp rank` and `recruit --rank` take stored words and sea names and store the stored word. An unknown word in a rank file still counts as `rookie`. — selftest: rank and recruit take both kinds of words, show prints sea names, --json keeps stored words, unknown word is a deckhand, push log knows first mate
- [x] **R2** Every hand-out pass ends by raising, one step, each sailor whose points reach the next rank, with a line in its `ranks.jsonl` (`"reason": "points: <n>"`) and one printed line. It never lowers a rank. When the newest line of `ranks.jsonl` lowered the rank, the sailor stays there until somebody raises it by hand. A problem in one project stops neither the others nor the pass. — selftest: one step only, first mate at 100, a lowering stays, same rank again does not undo it, a rank raised by hand during a pass is kept, one broken sailor stops nobody
- [x] **R3** A piece that names no sailor goes to, in this order: the deckhand its failed start made (as today); a free sailor whose `## Yours` covers every file of the piece, highest rank first, then name; a free `deckhand-<n>` of the project, lowest number first; a new deckhand. A piece that names a sailor: as today. — selftest: order by rank then name, then deckhands by number, then a new one; only a deckhand of a failed start goes first (review finding, fixed)
- [x] **R4** `decide` stays pure. The names of R3 come in the snapshot as a new key of the piece; a record without that key is decided as before, so `warcamp handout --replay` over records written by 3.16.0 says 0 differences. — `warcamp handout --replay` on a copy of the real log: 17 decisions, 0 differences
- [x] **R5** Before its chat starts, a `deckhand-<n>` that gets another piece has its `Field:` and `## Test` set to the piece's and the piece's files added to `## Yours`. Name and lessons stay. More than 40 paths: the oldest go, never one of this piece. No other sailor's `agent.md` changes. A pass killed in between gives the same result when it runs again. — selftest: field, test and files set, name and lessons kept, at most 40 paths, same after a kill, also when a piece names the deckhand (review finding, fixed)
- [x] **R6** A sailor whose C13 account has `"enabled": false` gets no work, and nothing here ever changes that switch. Its name stays taken. A piece that names it waits with a reason that says the account is switched off. — selftest: no work by fit or name, no resumed start (review finding, fixed), the switch is never changed
- [x] **R7** `enlist` counts only sailors that are not script recruits for the limit of five, and compares the 70% only with those. — selftest: script recruits count for neither the five nor the 70%
- [x] **R8** README describes ranks and the order of hand-out in a few lines. Selftest covers R1 to R7, with fakes, no network, under 30 seconds more in total; each new test fails when its code is taken out. — README changed; full suite 1656 passed, 0 failed; the parts concerned took 146 s before and 158 s after; each fix and each piece of new code taken out made a test fail

review: 4 proven, 3 dropped; open: 0. The three dropped claims did not happen when their proof was run.
