# ship.sh: hold a plan whose Sign-off has an unticked box

- [x] **R1** `check_plan` in scripts/ship.sh, right after the existing Sign-off presence check, holds with one line `HOLD: plan <rel> has an unticked ## Sign-off box (tick it before merging)` when the Sign-off section of the plan at the PR head (`$BF`) has a line starting `- [ ] `. Same section extraction run-state.sh close uses (`sed -n '/^## Sign-off$/,/^## /p'`).
- [x] **R2** Selftest next to the `r9e` case: a plan with `- [x] a` and `- [ ] b` under Sign-off holds with that line; an unticked box outside the Sign-off section does not hold (`MERGE abc123`).
- [x] **R3** Bump 3.4.6 to 3.4.7 in plugin.json and both marketplace.json fields.

Scope: scripts/ship.sh, scripts/selftest.sh, the three version fields, docs/specs/ (this plan).
Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`
merge: go

## Sign-off

- [x] **R1** — ship.sh holds `has an unticked ## Sign-off box` — selftest r9f
- [x] **R2** — r9f holds, r9g (unticked outside Sign-off) merges — selftest 663 passed, 0 failed; doctor 19 ok; review SATISFIES PLAN, open: 0
- [x] **R3** — 3.4.7 in plugin.json and both marketplace.json fields
