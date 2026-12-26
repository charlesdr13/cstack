# A soldier reflects after its work ships

Goal: after a mission is merged and closed, `warcamp reflect` works out what the first review proved wrong, reads about it online, and
changes at most one line of that soldier's `lessons.md`, only when a replay on its own past work shows the new line catches more. The file
never grows. The owner asked for a stage that "makes [the soldier] better and improved, not context bloated".

Why a replay: "read your lessons.md and check each line against your diff" was replayed on real first diffs (3 tries each). One line
swapped for a shorter one found 26 of 66 proven problems on work it was not written from, against 16 for the old line. Another rewritten
line found no more than the old one. Only measuring tells them apart.

In scope: new `scripts/warcamp-reflect.py`, `scripts/warcamp.sh` (the dispatcher and usage), `scripts/warcamp-roster.py` (`show --json`
fields), `scripts/warcamp-next.sh` (one line at the end), `rules/commander.md`, `README.md`, `scripts/selftest.sh`, the version (3.10.0).
Copy the style of `scripts/warcamp-roster.py`: standard library only, `replace()` for safe writes, records are untrusted text.
Must keep working: `bash scripts/selftest.sh`.

- [x] **R1** `warcamp reflect <project> [<run>]` reflects for every soldier of that run. Without a run it takes each merged and closed run
  that closed in the last 24 hours and has a soldier with no record yet, oldest first. A run that is open, abandoned, not merged or
  unknown is refused with a reason and exit 1, and writes nothing. A soldier that already has a finished record for the run is skipped and said so;
  one that ended on an error (a failed call, a stop) is not finished: naming the run tries it again, the form without a run does not and names it instead.
  Two at once for one soldier: the second is refused (a lock that a dead process does not hold). It only reads the project's repo; it writes only
  `reflections.jsonl` and, for a kept line, `lessons.md`, both in the soldier's folder.
- [x] **R2** When the first review proved nothing, the record says so and no model is called. A finding is for the soldiers
  whose paths hold its file, or for all of the run when none do; a soldier left with none gets a record that says that. When the soldier has no `lessons.md`, the cause
  is still recorded and no file is made.
- [x] **R3** Otherwise three separate `claude -p --model sonnet` calls, each with `--setting-sources ""`, `--strict-mcp-config`, an empty
  working folder and an environment of only HOME, PATH, LANG, TERM and `CLAUDE_CONFIG_DIR` or `CLAUDE_CODE_OAUTH_TOKEN` when set (so never an API key):
  (a) no tools: the first review's finding titles and files, and `lessons.md`; returns the cause in at most 90 characters, one general question
  to look up, and an idea for an automatic check or null; (b) WebSearch and WebFetch only: it gets the question and nothing else;
  (c) no tools: the findings, `lessons.md` and the answer as quoted evidence; returns the one line to replace and its new text, or null.
  The log does not say which findings were disproved later, so both are told that a few may be. They count in the replay too, the same for both files: 10 of 26 recorded first reviews hold one, too many to leave out.
  The call that can reach the web never gets a finding, a file name, code, or the names of the project, the soldier or the repo.
  The question is refused before (b), and the reflection goes on without reading, when it holds one of those names, a path, a file name, a URL, an `@`,
  a digit run of 3 or more, or more than 200 characters.
- [x] **R4** What was read is taken from the WebFetch calls that really succeeded, never from what the model says it read: at most 3, https
  only, with a title. The new line must be one line starting with `- `, printable, no longer than the old one, with no URL, backtick or `$`; the old one must be
  exactly one line of the file, not a heading. Anything else counts as no line. A line may not mention ranks, points, access, reviews or approvals.
- [x] **R5** The proof: the self-check of `rules/commander.md` ("read your lessons.md and check each line against your diff before you
  report") replayed without tools on the first diffs of up to 4 of the soldier's newest missions whose first review found something, this one included,
  3 tries each, once with the old file and once with the new. Fewer than 2 such missions: add the newest ones of the project's other soldiers.
  A diff is from where the branch left the default branch to the head the first review graded; one that is gone or over 90,000 characters is
  skipped. A second call matches what was raised with what the review found (same defect, same place, same cause). The line is kept only when
  the new file finds at least 5% of the chances more than the old, finds no fewer on the missions other than this one, does better on more missions than it does
  worse, and raises at most a quarter more other items. Fewer than 2 missions to replay, or any failed call after one retry: not kept.
  At most 6 calls at once and each call has a time limit.
- [x] **R6** A kept line is swapped in with a safe write, only when `lessons.md` still holds the old line exactly once. `warcamp reflect --undo <project>/<soldier>`
  puts the old line back for the newest kept one, records it, and says when there is nothing to undo or the line has changed since.
- [x] **R7** `reflections.jsonl` holds one line per step: `{run, at, state: "running"|"done", wrong, read: [{title, url}], check, old, new,
  kept, tossed, past, before, after, note, failed}`; the newest line for a run counts. `kept` or `tossed` is the new line without `- `, else null;
  `before` and `after` are `[found, chances]` for the old and the new file; `past` is `after` when kept. A failed reflection ends as `done` with
  the reason in `note` and `failed: true`, also when it is stopped. A `running` record older than 30 minutes is not shown as running.
- [x] **R8** `warcamp show --json`: a mission gets `first_clean` (true when the first review proved nothing and left nothing open, false when it proved
  something, null when it cannot be told), a soldier gets `reflections`, newest first, at most 5, with the fields of R7 but `old`, `new` and `note` (so `failed` is there: a failure must never read as "nothing to learn"). A broken or
  missing journal gives `[]` and never hides a soldier. Up to 40 missions per soldier in the JSON; the text list stays at 10.
- [x] **R9** `warcamp next` ends with `reflect: <n> shipped, not reflected on yet` and, on the next line, `next: ` with the command to run in the background, when R1's list
  is not empty; it never changes a piece's lines or the exit code, and a failure of that lookup prints nothing. `rules/commander.md`: after closing a run, start
  `warcamp reflect <project> <run>` in the background and go on with the next mission; it never blocks one; report what was kept, with the scores, and any
  idea for an automatic check. The rule that a commander never edits `lessons.md` stays.
- [x] **R10** Selftests with a fake `claude` on PATH, no network: nothing to learn calls no model; a better line is kept and undone; a line that is no better is
  thrown away and the file is byte for byte the same; a longer line, two lines, a URL and an `old` that is not in the file are each refused; the web call's
  arguments and input hold no finding, file or name; a question with a project name is never sent; a link the model names but never fetched is not recorded; an API key in
  the environment never reaches `claude`; an open run is refused; the lock; `show --json` with a broken journal; the line in `next`.

merge: hold the owner says when to merge.
Grill waived: every change is one line in one text file, measured first, with an undo.

## Sign-off

2026-12-26. `scripts/selftest.sh`: 1219 passed, 0 failed (48 of them for this). `scripts/doctor.sh`: 19 ok, 0 failing.
Review: 6 proven, 0 dropped. Five fixed; for the sixth (disproved findings are scored too) the wording is fixed and the scoring stays, for the reason in R3.
One real reflection on a copy of a crew, 4 minutes: it read 2 pages, proposed one line, replayed it 24 times and threw it away (11 of 39, the old line 14). The real files and the repo were unchanged.

- [x] **R1** refusals, the 24 hours, the lock, a failed run named and tried again: selftests.
- [x] **R2** nothing to learn calls no model; a finding goes to the soldier whose paths hold its file: selftests.
- [x] **R3** the web call gets only the question; eleven unsafe questions are not sent; no API key reaches `claude`: selftests.
- [x] **R4** only fetched pages are recorded; longer, two-line, URL, heading and missing old lines are refused: selftests.
- [x] **R5** kept only on a measured gain: selftests, and the real run above, which was refused.
- [x] **R6** keep and undo give back the same bytes, Windows line ends too: selftests.
- [x] **R7** one line per step, a stop or error ends as failed: selftests.
- [x] **R8** `show --json` fields, and a broken journal never hides a soldier: selftests.
- [x] **R9** the line in `next`; `rules/commander.md` step 5: selftests.
- [x] **R10** as listed.

Known limits: a branch merged by fast-forward and a diff over 90,000 characters are not replayed. A kept line on a real crew is still to be seen; the real run ended in a refusal.
