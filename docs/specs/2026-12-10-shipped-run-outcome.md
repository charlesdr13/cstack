# Shipped run's outcome stays out of the merged plan

Bug: after `ship.sh` merges a PR, `run-state.sh close --spec` appends `## Run outcome` to the plan in the merged branch, leaving the tree dirty with a change that never reaches the default branch.

## Requirements

- [x] **R1** `run-state.sh close` on a run whose RUN.md holds a ship receipt (`merge commit:`) does not touch the plan file; the outcome stays in RUN.md `## Outcome`, and close says so.
- [x] **R2** A run without a ship receipt appends `## Run outcome` to the plan exactly as before.
- [x] **R3** `scripts/selftest.sh` has a case that fails before the fix (shipped run leaves plan byte-identical).
- [x] **R4** Version 3.4.1 in plugin.json and both marketplace.json fields.

Scope: `scripts/run-state.sh`, `scripts/selftest.sh`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, this plan.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: five-line change, no money, auth or data paths.

merge: go

## Sign-off

- [x] **R1** shipped run leaves plan untouched
- [x] **R2** unshipped close unchanged (existing A5 cases pass)
- [x] **R3** new selftest case failed pre-fix, passes now (642 passed, 0 failed)
- [x] **R4** version 3.4.1 in all three places
