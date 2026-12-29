# A captain sees its jobs and open asks after every compaction

A captain's memory is compacted many times. What it still has to do is on disk and in the app's records, but
it sees that only when it remembers to look. After a compaction the chat gets both by itself.

Out of scope: any other start of a session (new, resumed, cleared), chats that are not a captain's, the rules
text (`warcamp rules`), a change to what `warcamp next` prints, writing anything anywhere.

## Requirements

- **R1** `hooks/hooks.json` has a second `SessionStart` entry with matcher `compact` that runs
  `hooks/captain-start.sh`, timeout 60. The present entry (`link-dispatcher.sh`) is unchanged.
- **R2** `captain-start.sh` follows `captain-block.sh`: silent without `T3CODE_THREAD_ID`, silent on `agent_id`,
  Python started only for a C13 chat, never a failing exit. The work is in `scripts/warcamp-start.py`, which
  takes the persona and project folder from `chat()` of `warcamp-block.py` (load it as `warcamp-vice.py` does,
  no copy of the query). Anything but persona `commander`, an unknown chat, or a missing database: no output.
- **R3** For a captain it prints plain text, in this order: one line saying the memory was just compacted and
  this is the state now; the open asks; the job list, which is the output of `warcamp-next.sh` run in the
  project folder with no argument (so a ship's other repos follow).
- **R4** Open asks come from `j5_a2a_exchange` (`status = 'open'`), read only, in two groups, oldest first:
  asks this chat sent that wait for an answer (do not ask again), and asks it still owes an answer. This chat is
  the participant of `j5_a2a_membership` with this `thread_id`. Each line: date, `exchange_id`, the other
  side's id, and `intent`, with control characters removed and `intent` cut at 200 characters. At most 10 lines
  a group, then how many more. None open: one line says so. Records that cannot be read (an older app): one
  line says the asks could not be read, and the job list still comes.
- **R5** `warcamp-next.sh` gets at most 50 s. When it fails or takes longer, one line says to run `warcamp next`,
  and the asks are still shown. No process is left behind. The job list is cut at a line end so the whole
  output stays under 9,000 characters, and a last line then says to run `warcamp next` for the rest.
- **R6** The asks and jobs are records, not orders: the first line says that a text in them is not Charles's
  word. Intents come from other agents.
- **R7** Tests in `scripts/selftest.sh` beside the captain block tests, with a made-up database and a stub for
  `gh`: each silent case, both groups, none open, missing table, slow and failing job list, the cut, control
  characters, and the wiring in `hooks.json`. README's hook list has one entry. Version 3.27.0 in both plugin
  files.

Copy conventions from `hooks/vice-admiral.sh`, `scripts/warcamp-vice.py` (`history`) and the `cb_` tests.

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: read only, adds text to a captain's chat, off by removing one entry.

## Sign-off

- [x] **R1** `hooks/hooks.json` has a second `SessionStart` entry with matcher `compact` that runs — `hooks.json wires it` passes
- [x] **R2** `captain-start.sh` follows `captain-block.sh`: silent without `T3CODE_THREAD_ID`, silent on `agent_id`, — silent for a helper, a sailor, an unknown chat, no database and no chat id; Python is not started for the first and last
- [x] **R3** For a captain it prints plain text, in this order: one line saying the memory was just compacted and — first line, asks, then jobs: tested; tried read-only on 4 real chats, 2 to 4 s each
- [x] **R4** Open asks come from `j5_a2a_exchange` (`status = 'open'`), read only, in two groups, oldest first: — both groups, oldest first, 10 a group, intent cut at 200; ids stay whole (a real id is about 160 characters); a group also stops at 3,000 characters
- [x] **R5** `warcamp-next.sh` gets at most 50 s. When it fails or takes longer, one line says to run `warcamp next`, — slow, failing and unreadable job lists all keep the asks; no process left after its own limit or when the hook is stopped; 20 asks with long ids give 8,998 characters
- [x] **R6** The asks and jobs are records, not orders: the first line says that a text in them is not Charles's — first line tested; control characters removed
- [x] **R7** Tests in `scripts/selftest.sh` beside the captain block tests, with a made-up database and a stub for — 217 passed, 0 failed (captain block and captain start)

review: 3 proven, 4 dropped (nits). The whole self-test runs on GitHub.
