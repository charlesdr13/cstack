# A checker cleans up its scratch copies

Goal: a finished check leaves no scratch folder behind unless its report names it. 129 such folders were counted on one machine on 2026-12-30.

Only `agents/claude-checker.md` changes. It is an instruction text, so its proof is the text.

- [ ] **R1** One fresh folder per check, made with `mktemp -d`, removed before the report, also after a failure.
- [ ] **R2** The checker removes only the folder it made in this check, never one it found.
- [ ] **R3** A folder the captain still needs as proof is kept, and the report gives its path, its size and says the captain must have it removed.
- [ ] **R4** Before a copy over about 100 MB it looks at the free space, and under 5 GB free it stops and reports.
- [ ] **R5** Where possible it keeps one copy of a repo at a time.
- [ ] **R6** The checker's other rules stay as they were: it still changes nothing outside its own scratch folder.

Not in this change: the version number. The next piece raises it, and this text goes out with that install. The existing scratch folders are not deleted.

## Sign-off
