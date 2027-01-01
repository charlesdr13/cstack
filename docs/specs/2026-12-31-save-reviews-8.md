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

Checked on 5c41e18 by a separate checker in fresh clones, unless a line names 71cbc58, the commit before the review fixes.

- [x] **R1** Five real reviews and real-shaped sailor turns gave one record each with the fields filled; two reviews of one run were numbered 1 and 2 (71cbc58). One of each again on 5c41e18. 20 writers at once: 20 whole lines.
- [x] **R2** The findings count equals the review's own list, and the text is the same by hash. A broken form is saved whole with findings null; an empty list stays an empty list (71cbc58).
- [x] **R3** The line goes into `info/exclude` also when a tracked `.gitignore` covers the folder. After a switch to a branch without it, `git add -A` stages nothing; on 71cbc58 it staged the file.
- [x] **R4** With an unwritable file the message is on stderr, and exit code and output equal the base (71cbc58). A refused save leaves the hook at exit 0 (5c41e18).
- [x] **R5** All listed cases have a test, in the part `records` and the sailor-turn tests.
- [x] **R6** None of those files changed.

Whole self-test: 2506 passed, 0 failed, 174 s (base: 2487). With `omp` and `gitleaks` hidden, as on GitHub: 2473 passed, 0 failed, 170 s, two SKIP lines.
Reviews: two. The first found the branch-switch leak, and the trial found that the new tests belonged to no part; both fixed in 5c41e18. The second found nothing that needs a fix.

Left for later: 20 first writers at the same moment leave the exclude line more than once; a NUL byte in a report is dropped; a second report under the same run id is dropped without a word; a `line` given as a list removes the verdict from `dispatches.jsonl`; the round counts saved records; a killed sailor turn may carry the wrong model name. Not tried: a turn through the real sailor wrapper.
