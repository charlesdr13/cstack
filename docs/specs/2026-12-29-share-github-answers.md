# warcamp next shares GitHub's answers and asks them outside the GraphQL limit

## Why

After 3.25.1 a whole account hour still used 4,233 of GitHub's 5,000 GraphQL points (measured 07:30 to
08:30, 2026-12-29). Most of it is one question, `gh pr list --head <branch>`, one point each, that the idle
timer, the captains and the app's panel each ask again for the same branches, some every minute.

GitHub's REST API has its own limit of 5,000 requests an hour, of which about 100 were used.
`repos/{owner}/{repo}/pulls?head={owner}%3A<branch>&state=all` gives the same answer: compared on 42 real
branches in three repos, 42 the same. `gh api --cache <time>` keeps a reply on disk, shared by every caller
of the same user, so no cache of our own is needed.

## What must be true when done

- [x] **R1** `warcamp-next.sh` finds a branch's pull requests with `gh api "repos/{owner}/{repo}/pulls?head={owner}%3A<branch>&state=all&per_page=10"` instead of `gh pr list`. The branch is percent-encoded (jq `@uri`), and the colon too, or `gh api` reads `:repo`, `:owner` and `:branch` at the start of a branch name as its own placeholders. A pull request is merged when `merged_at` is set, open when `state` is `open`; its last commit is `head.sha`. What follows from those facts stays as it is.
- [x] **R2** That call and the `commits/<HEAD>/pulls` call are first asked with `--cache 3m`. A kept reply that cannot be read as a list is asked once more without `--cache`; a timeout or a failed call is not asked again.
- [x] **R3** A kept answer never decides a push, a checks or a merge step. When a piece reaches the `push, checks, merge` part, both questions are asked again without `--cache`, and merged, open and covers are taken from that fresh answer, including the case that it is merged by now. `gh pr view <n> --json statusCheckRollup` is never kept.
- [x] **R4** For the same facts, every state and next step is word for word as before, and so are the `cannot read GitHub: ...` texts.
- [x] **R5** Tests, in the style of the `next:` block: no call of `warcamp next` is `gh pr list`; a branch name with `#` and `&` is encoded; a piece that only needs review is asked with `--cache` only; a stale kept "no pull request" on a reviewed piece whose pull request is open by now gives the open pull request, not `reviewed and not pushed`; a stale kept open one that is merged by now gives `merged`; an unreadable kept reply is asked again without `--cache`; the checks are asked without `--cache`.
- [x] **R6** Version 3.25.2 wherever 3.25.1 stands as the plugin's version. `README.md` changes only where a sentence becomes false.

## Files

`scripts/warcamp-next.sh`, `scripts/selftest.sh`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `README.md` (only a false sentence).

## Left out

- `scripts/warcamp-sweep.py` and `scripts/ship.sh`: what they read decides a deletion or a merge, so they keep asking GitHub directly.
- No setting for the 3 minutes, and no cache code of our own.

## Known limit

For up to 3 minutes a piece whose pull request was merged without its review passing can still read as needing review.

## Checks

`bash scripts/selftest.sh && bash scripts/doctor.sh`. Live: the same words as 3.25.1 on real projects, and the points of a whole hour after the install.

Grill waived: one script that only reads, six requirements.

## Sign-off

review: 1 proven, 0 dropped (fixed; its repro closed)

self-test: 1984 passed, 0 failed; doctor: 20 ok, 0 failing. The run before had one failure, a `ship:` test that ran out of its 3 seconds on a busy machine.

- [x] **R1** `warcamp-next.sh` finds a branch's pull requests with `gh api "repos/{owner}/{repo}/pulls?head={owner}%3A<branch>&state=all&per_page=10"` instead of `gh pr list`. The branch is percent-encoded (jq `@uri`), and the colon too, or `gh api` reads `:repo`, `:owner` and `:branch` at the start of a branch name as its own placeholders. A pull request is merged when `merged_at` is set, open when `state` is `open`; its last commit is `head.sha`. What follows from those facts stays as it is. — `next:` tests for the address pass; the encoding test fails with a plain colon and passes with `%3A`; the REST answer matched `gh pr list` on 42 of 42 real branches
- [x] **R2** That call and the `commits/<HEAD>/pulls` call are first asked with `--cache 3m`. A kept reply that cannot be read as a list is asked once more without `--cache`; a timeout or a failed call is not asked again. — tests for the cache flag, the unreadable kept reply and the failed call pass
- [x] **R3** A kept answer never decides a push, a checks or a merge step. When a piece reaches the `push, checks, merge` part, both questions are asked again without `--cache`, and merged, open and covers are taken from that fresh answer, including the case that it is merged by now. `gh pr view <n> --json statusCheckRollup` is never kept. — the stale-answer tests pass, and 8 of them fail when the second question is removed
- [x] **R4** For the same facts, every state and next step is word for word as before, and so are the `cannot read GitHub: ...` texts. — same words as 3.25.1 on eight real projects, fresh and kept; one project differed once because it changed between the runs, and matched in four reruns
- [x] **R5** Tests, in the style of the `next:` block: no call of `warcamp next` is `gh pr list`; a branch name with `#` and `&` is encoded; a piece that only needs review is asked with `--cache` only; a stale kept "no pull request" on a reviewed piece whose pull request is open by now gives the open pull request, not `reviewed and not pushed`; a stale kept open one that is merged by now gives `merged`; an unreadable kept reply is asked again without `--cache`; the checks are asked without `--cache`. — all in `scripts/selftest.sh`; they fail on the 3.25.1 script
- [x] **R6** Version 3.25.2 wherever 3.25.1 stands as the plugin's version. `README.md` changes only where a sentence becomes false. — 3.25.2 in both plugin files, the self-test's version check passes; one README sentence changed

Open until after the install: the points of a whole hour.
