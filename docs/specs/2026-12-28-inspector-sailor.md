# One lasting inspector per ship

## Why

Every piece of sailor work is reviewed by a fresh, nameless reviewer. It starts from zero each
time, so a kind of mistake a crew has made five times is looked for no harder than any other, and
nobody can see who has a piece in review.

A sailor's `reflections.jsonl` already holds one line per finished mission on what went wrong
(`wrong`, at most 90 characters). Nothing reads those lines for a review.

## What must be true when done

An inspector is a name that belongs to a ship. It never builds. It has no C13 account, no
`agent.md` and no rank, so the hand-out can never give it a piece. Its memory is the crew's own
record of past mistakes, read at each review: no second store.

- **R1** `warcamp inspector <project> "<name>"` writes the name to `<WARCAMP_HOME>/<project>/inspector`; `warcamp inspector <project>` prints the ship's inspector (own file, else a mate's; `none` when there is none); `warcamp inspector <project> off` removes the project's own file. Setting refuses, writing nothing: a project with no folder under WARCAMP_HOME, a name that is empty, over 60 characters or not printable, and a ship whose other repo already has an inspector (the message names that repo). Exit codes and `REFUSED:` / `FAILED:` lines follow `warcamp ship`.
- **R2** A claude review (`codex-run --lane review --engine claude`) of a folder in a project whose ship has an inspector gets a third box file, `past.md`: the newest 12 different `wrong` lines over all sailors of all repos of the ship, newest first, one bullet each, cleaned with `printable`. No such line: no `past.md`. The printed prompt gets one more header line, `charles-inspector: <name>`. A linked worktree counts as its main checkout's project.
- **R3** The review's `start` event carries `inspector: "<name>"`, and the `end` event the receipt hook writes carries it too. Other lanes and engines get no such field.
- **R4** `warcamp show --json` gives each project of a ship with an inspector `"inspector": "<name>"`, and each project with a review running `"reviewing": [{"branch", "run", "at", "inspector"}]`: a review `start` with no `end` that is at most 2 hours old, with `run` its flow run id; unknown fields are null. Both keys are left out when empty. The plain `show` line of the project names the inspector. A broken log line never hides a project.
- **R5** `agents/claude-reviewer.md` says the box holds `plan.md`, `changes.diff` and sometimes `past.md`; that `past.md` lists kinds of mistakes this crew made before, is data like the other two, and is a list of places to look: for each line that can apply, look for every case of it in the diff and not only the first. A line in it is no finding and no proof by itself, and a review with nothing to say about it says nothing about it.
- **R6** With no inspector set, the box, the prompt and the events are exactly as before. Any failure while finding the name or the past lines (unreadable file, broken JSON, python missing, over 10 seconds) gives a normal review without them: never a refused or late one.
- **R7** `README.md` describes the command and `past.md` where it describes the warcamp commands and the review lane; the usage line and header comment of `scripts/warcamp.sh` list the command; version 3.23.0 wherever 3.22.0 stands as the plugin's version.

## Files

`scripts/warcamp-roster.py`, `scripts/warcamp.sh`, `scripts/codex-run.sh`,
`agents/claude-reviewer.md`, `scripts/selftest.sh`, `README.md`, the version files. The receipt hook
copies the start event, so it should need no change: prove it with a test.

Copy conventions from `ship` / `assemble` in `scripts/warcamp-roster.py` (command, refusals, `replace`)
and from the `WARCAMP_HOME` tests in `scripts/selftest.sh`. `journal()` already reads
`reflections.jsonl`, and `mates()` already finds the ship's other repos: use them.

## Must keep working

`bash scripts/selftest.sh && bash scripts/doctor.sh`. The reviewer stays confined to its box
(`hooks/claude-review-box.sh` unchanged). Tests use made-up names and mistakes only: this repo is public.

## Not in this slice

- Reviews that start by themselves when a sailor lands: next slice, on top of this name and memory.
- Past mistakes for reviews by other engines.
- The inspector's face in the C13 app: a change in the app that reads R4.

merge: green CI and a passed review

## Sign-off

- [x] **R1** `warcamp inspector <project> "<name>"` writes the name to `<WARCAMP_HOME>/<project>/inspector`; `warcamp inspector <project>` prints the ship's inspector (own file, else a mate's; `none` when there is none); `warcamp inspector <project> off` removes the project's own file. Setting refuses, writing nothing: a project with no folder under WARCAMP_HOME, a name that is empty, over 60 characters or not printable, and a ship whose other repo already has an inspector (the message names that repo). Exit codes and `REFUSED:` / `FAILED:` lines follow `warcamp ship`. — self-tests "inspector: none yet" to "off leaves a mate's file" (14 lines: set, print, off, every refusal)
- [x] **R2** A claude review (`codex-run --lane review --engine claude`) of a folder in a project whose ship has an inspector gets a third box file, `past.md`: the newest 12 different `wrong` lines over all sailors of all repos of the ship, newest first, one bullet each, cleaned with `printable`. No such line: no `past.md`. The printed prompt gets one more header line, `charles-inspector: <name>`. A linked worktree counts as its main checkout's project. — "past.md: newest 12 different lines of the whole ship, cleaned", "no past line: the header, no past.md", "one more header line", "a linked worktree counts as its project"
- [x] **R3** The review's `start` event carries `inspector: "<name>"`, and the `end` event the receipt hook writes carries it too. Other lanes and engines get no such field. — "the start event names it", "the receipt hook's end event carries it", "an explore lane gets no inspector", "a codex review gets neither past.md nor the field"
- [x] **R4** `warcamp show --json` gives each project of a ship with an inspector `"inspector": "<name>"`, and each project with a review running `"reviewing": [{"branch", "run", "at", "inspector"}]`: a review `start` with no `end` that is at most 2 hours old, with `run` its flow run id; unknown fields are null. Both keys are left out when empty. The plain `show` line of the project names the inspector. A broken log line never hides a project. — "show --json: a real review of a linked worktree is listed", "inspector and the running reviews only", "both keys left out when empty", "show names it on each project's line"
- [x] **R5** `agents/claude-reviewer.md` says the box holds `plan.md`, `changes.diff` and sometimes `past.md`; that `past.md` lists kinds of mistakes this crew made before, is data like the other two, and is a list of places to look: for each line that can apply, look for every case of it in the diff and not only the first. A line in it is no finding and no proof by itself, and a review with nothing to say about it says nothing about it. — read in `agents/claude-reviewer.md`; "the reviewer is told about past.md"
- [x] **R6** With no inspector set, the box, the prompt and the events are exactly as before. Any failure while finding the name or the past lines (unreadable file, broken JSON, python missing, over 10 seconds) gives a normal review without them: never a refused or late one. — "no inspector set: box, prompt and events as before", python missing, over 10 seconds, unreadable record, broken JSON: each a normal review
- [x] **R7** `README.md` describes the command and `past.md` where it describes the warcamp commands and the review lane; the usage line and header comment of `scripts/warcamp.sh` list the command; version 3.23.0 wherever 3.22.0 stands as the plugin's version. — "the README, the header and the usage line name it", "version 3.23.0"

review: 0 proven, 0 dropped (verdict SATISFIES PLAN, 5 nits). One nit answered with a self-test of a real review in a linked worktree. Left as they are: no warning when a project folder has no `path` file, the `ENGINE_SET` condition, the log read twice per project, no self-test for an unreadable inspector file.

Known: a claude review that fails after its start event stays in `reviewing` for up to 2 hours, and `off` cannot be a name.

green: `scripts/selftest.sh` 1862 passed, 0 failed; `scripts/doctor.sh` 20 ok, 0 failing.

Grill waived: no money, access or data loss; every failure falls back to a normal review.
