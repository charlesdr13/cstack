# Soldiers can install packages; no-config repos carry on; a dash can't skip the merge hold (3.6.2)

Charles 2026-12-22: "go" to these three fixes and the release.

## Causes, confirmed

1. A soldier works in a fresh clone, so ignored folders (`.venv`, `node_modules`) aren't there, and it
   can't install them: PyPI isn't an allowed host, and uv, pip and npm keep their cache in the hidden
   home folder. Seen in the Gas City test, and again 2026-12-22 on a small uv repo: the lane reported
   it could not run pytest. With PyPI allowed and a cache it can write, the same job ran pytest, 2 passed.
   Sharing the owner's `.venv` instead is wrong: an editable install in it points at the
   owner's folder, so the tests would import the old code.
2. `commands/feature.md` (and `polish`, `debug`, `fast-flow`, `ui`) say to stop when `.charles.toml` is
   missing. The skill says to run `init-repo.sh`, say so in one line, and carry on.
3. `ship.sh` runs `grep -qiE "$extra"`. A `risky_paths` list whose text starts with a dash is read as
   options, grep fails, and `! grep` counts that as "no match", so a `.charles.toml` edit that only
   changes a timeout is let through although the owner listed it.

## Requirements

- [ ] **R1** In `scripts/soldier-lane.sh`, default `hosts` also has `pypi.org` and `files.pythonhosted.org`, and default `read-paths` also has `.local/share/uv`. A machine's own list file still replaces the default whole.
- [ ] **R2** The lane makes a cache folder `<clone>.cache` beside the clone, readable and writable inside the sandbox (`sandbox.filesystem.allowWrite`), and starts claude with `XDG_CACHE_HOME` set to it and `npm_config_cache` to its `npm` subfolder. It is always deleted when the lane ends, whatever the exit code. No other variable is added to the empty environment, and nothing else becomes writable or readable.
- [ ] **R3** The soldier's system prompt says, between the implementer body and `agent.md`: its folder is a fresh clone with no installed packages, install them there first with the repo's own tool, and ignored files are not copied back.
- [ ] **R4** `commands/feature.md`, `polish.md`, `debug.md`, `fast-flow.md` and `ui.md` no longer stop or offer `/cstack:init` when `.charles.toml` is missing: they run `"$SCRIPTS/init-repo.sh" "$(pwd)"`, say so in one line and carry on, asking for the green command only if it came out empty. `debug.md`'s short path keeps its own rule (no config: use the full loop).
- [ ] **R5** In `scripts/ship.sh`, a `risky_paths` entry that starts with a dash and matches `.charles.toml` holds the merge, also for a timeout-only edit.
- [ ] **R6** `scripts/selftest.sh` covers R1, R2 (env names, settings, cache gone after a good and a failed slice), R3, R4 (no command file tells the reader to stop without a config) and R5 (fails on the old `ship.sh`). `scripts/escape-test.sh` gets a route that must work: installing a small PyPI package into a venv in the clone, skipped when `uv` is not on PATH. `docs/specs/2026-12-18-warcamp-gate.md` R3 and R4 and the README's soldier section match the new defaults. Version 3.6.2 in `.claude-plugin/plugin.json` and `marketplace.json`.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`. Follow the style of the code around each edit.

Grill waived: small, each cause shown by a run; the sandbox change is checked by the escape test.
Out of scope: Go, Ruby and private package registries; cargo downloads.
