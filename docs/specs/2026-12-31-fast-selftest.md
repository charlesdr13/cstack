# The whole self-test runs its parts side by side

Goal: `bash scripts/selftest.sh` gives the same checks and the same verdict in under 3 minutes on a 16-core machine, down from 21 minutes, and nothing can go missing without the run ending red.

## Requirements

- [ ] **R1** With no arguments every part runs side by side, as many at once as the machine has cores, using the parts and `needs` that already exist. No new dependency, no second test framework.
- [ ] **R2** `--serial` runs the whole test in one process, one part after another, as before. `--only` and `--list` work as before.
- [ ] **R3** The same checks run: the sorted unique PASS and FAIL lines of a `--serial` run and a side-by-side run of the same commit are the same, apart from text that differs in every run. The total counts each check once.
- [ ] **R4** The run ends red and names the part when a part is in no process, when a process exits non-zero, is killed or prints no total line, and when a part's output has no result. One test for each.
- [ ] **R5** A fault in one part makes the run red, prints its FAIL lines at the end and one ready `--only <part>` line to run it alone. A green run prints little.
- [ ] **R6** Five side-by-side runs in a row are green while other jobs use the machine. No check is skipped, retried or weakened to get there.
- [ ] **R7** Stopping the run (Ctrl-C or TERM) stops the processes it started, by their own ids, and removes its temp folder.
- [ ] **R8** README says how to run it, no longer than before. `.github/workflows/ci.yml` does not change.
- [ ] **R9** The version goes up one minor step in both `.claude-plugin` files.

## Accepted limits

- The floor is processor time (about 1900 processor-seconds a run), not one slow part. With 4 cores it takes about 8 minutes.
- The merge cases give `ship.sh` 120 seconds where they gave it 3. They end on its verdict; the limit only ends a hang. The cases that test the time limit itself keep their own.
- A process that leaves its part's process group (`setsid`) and outlives the part is not stopped with the run.
- A run started with `&` from a script ignores Ctrl-C, as the shell does for every background command. TERM still stops it.
- `SELFTEST_LOG=<file>` saves the full output of a run; R3 is checked with it.

## Not asked

What any test asserts, the merge guard, the captain block, the question check, the vice admiral switches, the ranks.

## Verification

`bash scripts/selftest.sh`

## Sign-off
