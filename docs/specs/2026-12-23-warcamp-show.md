# Warcamp: records that name the right soldier, points, ranks, recruiting

Goal: see every soldier, what it did and what it earned, from one command, and add one with one command.

Found on the first real C13 mission (gtm-studio run 20261223-045655-fast-flow-1640295, worked by `studio-app`): its
mission.json says `soldier: plain`, no branch, no base. `warcamp-filter.py` `open_run()` ties a soldier's turn to
whichever run is open in the repo, here another session's, because the commander opens its run after the work.
A soldier's worktree is what links its turns to a run: the run whose review graded that worktree.

Slice A, records (R1-R3). Slice B, `warcamp` commands (R4-R7). Each adds its cases to `scripts/selftest.sh` beside the
existing `wt_` / `wc_` / mission / ship cases, in their style.

## Requirements

- [ ] **R1** A C13 soldier turn is never logged under a run it does not belong to: `warcamp-filter.py` stops guessing and logs `flow_run_id: "soldier:<name>"`; `open_run()` goes. In `flow-status.sh` that turn does not block closing any other run, and it stops counting as ungraded once a later finished review graded the same `dir`.
- [ ] **R2** `mission.sh`: soldier implement lanes whose `dir` is a folder this run's reviews graded, and that started before the run closed, count as this run's own implement lanes (soldier, branch, base, lanes). Lanes of other folders do not. Holds for old log lines too, whose `flow_run_id` names another run, and those lanes stop counting for that other run unless it graded their folder.
- [ ] **R3** `ship.sh`: the "implement-lane receipt from a worktree" check also accepts a finished (rc 0) soldier lane whose `dir` is the linked worktree this run's last review graded. A plain lane of another run still does not count. Every other hold stays as it is.
- [ ] **R4** `warcamp show [<project>] [--json]` lists every soldier under `${WARCAMP_HOME:-~/.warcamp}/<project>/<name>/` (a folder with `agent.md`; hidden folders skipped). JSON: `{"projects":[{"project","path","soldiers":[{"name","field","rank","points","ready_for","lessons":[],"missions":[{"run","goal","branch","at","state","reviews","proven","points","why":[],"pr","merged","refused"}]}]}],"problems":[]}`. `field` is the text after `Field:` in agent.md; `ready_for` is the next rank once its points are reached, else null; missions newest first, at most 10 shown while points count them all. Without `--json`, a short plain-text list. No network, no writes, under 2 seconds on gtm-studio's log (326 runs). An unreadable project is named in `problems`, exit 0; the others still show.
- [ ] **R5** Points, worked out from the records each time and never stored. A mission is a run whose review graded a folder the soldier worked in (same link as R2). First recorded review `0 proven` with `open: 0`: +3; otherwise last review `open: 0`: +1. Last `green` event for that folder between the soldier's first turn and the run's close with rc 0: +2. Pull request on the default branch for 7 full days and not reverted: +3. Reverted: -6 instead. Each `Previous outcome (superseded by reopen`: -3. An open or abandoned run earns nothing. A mission with several soldiers gives each the same points. Merged and reverted are read from the local `origin/<default>` ref: `(#N)` ending a commit subject, and `This reverts commit <that sha>`. Each rule that fired is one short text in `why`.
- [ ] **R6** `warcamp rank <project>/<soldier> <rookie|private|sergeant|lieutenant> --reason "<text>"` writes the `rank` file atomically and appends one line (`ts`, `from`, `to`, `reason`) to `ranks.jsonl` beside it. Unknown soldier, rank or an empty reason: exit 2, nothing written. Points never change a rank by themselves.
- [ ] **R7** `warcamp recruit <repo dir> <name> --agent-file F [--rank R]` makes a soldier C13 can seat: the folder with `agent.md`, `rank` (default `rookie`), the `claude` link to `~/.local/bin/warcamp-claude`, and the project's `path` file (the main checkout; R4 reads it, and falls back to null). If C13's settings file exists (`${WARCAMP_C13_SETTINGS:-~/.j5code/userdata/settings.json}`) it adds `providerInstances["soldier-<name>"]` = `{"driver":"claudeAgent","displayName":name,"enabled":true,"config":{"binaryPath":<the link>},"environment":[]}`, keeps every other byte of meaning in the file, keeps its mode, and replaces it atomically. Refused (exit 1, nothing written): a name that is not `[a-z][a-z0-9-]*`, that any project already uses, or whose account exists; a sixth soldier; an agent file with no `Field:` line or no backticked path under `## Yours`; or when 70% or more of the repo's tracked files its `## Yours` paths match are already matched by one existing soldier's, naming that soldier.
- [ ] **R8** README: the soldier section says how to recruit, show, rank and what earns points; the C13 steps use `warcamp recruit`.

Out of scope: `caused_by`, the exam, `lesson`, `pin`, `retire`, merging by lieutenants, any C13 code.

Copy from: `scripts/warcamp.sh`, `scripts/mission.sh` (reading of RUN.md and the log), `scripts/warcamp-filter.py` (Python style).
`show`, `rank` and `recruit` may live in one new `scripts/warcamp-roster.py` that `warcamp.sh` execs; `push` stays as it is.
Python 3 standard library only, run with `-I`.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: nothing here widens what a soldier may do. The push gate is unchanged, ranks still move only by an explicit command, and ship.sh keeps every other hold.
