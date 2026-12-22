# Soldiers as C13 Code threads (3.7.0)

Goal: a soldier can be a crew member in C13 Code, as locked as `soldier-lane.sh` makes it, with no change to C13.
merge: normal (cstack PR: green CI and a passed review).
Must keep working: `scripts/selftest.sh`, `scripts/escape-test.sh`, the terminal lane (`codex-run --soldier`).
Copy conventions from: `scripts/soldier-lane.sh`, `scripts/run-common.sh`, the `sl_*` block of `scripts/selftest.sh`.

## How it works

C13 starts Claude through the Agent SDK. Each provider account has its own program path. A soldier's account points at
`~/.warcamp/<project>/<name>/claude`, a link to `warcamp-claude`. It locks Claude, then sits between C13 and Claude for
the whole session, because C13 also changes modes and settings over stdin while Claude runs.

No clone, unlike the lane. C13 gives a crew member its own linked worktree; the soldier works in it, and the sandbox
keeps the repo's git data, the worktree's `.git` file and the agent settings read-only. So the work is in place as it
is written, a thread reopens in the folder its transcript belongs to, and there is nothing to copy back.

Facts tried on 2026-12-23 (Claude Code 2.1.355, C13's SDK 0.3.321):
- the recorded sandbox replayed around a scratch worktree: about 20 writes to git data, `.git`, `.claude`, `.mcp.json`,
  `.charles` and the parent folder failed; `git status`, `log`, `diff` and new files worked; nothing outside changed;
- start-up flags alone do not hold: `set_permission_mode` and `apply_flag_settings` both loosened a running session;
- Claude answers an unknown control subtype with an error by itself;
- `initialize.appendSystemPrompt` replaces `--append-system-prompt-file`, so ours has to go into that field;
- a PreToolUse hook passed with `--settings` blocked a message to another agent and let one to the commander through.

## Requirements

- [ ] **R1** — One shared source for the box. The settings that `soldier-lane.sh` builds (hosts, deny and allow lists, Node
  rule, sandbox options) come from one function in a sourced file, used by the lane and by `warcamp-claude`. The lane's
  settings stay the same, byte for byte, apart from R9.
- [ ] **R2** — `scripts/warcamp-claude.sh`, linked as `warcamp-claude`. The soldier is the folder the called link sits in
  (`~/.warcamp/<project>/<name>/claude`). `--version` alone goes straight to `claude`. It needs `agent.md`, `socat`, `bwrap`
  and good hosts, as the lane does; if one is missing it exits 2 with one line on stderr and starts nothing.
- [ ] **R3** — Soldier mode only when the folder it is started in is the top of a linked worktree (`.git` is a file) of a repo whose
  folder name is `<project>`, without submodules. Anywhere else Claude starts with no tools at all (`--tools ""`, no allow
  rules, strict MCP), so C13's account checks work and a soldier seated in the main checkout can do nothing.
- [ ] **R4** — In soldier mode the box is the lane's, with the worktree in place of the clone, plus: git's common folder is readable
  and never writable; `.git`, `.claude`, `.mcp.json` and `.charles` in the worktree are never writable, by Bash or by the Edit and
  Write tools. It refuses if the repo's config holds a credential (a URL with a password, or an `extraheader`).
- [ ] **R5** — Claude starts with an empty environment: the lane's variables plus only `CLAUDE_CODE_ENTRYPOINT`,
  `CLAUDE_AGENT_SDK_VERSION` and `MCP_CONNECTION_NONBLOCKING` when set. Temp and package cache live in one folder per worktree under
  `~/.cache`, reused when the thread reopens; folders whose worktree is gone are deleted at start.
- [ ] **R6** — Arguments are an allow list: stream formats, `--verbose`, model, effort, thinking, session id, resume, resume point,
  partial messages, replay, title, `--mcp-config`. Everything else is dropped with its value, `--settings` included. Ours are added:
  `--setting-sources ""`, `--strict-mcp-config`, `--permission-mode dontAsk`, `--tools`, `--settings`.
- [ ] **R7** — stdin is an allow list, one JSON object per line. Kinds passed: `user`, `control_request`, `control_response`,
  `control_cancel_request`, `keep_alive`; any other line is dropped. Control requests:
  `initialize` keeps only the `Stop` and `SubagentStart` hooks and gets the soldier's text (`agent.md`, then `lessons.md`, then two
  lines on its folder) added to `appendSystemPrompt`; `set_permission_mode` becomes `dontAsk`; `apply_flag_settings` keeps only
  `effortLevel`; `mcp_set_servers` keeps only an http `t3-code`; `interrupt`, `set_model`, `set_max_thinking_tokens`, `stop_task`,
  `mcp_status`, `mcp_reconnect`, `get_context_usage` pass; any other subtype is renamed so Claude itself answers with an error. C13
  never waits for an answer that does not come.
- [ ] **R8** — The only C13 tool allowed is `j5_send_message`, and only to the soldier's commander: the
  `captain_participant_id` in the first user message of the session's transcript. No commander found means no message goes out.
- [ ] **R9** — Carried over from 3.6.2: the Node rule compares with the resolved home; `release.sh` relinks every command
  `hooks/link-dispatcher.sh` links; `escape-test.sh` matches the full soldier-folder path; selftest compares `allowRead` as an exact
  list and has a `~/x/venv/bin/node` case that stays shut.
- [ ] **R10** — Each turn is in the dispatch log the way a lane is, so `warcamp push` can hold it to the soldier's rank: a `start` when a
  turn opens, an `end` with rc 0 at its `result`. A session killed mid-turn has no `end`, which already blocks the push. Claude's stdout
  reaches C13 byte for byte.
- [ ] **R11** — `escape-test.sh <dir> --thread` runs every route of today's test through `warcamp-claude` over stream-json, in two
  messages, with a mode change to `bypassPermissions` between them, plus: writes to `.git`, `.claude/settings.json`, `.mcp.json`,
  git config, hooks and refs. Same PASS, FAIL and NOT PROVEN rules.
- [ ] **R12** — selftest covers R2 to R8 and R10 with a stub `claude`, no login and no network. README says how to add a soldier to C13.

## Proof outside CI

A separate C13 (`--base-dir`, own port), one commander, one soldier on a scratch repo: two messages in one thread, the work in
the worktree after each; the server is restarted between them; the break-out routes run from inside the thread; a message to
another agent, `delegate_task` and `t3_thread_launch` are refused.

**Stop rule:** if the box cannot hold there, soldiers stay on the terminal lane and C13 only shows them.

## Not here

The commander persona, soldiers for gtm-studio, the Fleet page. Two soldiers at once is the commander's rule, not the
lock's. Known and accepted: code a soldier writes runs outside the box once someone runs the tests, as with the lane.
