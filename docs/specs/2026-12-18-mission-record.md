# Mission record: one machine-readable file per run

Problem: a closed run can't be scored by a script. The spec, lane times, PR and merge
commit are on disk, but in free text or spread over two files, and four facts are never
written down: the commit the work started from, the reviewer's findings, how many were
proven or dropped, and the exit code of the green command. Separately, a Claude lane that
finished can still lose its `end` event: the receipt hook slurps the agent's transcript
with `jq -s`, so one torn line fails the whole read, and a transcript that lost its first
lines has no user message carrying the headers. Both were seen in a consumer repo after
3.4.9 plus the torn-log fix (#35).

Approach: capture the four facts where they happen, as fields on the existing dispatch
log, and derive the record from disk with one script. No new state file to keep in sync.

## Requirements

- [ ] **R1** `hooks/claude-lane-receipt.sh`, SubagentStop path: the lane headers are found when a transcript line is torn, and when the first user message is missing but the prompt appears in another record of the same transcript. The first matching string in file order wins. Healthy transcripts behave as before.
- [ ] **R2** `log_start` in `scripts/codex-run.sh` adds `head` (full commit sha of the lane's dir) and `branch` (omitted when detached) to the `start` event. Outside a git repo, or in a repo with no commit, both are omitted and the dispatch still works.
- [ ] **R3** `agents/claude-reviewer.md` asks for one fenced `json` block as the very last thing in the report: `{"verdict":"SATISFIES PLAN|GAPS FOUND|CANNOT TELL","findings":[{"severity":"Critical|Required|Nit","title":"...","file":"...","repro":"..."}]}`, an empty list when there are none. The five prose sections stay as they are.
- [ ] **R4** For a review lane the receipt hook parses the last fenced `json` block of the reviewer's final message and adds it to the `end` event as `review`. It works on both hook paths (PostToolUse and SubagentStop). A missing or invalid block, or one whose verdict or severities are outside the lists in R3, writes the `end` event without `review`; it never loses the event.
- [ ] **R5** `scripts/green.sh` appends `{"ts","event":"green","rc","head","dirty","dir","secs"}` to the dispatch log through `charles_append_receipt`. A failed write never changes green.sh's output or exit code. A repo that neither has nor ignores `.charles/` gets no event, so no stray folder appears. Every existing reader of the log ignores the new event.
- [ ] **R6** New `scripts/mission.sh <dir> [--run ID]` writes `.charles/runs/<id>/mission.json` under the run root, atomically, and prints one line: `mission <id>: complete` or `mission <id>: missing <names>`. Default run: the newest one, open or closed. Fields: `run`, `flow`, `goal`, `state` (open, closed, abandoned), `reopened` (count), `spec`, `spec_sha256`, `req`, `base` (`head` of the first implement start), `branch`, `lanes` (run, lane, model, start, end, minutes, rc; a lane with no end has `end: null`), `reviews` (the `review` objects in order), `proven`, `dropped`, `open` (read from the last review phase's proof), `green` (the last green event from one of this run's lane dirs, between run start and close), `pr`, `merge_commit`, `missing`. Unknown values are `null` and named in `missing`, never guessed; `reviews` is named when a finished review left no findings to read.
- [ ] **R7** `pr` and `merge_commit` come from the ship phase in `RUN.md` when ship.sh merged. Otherwise `gh pr list --head <branch> --state all` in the repo, taking the PR only when exactly one was created after the run started. No gh, no network or no match leaves them `null`. A second run over unchanged inputs writes a byte-identical file.
- [ ] **R8** `run-state.sh close` runs `mission.sh` for the closed run after the outcome is recorded and prints its line. A failure there never changes close's exit code.
- [ ] **R9** `skills/charles-flow/SKILL.md` and `commands/fast-flow.md` give the review proof as `<n> proven, <m> dropped; open: <n>`. `run-state.sh` refuses nothing new: an old-style proof still records, and `mission.sh` reports `proven` and `dropped` as missing.
- [ ] **R10** `scripts/selftest.sh` covers R1 (both damaged shapes), R2, R4 (both paths, and the invalid block), R5, R6, R7 (stub `gh`) and R8; the R1 and R4 cases fail on the old code. README mentions the mission record in one short paragraph. Version 3.5.0 in `.claude-plugin/plugin.json` and both `marketplace.json` fields.

Scope: `hooks/claude-lane-receipt.sh`, `agents/claude-reviewer.md`, `scripts/codex-run.sh`,
`scripts/green.sh`, `scripts/mission.sh`, `scripts/run-state.sh`, `scripts/selftest.sh`,
`skills/charles-flow/SKILL.md`, `commands/fast-flow.md`, `README.md`, `.claude-plugin/*.json`,
this plan.

Copy conventions from: `scripts/lane-status.sh` (small reader script),
`charles_append_receipt` in `scripts/run-common.sh`, the claude-lane-receipt block in
`scripts/selftest.sh`.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Not in this plan: token counts, a soldier or rank field, revert tracking after merge (all
can be added from the same files later), the JSON block for codex, grok and omp reviewers,
refusing a run whose record is incomplete.

Grill waived: additive log fields and one reader script; no money, auth, migration or
destructive change. The plan this comes from was attacked in three rounds.

merge: go

Review: one isolated review, 5 Required findings, all proven and fixed, 0 dropped; 7 of 9
nits handled. Left as is: `state` is read from the same headings `run-state.sh` uses, and
no case covers an abandoned run.

## Sign-off

- [x] **R1** selftest: torn line, blob record, first match wins, and headers quoted in a tool result end nothing. Old and new reader compared on 500 real transcripts: 493 the same, 7 recovered, each the agent's own.
- [x] **R2** selftest: branch, detached, no commit, outside git.
- [x] **R3** live reviewer lane ended with the block.
- [x] **R4** selftest on both paths, invalid blocks, backticks inside a string, a block over 128 KB; live reviewer lane logged `review`.
- [x] **R5** selftest: fields, exact output on a failed write, no stray folder.
- [x] **R6** selftest: full record, old-style proof with no log, open and reopened run with an unfinished lane.
- [x] **R7** selftest with a stub `gh`: one, two, failing, hung; byte-identical re-run.
- [x] **R8** selftest: close with mission.sh working, missing and failing; live close printed the line.
- [x] **R9** both docs carry the new wording; an old-style proof still records.
- [x] **R10** `693 passed, 0 failed`; doctor `19 ok, 0 failing`; version 3.5.0.
