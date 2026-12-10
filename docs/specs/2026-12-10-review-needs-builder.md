# Refuse the review phase without a worktree implement receipt

Problem: the orchestrator writes code inline; `ship.sh` 3.4.3 then holds at the very end ("no implement-lane receipt from a worktree"). It also records review lines like `PASS; open: 0 (notes)` that `ship.sh` rejects because the line must end in `open: N`. Catch both inside the flow, where they can still be fixed.

## Requirements

- [x] **R1** `scripts/run-common.sh` gains one shared helper that is true when the run has an implement-lane `end` receipt (rc 0, this run's `flow_run_id`) whose `dir` is a linked git worktree (or a gone dir that is not the run root). `ship.sh` calls it instead of its inline loop; behaviour of ship.sh unchanged.
- [x] **R2** `run-state.sh phase <dir> review ...` (any phase that resolves to `review`) exits non-zero and records nothing, with one line telling the orchestrator to dispatch the implement lane (`cstack:claude-implementer`) in a linked worktree first, unless R1's helper is true for the open run.
- [x] **R3** The `review` phase proof must end in `; open: <n>` (or be exactly `open: <n>`), else refused with the expected format `<verdict>; open: <n>`. Checked before the receipt rule or after, either way recorded nothing.
- [x] **R4** `scripts/selftest.sh`: new cases for R2 and R3 that fail before the fix; existing cases that record a review phase get a fake implement receipt and a well-formed proof; all stay green.
- [x] **R5** `skills/charles-flow/SKILL.md` and `commands/fast-flow.md` say plainly: the implement step always goes through the implement lane in a worktree, and `run-state.sh phase review` is refused without it; review proof format `<verdict>; open: <n>`.
- [x] **R6** Version 3.4.5 in `.claude-plugin/plugin.json` and both `marketplace.json` fields.

Scope: `scripts/run-common.sh`, `scripts/ship.sh`, `scripts/run-state.sh`, `scripts/selftest.sh`, `skills/charles-flow/SKILL.md`, `commands/fast-flow.md`, `.claude-plugin/*.json`, this plan.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: small flow-machinery change, no money, auth or data paths.

merge: go

## Sign-off

- [x] **R1** shared helper in run-common.sh, ship.sh uses it
- [x] **R2** review refused without worktree implement receipt (real run accepted with receipt)
- [x] **R3** proof must end `; open: <n>`
- [x] **R4** new cases fail on old scripts, pass now; green
- [x] **R5** skill and fast-flow say it plainly
- [x] **R6** version 3.4.5 in three places
