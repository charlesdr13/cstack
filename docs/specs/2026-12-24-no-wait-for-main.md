# Commanders do not wait for main's tests between merges

Goal: on 2026-12-24 legion-knowledge PR 400 took 6 minutes to build and review and 43 more to merge. GitHub tested it three
times, 11 minutes each, while it also waited for main's tests after another merge; in that wait a third PR merged first and forced
one more round. In all 13 soldier merges so far the merged code was identical to the code the PR's tests had just passed on
(same git tree), because `ship.sh` merges only a head that contains the base branch and updates and retests it when it does not.
So waiting for main's own run, or for another `ship.sh`, adds time and no safety. 3.9.1 had put that wait into the rules.

In scope: `rules/commander.md`, `scripts/warcamp-next.sh`, `scripts/selftest.sh`, the version in `.claude-plugin/`.
`ship.sh` does not change: what it holds, and its check that the head contains the base, stay as they are.

- [ ] **R1** `warcamp next` prints the PR's own `ship.sh` command even when another PR's `ship.sh` is running in the same repo. A live `ship.sh` for this PR is still waited for, whatever the checks say; a dead, zero or unreadable pid is no lock.
- [ ] **R2** `rules/commander.md`, "Push, merge, go live": several `ship.sh` may wait at the same time in one repo, main's tests are not waited for between merges, with the reason in one sentence; `HOLD: branch behind base` means run the same command again; main is still watched after a merge; when main turns red, rerun the failed job once, and if it fails again and the commander's merge caused it, the soldier builds the revert first. Nothing goes live from a red main.
- [ ] **R3** Selftest cases: with another PR's live lock, `next` prints this PR's `ship.sh` command with `--timeout 5400` and no `--check`; it fails on the old code.

merge: allowed; part of the plan Charles approved on 2026-12-24.
Grill waived: two instruction lines and a removed branch.
