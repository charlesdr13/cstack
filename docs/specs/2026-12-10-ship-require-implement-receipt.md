# ship.sh: hold a run that never used the implement lane in a worktree

- [ ] **R1** `check_run` in scripts/ship.sh holds with one line `HOLD: no implement-lane receipt from a worktree` unless dispatches.jsonl has an `end` / `lane=="implement"` / `rc==0` / `flow_run_id==$RUN` receipt whose `.dir` is a linked git worktree, not the run root (read with `jq -rR 'fromjson? | ...'`, like the reviewer rule). A `dir` that still exists must have a git dir different from its common dir; a `dir` already removed counts if it is not the run root.
- [ ] **R2** Selftest: no implement receipt holds; a receipt whose dir is the main checkout holds; a receipt whose dir is a linked worktree passes. `ship_new` seeds a passing worktree receipt so every other ship case is unchanged.
- [ ] **R3** Bump 3.4.2 to 3.4.3 in plugin.json and both marketplace.json fields. Edit charles-flow SKILL.md and fast-flow.md only where they contradict R1.

Scope: scripts/ship.sh, scripts/selftest.sh, the three version fields, docs/specs/ (this plan), and the two skill/command texts only if contradicting.
Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`
merge: go

## Sign-off


- [x] **R1** — `check_run` holds `no implement-lane receipt from a worktree`; review found the common-dir path wrong for a separate-git-dir checkout (repro proven), fixed with `--path-format=absolute` — selftest cases for no receipt, run root, main checkout, separate-git-dir (all hold)
- [x] **R2** — `ship_new` seeds a worktree receipt; linked-worktree receipt passes with `MERGE abc123` — selftest 656 passed, 0 failed (TMPDIR on disk; /tmp tmpfs was full from another process); doctor 19 ok, 0 failing
- [x] **R3** — 3.4.3 in plugin.json and both marketplace.json fields; SKILL.md and fast-flow.md checked, no contradiction with R1
