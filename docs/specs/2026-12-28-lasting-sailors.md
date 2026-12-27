# Every new recruit is a lasting sailor

Goal: Charles, 2026-12-27: "deckhands? why not recruit new sailors and they will remain...". Today the hand-out script makes `deckhand-<n>`, rewrites its `Field:` and `## Test` for each job, gives it work of any area, and leaves it without `lessons.md`, so `warcamp reflect` skips it ("no lessons.md"). After this, a recruit is a person with a name, an area that only grows, and lessons.

Words: a recruit is a sailor the script made for a piece that names no sailor. A twin is `<sailor>-<n>`, made for a busy named sailor; twins do not change here. "Free" is as in `decide` today (has an account that is on, and is not busy).

Facts that shape this (read 2026-12-28 at `7ead05c`):
- `decide` in `scripts/warcamp-handout.py` is pure, and `handout --replay` decides every logged pass again. Old snapshots must give the same answer.
- The chat message already carries the piece's prove commands, so `## Test` in `agent.md` is a second copy that goes stale.
- Real pieces say `field: data-tools` while a sailor `data-tools` exists, with 17 lessons; it was never asked, because its `## Yours` is partly prose and does not match by path.
- `enlist` in `scripts/warcamp-roster.py` tells recruits from a captain's sailors by the folder name (`script_recruit`).

## Requirements

- [ ] **R1** A new recruit's folder is the slug of its person's name from `NAMES` (`Abel Tasman` is `abel-tasman`, account `soldier-abel-tasman`), and its `Name:` line has that name. A name is free when no `agent.md` of any project uses it as `Name:` and no folder or account has its slug. The snapshot carries the free slugs in list order; `decide` takes the first one not taken in this pass. With none left, or in a snapshot without the list, it is `deckhand-<n>` as today. A twin takes its display name from the end of the list, so one pass never gives two sailors the same name.
- [ ] **R2** One function in `warcamp-roster.py` says by name alone whether a sailor is a recruit: a slug of `NAMES`, or `deckhand-<n>`. `script_recruit` uses it, so a recruit still skips the limit of five and the 70% check; `decide` uses it for `again`; `make_sailor` uses it to know whose files may grow. `NAMES` lives in one place.
- [ ] **R3** A piece that names no sailor goes to: the recruit its failed start made (as today), else the first free one of `fits`, else a new recruit. `fits` holds a sailor when its `## Yours` covers every file of the piece; or its area is the piece's: the piece's `field` equals its `Field:` text or its folder name, a twin's without the number (compared without case, outer spaces and a final dot); or it is a recruit and its `## Yours` covers at least one of the files. Order: most files covered, then highest rank, then name (`deckhand-2` before `deckhand-10`). Only in a project with 8 or more recruits are its other recruits added at the end, so odd field texts cannot make sailors without end.
- [ ] **R4** Before a returning recruit's chat starts, only this changes in its `agent.md`: the piece's files are added to `## Yours` (at most 40 paths, as today), and `## Test` is one fixed line saying the commands come with each piece. `Field:` and `Name:` stay. A new recruit gets the same `## Test` line. A second start with files it already has leaves the file byte for byte the same. Everybody else's `agent.md` is never written, as today.
- [ ] **R5** A recruit that starts a piece without a `lessons.md` gets a copy of one: from the sailor of its project whose area is the piece's field (R3's comparison), else from the highest-ranked sailor that has one, then by name. An existing `lessons.md` is never touched. No sailor with lessons: none is made and the start goes on.
- [ ] **R6** Existing `deckhand-<n>` folders keep name, points, files and account and get R3 to R5 like any recruit. `handout --replay` on snapshots logged before this change shows 0 differences; a test holds one such saved snapshot of a pass that made `deckhand-1`.
- [ ] **R7** `README.md` (hand-out and recruit parts) and `rules/commander.md` say it as it is now: the script recruits a lasting sailor; name the sailor when the area is somebody's, else give `field` the same short text each time. `rules/commander.md` is not longer than now (1367 words). Version 3.19.0 in `.claude-plugin/plugin.json` and both places of `.claude-plugin/marketplace.json`.

Scope: `scripts/warcamp-handout.py`, `scripts/warcamp-roster.py`, `scripts/selftest.sh` (the `ho_` part), `README.md`, `rules/commander.md`, `.claude-plugin/*.json`. Follow the tests around "who gets a piece that names no sailor" in `scripts/selftest.sh`; change those that hold the old behaviour, do not delete the case they cover.
Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`; a start cut off half way is finished by the next pass on the same sailor with the same files; bytes, fences and headings in a piece never break `agent.md`.

Not here: resting sailors, renaming old folders, reviews that start by themselves, screens. Grill waived: attacked against source while planning (endless recruits, two equal names in one pass, stale test commands, replay of old logs).
