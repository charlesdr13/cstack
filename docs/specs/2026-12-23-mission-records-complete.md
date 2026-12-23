# Mission records that can be complete, and a fast close

Goal: a C13 soldier mission that did everything right gets a complete `mission.json`, and closing a run in a repo with a long dispatch log takes seconds.

Seen on real runs, 2026-12-23:
- All four soldier missions say `missing req`: a C13 turn logs no requirement ids (legion-knowledge `20261223-143301-fast-flow-2457369` lacks only that).
- legion-contacts `20261223-160548-fast-flow-230542` says `missing green`: the commander ran `green.sh` at 08:05:14Z, 34 seconds before it opened the run.
- gtm-studio `20261223-122213-fast-flow-2679727` said `missing pr merge_commit` twice: GitHub was slow and the lookup stops after 10 seconds.
- Closing that run took minutes: gtm-studio's log has 1,198 starts without an end, and `flow-status.sh` reads the whole log four times for each, plus twice more inside `lane-status.sh`.

## Requirements

- [x] **R1** `mission.sh`: when the run has at least one soldier implement lane and none of its implement lanes logged a `req`, `req` is the list of requirement ids in the run's plan, in order, without repeats. Same grammar as `codex-run.sh` (`- **R1**`, `- [x] **R1.** text`, `- [x] **R1** text`; ids match `CHARLES_REQUIREMENT_REGEX`), and nothing at or below `## Sign-off` counts. No plan file or no ids: `req` stays empty and is named in `missing`. A run without soldier lanes is unchanged.
- [x] **R2** `mission.sh`: for a run with soldier lanes, a `green` event also counts when it comes before the run's start but not before the first of this run's soldier lanes in that same folder started. Same rule as the points in `warcamp-roster.py` (first turn to close). The last matching green still wins. Runs without soldier lanes keep today's window.
- [x] **R3** `flow-status.sh` reads the log a fixed number of times, not once or more per unfinished lane, with byte-identical output and exit code, with and without `--closing`. That includes the calls it makes to `lane-status.sh` and `unsourced.sh`. Every other caller of `lane-status.sh` sees no change.
- [x] **R4** `mission.sh` waits up to 20 seconds for the `gh` lookup instead of 10. A hung `gh` still ends as null.
- [x] **R5** `scripts/selftest.sh` has a case for each of R1 to R3 that fails on the code before this change, in the style of the `mm_` cases. The R3 case compares output with a log of a few hundred unfinished lanes against the same facts for a small one and counts log reads or `jq` starts (not seconds). The hung-`gh` bound follows R4.

Out of scope: why those 1,198 lanes have no end line, shortening the printed backlog, `mission.json`'s fields, `warcamp-roster.py`, `warcamp-filter.py`.

Files: `scripts/mission.sh`, `scripts/flow-status.sh`, `scripts/lane-status.sh`, `scripts/unsourced.sh` (only if it loops the same way), `scripts/selftest.sh`.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: records and read-only status output only; no gate, rank or push rule changes.

## Sign-off

- [x] **R1** `mission.sh`: when the run has at least one soldier implement lane and none of its implement lanes logged a `req`, `req` is the list of requirement ids in the run's plan, in order, without repeats. Same grammar as `codex-run.sh` (`- **R1**`, `- [ ] **R1.** text`, `- [x] **R1** text`; ids match `CHARLES_REQUIREMENT_REGEX`), and nothing at or below `## Sign-off` counts. No plan file or no ids: `req` stays empty and is named in `missing`. A run without soldier lanes is unchanged. — selftest "takes a soldier run's requirement ids from its plan"; on a copy of the legion-knowledge record it lists R1 to R5
- [x] **R2** `mission.sh`: for a run with soldier lanes, a `green` event also counts when it comes before the run's start but not before the first of this run's soldier lanes in that same folder started. Same rule as the points in `warcamp-roster.py` (first turn to close). The last matching green still wins. Runs without soldier lanes keep today's window. — selftest "counts a soldier run's green from its first turn in that folder"; on a copy of the legion-contacts record it finds the 08:05:14Z green
- [x] **R3** `flow-status.sh` reads the log a fixed number of times, not once or more per unfinished lane, with byte-identical output and exit code, with and without `--closing`. That includes the calls it makes to `lane-status.sh` and `unsourced.sh`. Every other caller of `lane-status.sh` sees no change. — selftest "reads the log a fixed number of times" (the old code started jq 64 times for 3 lanes and 2,440 for 300); on a copy of the real gtm-studio log, output and exit codes are identical with and without --closing, 188 s before and 19 s after
- [x] **R4** `mission.sh` waits up to 20 seconds for the `gh` lookup instead of 10. A hung `gh` still ends as null. — the hung-gh selftest case still ends as null; its bound went from 15 to 25 seconds
- [x] **R5** `scripts/selftest.sh` has a case for each of R1 to R3 that fails on the code before this change, in the style of the `mm_` cases. The R3 case compares output with a log of a few hundred unfinished lanes against the same facts for a small one and counts log reads or `jq` starts (not seconds). The hung-`gh` bound follows R4. — three new cases, each failing on the old scripts

review: 0 proven, 0 dropped. Seven nits, none fixed: they need malformed log lines or a custom id pattern, or ask for stricter tests.
