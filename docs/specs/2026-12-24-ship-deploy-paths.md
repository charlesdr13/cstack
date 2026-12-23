# A merge that puts nothing live does not wait for a yes

Charles, 2026-12-24: "commanders has the permission to  merge if its non critical (roll backable)"

`ship.sh` holds every PR in a repo that has a deploying workflow ("merging deploys (<file>)"). In gtm-studio that is every PR, also one that changes only UI text, although its workflows deploy only when server paths change. The repo already lists what goes live on a merge: `deploy_paths` in `.charles.toml`, the list `warcamp.sh push` uses for privates.

## Requirements

- [ ] **R1** `scripts/ship.sh`, `check_workflows_and_paths`: when a workflow, or a file it names, matches the deploy pattern (`deploy_hit`), and the default branch's `.charles.toml` sets `deploy_paths` exactly once as a readable one-line array, the PR is held only if a changed file matches one of those globs, by its new name or its previous name, or is itself a file a workflow runs that already deploys. That hold says `merging deploys (<the changed file>)`. Matching uses `glob_match`, as `warcamp.sh` does.
- [ ] **R2** With `deploy_paths` missing, empty, set twice, under a `[table]` or unreadable, a `deploy_hit` holds exactly as today. `deploy_on_merge = true` still holds whatever `deploy_paths` says. `deploy_ok` in the operator's config still lets the repo through. Every other hold (risky paths, checks, review, sign-off, behind base) is unchanged and still applies to a PR that touches no deploying path.
- [ ] **R3** The list is read from the base branch, never from the PR's own version.
- [ ] **R4** `scripts/selftest.sh` has `ship_case` cases next to the R7 ones: no changed file matches (merges), a changed file matches (holds and names it), only the previous name of a renamed file matches (holds), `deploy_paths` missing (holds as today), empty, set twice, under a table, over several lines or not an array (holds), an unlisted script that deploys (holds), `deploy_on_merge = true` with a non-matching list (holds), a risky path with a non-matching list (holds). Each merge case fails on the old code.
- [ ] **R5** README's text about `ship.sh` holds says this in one or two sentences. The version is 3.8.4 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`.

Out of scope: `warcamp.sh`, the risky path pattern, the operator's config, and what a commander is told to do (that text lives outside this repo).

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.
