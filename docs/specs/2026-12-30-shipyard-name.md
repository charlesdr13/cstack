# The command is called `shipyard`; `warcamp` keeps working

The screens say ship, captain and sailor, the command still says warcamp. People and agents should see
one name. Running agents, timers and an older app call `warcamp`, so that name stays as a second link to
the same script.

Out of scope: file names (`scripts/warcamp-*`), `~/.warcamp`, `WARCAMP_HOME`, git refs (`refs/warcamp`), the
systemd unit names, the log's `event: "warcamp"`, `warcamp-claude` (accounts point at it), chat titles, the
persona id `commander`, and any change to what a command does.

## Requirements

- **R1** Everything that links `warcamp` also links `shipyard` to `scripts/warcamp.sh`: `hooks/link-dispatcher.sh`,
  `scripts/release.sh`, `scripts/install-skills.sh`. An older install without the script still ends as before.
  The two links never point at different versions after a session start.
- **R2** `scripts/doctor.sh` checks both names with the same three answers (missing, right version, wrong version).
- **R3** The captain block and the vice admiral's hook treat `shipyard`, a path ending in `/shipyard`, and
  `bash <path>/shipyard` exactly as they treat `warcamp`: same refusals (`block`, `vice`, `sweep`, `idle pass`),
  also while the block is off (`only_block`), same passes. One name set in `warcamp-block.py`, not repeated pairs.
- **R4** Text a person or agent reads names `shipyard`: `rules/*.md`, `README.md`, `agents/*.md`, usage and help text,
  refusals, and the commands `next` prints. The README says once that `warcamp` is the old name and still works.
  The word limits on `rules/*.md` hold.
- **R5** The tests prove R1 to R3 under both names: every test that a command is refused or passes by name in the
  captain block runs for both. Tests of printed text expect `shipyard`. No test is removed.
- **R6** Version 3.28.0 in both plugin files.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: a second name for one script; the guard is R3 and tested under both names.

## Sign-off

- [x] **R1** Everything that links `warcamp` also links `shipyard` to `scripts/warcamp.sh`: `hooks/link-dispatcher.sh`, — session hook (also with a stale `shipyard` link and an older install), `release.sh` and `install-skills.sh` tested
- [x] **R2** `scripts/doctor.sh` checks both names with the same three answers (missing, right version, wrong version). — missing, right and wrong version tested for each name
- [x] **R3** The captain block and the vice admiral's hook treat `shipyard`, a path ending in `/shipyard`, and — every refusal and pass runs through the real hook under both names, also with the block off; on the old code `bash .../shipyard block proj off` got through
- [x] **R4** Text a person or agent reads names `shipyard`: `rules/*.md`, `README.md`, `agents/*.md`, usage and help text, — no old command name left in scripts, hooks, rules, agents, commands or skills; `commander.md` 1647 words, `vice-chat.md` 689
- [x] **R5** The tests prove R1 to R3 under both names: every test that a command is refused or passes by name in the — no test removed; two gaps found by the review are closed (`bash <path>/shipyard sweep`, and a check that passed on empty input)
- [x] **R6** Version 3.28.0 in both plugin files. — `plugin.json` and both places in `marketplace.json`

review: 2 proven, 1 dropped (nit: a session still on 3.27.0 can move `warcamp` back until the next 3.28.0 session starts).
Also fixed: the two "leaves no process" checks of the captain start failed when two self-tests ran at once. The whole self-test runs on GitHub.
