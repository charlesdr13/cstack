# Merge-gate gaps: ship.sh Sign-off hold, review-box TMPDIR

- [ ] **R1** `ship.sh` HOLDs with one line when the plan read at the PR head has no `## Sign-off` section.
- [ ] **R2** `claude-review-box.sh` confines the reviewer to the nearest `charles-review.*` ancestor holding `.charles-review-box`, whatever `TMPDIR` is, and still denies markers elsewhere, `..` escapes and symlink escapes.
- [ ] **R3** Selftest cases for R1 and R2 that fail before the fix.
- [ ] **R4** `docs/specs/2026-12-10-ship-deploy-added-line.md` gets its `## Sign-off`.
- [ ] **R5** Patch bump to 3.4.2 in all three places.

Scope: scripts/ship.sh, hooks/claude-review-box.sh, scripts/selftest.sh, the two plans, the version files.
Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`

## Sign-off

- [x] **R1** ship.sh holds on a plan with no `## Sign-off` — selftest "plan with no Sign-off section holds"
- [x] **R2** review-box hook finds the nearest marked charles-review.* ancestor, TMPDIR-independent — selftest cases: other temp root, subdir, `..`, no marker, symlink
- [x] **R3** the allow cases (other temp root, subdir) and the no-Sign-off hold fail before the fix; the deny cases guard against widening
- [x] **R4** Sign-off added to the ship-deploy-added-line plan
- [x] **R5** 3.4.2 in plugin.json and both marketplace.json fields
