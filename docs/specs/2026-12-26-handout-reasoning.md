# Hand-out script: send the reasoning level

First live start (2026-12-26): Code13 refused `j5 thread start` with "Model claude-sonnet-5-6 ... needs a reasoning level, and none was given".
Cause: `seat()` in `scripts/warcamp-handout.py` sends `--model` and no `--reasoning`. The test stub accepted that, the real app does not.

Out of scope: a reasoning level per piece. Sailors run on medium today (207 of 207 recent runs), so the level is fixed like the model.

- [x] **R1** `seat()` sends `--reasoning medium`, and R5 of `2026-12-26-warcamp-handout.md` names it.
- [x] **R2** The stub `j5` in `scripts/selftest.sh` refuses a start with no `--reasoning`, so the hand-out tests fail on the old script.
- [x] **R3** The version is 3.11.1 in both plugin files.

Green: `scripts/green.sh`.

## Sign-off

- [x] **R1** `seat()` sends `--reasoning medium`, and R5 of `2026-12-26-warcamp-handout.md` names it. — live: two pieces started on new sailors in the real Code13 and both sailors messaged their captain.
- [x] **R2** The stub `j5` in `scripts/selftest.sh` refuses a start with no `--reasoning`, so the hand-out tests fail on the old script. — with a refusing stub the old script failed 20 checks; now 44 passed, 0 failed.
- [x] **R3** The version is 3.11.1 in both plugin files. — plugin.json and both fields of marketplace.json.

review: 0 proven, 0 dropped
