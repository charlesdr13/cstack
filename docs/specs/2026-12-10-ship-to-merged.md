# Ship to merged

Goal: a cstack run carries the ask to a merged PR on its own. After green, sign-off
and the one review, the flow commits on a feature branch, opens the PR, waits for CI
on the exact head commit, and merges when a mechanical gate passes. Otherwise it stops
with one line naming the failed condition. Deploys stay the user's call.

Evidence this is safe to automate (the user's own sessions, 30 days, kept local): 810
replies to a decision list that included a merge, 2 real holds. One was a repo owned by
someone else, the other a merge that also needed a migration and a deploy. Both are
covered by R2 (deny list) and R6/R7 (risky paths, deploy on merge).

## Requirements

Terms: "run" is a cstack run (`.charles/runs/<id>/RUN.md`); a GitHub Actions run is a
"workflow run". "Review" is the cstack `review` phase, not a GitHub approval.

- [ ] **R1** `scripts/ship.sh <repo-dir> <pr> [--run ID] [--timeout SECS] [--check]` exists.
  It prints `MERGE <head-sha>` (`WOULD MERGE <head-sha>` under `--check`) and exits 0 when the gate passes, `HOLD: <condition>` and
  exits 1 when it does not, exit 2 on usage errors. `--check` reads one snapshot and never waits or
  merges: pending CI holds `CI pending`, UNKNOWN holds `merge state UNKNOWN`. `owner/name` comes from the PR url and every later `gh` call passes `-R`.
  `gh` is called from PATH so tests can stub it. Order: the already-merged receipt path (R10) first, then the cheap checks (R2, R3,
  R8, R9, R6, R7), which hold at once; only then does it wait on CI (R4) and merge
  state (R5), bounded by `--timeout` (default 1800). Any `headRefOid` change while waiting restarts the whole gate, and the cheap checks
  run once more on the final head right before the merge call. A lock per PR (`.charles/ship-<pr number>.lock`, a pid file: a live pid holds, a dead pid is taken over; check-and-write runs under a short `flock` on `ship-<pr number>.lock.guard`, opened and closed in the shell so no child inherits it; never
  the run-state lock) makes a second instance hold `ship.sh already running for <pr>`.
  Waits are overridable (`CSTACK_SHIP_POLL`, `CSTACK_SHIP_SETTLE`,
  `CSTACK_SHIP_EMPTY_GRACE`) only when `CSTACK_SHIP_TEST=1`. A HOLD line
  also prints how to drop it: `run-state.sh resolve <dir> --run <id> "merge <url>? held:"` (the `?` keeps PR 1 from matching
  PR 12).
- [ ] **R2** Off switch and scope. HOLD when `CSTACK_AUTOMERGE=0`, when
  `${XDG_CONFIG_HOME:-~/.config}/cstack/automerge.toml` is missing or says
  `enabled = false`, or when the base branch's `.charles.toml` says `automerge = false`. Base-branch
  files (`.charles.toml` here, workflows in R7) are read with
  `gh api repos/<o>/<n>/contents/<path> -f ref=<base>` (GET), never the working tree, so
  a PR cannot switch its own hold off; 404 means no setting; anything but
  `type == file` with `encoding == base64` holds `cannot read base <path>`. `owner/name` must match an `allow` glob and no `deny` glob
  (bash `case` patterns, compared case-insensitively); an empty or missing `allow` allows nothing. Config: `enabled = true|false`, `allow = [...]`,
  `deny = [...]`, `risky_paths = [...]` (extra regexes), `deploy_ok = [...]` (globs of
  repos where a merge that deploys is allowed; default none); one-line arrays, `#` comments.
  A new small parser; `parallel-chunks.sh`'s `cfg` reads integers only.
- [ ] **R3** The PR is OPEN, not a draft, not from a fork (`isCrossRepository`), authored
  by the `gh` user (`gh api user`), `reviewDecision` not CHANGES_REQUESTED, and its
  base is the default branch (`gh repo view --json defaultBranchRef`).
- [ ] **R4** CI on the head commit. Both rollup shapes are read: CheckRun
  (`status`, `conclusion`, `name`) and StatusContext (`state`, `context`). Passing:
  SUCCESS, NEUTRAL, SKIPPED. Pending: anything not COMPLETED, StatusContext PENDING or
  EXPECTED, or an empty rollup during the first 120 s. Anything else fails. Holds:
  `no CI` (still empty after 120 s), `CI pending` (at timeout), `CI failed: <name>`.
  A rollup of 100 or more entries holds `too many checks to read`. Settle rule: once all pass, wait 30 s and read again; the set of check names and the
  head sha must be unchanged, else keep waiting.
- [ ] **R5** Merge state: CLEAN or HAS_HOOKS pass; UNKNOWN is retried until timeout.
  BEHIND, or `behind_by > 0` from `gh api repos/<o>/<n>/compare/<base>...<head-sha>`,
  triggers (never under `--check`, where it holds) one `gh pr update-branch` (failure holds `update-branch failed`), a poll until
  `headRefOid` changes, then the whole gate again on the new head (checks must not
  have run on an older base); still behind after that holds `branch behind base`. DIRTY holds
  `merge conflicts`, BLOCKED `branch protection blocks merge`, others by name.
- [ ] **R6** Risky paths, from the full file list
  (`gh api --paginate repos/<o>/<n>/pulls/<pr>/files`, not the 100-file `--json files`;
  3000 or more entries holds `too many files to read`), matching both `filename` and
  `previous_filename` (renames): HOLD `risky path: <file> (CI runs it; deploy step)` on a file a base-branch
  workflow invokes (R7's one hop) whose PR-head version has a deploy/publish step, or
  `(CI runs it; removed or renamed)` when it is gone at the head (changed after the live
  sandbox test 2026-12-10: holding every CI-invoked file held every test-script edit), and on migrations and schema files (`migrations/`, `supabase/`,
  `schema.prisma`, `*.sql`), auth, billing, payments, `.github/`, infra
  (`*.tf`, `k8s/`, `flux/`, `helm/`, `charts/`), `.env*`, `.charles.toml`, `CODEOWNERS`,
  or a `risky_paths` regex from the config.
- [ ] **R7** Deploy on merge: unless the repo matches a `deploy_ok` glob, HOLD
  `merging deploys (<file>)` when any base-branch workflow, whatever its trigger (bash
  cannot parse every `on:` form), mentions a deploy or publish step (deploy, wrangler,
  kubectl, helm, flux, `docker push`, `docker/build-push-action`, ghcr.io, vercel,
  netlify, `flyctl`, railway, `npm publish`, `twine upload`, `cargo publish`,
  `terraform apply`, `pulumi up`, `gcloud`, `aws s3`), either in the workflow or one hop
  down in a repo file it invokes (`uses: ./...` actions, `run:` lines calling a repo
  script), or when the base branch's `.charles.toml` says `deploy_on_merge = true`.
  Deploys that bypass workflows (git integrations, GitOps polling) are not detectable:
  such repos go on the config `deny` list.
- [ ] **R8** Run state. A repo with a `no-mistakes` remote holds
  `no-mistakes repo: use its pipeline`. The run is `--run`, else the single open run; several open runs
  hold `several open runs; pass --run`, none holds `no cstack run`. Every `run-state.sh` call passes the run explicitly. HOLD when the
  flow is `release` or `ops`; when there is no `review` phase (`no review recorded`);
  when the last fenced block under the last `review` phase contains `CANNOT TELL`, or its
  last line does not match `(^|; )open: 0[[:space:]]*$` (`review has open findings`); or
  when an open `FAILED` or `BLOCKED-HUMAN` item remains, or a `PENDING-DECISION` that
  is not ship's own (`open item: <type>`). `DEFERRED` does not block.
  HOLD `review not from the reviewer lane (<n> receipts for <m> reviews)` when the run
  has fewer reviewer-lane `end` receipts with rc 0 in `.charles/dispatches.jsonl` (written
  by the dispatch hook, not the model) than recorded `review` phases (added after the live
  sandbox test 2026-12-10: a hand-typed `open: 0` line passed).
- [ ] **R9** Plan binding and hold: the run's spec must be among the PR's changed files
  (binds the PR to this run; no spec holds `no plan bound`, a PR without it holds
  `PR is not this run's`). HOLD `plan says merge: hold (<reason>)` when that spec has a
  line starting `merge: hold` outside fenced code blocks.
- [ ] **R10** Merge and receipt. Merge method: squash if allowed, else merge, else rebase
  (`gh repo view --json squashMergeAllowed,mergeCommitAllowed,rebaseMergeAllowed`),
  always with `--match-head-commit <head-sha>`. Just before the call, ship.sh records
  `merge <url>? held: merge did not land (in flight)`, so a kill mid-merge is
  recoverable by the receipt path. Afterwards re-read the PR: if not
  MERGED (merge queue, race), HOLD `merge did not land (<state>)`. A PR already MERGED
  whose url appears in ship's own `merge did not land` item in this run (a queue landed
  it later) records the receipt; any other already-merged PR holds `PR is MERGED`.
  Never under `--check`. On MERGED, resolve
  ship's own earlier hold item and record phase `ship`: PR url, head sha, merge commit,
  `revert: git revert <merge commit>` (`-m 1` when the merge method was `merge`). On HOLD (except under `--check` and `already running`, which write nothing), record one
  `PENDING-DECISION`
  `merge <pr url>? held: <condition>` (replacing ship's own earlier item for this PR, i.e. text starting `merge <url>? held:`,
  inside the per-PR lock, never stacking). ship.sh's items skip tasks-axi
  (`run-state.sh` honours `CHARLES_NO_TASKS=1` in `have_tasks`), so a hold never files a
  dispatchable backlog row; the hold reaches the user through the flow's reply.
- [ ] **R11** `flow.json`: `ship` follows `verify` (feature, debug, polish, fast) and
  `review` (ui), leads to `close`, and is terminal alongside the current terminal phase.
- [ ] **R12** Flow text (SKILL.md and `commands/fast-flow.md`): step 6 becomes green,
  sign off, commit on a feature branch, push, open the PR, `ship.sh` in the background,
  and close only after it returns: on MERGE close, on HOLD stop with its one line. The
  review phase is recorded as `<verdict>; open: <n>`, where n counts every unfixed
  Critical (proven or not) plus every unfixed proven Required. The plan writes
  `merge: hold <reason>` when the ask says not to merge yet, something must be shown to
  someone first, or the repo belongs to someone else. If the user says wait, kill
  `ship.sh`. No-mistakes repos keep their own path. SKILL.md stays at most 260 lines
  (it is at 260: replace, do not add).
- [ ] **R13** `scripts/selftest.sh` covers, with a stubbed `gh` emitting real shapes
  (CheckRun and StatusContext, UNKNOWN then CLEAN): each HOLD in R2-R10, the MERGE path
  with `--match-head-commit`, the receipt, a re-run after a HOLD not blocked by its own
  item, and `--check` making no merge call. `doctor.sh` prints one automerge line (no
  config, off, or on with N allow globs).
- [ ] **R14** Nothing in this public repo names a private repository: examples use
  `example-org/*`; selftest fails if a committed file holds an `allow = [` line naming
  anything but `example-org`. README gets a short section on the config file and the off switch.

Scope: `scripts/ship.sh` (new), `scripts/flow.json`, `scripts/run-state.sh` (one line), `scripts/selftest.sh`,
`scripts/doctor.sh`, `scripts/automerge-cfg.sh` (new), `skills/charles-flow/SKILL.md`, `commands/fast-flow.md`,
`README.md`. Reuse `scripts/run-state.sh` for phases and items.
Green: `bash scripts/selftest.sh` (doctor's installed-version check fails in a worktree
by design until release).

Grill: required (13 requirements, and the change merges code unattended).

## Grill verdict — 2026-12-10

- Rounds: 4 (self) + 0 (user)
- Attacks raised: 86 (39, 24, 12, 11) — resolved from source or accepted: 32, changed the plan: 54, escalated: 0
- Plan changes: both check-rollup shapes and a settle rule; UNKNOWN retried; behind base updates once then re-gates; base-branch files via the contents API (a PR cannot unset its own hold); forks, other authors and CHANGES_REQUESTED hold; merge method from repo settings, merge-queue and kill-mid-merge recovery via an in-flight item; full paginated file list incl. renames and `.github/`; deploy detection on any workflow plus one hop into invoked files, with a `deploy_ok` opt-in; run binding (the PR must carry the run's spec); review gate on an anchored `open: 0`; per-PR lock; `--check` writes nothing; ship holds skip tasks-axi; `ship` phase in flow.json; SKILL.md budget at 260.
- Accepted risks: the agent running ship.sh can bypass it (fake `gh`, other config dir), as it could run `gh pr merge` itself; deploys outside workflow files (git integrations, GitOps polling) are invisible, so such repos go on `deny`; `open: n` is counted by the orchestrator from the reviewer output, not computed; a late `workflow_run` check that appears after the settle window is missed unless branch protection requires it.
- Unresolved: which repos go on `deploy_ok`. The replay of 30 days of merges says 6 of 197 known-repo merges pass with none, 109 of 197 with every repo of the main work org; config content, not plan structure, so it does not block the build.

## Sign-off

- [x] **R1** `scripts/ship.sh <repo-dir> <pr> [--run ID] [--timeout SECS] [--check]` exists. — `scripts/ship.sh` with usage, per-PR guarded pid lock and one-line HOLD + drop hint; selftest ship block; live sandbox runs
- [x] **R2** Off switch and scope. HOLD when `CSTACK_AUTOMERGE=0`, when — automerge-cfg.sh strict parser; selftest cases for env off, enabled=false, allow/deny, bad config (multi-line, unquoted, duplicate keys)
- [x] **R3** The PR is OPEN, not a draft, not from a fork (`isCrossRepository`), authored — selftest: draft, fork, closed, MERGED-without-receipt cases hold
- [x] **R4** CI on the head commit. Both rollup shapes are read: CheckRun — selftest: both rollup shapes, pending then green, red, empty-name failure; live: sandbox PR 3 held `CI failed: test`
- [x] **R5** Merge state: CLEAN or HAS_HOOKS pass; UNKNOWN is retried until timeout. — selftest: UNKNOWN retried, BEHIND updates branch, non-numeric behind_by holds
- [x] **R6** Risky paths, from the full file list — selftest r6a-r6i incl. deploy-content and removed-or-renamed holds; live: harmless test.sh edits merged (PR 1, 2, 4)
- [x] **R7** Deploy on merge: unless the repo matches a `deploy_ok` glob, HOLD — selftest: workflow, one-hop script, working-directory, $GITHUB_WORKSPACE, npm test -> package.json, cd dir && ./x
- [x] **R8** Run state. A repo with a `no-mistakes` remote holds — selftest: no-mistakes, several/none open runs, ops/release flow, open FAILED/BLOCKED-HUMAN, review-line format, reviewer-receipt count; live: hand-typed review now holds
- [x] **R9** Plan binding and hold: the run's spec must be among the PR's changed files — selftest: spec not in PR, no spec, merge: hold read from the PR head copy
- [x] **R10** Merge and receipt. Merge method: squash if allowed, else merge, else rebase — live: receipts with head, merge commit and `revert: git revert <sha>` in sandbox runs for PR 1, 2, 4; selftest in-flight recovery and post-merge read failure
- [x] **R11** `flow.json`: `ship` follows `verify` (feature, debug, polish, fast) and — `scripts/flow.json` ship phase after verify/review; selftest flow checks pass
- [x] **R12** Flow text (SKILL.md and `commands/fast-flow.md`): step 6 becomes green, — SKILL.md (260 lines) and commands/fast-flow.md step 6 green, sign off, ship, close
- [x] **R13** `scripts/selftest.sh` covers, with a stubbed `gh` emitting real shapes — `bash scripts/selftest.sh`: 641 passed, 0 failed
- [x] **R14** Nothing in this public repo names a private repository: examples use — added-line scan finds no private repo, person or org names; config lives only in ~/.config/cstack
