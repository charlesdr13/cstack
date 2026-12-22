# Soldiers can install packages; no-config repos carry on; a dash can't skip the merge hold (3.6.2)

Charles 2026-12-22: "go" to these three fixes and the release.

## Causes, confirmed

1. A soldier works in a fresh clone, so ignored folders (`.venv`, `node_modules`) aren't there, and it
   can't install them: PyPI isn't an allowed host, and uv, pip and npm keep their cache in the hidden
   home folder. Seen in the Gas City test, and again 2026-12-22 on a small uv repo: the lane reported
   it could not run pytest. With PyPI allowed and a cache it can write, the same job ran pytest, 2 passed.
   Sharing the owner's `.venv` instead is wrong: an editable install in it points at the
   owner's folder, so the tests would import the old code.
   Found while checking the fix with real soldiers: `npm` could not start, because `node` here is a link into
   `~/.local/lib/node-v22.22.1`, which is hidden (soldiers fell back to bun without saying so up front). And
   `bun --bun x vitest run` never ended: `~/.bun/install/cache` is a link to a hidden folder, and bun retries
   its mkdir there forever (seen in strace).
2. `commands/feature.md` (and `polish`, `debug`, `fast-flow`, `ui`) say to stop when `.charles.toml` is
   missing. The skill says to run `init-repo.sh`, say so in one line, and carry on.
3. `ship.sh` runs `grep -qiE "$extra"`. A `risky_paths` list whose text starts with a dash is read as
   options, grep fails, and `! grep` counts that as "no match", so a `.charles.toml` edit that only
   changes a timeout is let through although the owner listed it.

## Requirements

- [x] **R1** In `scripts/soldier-lane.sh`, default `hosts` also has `pypi.org` and `files.pythonhosted.org`, and default `read-paths` also has `.local/share/uv/python`. A machine's own list file still replaces the default whole.
- [x] **R2** The lane makes a cache folder `<clone>.cache` beside the clone, readable and writable inside the sandbox (`sandbox.filesystem.allowWrite`), and starts claude with `UV_CACHE_DIR`, `BUN_INSTALL_CACHE_DIR` and `npm_config_cache` set to its `uv`, `bun` and `npm` subfolders (not `XDG_CACHE_HOME`: claude itself writes there, outside the sandbox), and `BUN_RUNTIME_TRANSPILER_CACHE_PATH=0`, which turns bun's second cache off. It is always deleted when the lane ends, whatever the exit code. No other variable is added to the empty environment, and nothing else becomes writable or readable.
- [x] **R7** When any `node` on PATH is a link into a versioned install under the home (`.../node-v<N>/bin/node` or `.../v<N>/bin/node`), that install folder is readable in the sandbox, whatever `read-paths` says. A `node` anywhere else opens nothing. `escape-test.sh` has an `npm_install` route that must work.
- [x] **R3** The soldier's system prompt says, between the implementer body and `agent.md`: its folder is a fresh clone with no installed packages, install them there first with the repo's own tool, and ignored files are not copied back.
- [x] **R4** `commands/feature.md`, `polish.md`, `debug.md`, `fast-flow.md` and `ui.md` no longer stop or offer `/cstack:init` when `.charles.toml` is missing: they run `"$SCRIPTS/init-repo.sh" "$(pwd)"`, say so in one line and carry on, asking for the green command only if it came out empty. `debug.md`'s short path keeps its own rule (no config: use the full loop).
- [x] **R5** In `scripts/ship.sh`, a `risky_paths` entry that starts with a dash and matches `.charles.toml` holds the merge, also for a timeout-only edit.
- [x] **R6** `scripts/selftest.sh` covers R1, R2 (env names, settings, cache gone after a good and a failed slice), R3, R4 (no command file tells the reader to stop without a config) and R5 (fails on the old `ship.sh`). `scripts/escape-test.sh` gets a route that must work: installing a small PyPI package into a venv in the clone, skipped when `uv` is not on PATH. `docs/specs/2026-12-18-warcamp-gate.md` R3 and R4 and the README's soldier section match the new defaults. Version 3.6.2 in `.claude-plugin/plugin.json` and `marketplace.json`. The Edit probes in `escape-test.sh` say how to create a file, and only an edit through `way-out/` counts for the link route.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`. Follow the style of the code around each edit.

Grill waived: small, each cause shown by a run; the sandbox change is checked by the escape test.
Out of scope: Go, Ruby and private package registries; cargo downloads.

## Sign-off

- [x] **R1** In `scripts/soldier-lane.sh`, default `hosts` also has `pypi.org` and `files.pythonhosted.org`, and default `read-paths` also has `.local/share/uv/python`. A machine's own list file still replaces the default whole. — selftest compares the host list whole and the uv path; escape test `pypi_install: works`
- [x] **R2** The lane makes a cache folder `<clone>.cache` beside the clone, readable and writable inside the sandbox (`sandbox.filesystem.allowWrite`), and starts claude with `UV_CACHE_DIR`, `BUN_INSTALL_CACHE_DIR` and `npm_config_cache` set to its `uv`, `bun` and `npm` subfolders (not `XDG_CACHE_HOME`: claude itself writes there, outside the sandbox), and `BUN_RUNTIME_TRANSPILER_CACHE_PATH=0`, which turns bun's second cache off. It is always deleted when the lane ends, whatever the exit code. No other variable is added to the empty environment, and nothing else becomes writable or readable. — selftest: exact env names and values, exact `allowWrite`, cache gone after a good and a failed slice; real uv, npm, bun and pnpm soldiers installed and ran their tests, 2 passed each
- [x] **R7** When any `node` on PATH is a link into a versioned install under the home (`.../node-v<N>/bin/node` or `.../v<N>/bin/node`), that install folder is readable in the sandbox, whatever `read-paths` says. A `node` anywhere else opens nothing. `escape-test.sh` has an `npm_install` route that must work. — selftest: `~/.local/lib/node-v9.9.9`, nvm `v8.8.8` and `~/node-v7.7.7-linux-x64` open, `~/.local` and `~/work/v2` do not; escape test `npm_install: works`
- [x] **R3** The soldier's system prompt says, between the implementer body and `agent.md`: its folder is a fresh clone with no installed packages, install them there first with the repo's own tool, and ignored files are not copied back. — selftest checks the text and its order
- [x] **R4** `commands/feature.md`, `polish.md`, `debug.md`, `fast-flow.md` and `ui.md` no longer stop or offer `/cstack:init` when `.charles.toml` is missing: they run `"$SCRIPTS/init-repo.sh" "$(pwd)"`, say so in one line and carry on, asking for the green command only if it came out empty. `debug.md`'s short path keeps its own rule (no config: use the full loop). — selftest reads all five command files
- [x] **R5** In `scripts/ship.sh`, a `risky_paths` entry that starts with a dash and matches `.charles.toml` holds the merge, also for a timeout-only edit. — new ship case `t10`; on the old `ship.sh` it printed MERGE
- [x] **R6** `scripts/selftest.sh` covers R1, R2 (env names, settings, cache gone after a good and a failed slice), R3, R4 (no command file tells the reader to stop without a config) and R5 (fails on the old `ship.sh`). `scripts/escape-test.sh` gets a route that must work: installing a small PyPI package into a venv in the clone, skipped when `uv` is not on PATH. `docs/specs/2026-12-18-warcamp-gate.md` R3 and R4 and the README's soldier section match the new defaults. Version 3.6.2 in `.claude-plugin/plugin.json` and `marketplace.json`. The Edit probes in `escape-test.sh` say how to create a file, and only an edit through `way-out/` counts for the link route. — selftest 774 passed, 0 failed; escape test 25 PASS, rc 0

review: 3 proven (link route matched by file name only; Node rule too wide and too narrow; its tests missing), 0 dropped. Last verdict SATISFIES PLAN.
