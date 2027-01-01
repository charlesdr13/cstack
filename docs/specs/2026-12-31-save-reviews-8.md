# Every review and report is kept

Goal: every review's full text and findings, and every sailor's final report, land in a private file by script, tied to run, round, commit, lane, engine, exit code and time.

Aim: 100% of finished reviews and sailor turns leave one record, 0 records can end up in a commit.

## Requirements

- [ ] **R1** One append-only file beside `dispatches.jsonl` in the same run root gets one line per finished review and per sailor turn: kind, run id, flow run id, round number (count of finished reviews of that run), commit reviewed, lane, engine, model, exit code, time, full text, findings.
- [ ] **R2** Findings have one form: severity, title, file, line, repro. The readable text is kept too. A form that cannot be read is saved whole with findings null, never dropped and never read as "no findings".
- [ ] **R3** The writer itself makes sure git ignores the new file in that clone, through `.git/info/exclude`, before the first write. It never edits a repo's own `.gitignore`.
- [ ] **R4** A record that cannot be written is said out loud on stderr and never changes the review's exit code.
- [ ] **R5** Tests cover a second round, a failed review, a broken form, a sailor turn, two writers at once, and `git status` showing nothing new in a repo that does not ignore `.charles`.
- [ ] **R6** The merge guard, the question check and its log, the vice admiral and the ranks do not change.

## Accepted limits

- Reviews run on Claude only (decision of 2026-12-30). The Codex lane gets no findings form here; the engine field stays so another one can be added.
- A `.gitignore` that un-ignores the file by name (`!.charles/records.jsonl`) beats `info/exclude`. On the branch checked out now the record is refused with a warning; on another branch no local ignore can stop it.
- This piece was queued before 3.36.0, so its plan is written by hand from the words of its order.

## Verification

`bash scripts/selftest.sh`

## Sign-off
