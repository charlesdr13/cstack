# Hand-out script: send the reasoning level

First live start (2026-12-26): Code13 refused `j5 thread start` with "Model claude-sonnet-5-6 ... needs a reasoning level, and none was given".
Cause: `seat()` in `scripts/warcamp-handout.py` sends `--model` and no `--reasoning`. The test stub accepted that, the real app does not.

Out of scope: a reasoning level per piece. Sailors run on medium today (207 of 207 recent runs), so the level is fixed like the model.

- [ ] **R1** `seat()` sends `--reasoning medium`, and R5 of `2026-12-26-warcamp-handout.md` names it.
- [ ] **R2** The stub `j5` in `scripts/selftest.sh` refuses a start with no `--reasoning`, so the hand-out tests fail on the old script.
- [ ] **R3** The version is 3.11.1 in both plugin files.

Green: `scripts/green.sh`.

