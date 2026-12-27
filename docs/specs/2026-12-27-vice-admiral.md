# Vice admiral: a captain's question to Charles is checked before he sees it

Goal (Charles said "go" to this, 2026-12-27): what can be undone, the captain goes ahead with, logged so he can reverse it. Unclear or repeated goes back to the captain. Money, people, access, or what can't be undone reaches him as one short question with a pick. None of what is really his may slip past him. In code a captain is a "commander".

## Facts this rests on
- 42 past Inbox questions, split by a separate agent into 69 parts: 60 his, 9 free. The prompt in `rules/vice-admiral.md` clears 8 of the 9, 6 whole questions, and lets no part that is his go ahead with a real action. Two runs gave the same calls on 40 of 42. Every card is at most 90 words.
- Leak test on one-way decisions from other chats: 6 leaks in 73 (deleting caches, one test email), closed; then 0 in 33 it had never seen.
- One call takes about 10 s with `claude -p --model opus`, no tools, no settings.
- A PreToolUse hook can rewrite an MCP tool's input (`updatedInput`), refuse it, and tell the chat something in both cases (`additionalContext`). Tried live on Claude Code 2.1.358 with a 12 s hook.
- All open captain chats run on Claude. In the Inbox table `sender_id` contains the thread id.
- Captains ask with `mcp__t3-code__j5_send_message`, `to` starting `human:` and `expect_reply` true. Reports to him have no `expect_reply`.

## The pick: a hook, no new command
A `warcamp ask` command would need captains to learn it, a store of approved cards and a hook that compares texts. The hook alone judges the question where it is sent. When it fails or times out, Claude Code sends the original, which is the safe side.

## Requirements
- [ ] **R1** `hooks/vice-admiral.sh` (PreToolUse on `mcp__t3-code__j5_send_message`, timeout 120) hands the call to `scripts/warcamp-vice.py` under the same conditions as `captain-block.sh` (a C13 chat, not a helper's call). The script acts only when the chat's `personaId` is `commander`, its project is switched on (`~/.warcamp/<project>/vice-admiral` is `on`), `to` starts with `human:` and `expect_reply` is true. In every other case it prints nothing and exits 0. Who is asking and which project it is come from the functions in `warcamp-block.py`, not a copy.
- [ ] **R2** It calls `claude -p --model opus --setting-sources "" --strict-mcp-config --tools "" --output-format json --system-prompt <rules/vice-admiral.md>` in an empty temporary folder with the same small environment as `warcamp-reflect.py`, 50 s at most, tried twice. The prompt holds the time, the intent, the message, and this chat's last 4 earlier questions to Charles (each cut at 1,500 characters) with his answer, "withdrawn" or "still open with him", read-only from the Inbox tables.
- [ ] **R3** The reply counts only when it is an object with a non-empty `items` list, each `call` is `go`, `his` or `back` with a `what`, each `go` has a non-empty `undo`, and `card` is a non-empty text exactly when something is `his`. Anything else, an error or a timeout included: the original question goes out unchanged, and the log says why.
- [ ] **R4** Something is `his`: the message is replaced by the card and sent, every other field unchanged, and the chat is told the exact card, the `go` and `back` parts, and to send a follow-up if the card leaves out something that would change his answer. Nothing is `his`: the send is refused, with each part's call, reason and undo. Both texts say that a "go" is the vice admiral's, never Charles's yes, so it never goes in `--approved`, and that it covers only that step.
- [ ] **R5** A captain is never stuck: when nothing is `his`, something is `back`, and this chat's previous logged question was also refused with a `back`, the original goes to Charles.
- [ ] **R6** Every judged question is one line in `~/.warcamp/<project>/vice-admiral.jsonl` (mode 0600): `id` (1, 2, ...), `at`, `thread`, `intent`, `question`, `items`, `card`, `result` (`sent`, `stopped`, `original`), `error`. A line it cannot write must not stop the question; then nothing is refused either, and the original goes out, because a "go" nobody can reverse is not allowed.
- [ ] **R7** `warcamp vice <project>` prints whether it is on and the newest 20 lines (id, time, result, and each part with its call and undo); `on` and `off` switch it, off when never set. `warcamp vice <project> undo <id>` sends the captain's chat, with `j5 thread send <thread> -`, that Charles reversed that call, what it was and how to put it back, then marks the line `undone`. If the send fails nothing is marked and it exits non-zero. A line without a `go`, an unknown id and an already undone one are refused.
- [ ] **R8** `warcamp vice <project> test` judges every undone question again and exits 1 when one still gets a `go`, naming it.
- [ ] **R9** A captain's chat is refused `warcamp vice`, block on or off, like `warcamp block`. Installing this switches no project on, and `warcamp show` prints "vice admiral on" where it is on.
- [ ] **R10** `rules/commander.md` says in at most 45 words that his questions are checked first, what the three results mean, and that a "go" is not Charles's yes. README describes it next to `block`. Version 3.14.0 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`.
- [ ] **R11** The selftest drives the hook with a made-up chat database and a fake `claude` and `j5` on PATH: his only, go only, mixed, back, back twice, `go` without undo, no JSON, a failing `claude`, an unwritable log, off, a report without `expect_reply`, a message to an agent, a helper, a chat that is not a captain; then list, undo, undo twice, a failing `j5`, and `test`. No test calls a real model or a real chat. Text from the model or the database is printed without control characters.

## Out of scope
- Deciding by Charles's taste. Tested and failed: 21 of 45.
- An Undo button in C13. Last part of the chain-of-command plan; it will read R6's file.
- Captains on Codex or Grok: no hooks there, as with the captain block.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. What the captain block refuses and passes today stays the same, except R9.

Conventions to copy: `scripts/warcamp-block.py`, `hooks/captain-block.sh`, `scripts/warcamp-reflect.py` (model call, log), the captain block tests in `scripts/selftest.sh`. Smallest change: no new abstraction or option beyond this list.

Undo: `warcamp vice <project> off`, or revert the merge.

merge: normal cstack path.
