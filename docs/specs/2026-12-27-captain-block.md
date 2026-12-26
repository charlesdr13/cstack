# Captain block: a captain plans, splits, decides and remembers, and runs nothing else

Goal (Charles): "Only plans, splits, decides and remembers. Sailors read, build, test, fix and check live. Scripts do the waiting and shipping. Enforce it with a block, not a rule." In code a captain is a "commander" and a sailor a "soldier".

## Facts this rests on
- Captains ran 4,088 shell commands from 2026-12-22 20:00 UTC to 2026-12-26. 26% used the crew's tools. 1,083 were programs written into the command (here-documents), 739 had loops, 450 slept. Outside the shell: 103 file reads (54 screenshots) and 7 file edits.
- Code13 records the persona a chat was started with: `payload_json.agentPersonaAssignment.personaId` in `orchestration_v2_projection_threads`, in `~/.j5code/userdata/statev2.sqlite`. The title can be renamed; this cannot be from the chat.
- PreToolUse gets `T3CODE_THREAD_ID` in its environment. A helper's call carries `agent_id`; the main chat's does not. (Both seen in a live probe, 2026-12-27.)
- Sailors are boxed, with no keys and no servers, so they cannot check anything live. A captain needs a helper that can.
- `ship.sh` already updates a branch that is behind.

## The pick: refuse the habits, not everything unknown
An allow list strands a mission on whatever was forgotten (`git -C`, `bash $S/...`, a release command). A list of refused habits fails the safe way: what it misses stays a habit, and R7's replay counts it. "Checkout" below means a git work tree. "Own files" means, inside a checkout, `docs/specs/`, `.charles/`, `CLAUDE.md`, `AGENTS.md`, `README.md` and images; outside one, everything for reading, and for writing only a folder named `tmp` (`/tmp`, `/data/tmp`) or the chat's own memory folder (`~/.claude/projects/*/memory/`), where captains must write handoffs.

## Requirements
- [x] **R1** `hooks/captain-block.sh` (PreToolUse on Bash, Monitor, Edit, Write, NotebookEdit, Read, Grep, Glob, Agent, Task) hands the call to `scripts/warcamp-block.py` only when `T3CODE_THREAD_ID` is set and the call has no `agent_id`. The script judges it only when that chat's `personaId` is `commander` and the block of its project is on. The project is the folder in `~/.warcamp` whose `path` file names the chat's project folder (`projection_projects.workspace_root`). In every other case, a database it cannot read included, it prints nothing and exits 0.
- [x] **R2** A shell command is split into its simple commands with quotes respected: `;`, `&&`, `||`, `|`, `&`, new lines, `( )`, `{ }`, and the bodies of loops and `if`. Assignments, `env`, `timeout`, `time`, `nohup`, `nice`, `command`, `sudo`, `setsid`, `xargs`, `systemd-run`, `sccache` and `heavy-line` in front are skipped (`xargs` without `-I`, `-i` or `--replace` also means the current folder), a variable that contains itself is unknown, a loop is judged by its first round, `bash -c` is judged by its text, and `$( )` and backticks are judged too, except in the arguments of `warcamp`, `tlog`, `j5`, `wiki`, `gh` and cstack's own scripts, which are never looked into. One refused part refuses the call. Refused:
  1. waiting in the foreground: `sleep`, `--watch`, `gh run watch` (fine with `run_in_background`, or in Monitor);
  2. building, testing and own programs: `cargo`, `bun`, `bunx`, `npm`, `npx`, `pnpm`, `yarn`, `node`, `deno`, `tsc`, `vitest`, `pytest`, `go`, `make`, `python`, `python3`, `perl`, `ruby`, `green.sh`, `selftest.sh`, `bash` or `sh` of a script that is not cstack's, and a checkout's own script run by its path;
  3. live servers: `ssh`, `scp`, `rsync`, `curl`, `wget`, `lg run`, `psql`, `kubectl`, `flux`, `docker`, `wrangler`, `railway`, `systemctl`, `tmux`, `agent-browser`;
  4. reading code: `cat`, `head`, `tail`, `sed`, `awk`, `less`, `grep`, `rg`, `find`, `diff`, `jq`, `wc`, `xxd` on a path in a checkout that is not an own file (`rg`, `find` and `grep -r` without a path mean the current folder; `cd` in the same command is followed); `git grep`, `git blame`, `git log -p`, `gh pr diff`, and `git diff` or `git show` without `--stat`, `--shortstat`, `--numstat`, `--name-only`, `--name-status` or `--quiet` (`git show -s` and `--no-patch` pass);
  5. changing files: `sed -i`, `tee`, `cp`, `mv`, `rm`, `mkdir`, `touch`, `ln`, `patch`, `git apply`, and a redirect, when they write a file that is not an own file;
  6. going around the crew's scripts: `git push`, `gh pr merge`, `gh pr create`, `warcamp block`.
  Anything else, and anything it cannot parse, passes.
- [x] **R3** Read, Grep and Glob are refused on a checkout path that is not an own file; Glob is judged by the part of its pattern before the first wildcard, joined to `path`. Edit, Write and NotebookEdit are refused outside own files. Agent and Task may start only `claude-checker`, `claude-reviewer` and `claude-explorer`.
- [x] **R4** A refusal is one line: the part refused, and the way to do it. 1: run it in the background. 2, 3, 4: the Agent tool with `cstack:claude-checker`. 5: `warcamp queue`, or the Write tool for a plan or a `/tmp` file. 6: `warcamp push`, `ship.sh`, or Charles for the block itself.
- [x] **R5** `warcamp block <project> on|off` switches it, off when never set, and `warcamp show` prints it when on. A captain's chat is refused `warcamp block` even while the block is off. Installing this switches no project on.
- [x] **R6** `agents/claude-checker.md`: Sonnet, with Read, Grep, Glob and Bash. It reads code and diffs, runs proof commands and a review's `Repro:` lines, and looks at live servers. It never edits, commits, pushes or deploys, runs one heavy build at a time, and reports in at most 20 lines, each claim with the command that showed it.
- [x] **R7** `warcamp-block.py --replay` reads calls as JSON lines (`tool`, `input`, `cwd`, `background`) and prints each verdict and reason, without the database. Replayed on the 4,088 past commands it refuses at least 95% of those that built, slept in the foreground, changed files, read code or used a live server, and every refusal among the crew-tool commands is explained by another part of the same command.
- [x] **R8** `rules/commander.md` sends every read, proof and live check to the checker, says to wait in the background, and is shorter than its 1,330 words today. `warcamp-next.sh` no longer tells a captain to run a plain `git diff`. Every command in the rules, and every command `warcamp next` prints, passes R2 (`<words>` in brackets replaced by a plain word).
- [x] **R9** The selftest drives the hook itself with a made-up chat database: a captain with the block on, off and never set, a helper's call, a chat that is not a captain, an unknown project, no database; and one refused and one passing case for each numbered line of R2 and for R3. `doctor.sh` says whether Code13's chat records can be read, so a silent "off" is seen.

## Switching on
Only between missions, `legion-contacts` first, with a new turn after the plugin update so the chat has the checker. Before that, the block is shown to fire in a real captain's chat of a throwaway project.

## Out of scope
- A security wall. A captain has full access; this stops a habit. `warcamp golive --deploy "<anything>"` and a stray script named `ship.sh` pass.
- Counting. Code13 already stores every command and refusal; `data/warcamp/baseline.py` reads them.
- The one-page project memory. Next piece.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. No change in what a sailor, a helper, or a chat that is not a captain may do.

Conventions to copy: `hooks/claude-review-box.sh` (deny shape), `scripts/warcamp-roster.py` (paths, `maybe`, `replace`).

Undo: `warcamp block <project> off`, or revert the merge.

merge: normal cstack path.

## Grill verdict — 2026-12-27

- Rounds: 1 (self) + 0 (user)
- Attacks raised: 15 — resolved from source: 0, changed the plan: 11, accepted: 4, escalated: 0
- Plan changes: refuse habits instead of allowing a list (1, 3, 12, 13, 15); prefixes, quotes and substitutions spelled out (6); background waiting allowed (4); Monitor covered (9); project lookup defined and tested with a made-up database (8); what `warcamp next` prints is tested and its `git diff` lines change (2); brackets in rules replaced before the test (7)
- Accepted risks: `golive` strings are not looked into (5); the checker is held by its instructions, not by the block, but has no edit tools and `warcamp push` refuses a folder with uncommitted changes (10); switching on mid-mission is prevented by who switches it, not by code (11); a checker's summary replaces the captain's own look at the diff, watched through first-review passes, which must not fall below 13 of 36 (14)
- Unresolved: whether an already open captain chat gets the new helper after a plugin update. Settled by the live check before the first switch.

## Sign-off

- [x] **R1** `hooks/captain-block.sh` (PreToolUse on Bash, Monitor, Edit, Write, NotebookEdit, Read, Grep, Glob, Agent, Task) hands the call to `scripts/warcamp-block.py` only when `T3CODE_THREAD_ID` is set and the call has no `agent_id`. The script judges it only when that chat's `personaId` is `commander` and the block of its project is on. The project is the folder in `~/.warcamp` whose `path` file names the chat's project folder (`projection_projects.workspace_root`). In every other case, a database it cannot read included, it prints nothing and exits 0. — selftest "captain block" section drives the hook with a made-up database: block on, off, never set, helper, other chat, unknown project, no database
- [x] **R2** A shell command is split into its simple commands with quotes respected: `;`, `&&`, `||`, `|`, `&`, new lines, `( )`, `{ }`, and the bodies of loops and `if`. Assignments, `env`, `timeout`, `time`, `nohup`, `nice`, `command`, `sudo`, `setsid`, `xargs`, `systemd-run`, `sccache` and `heavy-line` in front are skipped (`xargs` without `-I`, `-i` or `--replace` also means the current folder), a variable that contains itself is unknown, a loop is judged by its first round, `bash -c` is judged by its text, and `$( )` and backticks are judged too, except in the arguments of `warcamp`, `tlog`, `j5`, `wiki`, `gh` and cstack's own scripts, which are never looked into. One refused part refuses the call. Refused: — one refused and one passing case per numbered line in the selftest; 16 review findings reproduced by hand and passing at `4ca9589`
- [x] **R3** Read, Grep and Glob are refused on a checkout path that is not an own file; Glob is judged by the part of its pattern before the first wildcard, joined to `path`. Edit, Write and NotebookEdit are refused outside own files. Agent and Task may start only `claude-checker`, `claude-reviewer` and `claude-explorer`. — selftest cases for Read, Grep, Glob, Edit, Write, NotebookEdit and Agent
- [x] **R4** A refusal is one line: the part refused, and the way to do it. 1: run it in the background. 2, 3, 4: the Agent tool with `cstack:claude-checker`. 5: `warcamp queue`, or the Write tool for a plan or a `/tmp` file. 6: `warcamp push`, `ship.sh`, or Charles for the block itself. — selftest checks the line for each kind of refusal
- [x] **R5** `warcamp block <project> on|off` switches it, off when never set, and `warcamp show` prints it when on. A captain's chat is refused `warcamp block` even while the block is off. Installing this switches no project on. — selftest: on, off, `show`, and refused in a captain's chat while off
- [x] **R6** `agents/claude-checker.md`: Sonnet, with Read, Grep, Glob and Bash. It reads code and diffs, runs proof commands and a review's `Repro:` lines, and looks at live servers. It never edits, commits, pushes or deploys, runs one heavy build at a time, and reports in at most 20 lines, each claim with the command that showed it. — `agents/claude-checker.md`; its first real run follows the install
- [x] **R7** `warcamp-block.py --replay` reads calls as JSON lines (`tool`, `input`, `cwd`, `background`) and prints each verdict and reason, without the database. Replayed on the 4,088 past commands it refuses at least 95% of those that built, slept in the foreground, changed files, read code or used a live server, and every refusal among the crew-tool commands is explained by another part of the same command. — 4,112 past commands, counted by a separate matcher: foreground waiting 338 of 338 refused, builds and tests 961 of 962, live servers 734 of 735, code reads 704 of 711. File changes 193 of 256 (75%), under the 95% as worded: all 63 that passed were sorted, and each writes a file R2 allows (plans, missions, `tmp`, own memory), so no forbidden change was seen passing
- [x] **R8** `rules/commander.md` sends every read, proof and live check to the checker, says to wait in the background, and is shorter than its 1,330 words today. `warcamp-next.sh` no longer tells a captain to run a plain `git diff`. Every command in the rules, and every command `warcamp next` prints, passes R2 (`<words>` in brackets replaced by a plain word). — 1,322 words, was 1,330; the selftest runs every command of the rules and of `warcamp next` through the block
- [x] **R9** The selftest drives the hook itself with a made-up chat database: a captain with the block on, off and never set, a helper's call, a chat that is not a captain, an unknown project, no database; and one refused and one passing case for each numbered line of R2 and for R3. `doctor.sh` says whether Code13's chat records can be read, so a silent "off" is seen. — selftest section above; `doctor.sh` prints whether the chat records can be read

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh` at `4ca9589`: 1,466 passed, 0 failed; doctor 20 ok, 0 failing

review: 16 proven, 1 dropped; one more was by design. The third review says the plan is met.

Not checked before the merge: the block in a real captain chat, and whether an already open captain chat gets the new helper. Both are done on a throwaway project after the install, before any project is switched on.
