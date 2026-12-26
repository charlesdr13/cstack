# Commanders do not wait for main's tests between merges

Goal: on 2026-12-24 legion-knowledge PR 400 took 6 minutes to build and review and 43 more to merge. GitHub tested it three
times, 11 minutes each, while it also waited for main's tests after another merge; in that wait a third PR merged first and forced
one more round. In all 13 soldier merges so far the merged code was identical to the code the PR's tests had just passed on
(same git tree), because `ship.sh` merges only a head that contains the base branch and updates and retests it when it does not.
So waiting for main's own run, or for another `ship.sh`, adds time and no safety. 3.9.1 had put that wait into the rules.

In scope: `rules/commander.md`, `scripts/warcamp-next.sh`, `scripts/selftest.sh`, the version in `.claude-plugin/`.
Added after the review: `scripts/ship.sh`, because two `ship.sh` could pass the check together and merge a mix no test ran on.
What `ship.sh` holds does not change.

- **R1** `warcamp next` prints the PR's own `ship.sh` command even when another PR's `ship.sh` is running in the same repo. A live `ship.sh` for this PR is still waited for, whatever the checks say; a dead, zero or unreadable pid is no lock.
- **R2** `rules/commander.md`, "Push, merge, go live": several `ship.sh` may wait at the same time in one repo, main's tests are not waited for between merges, with the reason in one sentence; `HOLD: branch behind base` means run the same command again; main is still watched after a merge; when main turns red, rerun the failed job once, and if it fails again and the commander's merge caused it, the soldier builds the revert first. Nothing goes live while main is red. The live-check exception starts again, live check included, when the branch fell behind.
- **R3** Selftest cases: with another PR's live lock, `next` prints this PR's `ship.sh` command with `--timeout 5400` and no `--check`; it fails on the old code.
- **R4** `ship.sh` takes one lock per repo for its last "does the head contain the base" check and the merge itself. A second `ship.sh` waits for it, and when the base moved meanwhile it updates and retests its branch, or holds, instead of merging. A selftest case shows it, and it fails on the old code.

merge: allowed; part of the plan Charles approved on 2026-12-24.
Grill waived: two instruction lines and a removed branch.

## Sign-off

- [x] **R1** `warcamp next` prints the PR's own `ship.sh` command even when another PR's `ship.sh` is running in the same repo. A live `ship.sh` for this PR is still waited for, whatever the checks say; a dead, zero or unreadable pid is no lock. — selftest "another pull request's live ship.sh does not hold this one up", with checks running and passed; the older cases for this PR's own lock still pass.
- [x] **R2** `rules/commander.md`, "Push, merge, go live": several `ship.sh` may wait at the same time in one repo, main's tests are not waited for between merges, with the reason in one sentence; `HOLD: branch behind base` means run the same command again; main is still watched after a merge; when main turns red, rerun the failed job once, and if it fails again and the commander's merge caused it, the soldier builds the revert first. Nothing goes live while main is red. The live-check exception starts again, live check included, when the branch fell behind. — read in the file; wording only, no test covers it.
- [x] **R3** Selftest cases: with another PR's live lock, `next` prints this PR's `ship.sh` command with `--timeout 5400` and no `--check`; it fails on the old code. — both checks failed on the old code, pass now.
- [x] **R4** `ship.sh` takes one lock per repo for its last "does the head contain the base" check and the merge itself. A second `ship.sh` waits for it, and when the base moved meanwhile it updates and retests its branch, or holds, instead of merging. A selftest case shows it, and it fails on the old code. — selftest "waits for another merge in the repo, then sees the base moved": on the old code it printed MERGE abc123, now it does not merge.

review: 2 proven, 0 dropped; both fixed, no second round. Green on 928803c: selftest 1153 passed, 0 failed; doctor 19 ok, 0 failing; GitHub selftest passed.

Retest on top of 3.9.3 (`8005e26`), released as 3.9.4: selftest 1173 passed, 0 failed; doctor 19 ok, 0 failing. Only the version numbers clashed.
