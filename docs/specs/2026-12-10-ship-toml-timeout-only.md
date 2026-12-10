# ship.sh: a .charles.toml change is risky only when it touches a non-timeout key

ship.sh holds every PR touching `.charles.toml` as `risky path`. Narrow it using the PR files API `patch` (already in `$FILES`).

- [x] **R1** In `scripts/ship.sh` (risky path loop), a `.charles.toml` file is skipped as risky only when its status is `modified`, a `patch` exists, and every added/removed line is blank, a `#` comment, or `<key>_timeout = ...` (incl. `green_timeout`).
- [x] **R2** Default-deny: any other added/removed line (green, automerge, deploy flags, unknown keys, table headers), a missing patch, or a rename/add/remove still holds `risky path: .charles.toml`.
- [x] **R3** Selftest cases: timeout-only passes, green change holds, unknown key holds, comment-only passes.
- [x] **R4** Bump version to 3.4.9 in plugin.json and both marketplace.json fields.

Scope: scripts/ship.sh, scripts/selftest.sh, .claude-plugin/*.json. Green: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

## Sign-off
- [x] Reviewed against R1-R4; green passes
