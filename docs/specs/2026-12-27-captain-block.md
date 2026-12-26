# Captain block: a captain plans, splits, decides and remembers, and runs nothing else

Goal (Charles): "Only plans, splits, decides and remembers. Sailors read, build, test, fix and check live. Scripts do the waiting and shipping. Enforce it with a block, not a rule." In code a captain is a "commander" and a sailor a "soldier".

## Facts this rests on
- Captains ran 4,088 shell commands from 2026-12-22 20:00 UTC to 2026-12-26. 26% used the crew's tools. 1,083 were programs written into the command (here-documents), 739 had loops, 450 slept. Outside the shell: 103 file reads (54 screenshots) and 7 file edits.
- Code13 records the persona a chat was started with: `payload_json.agentPersonaAssignment.personaId` in `orchestration_v2_projection_threads`, in `~/.j5code/userdata/statev2.sqlite`. The title can be renamed; this cannot be from the chat.
- PreToolUse gets `T3CODE_THREAD_ID` in its environment. A helper's call carries `agent_id`; the main chat's does not. (Both seen in a live probe, 2026-12-27.)
- Sailors are boxed, with no keys and no servers, so they cannot check anything live. A captain needs a helper that can.
- `ship.sh` already updates a branch that is behind.

## Requirements
- [ ] **R1** `hooks/captain-block.sh` (PreToolUse on Bash, Edit, Write, NotebookEdit, Read, Grep, Glob, Agent, Task) hands the call to `scripts/warcamp-block.py` only when `T3CODE_THREAD_ID` is set and the call has no `agent_id`. The script judges it only when that chat's `personaId` is `commander` and its project's block is on. In every other case, a database it cannot read included, it prints nothing and exits 0.
- [ ] **R2** Bash is an allow list. The command is split at `;`, `&&`, `||`, `|`, `&` and new lines, `$( )` is judged the same way, and every part must pass. Allowed: `warcamp` (not `block`, `rank`, `recruit`), `wiki`, `tlog`, `j5 thread`; cstack's `run-state.sh`, `ship.sh`, `destructive.sh`, `verify-receipt.sh`, `flow-status.sh`; `gh pr view|checks|list|edit|ready`, `gh run view|list|rerun`, `gh issue view|list`; `git status|log|fetch|branch|rev-parse|rev-list|merge-base|merge-tree|add|commit`, `git diff|show` with `--stat`, `--name-only` or `--name-status`, `git merge` of an `origin/` branch or `--abort`, `git reset -- <paths>`, `git worktree list|add|remove`; `cd`, `pwd`, `echo`, `printf`, `date`, `df`, `uptime`, `true`, `test`, `[`, `exit`, `export`, `command -v`, `dirname`, `readlink`, `basename`; and `head`, `tail`, `grep`, `cut`, `wc`, `sort`, `uniq`, `tr`, `jq`, `cat`, `ls` on piped input or on files R3 lets a captain read. Refused: loops, `sleep`, here-documents, a redirect to anything but `/dev/null` or another stream, and anything that cannot be parsed.
- [ ] **R3** Read is refused for a file inside a git checkout, except `docs/specs/`, `.charles/`, `CLAUDE.md`, `AGENTS.md`, `README.md` and images; Grep and Glob follow the same rule. Everything outside a checkout may be read. Edit and Write reach only `docs/specs/*.md`, `.charles/missions/*`, and `*.md`, `*.json` or `*.txt` under `/tmp`. Agent may start only `claude-checker`, `claude-reviewer` and `claude-explorer`.
- [ ] **R4** A refusal is one line: what was refused, and the way to do it. Reading, building, testing or a live check: `cstack:claude-checker`. A change: `warcamp queue`. Waiting: end the turn, background work wakes you. A new file: the Write tool.
- [ ] **R5** `warcamp block <project> on|off` switches it, off when never set, and `warcamp show` prints it. A captain's own chat is refused that command even while the block is off. No project is switched on by installing this.
- [ ] **R6** `agents/claude-checker.md`: Sonnet, with Read, Grep, Glob and Bash. It reads code and diffs, runs proof commands and a review's `Repro:` lines, and looks at live servers. It never edits, commits, pushes or deploys, and reports in at most 20 lines, each claim with the command that showed it.
- [ ] **R7** `rules/commander.md` sends every read, proof and live check to the checker, and is shorter than its 1,330 words today. Every command it prints passes R2.
- [ ] **R8** `warcamp-block.py --replay` reads calls as JSON lines and prints the verdict and reason for each, without the database. The selftest covers each line of R1 to R5, and that every command in `rules/commander.md` passes. `doctor.sh` says whether Code13's chat records can be read, so a silent "off" is seen.

## Out of scope
- A security wall. A captain has full access; this stops a habit. A script named `ship.sh` elsewhere would pass.
- Counting. Code13 already stores every command and refusal; `data/warcamp/baseline.py` reads them.
- The one-page project memory. Next piece.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. No change in what a sailor, a helper, or a chat that is not a captain may do.

Conventions to copy: `hooks/claude-review-box.sh` (deny shape), `scripts/warcamp-roster.py` (paths, `maybe`, `replace`).

Undo: `warcamp block <project> off`, or revert the merge.

merge: normal cstack path.
