# The whole self-test runs its parts side by side

Goal: `bash scripts/selftest.sh` gives the same checks and the same verdict in under 3 minutes on a 16-core machine, down from 21 minutes, and nothing can go missing without the run ending red.

## Requirements

- [ ] **R1** With no arguments every part runs side by side, as many at once as the machine has cores, using the parts and `needs` that already exist. No new dependency, no second test framework.
- [ ] **R2** `--serial` runs the whole test in one process, one part after another, as before. `--only` and `--list` work as before.
- [ ] **R3** The same checks run: the sorted unique PASS and FAIL lines of a `--serial` run and a side-by-side run of the same commit are the same, apart from text that differs in every run. The total counts each check once.
- [ ] **R4** The run ends red and names the part when a part is in no process, when a process exits non-zero, is killed or prints no total line, and when a part's output has no result. One test for each. A SKIP line the part prints itself is a result, as it was before (a machine without `omp` or `gitleaks`), and a green whole run shows it at the end.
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

Code commit 542dde2, 16-core machine, four reviews, the last three without a required finding. 542dde2 came after GitHub's first run was red on a part that only skips; since 71779ba only the judging of a SKIP line and its tests changed.

- [x] **R1** Two whole runs with no arguments on 542dde2: 171 and 157 s, 2470 passed, 0 failed.
- [x] **R2** `--serial` on 7572f4c: 1383 s, exit 0, 2461 passed. `--only self-test-parts` on 71779ba: five times green.
- [x] **R3** `--serial` and side by side on 7572f4c: 2455 unique lines each, no difference once temp paths are replaced. Side by side, da9e37c adds three checks, 71779ba none, 542dde2 six, and none went missing. `--serial` was not run again after 7572f4c.
- [x] **R4** One test for each case in `self-test-parts`. On 542dde2 a part that ended early after a SKIP line gave `RED parent-walk: no total line`, and one that printed nothing gave `RED parent-walk: no result`, both exit 1. With `omp` and `gitleaks` hidden, 6bf89a3 is red as on GitHub and 542dde2 is green: 2437 passed, 0 failed, both SKIP lines shown before the total.
- [x] **R5** On da9e37c a broken check gave its FAIL line, the part's name and the ready `--only` line, exit 1. That line alone gave the same fault.
- [x] **R6** Five runs in a row on 71779ba with a second whole run beside each: 280 to 300 s, all exit 0, 2464 passed, 0 failed. The second chain's five runs were green too.
- [x] **R7** On da9e37c TERM gave exit 143 and INT 130, with no process or temp folder left after 10 seconds. That code did not change in 71779ba.
- [x] **R8** README has 1054 lines before and after. `ci.yml` has no change since aa907cf.
- [x] **R9** 3.35.0 in both files, seen by the review.

The goal of under 3 minutes is met in most runs, not all: five runs in a row on da9e37c took 169 to 183 s, one of them over 180. Beside a second whole run it takes about 5 minutes.
