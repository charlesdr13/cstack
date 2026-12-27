# Five ranks, free sailors first, and deckhands that rest

Goal (from the prompt Charles approved, 2026-12-26): "deckhand, sailor, bosun, second mate, first mate. Ranks come from proven work only. A higher rank gets harder missions, never the right to skip a review." and "free sailor who fits first, new deckhand if nobody fits. [...] A recruit works on one piece at a time until 3 pass their first review. No work for 14 days: retire it, keep its lessons, bring it back if needed." and "Nobody [...] changes their own rank, access or tests."

## Facts this rests on
- A piece that names no sailor always gets a new deckhand (`decide` in `warcamp-handout.py`): four were recruited in legion-knowledge on 2026-12-27 alone, each with one mission. At that speed a project has 50 accounts in two weeks and nobody gains experience.
- Every sailor already works on one piece at a time: an open piece puts its sailor in `busy` and `decide` gives nothing to a busy one. The "until 3 pass" rule needs no code.
- `enlist` counts deckhands in its limit of five sailors and in its 70% overlap check, so a captain can no longer recruit a specialist in legion-knowledge (nine sailors, five of them recruited by the script).
- A rank is a file with one word. `collect` works out points and `ready_for`; only `warcamp rank` writes the file, by hand. `data-tools` has 50 points and is still `private`. No rank decides anything today.
- The installed Code13 reads `warcamp show --json`, knows the words rookie, private, sergeant and lieutenant, and prints any other word as it is.
- Code13 watches its settings file and treats an account with `"enabled": false` as off. (source reading only)
- `warcamp-reflect.py` keeps a finding only when its file is in the sailor's `## Yours`, so paths may not vanish from there soon after a mission.
- `warcamp show --json` takes 0.12 s over all projects.

## Words
Script recruit: a sailor called `deckhand-<n>`, or `<other sailor of the project>-<n>`. Resting: its C13 account has `"enabled": false`. That flag is the only state; there is no second mark that could disagree with it.

## Requirements
- [ ] **R1** Fifth rank `first mate`, reached at 100 points. The stored words of the other four stay. `warcamp show` (text) prints deckhand, sailor, bosun, second mate, first mate; `--json` keeps the stored words. `warcamp rank` and `recruit --rank` take the stored words and the sea names, and store the stored word. An unknown word in a rank file still counts as `rookie`.
- [ ] **R2** The upkeep raises each sailor whose points reach the next rank by one step, with a line in its `ranks.jsonl` (`"reason": "points: <n>"`). It never lowers a rank. When the newest line of `ranks.jsonl` lowered the rank, the sailor stays there until somebody raises it by hand.
- [ ] **R3** A piece that names no sailor goes to, in this order: the deckhand its failed start made (as today); a free awake sailor whose `## Yours` covers every file of the piece, highest rank first, then name; a free awake `deckhand-<n>` of the project, lowest number first; a resting one by the same two rules; a new deckhand. A piece that names a sailor: as today, and when that sailor or its twin rests, it is woken before a new twin is made.
- [ ] **R4** `decide` stays pure: what it needs is in the snapshot, and `warcamp handout --replay` over records written by 3.16.0 still says 0 differences.
- [ ] **R5** A `deckhand-<n>` that gets a piece outside its `## Yours` has the piece's paths added there before its chat starts; name, field, test and lessons stay. At most 40 paths: the oldest go. No other sailor's `agent.md` is ever changed. A pass killed in between gives the same result when it runs again.
- [ ] **R6** The upkeep sends a script recruit to rest when all hold: 14 days without a sign of life (the newest of: its `agent.md` written, a start in `queue.jsonl`, an implement start in `dispatches.jsonl`, its newest `woken` line); no turn at work; no piece of it on the list that is started and neither merged nor dropped; no folder it worked in that still exists with work that is not merged. When any of that cannot be read, it does not rest. A sailor made by a captain never rests.
- [ ] **R7** Resting and waking change one thing in C13's settings file, the account's `enabled`, with the same care as `enlist` (strict reading, same mode and layout, one atomic replace, no content of the file in any message). A missing account or settings file: nothing happens. The folder, lessons, rank and records stay. Each is one line in the sailor's `rests.jsonl` (`at`, `event` `resting` or `woken`, `why`).
- [ ] **R8** An account somebody switched on in the app after it was sent to rest counts as woken from then (one `woken` line), so the next pass does not switch it off again.
- [ ] **R9** A woken sailor's chat start gets the same second try after 30 s as a new sailor's, because C13 may not have read the change yet.
- [ ] **R10** The upkeep runs at the end of every `warcamp idle pass` hand-out step, waiting pieces or not, under the hand-out lock, and as `warcamp upkeep`. It prints one line per change. A problem in one project does not stop the others or the pass.
- [ ] **R11** `enlist` counts only awake sailors made by a captain for the limit of five, and compares the 70% only with those.
- [ ] **R12** `warcamp show` prints resting sailors of a project as one line (`resting: a, b`), and `--json` gives them `"resting": true`; the key is absent otherwise.
- [ ] **R13** README describes ranks, order of hand-out and resting in a few lines. Selftest covers R1 to R12, with fakes, no network, under 60 seconds more in total; each new test fails when its code is taken out.

## Files
`scripts/warcamp-roster.py`, `scripts/warcamp-handout.py`, `scripts/warcamp-idle.py`, `scripts/warcamp.sh`, `scripts/selftest.sh`, `README.md`, version 3.17.0 in both manifests.

## Out of scope
A "hard" mark on a piece: rank only decides who is asked first until there is proof more is needed. Ranks that allow or forbid anything. Captains and the vice admiral reflecting (3.18.0), reviews that start by themselves (3.19.0), screens (part 5), deleting any sailor.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. Running missions keep their account: nobody with open work rests.

Undo: switch the account on in Code13 (R8 keeps it on), `warcamp rank` by hand, or revert the merge.

merge: normal cstack path.
