# One part of the self-test can be run by itself

Goal: `scripts/selftest.sh` takes about 20 minutes, so a small change waits that long for its proof. One part of it must run alone in under 60 seconds, with the same tests, and the whole run must stay what it was.

In scope: `scripts/selftest.sh`, `README.md`, the version. Out of scope: splitting the file, renaming tests, any script or hook.

- [x] **R1** `--list` prints every part (a short name, its first and last line, the parts it needs) and runs no test.
- [x] **R2** `--only <part> [<part> ...]` runs the shared setup, the named parts and the parts those need, and nothing else. Every part passes alone on a clean checkout, in under 60 seconds.
- [x] **R3** Without arguments the run is as before: every earlier test, in the same order, the same last line and exit code. The GitHub workflow is unchanged.
- [x] **R4** The last line of a partial run says PARTIAL and names the parts. Exit 0 only when all passed. An unknown part is refused with the list and a non-zero exit. A part that uses a helper from a part it does not name fails.
- [x] **R5** A self-test checks that every test belongs to a listed part.
- [x] **R6** The README says it in at most 3 lines.
- [x] **R7** No test is weakened or removed. The tests of the captain block, merge guard, question check, vice admiral and ranks are only put in a named part. Two watchdog tests ("clean dispatch", "clean fallback") look for the same text in the same 30 polls, with one `grep` per poll instead of two programs per process.

How it works: a part starts at a mark, `# --- [name] title` or `# --- [name: other] title` when it needs part `other`. `[setup]` and `[end]` always run and are not listed. `--only` runs the file with the other lines blanked, so line numbers stay true.

## Sign-off

One isolated review of the whole diff against master: satisfies the plan, nothing Critical or Required, three nits. A second one covers the split after #83. The count of the whole run on the last commit is in the pull request.

Known limit: "ship: still behind after the update holds", older than this change, gives `ship.sh` 3 seconds. On a busy machine it can fail (2 of the first 4 runs, under load; 0 of the next 6).

- [x] **R1** `bash scripts/selftest.sh --list` prints 115 parts and runs no test
- [x] **R2** each part run alone in a clean clone, four at a time on a busy machine: 111 of 112 passed; the other, `ship-states`, hit the known limit and passed 8 of its next 9 runs. One part took 66 s and is now two, 36 s and 34 s; every other part stayed under 60 s. After #83 was merged in, `ship-run` took 85 s with that change's cases; it is now three parts, `ship-run` 21 s, `ship-chat` 48 s and `ship-plan` 14 s, with the same 150 cases
- [x] **R3** the test names of the whole run are compared with master's, name by name and in order; no workflow file is in the diff
- [x] **R4** tests "a green part says PARTIAL and exits 0", "a red part says PARTIAL and exits 1", "an unknown part is refused with the list", "a part that does not name a part it needs is not green"
- [x] **R5** test "every test in this file belongs to a listed part"
- [x] **R6** 2 lines in the README
- [x] **R7** the lines removed from master's self-test are section marks, helpers moved to `[setup]`, the two watchdog loops and the last `echo`
