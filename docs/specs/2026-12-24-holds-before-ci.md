# Commanders see a merge hold in the first minute, not after GitHub's tests

Goal: on 2026-12-24 gtm-studio PR 699 passed 25 minutes of GitHub tests, and only then did `ship.sh` hold it
("PR is not this run's": the plan file was not in the PR). Adding it started the tests again. `ship.sh` checks
every hold before it waits for tests, so the commander should start it right after the push.
The same PR also turned out not to work behind the live server's proxy, which nobody tested before the review.

In scope: `rules/commander.md`, `scripts/warcamp-next.sh`, `scripts/ship.sh` (one message), `scripts/selftest.sh`,
`README.md` only if it describes the old order. No new script, flag or config key. No change to what ship.sh holds.

- [ ] **R1** `warcamp next`, for an open PR whose checks are running and that holds HEAD, prints the same `ship.sh ... --commander` command as the "checks passed" case, plus `--timeout 5400`, instead of `gh pr checks --watch`. A closed run keeps its `run-state.sh reopen` prefix.
- [ ] **R2** In that state, when `<root>/.charles/ship-<pr>.lock` holds the pid of a live process, it prints that ship.sh is already waiting for the tests and that the next step is to wait for it, and no ship.sh command. A lock with a dead or unreadable pid counts as no lock.
- [ ] **R3** The hold for a PR without the run's plan reads `PR is not this run's: its plan <repo-relative path> is not in the PR`. The condition itself does not change.
- [ ] **R4** `rules/commander.md`, "Push, merge, go live": run `ship.sh` (with `--timeout 5400`, in the background) right after `warcamp push`; it shows any hold within a minute, then waits for the tests and merges by itself. Exception, in one sentence: when something live must be checked just before the merge (for example a render in progress that a restart would kill), run `ship.sh ... --check` right after the push instead ("HOLD: CI pending" means only the tests, merge conflicts and branch protection are left to check), wait with `gh pr checks <n> --watch --fail-fast`, check the live thing, then ship. The rule not to run the full suite on this laptop, the `--skip-check` advice, and asking Charles about destructive holds all stay.
- [ ] **R5** `rules/commander.md`, "Start a mission": before sending the work, find out from the wiki and the live setup what the change runs behind (a proxy, Cloudflare, Windows), and make one of the proof commands go through the same thing. One or two sentences.
- [ ] **R6** Selftest cases for R1, R2 (live pid, dead pid) and R3, each failing on the old code. Existing cases change only where they assert the old text.
