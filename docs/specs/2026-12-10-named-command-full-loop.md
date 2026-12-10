# A named /cstack:* command always runs the full loop

Problem: invoked by name, the orchestrator still skips the loop for "small" asks
(inline edits, no run, no implement lane, no review), so ship.sh can never merge them.
Cause: skills/charles-flow/SKILL.md line 3 ("Not for small asks") and line 11
("Small asks skip the flow") contradict line 255 ("Fast: this loop on a small ask").

## Requirements
- [ ] **R1** SKILL.md line 3 and line 11: the small-ask exception applies only when the skill auto-triggers; an explicit `/cstack:*` command always runs the full loop (run-state init, implement lane in a linked worktree, one isolated review, verify, sign-off, ship). File stays at or under its 260-line cap.
- [ ] **R2** `commands/fast-flow.md`, `commands/feature.md`, `commands/debug.md`: same rule in plain style right after the intro line. debug's short path keeps its own rules but opens a run (`run-state.sh init`); update its "Skip on this path" list to match.
- [ ] **R3** `scripts/selftest.sh`: add two cases after the review-gate block: review refused when the only implement receipt's dir is the run root; phase `review 2` refused without a worktree receipt.
- [ ] **R4** Bump 3.4.5 to 3.4.6 in plugin.json and both marketplace.json version fields.

## Scope
Only those files. Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`

## Sign-off

- R1-R4 met. Review (isolated, claude-reviewer) found 4 gaps, all verified against source and fixed: debug short path now opens and closes a run in its numbered steps; SKILL.md and debug.md name the short path as the one exception; both new selftest cases now also assert RUN.md/dispatches exist and the refusal text names the missing linked worktree.
- Green: selftest + doctor (see PR).
- Not exercised: a live headless /cstack:* run after merge (needs the released plugin).
