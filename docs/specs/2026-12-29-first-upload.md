# A captain can start a new repo

A captain cannot put the first commit in a new repo. `warcamp push` needs a default branch on origin and an
empty repo has none; the captain block refuses a plain `git push`. The owner asked for this to be fixed.

New form: `warcamp push <dir> --first`. It uploads HEAD as the default branch of an empty, private GitHub repo.
Every later push goes through the review gate, unchanged.

Scope: `scripts/warcamp.sh`, `rules/commander.md`, `README.md`, `scripts/selftest.sh`, `.claude-plugin/*.json`.
Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`. Copy the style of the push code and
its `wc_*` tests. `scripts/warcamp-block.py` stays as it is: it already lets `warcamp push` through.

## Requirements

- [ ] **R1** `warcamp push <dir> --first` takes no `--title` or `--body-file` (usage error with either). It pushes the checked sha of HEAD to `refs/heads/<default branch GitHub reports for the repo>`: hooks off, no force, no tags, no submodules, no other ref. It then fetches origin and sets `origin/HEAD` (a failure there is only a warning), prints `PUSHED <sha> <repo url>` and logs the try like every push.
- [ ] **R2** It refuses, with one reason line and nothing sent, when: the tree is not clean (the existing check, `.charles` left out); there is no commit; origin has any ref at all, a tag counts; origin cannot be read; origin's push address is not exactly one GitHub address (https, ssh or git@); GitHub does not say `visibility: private`, or cannot be asked; HEAD holds anything under `.github/workflows` (it would run before anyone reviewed it: add it in the next, reviewed push). The address checked, asked about and pushed to is one and the same.
- [ ] **R3** It refuses unless gitleaks scanned the whole history of that sha and found nothing. gitleaks missing is a refusal. Merge commits are scanned too (`--log-opts "-m <sha>"`). A scan that broke is a refusal: gitleaks then exits 0 and says `0 commits scanned` or prints an `ERR` line. The repo's own `.gitleaks.toml`, `GITLEAKS_CONFIG` and `gitleaks:allow` comments do not count: the default rules are given with `-c`. No secret is ever printed.
- [ ] **R4** A proven false alarm is cleared by its exact fingerprint in a committed `.gitleaksignore` (gitleaks' own file). The refusal lists each fingerprint and says this. Cleared fingerprints are named in the output and in the log's `reason` of a push that went through.
- [ ] **R5** Everything else is as before: `warcamp push` without `--first` still refuses an empty origin, now saying to use `--first`; every other refusal and text is unchanged.
- [ ] **R6** `rules/commander.md` says how to start a new repo: `gh repo create <owner>/<name> --private`, add it as origin, `warcamp push <dir> --first`, and what to do with a false alarm (have the checker prove it first). The page stays at 1647 words or fewer (`wc -w`): shorten wording in "Push, merge, go live" without losing a rule. README's "Soldiers and `warcamp push`" and the usage lines name the new form.
- [ ] **R7** Version 3.24.0 in both plugin files.
- [ ] **R8** Self-test: the first upload works and sends exactly one ref; each refusal of R2 and R3 has a test that checks nothing was sent (a branch, a tag, public, unreadable GitHub answer, dirty tree, workflow file, second push address, not a GitHub address, gitleaks missing, a finding, a finding only in a merge commit, an inline allow comment, a repo config that allows everything, a broken scan); a cleared fingerprint goes through and is named; the second push without `--first` meets the review gate.

## Notes

- Tests reach a local bare repo through `git config url.<path>.insteadOf https://github.com/o/r.git`. Read the address with `git config --get-all remote.origin.pushurl`, else `remote.origin.url` (raw, before rewriting), and use it for `ls-remote`, for `gh api repos/<owner>/<name>` and for the push.
- CI may have no gitleaks: the tests use a fake `gitleaks` on PATH for the plumbing (exit code, `ERR` line, `0 commits scanned`, arguments given), and the real one for the three scan cases when it is installed. Say in the output when those were skipped.
- Made-up keys in tests are put together at run time, so the test file itself holds no key-like text.
- Grill waived: small, one new path, every check fails closed; the isolated review covers it.
