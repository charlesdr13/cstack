# One part of the self-test can be run by itself

Goal: `scripts/selftest.sh` takes about 20 minutes, so a small change waits that long for its proof. One part of it must run alone in under 60 seconds, with the same tests, and the whole run must stay what it was.

In scope: `scripts/selftest.sh`, `README.md`, the version. Out of scope: splitting the file, renaming tests, any script or hook.

- [ ] **R1** `--list` prints every part (a short name, its first and last line, the parts it needs) and runs no test.
- [ ] **R2** `--only <part> [<part> ...]` runs the shared setup, the named parts and the parts those need, and nothing else. Every part passes alone on a clean checkout, in under 60 seconds.
- [ ] **R3** Without arguments the run is as before: every earlier test, in the same order, the same last line and exit code. The GitHub workflow is unchanged.
- [ ] **R4** The last line of a partial run says PARTIAL and names the parts. Exit 0 only when all passed. An unknown part is refused with the list and a non-zero exit. A part that uses a helper from a part it does not name fails.
- [ ] **R5** A self-test checks that every test belongs to a listed part.
- [ ] **R6** The README says it in at most 3 lines.
- [ ] **R7** No test is weakened or removed. The tests of the captain block, merge guard, question check, vice admiral and ranks are only put in a named part. Two watchdog tests ("clean dispatch", "clean fallback") look for the same text in the same 30 polls, with one `grep` per poll instead of two programs per process.

How it works: a part starts at a mark, `# --- [name] title` or `# --- [name: other] title` when it needs part `other`. `[setup]` and `[end]` always run and are not listed. `--only` runs the file with the other lines blanked, so line numbers stay true.
