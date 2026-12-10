# run-state.sh phase refuses a phase outside the run's flow

Bug: `run-state.sh phase` recorded any name, even one not in the run's flow in `scripts/flow.json`. A run recorded `green` instead of `verify`; `ship.sh` merged it and `run-state.sh close` refused with "the flow is not finished".

## Requirements

- [x] **R1** `run-state.sh phase` with a name that matches no phase of the run's flow exits 2, records nothing, and prints one line naming the valid phases.
- [x] **R2** Prefixed names (`implement-chunk-A`) and a run whose flow is missing from `flow.json` behave as before.
- [x] **R3** `scripts/selftest.sh` has a case that fails before the fix; existing cases that used made-up phase names use valid ones.
- [x] **R4** Version 3.4.4 in plugin.json and both marketplace.json fields.

Scope: `scripts/run-state.sh`, `scripts/selftest.sh`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, this plan.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: five-line change, no money, auth or data paths.

merge: go

## Sign-off

- [x] **R1** `green` on a debug run exits 2 with one line naming the valid phases; nothing recorded
- [x] **R2** `implement-chunk-A` and a run with no flow entry still record (checked by hand)
- [x] **R3** new selftest case failed pre-fix (rc=0, phase recorded); seven old cases renamed to valid phases
- [x] **R4** version 3.4.4 in all three places (656 passed, 0 failed)
