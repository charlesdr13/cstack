# Guides, comments and test files are not deploy steps

Goal: `ship.sh --commander` stopped legion-knowledge PR 407 with "docs/OPERATOR.md (CI runs it; deploy step)". CI never runs that
file. The rule follows every file named by a changed file, and reads any line with a word like "deploy" as a deploy step, so guides,
comments and tests hold merges: 9 false holds in a row on PR 407, 9 on PR 405. Charles chose on 2026-12-25 to fix this one rule:
guides, comments and test files no longer count as deploy steps; real deploy steps in workflows and scripts still stop a merge.

In scope: `scripts/ship.sh` (`named_paths`, the R6 loop in `check_workflows_and_paths`, `commander_deploy_lines`), `scripts/selftest.sh`
(new cases next to the `cm_new d1` to `d4` and `r6` cases, same helpers and style), the version in `.claude-plugin/plugin.json` and
`.claude-plugin/marketplace.json`. Nothing else. Must keep working: `bash scripts/selftest.sh`, every existing case unchanged.

- [ ] **R1** A guide (`.md`, `.mdx`) or a test file (`*.test.*`, `*.spec.*`, unless `scriptlike` calls it a script, such as `x.test.sh`) never gives "CI runs it; deploy step", and the files it names are not followed. This holds in both the R6 loop and `commander_deploy_lines`. A guide or test that CI runs and the PR removes still gives "removed or renamed" as today.
- [ ] **R2** A line that is only a comment is not a deploy step, and a path named only there is not followed. Only a whole-line comment counts: optional spaces, then `#` or `//` (one or more), then a space or the end of the line. `#deploy()` (a JavaScript private method) and `#!` lines are not comments. A line with code before the comment is read whole, as today.
- [ ] **R3** Everything else still holds: a deploy line added to a workflow; one added to a script CI runs, also when another script or a changed program file (`.ts`, `.mjs`, `.py`) runs it; a deploy command on a line that also has a comment; a deploy line in JSON, TOML or program source. A commented-out call to an old publish script that the PR uncomments holds.
- [ ] **R4** The `sort` and `comm` calls in `commander_deploy_lines` use the same byte order (`LC_ALL=C`), so `comm` never reports unsorted input. A second identical deploy line added to a file still counts as new.
- [ ] **R5** Selftest cases for R1 (guide, test, each also naming a publish script that is not followed), R2 (comment line, `#deploy()` still holds, code plus comment still holds, uncommented call still holds), R3 (program file that runs a publish script, JSON) and R4 (second identical line). The R1 and R2 "passes" cases fail on the old code. Version 3.9.3.

merge: allowed; Charles answered "go" on 2026-12-25 01:12 to "Fix the merge tool so the tracing change can merge?".
Grill waived: one rule, narrowed to his three words.

## Sign-off

review: 1 proven (fixed), 3 dropped (each run, the code already held or passed as wanted); two small points left as known limits.

- [x] **R1** A guide (`.md`, `.mdx`) or a test file (`*.test.*`, `*.spec.*`, unless `scriptlike` calls it a script, such as `x.test.sh`) never gives "CI runs it; deploy step", and the files it names are not followed. This holds in both the R6 loop and `commander_deploy_lines`. A guide or test that CI runs and the PR removes still gives "removed or renamed" as today. — selftest r6m, r6n (R6 loop) and e1, e2 (`--commander`) pass and fail on the old code. The real heads of legion-knowledge PR 407 (`7dace726`) and PR 405 (`d89f709e`): 9 false holds each before, 0 now. A workflow named like a test (`rel.test.yml`) still holds, and so does a publish script only a guide named before (z1, z2).
- [x] **R2** A line that is only a comment is not a deploy step, and a path named only there is not followed. Only a whole-line comment counts: optional spaces, then `#` or `//` (one or more), then a space or the end of the line. `#deploy()` (a JavaScript private method) and `#!` lines are not comments. A line with code before the comment is read whole, as today. — selftest r6p, e3 pass; `#deploy()`, code plus comment and the uncommented call hold (r6 and e cases).
- [x] **R3** Everything else still holds: a deploy line added to a workflow; one added to a script CI runs, also when another script or a changed program file (`.ts`, `.mjs`, `.py`) runs it; a deploy command on a line that also has a comment; a deploy line in JSON, TOML or program source. A commented-out call to an old publish script that the PR uncomments holds. — selftest e cases for workflow, script, program file and JSON hold. A deploy line added to a copy of PR 407, once in a script CI runs and once in `ci.yml`, held both times. A badly encoded byte on a deploy line no longer hides it (found by the review, two cases failed before the fix).
- [x] **R4** The `sort` and `comm` calls in `commander_deploy_lines` use the same byte order (`LC_ALL=C`), so `comm` never reports unsorted input. A second identical deploy line added to a file still counts as new. — selftest e6 (second identical line) holds; `sim2.py` on the real heads prints no `comm` warning. No case covers lines that sort differently per locale.
- [x] **R5** Selftest cases for R1 (guide, test, each also naming a publish script that is not followed), R2 (comment line, `#deploy()` still holds, code plus comment still holds, uncommented call still holds), R3 (program file that runs a publish script, JSON) and R4 (second identical line). The R1 and R2 "passes" cases fail on the old code. Version 3.9.3. — `bash scripts/selftest.sh`: 1170 passed, 0 failed. `bash scripts/doctor.sh`: 19 ok, 0 failing. Version 3.9.3 in both files.

Known limits: a test file that starts publishing no longer holds by itself, the review has to catch it. A comment-looking line inside a multi-line string or heredoc is not read.
