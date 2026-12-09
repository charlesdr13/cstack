# ship.sh: hold a CI-run file only for a deploy line the PR adds

- [ ] **R1** `check_workflows_and_paths` holds "CI runs it; deploy step" only when the PR-head file has a DEPLOY_RE line absent from the base file (new file: every matching line counts).
- [ ] **R2** The removed-or-renamed hold is unchanged.
- [ ] **R3** Selftest: an edit whose base already mentions deploy and adds none merges; an edit adding a deploy line holds.

Scope: scripts/ship.sh, scripts/selftest.sh. No version bump (PR #24 owns 3.4.1).
Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`

## Sign-off

- [x] **R1** deploy hold only for an added DEPLOY_RE line — merged as 75be3eb, ship selftest cases
- [x] **R2** removed-or-renamed hold unchanged — existing ship cases pass
- [x] **R3** selftest: base-only deploy mention merges, added deploy line holds — selftest (PR #25)
