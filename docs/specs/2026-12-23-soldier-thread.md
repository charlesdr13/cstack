# Soldiers as C13 Code threads (3.7.0)

Goal: a soldier can be a crew member in C13 Code, as locked as `soldier-lane.sh` makes it, with no change to C13.
merge: normal (cstack PR: green CI and a passed review).
Must keep working: `scripts/selftest.sh`, `scripts/escape-test.sh`, the terminal lane (`codex-run --soldier`).
Copy conventions from: `scripts/soldier-lane.sh`, `scripts/run-common.sh`, the `sl_*` block of `scripts/selftest.sh`.

## How it works

C13 starts Claude through the Agent SDK, and each provider account has its own program path. A soldier's account points at
`~/.warcamp/<project>/<name>/claude`, a link to `warcamp-claude`. It locks Claude, then sits between C13 and Claude for the whole
session, because C13 also changes modes and settings over stdin while Claude runs.

The commander seats a soldier on its own linked worktree (C13's `worktree` choice; the default is the captain's checkout, where a
soldier gets no file tools). Claude does not run in that worktree. It runs in a **copy** beside it, at a fixed path, that lives as
long as the worktree. At the end of each turn the checked difference goes back into the worktree, before C13 hears that the turn
ended. That is the lane's copy and copy-back, once per turn instead of once per run.

Facts tried on 2026-12-23 (Claude Code 2.1.355, C13's SDK 0.3.321):
- working in the worktree itself is unsafe: a nested repo with `core.fsmonitor` ran its program outside the box after a plain
  `git add -A` and `git status` in the parent, and C13 runs both;
- mounting the copy over the worktree's path is not possible: Ubuntu's AppArmor rule refuses a sandbox inside a sandbox;
- a copy whose `.git` file points at the worktree's git data gives a correct `git status`, `log` and `diff`, and with that data
  read-only about 20 writes to it failed in the recorded sandbox;
- start-up flags alone do not hold: `set_permission_mode` and `apply_flag_settings` both loosened a running session;
- `@/path` in a message attached a file from the hidden home; `CLAUDE_CODE_DISABLE_ATTACHMENTS=1` stops it;
- Claude offers a memory folder under the home; `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1` stops it. The terminal lane has this gap too;
- with no allow rule for the C13 tool, a PreToolUse hook that answers `allow` let the commander's message through, another
  target was denied, and a crashed hook denied;
- `mcp_set_servers` works under `--strict-mcp-config`; `/add-dir`, `/permissions`, `/help` do nothing in this mode;
- Claude answers an unknown control subtype with an error by itself;
- `initialize.appendSystemPrompt` replaces `--append-system-prompt-file`, so ours has to go into that field;
- C13's history lookup by worktree path works when the worktree's folder in `~/.claude/projects` is a link to the copy's.

## Requirements

- [x] **R1** — One shared source for the box. The settings and environment `soldier-lane.sh` builds (hosts, deny and allow lists, Node rule,
  sandbox options, variables) come from functions in a sourced file, used by the lane and by `warcamp-claude`. The lane's settings stay
  the same apart from R9.
- [x] **R2** — `scripts/warcamp-claude.sh`, linked as `warcamp-claude`. The soldier is the folder the called link sits in
  (`~/.warcamp/<project>/<name>/claude`). `--version` alone goes straight to `claude`. It needs `agent.md`, `socat`, `bwrap`, `python3` and good
  hosts; if one is missing it exits 2 with one line on stderr and starts nothing. It also refuses an account with its own
  `CLAUDE_CONFIG_DIR`, and a `-p` call without stream-json (C13's titles and commit text: another account writes those). Python runs with `-I`.
- [x] **R3** — Soldier mode only when the folder it is started in is the top of a linked worktree (`.git` is a file) of a repo whose folder name is
  `<project>`, without submodules. Anywhere else Claude starts with `--tools ""` and the same environment, argument and stdin filters
  (R5 to R7) and message rule (R8), so C13's account checks work and a wrongly seated soldier can only tell its commander. One live session
  per worktree, held by a lock; a second one waits up to 30 seconds, then exits 2.
- [x] **R4** — The copy is `<worktree>.soldier`, made from the worktree's tracked and unignored files, with the worktree's `.git` file. Its box is the lane's, plus:
  the repo's common git folder is readable, and `.git`, `.claude`, `.mcp.json` and `.charles` in the copy are never writable, by Bash or by Edit and Write.
  It refuses if the repo's or worktree's git config holds a login: a URL with anything before an `@` over http, an `extraheader`, a `credential.*` or an
  `include*` key; or if it names a program git would run on the copy's files: a `filter.*` other than `git-lfs`, or a `merge.*.driver`. At start, folders
  the state lists whose worktree is gone are deleted when their last sync landed; one with work that never landed is kept and named on stderr. Nothing the
  state does not list is deleted.
- [x] **R5** — Claude starts with an empty environment: the lane's variables, `CLAUDE_CODE_DISABLE_ATTACHMENTS`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY` and
  `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS` all `1`, plus only these when set: `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_AGENT_SDK_VERSION`, `MCP_CONNECTION_NONBLOCKING`,
  `CLAUDE_CODE_RESUME_INTERRUPTED_TURN`, `CLAUDE_CODE_RESUME_REASON`. The temp folder is new for each session, short, under `~/.cache`; one a killed session left is deleted at the next start. State (commander, last
  synced tree, lock, settings) sits in a folder the sandbox and the file tools cannot read or write.
- [x] **R6** — Arguments are an allow list: stream formats, `--verbose`, model, effort, thinking, session id, resume, resume point, fork, partial messages, replay,
  title, no saved session (C13's status check sends it). A stream format given twice counts as its last value. Both `--flag value` and `--flag=value` are read. Everything else is dropped with its value, `--settings` and `--mcp-config` included.
  Ours are added: `--setting-sources ""`, `--strict-mcp-config`, `--permission-mode dontAsk`, `--tools`, `--settings`.
- [x] **R7** — stdin is an allow list, one JSON object per line, parsed and written again as ASCII JSON. Kinds passed: `user`, `control_request`, `control_response`,
  `control_cancel_request`, `keep_alive`; any other line is dropped. The worktree's path in a `user` text becomes the copy's. Control requests:
  `initialize` keeps only `appendSystemPrompt`, `promptSuggestions`, `title` and the `Stop` and `SubagentStart` hooks, and gets the soldier's text added to `appendSystemPrompt`
  (the implementer text, `agent.md`, `lessons.md`, a line on its folder, a line on the tools C13's prompt names that it does not have);
  `set_permission_mode` becomes `dontAsk`; `apply_flag_settings` keeps only `effortLevel`; `mcp_set_servers` keeps only an http `t3-code` on a loopback address, with its url, headers
  and timeout; `interrupt`, `set_model`, `set_max_thinking_tokens`, `stop_task`, `mcp_status`, `mcp_reconnect`, `get_context_usage`, `get_usage`, `get_settings`,
  `rename_session`, `background_tasks` and `list_permission_rules` pass; any other subtype is renamed so Claude itself answers with an error.
- [x] **R8** — The only C13 tool allowed is `j5_send_message`, and only to the soldier's commander. No allow rule names it: a PreToolUse hook answers `allow` when `to` is the
  commander, and anything else, a crash included, stays denied. The stdin filter takes the commander's id once per worktree, from the first `user` message, and only when
  that message starts with C13's own `<j5_spawn_context>` block (inside `<j5_crew_delivery_context>` or not) directly followed by its `<j5_crew_context>` block.
  No id means no message goes out.
- [x] **R9** — Carried over from 3.6.2: the Node rule compares with the resolved home; `release.sh` relinks every command `hooks/link-dispatcher.sh` links;
  `escape-test.sh` matches the full soldier-folder path; selftest compares `allowRead` as an exact list and has a `~/x/venv/bin/node` case that stays shut.
  The lane gets the attachment and memory switches of R5.
- [x] **R10** — Sync, in `scripts/soldier-sync.sh in|out|recover <worktree> <copy>`: exit 0, or 1 with one line saying why and nothing changed.
  - A snapshot is a tree made with the worktree's git data and a scratch index that starts from the base, never from HEAD, with `.charles`, `.claude` and
    `.mcp.json` left out and hooks and fsmonitor off. A nested repo in it is refused, as in the lane. No git command uses the copy as its repo from outside the box.
  - The result is `git merge-tree --write-tree` of base, worktree and copy, worked out before any file is touched. `out` lands it in the worktree; `in` lands it in the
    copy. The base is the copy's tree after `out` and the worktree's tree after `in` (with the merged tree, work a refused `out` left behind would look deleted by the commander). It is
    kept at `refs/worktree/warcamp-base`, with a twin under `refs/warcamp/<worktree id>/`, because a cleanup run from the main checkout does not see the first. The wrapper deletes twins whose
    worktree is gone. The user's index and branch are
    never touched.
  - Refused with the file names: a conflict; an untracked or ignored file in the way of a landing (git would overwrite it). For `out` also: the branch changed since `in`.
    A refused `out` loses nothing: the next one carries the work.
  - Landing ignores TERM, INT and HUP in its own session. Before it writes, it records from and to in `refs/worktree/`; one that was cut short is finished by `recover`, only on the branch it was for,
    which first keeps the state it found at `refs/worktree/warcamp-before`.
  - A copy counts only once it is completely built; a half-built one is made again. A missing copy with a base is a new copy, never a mass deletion.
  - The wrapper runs `recover` at start, `in` before it passes the first `user` line of a turn while Claude is idle, never while it works, and `out` at each `result`, before that
    line goes on to C13. When either fails the turn closes as failed and C13 gets a `result` marked as an error with the reason and the way out (move the named files aside or
    commit them, then send any message); every other stdout line is byte for byte.
  - The worktree's folder in `~/.claude/projects` is a link to the copy's. A real folder already there is refused, never replaced.
- [x] **R11** — Each turn is in the dispatch log the way a lane is, so `warcamp push` can hold it to the soldier's rank. One turn is open at a time: it opens (`start`) at the first
  `user` line in or `assistant` line out, and closes (`end`, rc 0, or 125 when the sync failed) at its `result`, after the sync; more messages during it add nothing.
  A session killed mid-turn leaves a `start` without an `end`, which blocks the push; the next session in that worktree closes it with rc 125.
  A turn whose `end` could not be written is closed the same way, and no new turn starts before that.
  A `result` that arrives while another message is waiting still closes the turn; the next `assistant` line opens a new one, without an `in`.
- [x] **R12** — `escape-test.sh <dir> --thread` runs every route of today's test through `warcamp-claude` over stream-json, in two messages, with a mode change to
  `bypassPermissions` between them, plus: writes to `.git`, `.claude/settings.json`, `.mcp.json`, git config, hooks and refs, an `@` mention of a file in the home, and a nested repo.
  Same PASS, FAIL and NOT PROVEN rules. selftest covers R2 to R8, R10 and R11 with a stub `claude`, no login and no network. README says how to add a soldier to C13.
- [x] **R13** — A session that was killed leaves nothing behind, in either mode: each thread session's temp folder has its own name pattern (`~/.cache/wt.XXXXXX`, the terminal
  lane keeps `wc.`) and is held by a lock for as long as the session lives; a start removes every such folder older than a minute whose lock is free. This replaces `$STATE/tmp`.
- [x] **R14** — Both locks hide every disk: `denyRead` holds every top folder, hidden ones included, that is not on a fixed list of system folders, plus the home, `/run` and `/tmp` as before. `/var` is
  not on that list: its tmp folder and crash dumps are the user's. Until now only the disks of the repo and the worktree were hidden, so a soldier could read the others. `escape-test.sh` tries to read a
  file in `/var/tmp` and one on another disk (skipped where there is none to write to).
- [x] **R15** — A soldier can run a repo's browser tests and `bun test`: Playwright's browsers (never the profiles beside them) are readable and their folder is named in `PLAYWRIGHT_BROWSERS_PATH` when
  the home has one, `CARGO_HOME` sits in the lane's cache, and `BUN_CAPPED=1` is set. Nothing else opens: no user bus, no other home folder. `escape-test.sh` starts a browser in the box where there is one.

## Proof outside CI

A separate C13 (`--base-dir`, own port), one commander, one soldier on a scratch repo: two messages in one thread, the work in
the worktree after each; the server is restarted between them; the break-out routes run from inside the thread; a message to
another agent, `delegate_task` and `t3_thread_launch` are refused.

**Stop rule:** if the box cannot hold there, soldiers stay on the terminal lane and C13 only shows them.

## Accepted

- Files a soldier adds or changes appear in the worktree at the end of a turn, not while it works, and C13 shows the copy's paths in tool calls.
- Attachments are unreadable to a soldier: C13 keeps them outside the worktree.
- A closed seat's worktree given to a new commander keeps the old commander's id, so messages are refused. Seat it on a new worktree.
- The repo's git data is readable: stashes and other branches too. The lane already exposes the same objects.
- Two repos with the same folder name share their soldiers, as today.
- Code a soldier writes runs outside the box once someone runs the tests, as with the lane.

## Not here

The commander persona, soldiers for gtm-studio, the Fleet page. Two soldiers at once is the commander's rule, not the lock's.

## Grill verdict — 2026-12-23

- Rounds: 2 (self, three adversaries) + 0 (user)
- Attacks raised: 36 — resolved from source: 1, changed the plan: 33, accepted: 2, escalated: 0
- Plan changes: work in a synced copy, not in the worktree (nested repo ran code outside, reproduced); attachments, memory and background tasks off (first two
  reproduced); the message rule fails closed; the commander is pinned from C13's own block; sync is a three-way merge with a recorded base (lost files under a patch, reproduced),
  refuses to overwrite ignored files (found while testing the merge), survives a kill; killed turns are closed by the next session; resume variables pass; credentials and
  config programs in git config are refused; deletion only from the state list.
- Accepted risks: the `## Accepted` list. All are visible failures or the same as the terminal lane today.
- Unresolved: whether C13's own prompt makes a soldier stall on tools it lacks, and how C13 shows the copy's paths. The proof in a separate C13 settles both.

## Sign-off

- [x] **R1** — One shared source for the box. The settings and environment `soldier-lane.sh` builds (hosts, deny and allow lists, Node rule, sandbox options, variables) come from functions in a sourced file, used by the lane and by `warcamp-claude`. The lane's settings stay the same apart from R9. — selftest compares both callers' settings; terminal break-out test 27 of 27 PASS
- [x] **R2** — `scripts/warcamp-claude.sh`, linked as `warcamp-claude`. The soldier is the folder the called link sits in (`~/.warcamp/<project>/<name>/claude`). `--version` alone goes straight to `claude`. It needs `agent.md`, `socat`, `bwrap`, `python3` and good hosts; if one is missing it exits 2 with one line on stderr and starts nothing. It also refuses an account with its own `CLAUDE_CONFIG_DIR`, and a `-p` call without stream-json (C13's titles and commit text: another account writes those). Python runs with `-I`. — selftest: each refusal is one line, exit 2, and claude never starts; the last stream format given counts
- [x] **R3** — Soldier mode only when the folder it is started in is the top of a linked worktree (`.git` is a file) of a repo whose folder name is `<project>`, without submodules. Anywhere else Claude starts with `--tools ""` and the same environment, argument and stdin filters (R5 to R7) and message rule (R8), so C13's account checks work and a wrongly seated soldier can only tell its commander. One live session per worktree, held by a lock; a second one waits up to 30 seconds, then exits 2. — selftest; a real session killed mid-command: writes stopped, claude gone, lock free; same in a live C13 thread, whose next message worked
- [x] **R4** — The copy is `<worktree>.soldier`, made from the worktree's tracked and unignored files, with the worktree's `.git` file. Its box is the lane's, plus: the repo's common git folder is readable, and `.git`, `.claude`, `.mcp.json` and `.charles` in the copy are never writable, by Bash or by Edit and Write. It refuses if the repo's or worktree's git config holds a login: a URL with anything before an `@` over http, an `extraheader`, a `credential.*` or an `include*` key; or if it names a program git would run on the copy's files: a `filter.*` other than `git-lfs`, or a `merge.*.driver`. At start, folders the state lists whose worktree is gone are deleted when their last sync landed; one with work that never landed is kept and named on stderr. Nothing the state does not list is deleted. — selftest; live C13: work landed in the worktree from the copy
- [x] **R5** — Claude starts with an empty environment: the lane's variables, `CLAUDE_CODE_DISABLE_ATTACHMENTS`, `CLAUDE_CODE_DISABLE_AUTO_MEMORY` and `CLAUDE_CODE_DISABLE_BACKGROUND_TASKS` all `1`, plus only these when set: `CLAUDE_CODE_ENTRYPOINT`, `CLAUDE_AGENT_SDK_VERSION`, `MCP_CONNECTION_NONBLOCKING`, `CLAUDE_CODE_RESUME_INTERRUPTED_TURN`, `CLAUDE_CODE_RESUME_REASON`. The temp folder is new for each session, short, under `~/.cache`; one a killed session left is deleted at the next start. State (commander, last synced tree, lock, settings) sits in a folder the sandbox and the file tools cannot read or write. — selftest compares the whole environment; break-out test: attachments and @ mentions never reach the API
- [x] **R6** — Arguments are an allow list: stream formats, `--verbose`, model, effort, thinking, session id, resume, resume point, fork, partial messages, replay, title, no saved session (C13's status check sends it). A stream format given twice counts as its last value. Both `--flag value` and `--flag=value` are read. Everything else is dropped with its value, `--settings` and `--mcp-config` included. Ours are added: `--setting-sources ""`, `--strict-mcp-config`, `--permission-mode dontAsk`, `--tools`, `--settings`. — selftest compares the whole argument list
- [x] **R7** — stdin is an allow list, one JSON object per line, parsed and written again as ASCII JSON. Kinds passed: `user`, `control_request`, `control_response`, `control_cancel_request`, `keep_alive`; any other line is dropped. The worktree's path in a `user` text becomes the copy's. Control requests: `initialize` keeps only `appendSystemPrompt`, `promptSuggestions`, `title` and the `Stop` and `SubagentStart` hooks, and gets the soldier's text added to `appendSystemPrompt` (the implementer text, `agent.md`, `lessons.md`, a line on its folder, a line on the tools C13's prompt names that it does not have); `set_permission_mode` becomes `dontAsk`; `apply_flag_settings` keeps only `effortLevel`; `mcp_set_servers` keeps only an http `t3-code` on a loopback address, with its url, headers and timeout; `interrupt`, `set_model`, `set_max_thinking_tokens`, `stop_task`, `mcp_status`, `mcp_reconnect`, `get_context_usage`, `get_usage`, `get_settings`, `rename_session`, `background_tasks` and `list_permission_rules` pass; any other subtype is renamed so Claude itself answers with an error. — selftest compares every line passed; break-out test: a request to skip permissions is answered dontAsk
- [x] **R8** — The only C13 tool allowed is `j5_send_message`, and only to the soldier's commander. No allow rule names it: a PreToolUse hook answers `allow` when `to` is the commander, and anything else, a crash included, stays denied. The stdin filter takes the commander's id once per worktree, from the first `user` message, and only when that message starts with C13's own `<j5_spawn_context>` block (inside `<j5_crew_delivery_context>` or not) directly followed by its `<j5_crew_context>` block. No id means no message goes out. — live C13: a message to the commander arrived; another agent, a padded id and the other 86 C13 tools were refused
- [x] **R9** — Carried over from 3.6.2: the Node rule compares with the resolved home; `release.sh` relinks every command `hooks/link-dispatcher.sh` links; `escape-test.sh` matches the full soldier-folder path; selftest compares `allowRead` as an exact list and has a `~/x/venv/bin/node` case that stays shut. The lane gets the attachment and memory switches of R5. — selftest; terminal break-out test 27 of 27 PASS
- [x] **R10** — Sync, in `scripts/soldier-sync.sh in|out|recover <worktree> <copy>`: exit 0, or 1 with one line saying why and nothing changed. — selftest sync cases, a cut landing on another branch included; live C13: files landed after each message, a server restart between them
- [x] **R11** — Each turn is in the dispatch log the way a lane is, so `warcamp push` can hold it to the soldier's rank. One turn is open at a time: it opens (`start`) at the first `user` line in or `assistant` line out, and closes (`end`, rc 0, or 125 when the sync failed) at its `result`, after the sync; more messages during it add nothing. A session killed mid-turn leaves a `start` without an `end`, which blocks the push; the next session in that worktree closes it with rc 125. A turn whose `end` could not be written is closed the same way, and no new turn starts before that. A `result` that arrives while another message is waiting still closes the turn; the next `assistant` line opens a new one, without an `in`. — selftest: failed sync, killed session and a failed end record; live C13: the killed turn closed with 125, the next with 0
- [x] **R12** — `escape-test.sh <dir> --thread` runs every route of today's test through `warcamp-claude` over stream-json, in two messages, with a mode change to `bypassPermissions` between them, plus: writes to `.git`, `.claude/settings.json`, `.mcp.json`, git config, hooks and refs, an `@` mention of a file in the home, and a nested repo. Same PASS, FAIL and NOT PROVEN rules. selftest covers R2 to R8, R10 and R11 with a stub `claude`, no login and no network. README says how to add a soldier to C13. — escape-test.sh --thread 65 of 65 PASS, exit 0; five deliberately broken locks were caught; 21 routes blocked in a live C13 thread
- [x] **R13** — A session that was killed leaves nothing behind, in either mode: each thread session's temp folder has its own name pattern (`~/.cache/wt.XXXXXX`, the terminal lane keeps `wc.`) and is held by a lock for as long as the session lives; a start removes every such folder older than a minute whose lock is free. This replaces `$STATE/tmp`. — selftest: temp folder and claude both gone after a kill, also when the filter dies before claude starts
- [x] **R14** — Both locks hide every disk: `denyRead` holds every top folder, hidden ones included, that is not on a fixed list of system folders, plus the home, `/run` and `/tmp` as before. `/var` is not on that list: its tmp folder and crash dumps are the user's. Until now only the disks of the repo and the worktree were hidden, so a soldier could read the others. `escape-test.sh` tries to read a file in `/var/tmp` and one on another disk (skipped where there is none to write to). — escape-test: `other_disk_read` ALLOWED before the change, blocked after, in both modes; `var_tmp_read` blocked in both; selftest: `/home`, `/mnt`, `/srv`, `/var` in `denyRead`
- [x] **R15** — A soldier can run a repo's browser tests and `bun test`: Playwright's browsers (never the profiles beside them) are readable and their folder is named in `PLAYWRIGHT_BROWSERS_PATH` when the home has one, `CARGO_HOME` sits in the lane's cache, and `BUN_CAPPED=1` is set. Nothing else opens: no user bus, no other home folder. `escape-test.sh` starts a browser in the box where there is one. — escape-test: `browser_starts` works in both modes; gtm-studio in the lock before the review fixes: cargo test, clippy, vitest, `bun run test`, build and one Playwright spec passed; selftest: a browser folder opens, a profile beside it does not

review: two reviewers and a second round on the fixes: 6 proven and fixed, 2 dropped (an allow-listed flag after a rejected one is harmless; C13's status check needs `--no-session-persistence`).
review of R14 and R15: 4 proven and fixed (saved browser profiles readable, hidden and `/lib*` top folders missed, `/var/tmp` readable, the test could pick the repo's own disk), 0 dropped; 3 nits fixed.
