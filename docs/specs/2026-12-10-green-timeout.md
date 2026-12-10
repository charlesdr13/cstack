# Set green_timeout for this repo

Bug: `scripts/release.sh` refuses with `RED (rc 124 — timed out at 480s)`; the full green (663 selftest cases + doctor) measured 426s on a loaded laptop, too close to the 480s default.

Found while reviewing R1: `scripts/codex-run.sh` excludes `.charles.toml` from the review diff as if it were scratch, so a `.charles.toml`-only change reviews as empty (review lane exit 3). `.charles.toml` is committed config that holds the repo's `green` command, so a PR could weaken green with the reviewer never seeing it. Owner picked: fix it in this same PR.

## Requirements
- [x] **R1** `.charles.toml` sets `green_timeout = 1500` with a one-line comment giving the reason (measured 426s, default 480s).
- [x] **R2** `scripts/codex-run.sh` review diff no longer excludes `.charles.toml` (keep excluding `.charles`): drop it from the `excludes` array (~line 1104) and from the untracked `case` filter (~line 1139). `scripts/selftest.sh` gains a case that a `.charles.toml`-only change produces a non-empty review diff containing the change, and the existing review-diff cases that assert `changed config` is absent are updated to match (the plan and `.charles` stay excluded).
- [x] **R3** Patch version bump 3.4.7 -> 3.4.8 in `.claude-plugin/plugin.json` and both `version` fields in `.claude-plugin/marketplace.json` (R2 is a behaviour change).

## Scope
`.charles.toml`, `scripts/codex-run.sh`, `scripts/selftest.sh`, `.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, this plan.

## Green
`bash scripts/selftest.sh && bash scripts/doctor.sh`

## Sign-off
- [x] R1, R2, R3 met, green run passed, review clean
- Note: the installed (pre-fix) reviewer still hides `.charles.toml` for this run, so the R1 hunk is not graded by it; R1 is a two-line config change verified by `git diff` and green.
