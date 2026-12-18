# Push gate: three small notes from the last review

The push gate (`scripts/warcamp.sh`) reads each worktree's HEAD log to learn which folder a commit
was made in. The last review of 3.6.0 left three small notes about the entries it counts.

## Requirements

- **R1** A log entry written by a rebase pick (`pull --rebase (pick): <subject>`) never counts as made in
  that folder, whatever its subject says, also when the subject is exactly `In-index merge` or ends in
  `Merge made by the 'ort' strategy.`. Merges from `git merge` and `git pull` still count, with or
  without arguments.
- **R2** The selftest case "a bare git pull that merges the default branch in after the review is fine"
  first checks that the pull really made a merge commit, and fails if it did not.
- **R3** The selftest has one case each for: a rebase pick whose subject is `In-index merge` is refused as
  rebased; and a merge that git logs as `In-index merge` (`git merge -s resolve`) is allowed. Follow the
  neighbouring `wc_new` / `wc_yes` / `wc_no` cases.
- **R4** The version is 3.6.1 in `.claude-plugin/plugin.json` and both places in
  `.claude-plugin/marketplace.json`.
- **R5** The selftest's doctor drift fixture never sees the `warcamp` installed on the machine, so the case
  "doctor downgrades docs/specs drift to WARN" also passes on a machine that has the plugin installed.

In scope: `scripts/warcamp.sh`, `scripts/selftest.sh`, the two `.claude-plugin` files.
Must keep working: `bash scripts/selftest.sh`.

## Grill verdict

- Grill waived: three small notes, no new behaviour for an ordinary push.
