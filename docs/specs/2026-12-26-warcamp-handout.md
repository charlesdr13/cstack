# Waiting work is handed out by a script, which adds deckhands when everyone is busy

Goal: the captain writes down pieces of work once; `warcamp handout` starts each one the moment it can run, on its sailor or on a new
deckhand, with no captain turn. Measured on 34 merged pieces: 33% of the minutes nobody was on the piece, and half waited over
10 minutes for a first sailor. Same list and same state give the same assignments.

Words: a sailor is what the code calls a soldier; the captain is what it calls the commander; a deckhand is a sailor the script recruited.

In scope: new `scripts/warcamp-handout.py`; `scripts/warcamp.sh` (dispatch, usage), `scripts/warcamp-roster.py` (`enlist`),
`scripts/warcamp-next.sh`, `scripts/warcamp-filter.py` (`pin_commander`), `scripts/run-common.sh`, `scripts/run-state.sh`,
`rules/commander.md`, `README.md`, `scripts/selftest.sh`, the version (3.11.0). Copy the style of `scripts/warcamp-reflect.py`: standard
library only, imports `warcamp-roster.py`, `replace()` for safe writes, records are untrusted text.
Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

The list is `~/.warcamp/<project>/queue.jsonl`, append-only, one JSON record per line, each with `event` and `at`:
`piece {id, goal, files, prove, brief, after, sailor, field, heavy, captain}`, `drop {id}`, `start {id, sailor, branch, title}`,
`seated {id, thread}`, `failed {id, why}`. Each pass rewrites `~/.warcamp/<project>/waiting`, one `waiting: <id>  <reason>` a line,
empty when nothing waits. One lock for all projects, `~/.warcamp/.handout.lock`, is held by every writer.

- [x] **R1** `warcamp queue <repo dir> --file F` (`-` is stdin) adds a JSON list of pieces, all or none. `id` is `[a-z][a-z0-9-]{0,39}`, never used
  before in this project; `goal` one line; `files` at least one literal repo path, or a folder ending in `/` (no absolute path, `..`, `.git`, glob
  character or backslash); `prove` at least one command; `sailor` an existing sailor of the project, or absent and then `field` (one line) says what a new one
  is for; optional `brief` text, `after` ids that exist in the list or in this file with no cycle, `heavy` true for a Rust or app build. An unknown key is refused.
  The captain is `agent:j5:a2a:$T3CODE_THREAD_ID`; without that variable it is refused. `warcamp queue <repo dir> --drop <id>` takes a piece off, in any state.
  A refusal prints `REFUSED: <reason>`, exits 1 and writes nothing. After either, a hand-out pass runs.
- [x] **R2** `decide(snapshot)` is a pure function: no clock, disk, network or environment. It goes through waiting pieces of all projects, oldest first, and
  starts a piece only when every `after` is merged, no file of it equals or lies under (or over) a file of a piece in progress or started before it in this pass,
  and the limits of R4 allow it. The sailor is the named one if free, else its first free deckhand by number, else a new one
  `<sailor>-<n>` with the lowest free n from 2. A piece without `sailor` gets a new `deckhand-<n>`. One piece per sailor at a time. A piece that cannot start keeps its place and
  does not hold up later ones. Every piece not started gets one plain reason.
- [x] **R3** The snapshot is read from disk: a listed piece is merged when the pull request of its `warcamp push` record is on the fetched default branch; dropped
  when dropped, or when a sailor worked on its branch and the worktree is gone unmerged; else in progress once started. Pieces started by hand count
  as in progress for their sailor, read from `warcamp next`; every piece in progress also holds the files its worktree changed. When `warcamp next` cannot list
  pieces, or the fetch fails, that project starts nothing and says why; the others go on.
- [x] **R4** Limits: at most 8 sailors at work over all projects (turn files under `.threads`, plus pieces started and not yet at work); at most 2 `heavy` ones at work; nothing new in a
  project where 2 or more pieces wait for the captain (uncommitted, not reviewed, changed after review, review not recorded, reviewed and not pushed, sailor stopped);
  nothing new when the load is 32 or more, or less than 5 GB is free where Code13 puts worktrees; and one new sailor per GB of available memory above 4 GB.
  Two kinds do not count, so a crash cannot fill the limit for good: a turn file whose worktree is gone or that is older than two hours
  (what `warcamp next` calls stopped), and a started piece with no turn after ten minutes.
- [x] **R5** Starting a piece: `start` is written first, then `j5 thread start <repo> - --title "<sailor>: <id>" --provider soldier-<sailor> --model claude-sonnet-5-6 --reasoning medium
  --worktree origin/<default> --branch s/<sailor>-<id> --json`, then `seated`. The message holds the goal, the files and that nothing else may change, the brief, the proof commands, the captain's id to report to with
  `j5_send_message`, and the two standing lines of `rules/commander.md` (lessons.md, only the tests for what changed). A stop at any point loses no piece and
  starts none twice: the `j5` child holds the lock while it lives; a `start` with neither `seated` nor `failed` is looked up by its title in `j5 thread list` (waiting until it is 30 s old), adopted when
  found, tried again when not. A failed start is recorded, the pass ends, and the piece waits with that reason. A new deckhand's start is tried for up to 30 s, since Code13 may not have read its account yet.
- [x] **R6** A deckhand is made through `enlist`, which for a deckhand skips the limit of five and the 70% overlap check and keeps every other check.
  `<sailor>-<n>` gets a copy of its sailor's `agent.md`, with another person's name on the `Name:` line, and of `lessons.md`; `deckhand-<n>` gets an `agent.md` with Name, Field, `## Yours` from the files
  and `## Test` from `prove`. Rank `rookie`. Names come from a fixed list of at least 40 real sailors and explorers not yet used by a sailor; the account's `displayName` is the `Name:` when there is one.
- [x] **R7** `warcamp handout` runs one pass over all projects and prints `STARTED <project>/<id> <sailor> <branch>` and `waiting: <project>/<id>  <reason>`; it exits 0 when nothing can start. It also runs by itself,
  detached and silent, after `run-state.sh` records any phase (a review; `ship.sh` records its merge that way too) or closes a run, and after `warcamp push` pushed; only when a `queue.jsonl` exists, never changing the
  output or exit code of those commands. Two at once: the second waits for the first. Selftests can never reach the real `~/.warcamp` through it.
- [x] **R8** `warcamp next` prints, after the pieces, the `waiting:` lines of this project as the last pass left them and `next: warcamp handout`; it starts nothing itself.
  `rules/commander.md`: "Start a mission" puts the pieces on the list instead of seating a crew, and no longer has the limit of 3 or "No soldier fits: ask Charles"; it says how to write
  a piece, that a sailor started this way is archived with `t3_thread_organize`, and how to redo a piece whose sailor stopped. README describes both commands.
- [x] **R9** A sailor started by the script can message its captain and nobody else: with no crew context in its first message, `pin_commander` takes the captain from the newest `start`
  of its worktree's branch and its own name in `queue.jsonl`. No such record, or a captain that is not `agent:j5:a2a:<id>`: nobody, as today.
- [x] **R10** Every pass that starts something appends its snapshot and decision to `~/.warcamp/handout.jsonl`; `warcamp handout --replay` decides each again and prints
  `<n> decisions, <m> differences`, exit 1 when m is not 0.

Tests, no network, stub `j5` and `gh`: every refusal of R1; two orders of sailors busy and free; overlap by folder; `after`; each limit of R4 on its own; a kill
after each step of R5 and then a rerun gives one chat per piece; two passes at once; 200 random snapshots where no file is held twice, no sailor has two pieces, and deciding twice gives the same.

Not here: starting reviews by itself, retiring idle deckhands, the five rank names, screens. Grill waived: the design was attacked against source while planning
(path matching dropped because real `agent.md` files are prose), and nothing here deletes or pays.

## Sign-off

2026-12-26. `scripts/selftest.sh`: 1282 passed, 0 failed. `scripts/doctor.sh`: 19 ok, 0 failing.
Review: 12 proven, all fixed, each with a selftest that fails without its fix; 3 dropped (2 did not reproduce, 1 was already right). The second round covered only the fixes.
`j5` is a stub in every test. A start in the real Code13 is checked after the merge, on a throwaway project.

- [x] **R1** 18 kinds of bad input, a cycle, a doubled id, no captain, bad JSON and half a character are refused and nothing is written: selftests.
- [x] **R2** order, overlap, `after`, free and busy sailors, and 200 random snapshots decided twice: selftests.
- [x] **R3** merged, dropped, started by hand, failed fetch, `warcamp next` that cannot list: selftests.
- [x] **R4** each limit on its own, and what a crash leaves behind does not count: selftests.
- [x] **R5** a kill at each step, a slow or false failure of `j5`, and two passes at once give one chat: selftests.
- [x] **R6** a deckhand's files, name, rank and account; a repair keeps its rank and lessons: selftests.
- [x] **R7** a pass after a phase, a close and a push, with the same output and exit code: selftests.
- [x] **R8** `warcamp next` shows the waiting lines and starts nothing: selftests; `rules/commander.md` and README read against the plan.
- [x] **R9** the captain comes from the newest start of the branch and name, else nobody: selftests.
- [x] **R10** `--replay` gives 0 differences, and counts them when a record is changed: selftests.
