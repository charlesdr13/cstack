# Hand-outs pile up behind one lock

Measured on a loaded machine (load 26 to 44), cstack 3.25.3: one `warcamp handout` ran for 831 s while 19 others
waited on `.handout.lock`, the oldest for 23 minutes. Each waiter then does the same full walk over every project.
`run-state.sh` and `warcamp push` start one each time a step ends, so they arrive faster than they finish. `warcamp queue`
waits on that same lock before it saves anything, and again after it printed QUEUED, so a captain's command hangs.

Cause: one lock guards two things, the short write to a list and the long pass that starts chats.

## Requirements

- [ ] **R1** At most one hand-out pass runs per WARCAMP_HOME and nobody waits for it. A `warcamp handout` that finds one running
  leaves a mark, prints one line saying a running hand-out will do one more pass, and exits 0 at once.
- [ ] **R2** No request is lost: the running one does one more full pass when a mark was left at any moment after its last pass
  began reading the lists, also when the mark is left between its last look and its release of the lock. Ten requests during
  one pass cause one more pass, not ten. A killed holder leaves nothing that blocks the next hand-out.
- [ ] **R3** `warcamp queue` (`--file` and `--drop`) never waits for a pass: it saves the list, prints QUEUED or DROPPED, and
  returns; the pass runs detached (same way as `charles_handout` in `scripts/run-common.sh`). Refusals and their texts stay as they are.
- [ ] **R4** Writes to a list stay safe now that `queue` and a pass run side by side: every read-check-write of a `queue.jsonl` is
  under one short lock that is never held while a chat starts, a lookup runs or anything sleeps. No record from either side is lost.
- [ ] **R5** A piece dropped while a pass runs, before that pass wrote its `start`, is not started.
- [ ] **R6** Still true: a `j5` child that outlives a killed pass keeps the pass lock, so no other pass acts on a half-made chat;
  an unconfirmed start is looked up before it is retried; no piece starts twice; `handout --replay` has 0 differences.
- [ ] **R7** Version 3.25.4 in `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`.

- [ ] **R8** (found while checking the build) `warcamp-sweep.py` uses the pass lock for its removals, so a start and a removal never
  overlap; its test holds the lock until the kernel lists the sweep as waiting for it, because a slow machine passed the old one.

After review 1: a third lock, `.handout.live`, is held by a live pass only and inherited by nobody. It tells a running pass (leave a mark, go)
from a `j5` that outlived a killed one, or a removal (wait for it, then run). A crash is raised only after the last look at the mark.

## Tests

In the hand-out part of `scripts/selftest.sh`, next to the existing `ho_` tests, with a fake `j5` that can be held at a point the
test controls (no fixed sleeps as proof): requests during a held pass return at once and cause exactly one more pass; `queue` and `--drop` return
during a held pass and their record survives; a dropped piece does not start; a killed holder does not block the next one.
Existing tests that read the result right after `queue` wait for the pass through one helper.

## Scope

`scripts/warcamp-handout.py`, `scripts/warcamp-sweep.py`, `scripts/selftest.sh`, the two version files, and wording in `rules/` or `README.md` only where it becomes
untrue. Not in scope: making one pass itself faster, `warcamp-next.sh`, the decision in `decide()`.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: the lock pattern (leave a mark, try the lock, look again after release) is standard, and the review is told to attack it.
