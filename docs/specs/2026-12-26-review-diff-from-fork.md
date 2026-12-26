# Reviews compare a branch with where it began, not with the tip of main

Goal: a review with `--base origin/main` compares with the tip of main. When main moved on after the branch began, everything that
landed since reads as removed by the branch, and the reviewer reports "removes merged work". Counted on past runs: 6 such findings in
127 review rounds, all on branches that were behind; replaying the merges lost no file.

In scope: `scripts/codex-run.sh` (`run_review`), `scripts/selftest.sh` (one case after "valid --base"), the three sentences that describe
`--base` (`README.md`, `agents/codex-reviewer.md`, `skills/charles-flow/SKILL.md`), the version. Must keep working: `bash scripts/selftest.sh`.

- [ ] **R1** With `--base REF` on a branch that is behind `REF`, the review diff holds the branch's commits, its working changes and its untracked files, and nothing that landed on `REF` after the branch began.
- [ ] **R2** A `REF` that is an ancestor of `HEAD` gives the same diff as before. A `REF` with no shared history is still compared directly. A `REF` that does not exist is still refused with exit 2.
- [ ] **R3** A selftest case for R1 that fails on the old code. Docs say what `--base` compares. Version 3.9.5 (3.9.4 is taken by an open pull request).

merge: hold the owner says when to merge.
Grill waived: one line.

## Sign-off

- [x] **R1** With `--base REF` on a branch that is behind `REF`, the review diff holds the branch's commits, its working changes and its untracked files, and nothing that landed on `REF` after the branch began. — selftest "--base on a branch that is behind shows only the branch's own changes": failed on the old code, passes now.
- [x] **R2** A `REF` that is an ancestor of `HEAD` gives the same diff as before. A `REF` with no shared history is still compared directly. A `REF` that does not exist is still refused with exit 2. — selftest cases for a valid and an unknown `--base` still pass; unrelated history checked by hand in a temporary repo (falls back to the given ref), no selftest for it. A shallow clone without the fork point behaves as before.
- [x] **R3** A selftest case for R1 that fails on the old code. Docs say what `--base` compares. Version 3.9.5 (3.9.4 is taken by an open pull request). — the case above; README, reviewer agent and flow skill updated; `selftest.sh` exit 0, `doctor.sh` 19 ok, 0 failing.

review: 0 proven, 0 dropped
