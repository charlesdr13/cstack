# A captain can clear a proven false alarm on the first upload

3.24.0 lets `warcamp push <dir> --first` through a gitleaks false alarm once its fingerprint is in a committed
`.gitleaksignore`. A captain cannot write that file: the captain block refuses it, and a sailor cannot either,
because every piece needs a default branch first. So the first upload of a repo with one made-up test password
is stuck.

Fix: the push takes the fingerprint itself. The block already lets every `warcamp` command through, so
`scripts/warcamp-block.py` stays as it is. No commit is made: the push sends exactly the sha that was scanned.
The record is the output line and the push's `reason` in the dispatch log, as for a `.gitleaksignore` entry.

Scope: `scripts/warcamp.sh`, `rules/commander.md`, `README.md`, `scripts/selftest.sh`, `.claude-plugin/*.json`.
Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`. Copy the style of the `--first` code and
its `wf_*` tests.

## Requirements

- [x] **R1** `warcamp push <dir> --first --false-alarm <fingerprint>` (repeatable). Without `--first`, or with an empty or missing value, it is a usage error. The upload goes through only when every finding of the history scan is one of the given fingerprints, compared as exact whole strings (no pattern, no part of a line). It pushes the scanned sha; no commit, no file written in the repo.
- [x] **R2** A given fingerprint that this scan does not report is a refusal that names it, so nothing is cleared in advance or by a typo. A finding that was not given is a refusal that lists only what is still open. A finding in a commit message cannot be cleared. An unreadable report is a refusal. Nothing is sent on any refusal, and no secret is printed.
- [x] **R3** The refusal on a finding says what to do: remove it from history, or, once the checker proves it false, add `--false-alarm <fingerprint>`. A push that went through prints `cleared as false alarm: <fingerprints>` and logs `cleared: <fingerprints>`, for `.gitleaksignore` entries and given ones together. A committed `.gitleaksignore` works as before.
- [x] **R4** `rules/commander.md` ("New repo:") names the flag instead of the file, at 1647 words or fewer (`wc -w`), no rule lost. README's first-upload paragraph, the header comment and the usage line name it too.
- [x] **R5** Self-tests: a given fingerprint goes through, is named in output and log, HEAD and the tree are unchanged and only HEAD's sha was sent; two findings with one given is refused and lists only the other; a fingerprint that is not reported is refused; part of a fingerprint is refused; a finding in a commit message stays refused with the flag; the usage errors. With the fake gitleaks where that proves it, the real one for the main case. One test takes the commands of the "New repo:" rule, with the flag, and shows that the captain block lets each one through (`--replay`).
- [x] **R6** Version 3.24.1 in both plugin files and the version test.

## Notes

- Before install, by hand: the whole "New repo:" path as a captain, each command first judged by the block, on a real empty private repo with one made-up flagged password.
- The captain's word is trusted that the checker proved it, as with `.gitleaksignore` before.
- Two secrets of one rule on one line share a fingerprint (gitleaks' own limit), so the checker looks at the whole line.
- merge: green CI and a passed review.
- Grill waived: one flag on a path that fails closed; the isolated review covers it.

## Sign-off

review: 1 proven, 0 dropped (fixed: a value starting with a dash skipped the check)

- [x] **R1** `warcamp push <dir> --first --false-alarm <fingerprint>` (repeatable). Without `--first`, or with an empty or missing value, it is a usage error. The upload goes through only when every finding of the history scan is one of the given fingerprints, compared as exact whole strings (no pattern, no part of a line). It pushes the scanned sha; no commit, no file written in the repo. — `given fingerprints go through`, `no commit, no file, only HEAD's sha sent`, the three usage error tests, and the real gitleaks case pass
- [x] **R2** A given fingerprint that this scan does not report is a refusal that names it, so nothing is cleared in advance or by a typo. A finding that was not given is a refusal that lists only what is still open. A finding in a commit message cannot be cleared. An unreadable report is a refusal. Nothing is sent on any refusal, and no secret is printed. — typo, part of a fingerprint, clean repo, one of two, jq-option value, broken report and commit message tests pass, each checks that nothing was sent
- [x] **R3** The refusal on a finding says what to do: remove it from history, or, once the checker proves it false, add `--false-alarm <fingerprint>`. A push that went through prints `cleared as false alarm: <fingerprints>` and logs `cleared: <fingerprints>`, for `.gitleaksignore` entries and given ones together. A committed `.gitleaksignore` works as before. — output and log are checked with a committed entry and given ones together; the walk showed that chat apps blank out what follows "secrets:", so the text now says "secrets at"
- [x] **R4** `rules/commander.md` ("New repo:") names the flag instead of the file, at 1647 words or fewer (`wc -w`), no rule lost. README's first-upload paragraph, the header comment and the usage line name it too. — `wc -w rules/commander.md` is 1647; README, header and usage name the flag
- [x] **R5** Self-tests: a given fingerprint goes through, is named in output and log, HEAD and the tree are unchanged and only HEAD's sha was sent; two findings with one given is refused and lists only the other; a fingerprint that is not reported is refused; part of a fingerprint is refused; a finding in a commit message stays refused with the flag; the usage errors. With the fake gitleaks where that proves it, the real one for the main case. One test takes the commands of the "New repo:" rule, with the flag, and shows that the captain block lets each one through (`--replay`). — 17 of the new tests fail on the old script, all pass now; the block test reads the rule line itself and has a refused `git push` as control
- [x] **R6** Version 3.24.1 in both plugin files and the version test. — `version 3.24.1` passes

Walked by hand as a captain on a real, empty, private repo, each command judged by the block hook first: refused, a wrong fingerprint refused, uploaded with the right one, `git ls-remote` shows `main`.
