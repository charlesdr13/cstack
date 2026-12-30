# A checker cleans up its scratch copies

Goal: a finished check leaves no scratch folder behind unless its report names it. 129 such folders were counted on one machine on 2026-12-30.

Only `agents/claude-checker.md` changes. It is an instruction text, so its proof is the text.

- [x] **R1** One fresh folder per check, made with `mktemp -d`, removed before the report, also after a failure.
- [x] **R2** The checker removes only the folder it made in this check, never one it found.
- [x] **R3** A folder the captain still needs as proof is kept, and the report gives its path, its size and says the captain must have it removed.
- [x] **R4** Before a copy over about 100 MB it looks at the free space, and under 5 GB free it stops and reports.
- [x] **R5** Where possible it keeps one copy of a repo at a time.
- [x] **R6** The checker's other rules stay as they were: it still changes nothing outside its own scratch folder.

Not in this change: the version number. The next piece raises it, and this text goes out with that install. The existing scratch folders are not deleted.

## Sign-off

Reviewed at 74b8795: satisfies the plan, 0 Critical, 0 Required, 1 nit (left: the text does not say which disk `df` should look at).

- R1 to R5: one line each in the new "Scratch copies" section.
- R6: lines are only added, none changed or removed.
- The self-test condition that reads this file passes; GitHub runs the whole self-test.

Way back: revert the merge.
