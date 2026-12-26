# Captain's page: what a project does and why, on one page a fresh captain reads first

Goal (Charles): "Keeps one page on what the project does and why, 800 words at most. A fresh captain with only that page answers 18 of 20 project questions right." In code a captain is a "commander".

## Facts this rests on
- Every captain runs `warcamp rules` before its first action and after a memory reset (`commander.yaml`), so a page printed there is read at the right moments with no new habit.
- A captain's memory folder differs per project (gtm-studio: 27 handoffs; legion-contacts and legion-knowledge: almost nothing), and the wiki pages are 14,000 to 25,000 words, too long to read at each start.
- `~/.warcamp/<project>/path` names the project's folder. `warcamp-roster.py` has `replace` (atomic write), `maybe` and `git`.

## Requirements
- [ ] **R1** `warcamp page <project>` prints `~/.warcamp/<project>/page.md` under one line `Page of <project>, written <YYYY-MM-DD>`. Without a page it prints `No page yet for <project>: write one with warcamp page <project> --file F` and exits 0. An unknown project (no folder in `~/.warcamp`, a dot name, a `/`) exits 2.
- [ ] **R2** `warcamp page <project> --file F` stores F as that page, atomically. It refuses, exit 1, one line with the reason, and changes nothing: an empty file, text that is not UTF-8, more than 800 words (it says how many), or a line shaped like a secret (private key header, `sk-`, `ghp_`, `gho_`, `github_pat_`, `xox?-`, `AKIA`, a JWT, `password=` or `token=` with a value, a URL with `user:pass@`); a secret's text is never printed, only its line number.
- [ ] **R3** Each stored version is also appended to `~/.warcamp/<project>/page.jsonl` (`ts`, `words`, `text`), before the page is replaced, so any earlier page can be put back. Storing the text it already has changes nothing and says so.
- [ ] **R4** `warcamp rules` prints the rules exactly as today, then a blank line and what R1 prints for the project whose `path` holds the current folder (the folder itself, a folder below it, or a git worktree of it). No such project, or any error reading the page: only the rules, exit 0. The `Rules <version> <hash>` line does not change with the page.
- [ ] **R5** `rules/commander.md` says: the page is context, not proof (check a fact before acting on it); after a mission that changed what the project does, how it goes live or a standing decision, rewrite the page with `warcamp page`, dropping what is no longer true. No secrets, client, lead or member data. The rules stay under 1,330 words, and every command in them still passes the captain block.
- [ ] **R6** The selftest covers R1 to R4 in a temp `WARCAMP_HOME`: printing, no page, unknown project, each refusal (and that the old page is intact after it), history, unchanged text, `rules` in the folder, in a subfolder, in a linked worktree, and outside any project.

## Files
`scripts/warcamp-roster.py`, `scripts/warcamp.sh`, `rules/commander.md`, `scripts/selftest.sh`, `README.md` (one short paragraph), version 3.13.0 in `.claude-plugin/plugin.json` and `.claude-plugin/marketplace.json`.

## Proof outside this repo
The pages themselves and the 20-question test per project live outside cstack. Questions are written by a helper that never sees the page; the page is written by one that never sees the questions; a fresh model with only the page answers; a third grades against the sources. 18 of 20 per project.

## Out of scope
Writing the page by script, keeping it in the repo, sharing it between machines, a page for sailors.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`.

Conventions to copy: `rank` in `scripts/warcamp-roster.py`, the `block` line in `scripts/warcamp.sh`, the captain block section of `scripts/selftest.sh`.

Undo: revert the merge; the pages are plain files.

Grill waived: adds one file per project and prints it; nothing existing is changed or removed.

merge: normal cstack path.

## Sign-off

- [x] **R1** `warcamp page <project>` prints `~/.warcamp/<project>/page.md` under one line `Page of <project>, written <YYYY-MM-DD>`. Without a page it prints `No page yet for <project>: write one with warcamp page <project> --file F` and exits 0. An unknown project (no folder in `~/.warcamp`, a dot name, a `/`) exits 2. — selftest: printed under its date, "No page yet", unknown and dotted names exit 2.
- [x] **R2** `warcamp page <project> --file F` stores F as that page, atomically. It refuses, exit 1, one line with the reason, and changes nothing: an empty file, text that is not UTF-8, more than 800 words (it says how many), or a line shaped like a secret (private key header, `sk-`, `ghp_`, `gho_`, `github_pat_`, `xox?-`, `AKIA`, a JWT, `password=` or `token=` with a value, a URL with `user:pass@`); a secret's text is never printed, only its line number. — selftest: 12 secret shapes, empty, blank, not UTF-8 and 801 words are each refused in one line, old page and history unchanged.
- [x] **R3** Each stored version is also appended to `~/.warcamp/<project>/page.jsonl` (`ts`, `words`, `text`), before the page is replaced, so any earlier page can be put back. Storing the text it already has changes nothing and says so. — selftest: both versions kept in page.jsonl; same text adds nothing; page not replaced when the history cannot be written.
- [x] **R4** `warcamp rules` prints the rules exactly as today, then a blank line and what R1 prints for the project whose `path` holds the current folder (the folder itself, a folder below it, or a git worktree of it). No such project, or any error reading the page: only the rules, exit 0. The `Rules <version> <hash>` line does not change with the page. — selftest: folder, subfolder, linked worktree with and without a page, nested projects, outside any project, unreadable page. The worktree without a page was a proven review finding, fixed in 21c8f7b.
- [x] **R5** `rules/commander.md` says: the page is context, not proof (check a fact before acting on it); after a mission that changed what the project does, how it goes live or a standing decision, rewrite the page with `warcamp page`, dropping what is no longer true. No secrets, client, lead or member data. The rules stay under 1,330 words, and every command in them still passes the captain block. — `wc -w rules/commander.md`: 1328; selftest "captain block passes every command in the commander rules" passes.
- [x] **R6** The selftest covers R1 to R4 in a temp `WARCAMP_HOME`: printing, no page, unknown project, each refusal (and that the old page is intact after it), history, unchanged text, `rules` in the folder, in a subfolder, in a linked worktree, and outside any project. — 33 checks in the page section; `bash scripts/selftest.sh`: 1499 passed, 0 failed; doctor 20 ok, 0 failing (21c8f7b).

review: 2 proven, 0 dropped
