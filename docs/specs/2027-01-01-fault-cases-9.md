# fault-cases-9

Goal: One read-only script turns past runs into fault test cases: the code a review saw, its plan, the faults that were really there, and the fix
Aim: every past run is either a case or listed with the reason it is not; two runs on the same data give 0 differences

## Requirements

- [ ] **R1** The script reads past runs (review events, RUN.md, mission.json, the saved reviews, git, and reviewer chats only with --chats) and writes one case per run with a review: repo, base commit, reviewed commit, plan text from git at that commit, merge commit, and each finding with severity, title, file, line, repro and state.
- [ ] **R2** A finding's state is real or dropped only when a record says so. Everything else is unknown, never guessed.
- [ ] **R3** Output goes only to the folder given with --out. A folder inside a git repo that does not ignore it is refused, and nothing is written.
- [ ] **R4** Every source is read only. A test shows that no source file or repo changed after a run.
- [ ] **R5** --recheck <case folder> runs a finding's repro in temporary worktrees at the reviewed and at the merge commit, with a time limit and no network. It says real only when the fault shows on the first and is gone on the second; anything else stays unknown with the output saved. It never runs unless asked, and removes its worktrees.
- [ ] **R6** The end prints the number of cases, the cases with at least one real finding, and every skipped run by reason. Cases plus skipped runs add up to all past runs.
- [ ] **R7** Two runs on the same data give byte-identical case files.

## Accepted limits

- R5: throwaway shared clones are used in place of git worktrees, so that neither git nor a repro can write into the source repo. They are removed in the same way.
- R2: no record names a dropped finding today, so "dropped" is not written yet. The counts are never used to work out which one it was.
- A run with several reviews is one case: its reviewed commit is that of the first review with findings, and each finding carries its own.
- A repro that only prints a wrong result and exits 0 stays unknown.
- R5: a repro cannot read the home folder, because its output is saved. Only PATH folders under home without a key file come back. A tool that needs files beside its PATH folder is then missing, and its finding stays unknown.
- R5: a repro whose output reaches the size limit is unknown. One that hits the limit on another file and hides the exit code, or cuts its own log short, is not detected.
- R5: any exit code from 1 to 125 counts as "the fault shows", and each side runs once. A test file missing at the reviewed commit or a flaky repro can look real, so a person reads the saved output before a case is used as proof.
- R5: after a hard kill (SIGKILL) no repro keeps running, but its temporary folder stays until /tmp is cleaned.
- R1: a case also holds the diff and the outcome counts of each review, for reading. The diff is null above the size cap, and holds main's commits too when the branch took in a newer main after its base was recorded. The two commits are the truth.
- R5: files outside home, /tmp and /run that this user may read stay readable in the sandbox. There is no network, and the saved output is private.
- R3: an --out inside the --chats folder is accepted. A case of an earlier build stays in --out when its run is skipped now: use an empty folder.
- R1: the merge commit is taken as the record wrote it, and a plan path that is a folder gives git's listing. If one review run had two successful end records, the later one wins; nothing writes that today.
- R4: in a partial clone git may fetch missing objects into the source. The repos it was tried on are full clones.
- The real sandbox tests are skipped where bwrap cannot run, so the server's run is the proof of R5.

## Verification

`bash scripts/selftest.sh`

## Sign-off

Commit 3f5f2ac, five reviews, the last without a Critical or Required finding. Tried on the server against real run history.

- [x] **R1** 19 cases from 19 past runs; five cases compared by hand with the records and git.
- [x] **R2** every state is unknown until a recheck proves it; 15 findings in 6 cases came out real.
- [x] **R3** a folder git does not ignore, a symlink into it and the source's own .charles are refused with exit 2, nothing written.
- [x] **R4** the self-test compares hashes of every source before and after; the real sandbox cannot write the source.
- [x] **R5** no network, home and the caller's environment unreadable, time and size limit, nothing left behind.
- [x] **R6** 19 cases plus 0 skipped are 19 past runs; 2 reviews outside any run are named.
- [x] **R7** two builds: `diff -r` is empty, also in another time zone, language and folder.

Whole self-test on the server: 2538 passed, 0 failed, 0 skipped; without omp and gitleaks 2505 passed, 0 failed, 2 skipped.
