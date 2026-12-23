# GitHub's checks count as the full check

Charles, 2026-12-24: "go" to letting GitHub run the full check after the push instead of the laptop.

`ship.sh` merges only when every GitHub check passed on the exact head, and then records a `ship` phase with `pr:`, `head:` and `merge commit:` lines. A mission that never ran `green.sh` should still get a complete record and its 2 points from that.

## Requirements

- [x] **R1** `scripts/mission.sh`: when the log has no green for the run, or its last one has a non-zero `rc`, and the ship phase has non-empty `head:` and `merge commit:` lines, `.green` is `{event: "green", source: "github", rc: 0, head: <head>, pr: <pr>}` and `green` is not in `missing`. A passing local green stays exactly as it is today. With no ship phase nothing changes.
- [x] **R2** `scripts/warcamp-roster.py`: a closed run earns the 2 "green" points when its last local green has `rc` 0 (as today), or when its ship phase has non-empty `head:` and `merge commit:` lines. Never 4 points for both. A `ship` phase without both lines earns nothing.
- [x] **R3** `scripts/selftest.sh` has cases for R1 (no local green, failed local green, passing local green unchanged, no ship phase) and R2 (ship phase only, failed local green plus ship phase, both present gives 2, incomplete ship phase gives 0), next to the existing `mission.sh` green cases and the `warcamp show` (`wr_`) cases, in their style.
- [x] **R4** The version is 3.8.3 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`.

Out of scope: `ship.sh`, `green.sh`, `warcamp.sh`, and what a commander is told to run (that text lives outside this repo).

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

## Sign-off

- [x] **R1** `scripts/mission.sh`: when the log has no green for the run, or its last one has a non-zero `rc`, and the ship phase has non-empty `head:` and `merge commit:` lines, `.green` is `{event: "green", source: "github", rc: 0, head: <head>, pr: <pr>}` and `green` is not in `missing`. A passing local green stays exactly as it is today. With no ship phase nothing changes. — selftest "mission.sh takes GitHub's checks as green from the ship phase, and a passing local green stays" passes
- [x] **R2** `scripts/warcamp-roster.py`: a closed run earns the 2 "green" points when its last local green has `rc` 0 (as today), or when its ship phase has non-empty `head:` and `merge commit:` lines. Never 4 points for both. A `ship` phase without both lines earns nothing. — selftest "a ship phase with head and merge commit earns the green points once; an incomplete one earns nothing" passes
- [x] **R3** `scripts/selftest.sh` has cases for R1 (no local green, failed local green, passing local green unchanged, no ship phase) and R2 (ship phase only, failed local green plus ship phase, both present gives 2, incomplete ship phase gives 0), next to the existing `mission.sh` green cases and the `warcamp show` (`wr_`) cases, in their style. — all eight cases are in those two tests; the new behaviour fails them on the old code (reviewer)
- [x] **R4** The version is 3.8.3 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`. — 3.8.3 in plugin.json and both places in marketplace.json

review: 0 proven, 0 dropped (four small notes left). Full check: 864 passed, 0 failed; doctor 19 ok.
