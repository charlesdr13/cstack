# warcamp next spends 10 times fewer GitHub points

## Why

GitHub gives an account 5,000 GraphQL points an hour. `warcamp next` spends up to 20 of them on every
soldier's branch: 10 for `gh pr list --head` with `commits` and `statusCheckRollup`, and 10 more for
`gh pr list --search <HEAD>` with `commits`. The idle timer runs it for every ship every 5 minutes. With
35 to 40 branches that is about 9,000 points an hour, so the limit is gone minutes after each reset, and
until the next one no pull request can be read or merged on that account.

Measured: the same list without those two fields costs 1. GitHub's REST API has its own limit of 5,000
requests an hour, nearly unused, and `repos/{owner}/{repo}/commits/<sha>/pulls` answers what `commits` and
`--search` are used for: which pull requests, open or merged, hold this commit.

## What must be true when done

- [ ] **R1** `warcamp-next.sh` first asks `gh pr list --head <branch> --state all --limit 10 --json number,state,headRefOid` and no costlier field. When a merged or open pull request in it has HEAD as its `headRefOid`, nothing more is asked to find out whether HEAD is merged or covered.
- [ ] **R2** Otherwise one REST call, `gh api repos/{owner}/{repo}/commits/<HEAD>/pulls` (run in the folder, so gh fills in the repo), replaces both the `commits` field and the `--search` call: a pull request with `merged_at` set means merged, and the open pull request from R1 found in the reply with state `open` holds HEAD. A pull request whose `merge_commit_sha` is HEAD does not count: HEAD is then the default branch as that merge left it (a fresh worktree), not work that was merged.
- [ ] **R3** HTTP 422 with `No commit found` (GitHub does not have the commit) and HTTP 409 (empty repo) mean no pull request holds it. Any other failure, a timeout and an unreadable reply give today's `cannot read GitHub: ...` texts, and never `merged`.
- [ ] **R4** The checks are asked only where they are used, for the open pull request that holds HEAD after every review step passed: `gh pr view <n> --json statusCheckRollup`, with the same timeout and the same three `cannot read GitHub` texts. They are read as today (names, StatusContext, pending, failed).
- [ ] **R5** For the same facts, every state and next step `warcamp next` prints is word for word as before. The existing `next:` tests keep their expected texts; only the fake `gh` and the tests that name the old calls change.
- [ ] **R6** New tests: HEAD as a middle commit of an open pull request is covered; a merged pull request whose `merge_commit_sha` is HEAD is not `merged`; an unknown commit (422) is `reviewed and not pushed`; another REST failure is `cannot read GitHub`; no call of `warcamp next` asks for `commits` or uses `--search`; the checks are not asked before the review steps passed.
- [ ] **R7** Version 3.25.1 wherever 3.25.0 stands as the plugin's version. `README.md` changes only where a sentence becomes false.

## Files

`scripts/warcamp-next.sh`, `scripts/selftest.sh`, the version files in `.claude-plugin/`, `README.md` (version, false sentences).

## Left out

- `scripts/warcamp-sweep.py` has the same costly lookup, but at most once an hour and only for finished jobs, and its answer decides what is deleted. It stays as it is.
- No cache and no slower timer: with 1 point a branch there is nothing to save.

## Checks

`bash scripts/selftest.sh && bash scripts/doctor.sh`. Copy the style of the code around it.
Live: the points one `warcamp next` over a real ship uses, before and after, and the same output.

Grill waived: one script that only reads, seven requirements.
