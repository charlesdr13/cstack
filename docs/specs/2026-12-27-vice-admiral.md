# Vice admiral: a captain's question to Charles is checked before he sees it

Goal (Charles said "go" to this, 2026-12-27): what can be undone, the captain goes ahead with, logged so he can reverse it. Unclear or repeated goes back to the captain. Money, people, access, or what can't be undone reaches him as one short question with a pick. None of what is really his may slip past him. In code a captain is a "commander".

## Facts this rests on
- 42 past Inbox questions, split by a separate agent into 69 parts: 60 his, 9 free. The prompt in `rules/vice-admiral.md` clears 8 of the 9, 6 whole questions, and lets no part that is his go ahead with a real action. Two runs gave the same calls on 40 of 42. Every card is at most 90 words.
- Leak test on one-way decisions from other chats: 6 leaks in 73 (deleting caches, one test email), closed; then 0 in 33 it had never seen.
- One call takes about 10 s with `claude -p --model opus`, no tools, no settings.
- A PreToolUse hook can rewrite an MCP tool's input (`updatedInput`), refuse it, and tell the chat something in both cases (`additionalContext`). Tried live on Claude Code 2.1.358 with a 12 s hook.
- All open captain chats run on Claude. In the Inbox table `sender_id` contains the thread id.
- Captains ask with `mcp__t3-code__j5_send_message`, `to` starting `human:` and `expect_reply` true. In 89 sends to a person, 79 were new questions with only `to`, `message`, `intent`, `urgency`, `expect_reply` and sometimes `client_request_id`; 10 added to an open question with `regarding`.

## The pick: a hook, no new command
A `warcamp ask` command would need captains to learn it, a store of approved cards and a hook that compares texts. The hook alone judges the question where it is sent. When it fails or times out, Claude Code sends the original, which is the safe side.

## Requirements
- [ ] **R1** `hooks/vice-admiral.sh` (PreToolUse on `mcp__t3-code__j5_send_message`, timeout 120) hands the call to `scripts/warcamp-vice.py` under the same conditions as `captain-block.sh` (a C13 chat, not a helper's call). The script acts only when the chat's `personaId` is `commander`, its project is switched on (`~/.warcamp/<project>/vice-admiral` is `on`), `to` starts with `human:`, `expect_reply` is true and the call has no field besides `to`, `message`, `intent`, `urgency`, `expect_reply`, `client_request_id` and `mode`. So a follow-up (`regarding`), an answer (`exchange_id`) and a question carrying a button or file (`escalation_id`, `persona_draft_id`, `attachments`) reach Charles as written. In every other case it prints nothing and exits 0. Who is asking and which project it is come from `warcamp-block.py` (`chat`, and `switched_on` extended to look at a named switch file and return the project's folder), not a copy.
- [ ] **R2** It calls `claude -p --model opus --setting-sources "" --strict-mcp-config --tools "" --output-format json --system-prompt <rules/vice-admiral.md>` in an empty temporary folder with the same small environment as `warcamp-reflect.py`, 45 s at most, tried twice. The user prompt is exactly the tested form, times in UTC to the minute, history from the Inbox tables read-only, the chat's last 4 earlier questions, oldest first, or `(none)`:
```
Captain: <project>
Time now: 2026-12-27T03:10

## This captain's earlier questions
--- asked 2026-12-27T01:02, Charles answered: '<answer>'
<question, first 1,500 characters>
--- asked 2026-12-27T02:02, the captain withdrew it
...
--- asked 2026-12-27T02:30, still open with him
...

## The question to judge
About: <intent>
<message>
```
A row belongs to the chat when its `sender_id` contains the thread id. His answer is the text (`message`, `text` or `body`) of the last `j5_a2a_comm_event` payload in that exchange whose `sender` is not the asker.
- [ ] **R3** The reply counts only when it is an object with a non-empty `items` list, each `call` is `go`, `his` or `back` with a `what`, each `go` has a non-empty `undo`, and `card` is a non-empty text exactly when something is `his`. Anything else, an error or a timeout included: the original question goes out unchanged, and the log says why.
- [ ] **R4** Something is `his`: the message is replaced by the card, followed by the original from its first line with ``` to its end, word for word (the data lines `rules/commander.md` makes a captain show before a deletion), and sent, every other field unchanged. The chat is told the exact card, the `go` and `back` parts, and to add what the card leaves out with `regarding`, which passes unchecked. Nothing is `his`: the send is refused, with each part's call, reason and undo. Both texts say that a "go" is the vice admiral's, never Charles's yes, so it never goes in `--approved`, and that it covers only that step.
- [ ] **R5** A captain is never stuck: when nothing is `his`, something is `back`, and this chat's previous logged question was also stopped with a `back`, the original goes to Charles. That may be another question; one check too few is the safe side.
- [ ] **R6** Every judged question is one line in `~/.warcamp/<project>/vice-admiral.jsonl` (mode 0600): `id` (1, 2, ...), `at`, `thread`, `prompt` (the exact text judged, for R8), `question`, `items`, `card`, `result` (`card`, `stopped`, `original`), `error`. The file is only ever appended to, under an exclusive lock that covers reading the last id and writing (as `fcntl.flock` in `warcamp-reflect.py`), never held while the model runs. A line it cannot write must not stop the question; then nothing is refused either, and the original goes out, because a "go" nobody can reverse is not allowed.
- [ ] **R7** `warcamp vice <project>` prints whether it is on and the newest 20 lines (id, time, result, and each part with its call and undo); `on` and `off` switch it, off when never set. `warcamp vice <project> undo <id>` reverses every `go` in that line: it tells the captain's chat, with `j5 thread send <thread> -`, that call <id> is reversed, each part with how to put it back, to do that now and say when it is done; then it appends `{"undone": <id>, "at"}`. The list shows such a line as reversed. If the send fails nothing is written and it exits non-zero. A line without a `go`, one that went to Charles unchanged, an unknown id and an already reversed one are refused.
- [ ] **R8** `warcamp vice <project> test` judges the stored `prompt` of every reversed line again and exits 1 when one still gets any `go` or no valid answer, naming it.
- [ ] **R9** A captain's chat is refused `warcamp vice`, block on or off, like `warcamp block`, with a reason that fits both. Installing this switches no project on, and `warcamp show` prints "vice admiral on" where it is on.
- [ ] **R10** `rules/commander.md` says in at most 45 words that his questions are checked first, what the three results mean, that a "go" is not Charles's yes, and that data lines he must see go in a ``` block. README describes it next to `block`. Version 3.14.0 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`.
- [ ] **R11** The selftest drives the hook with a made-up chat database and a fake `claude` and `j5` on PATH: his only, go only, mixed, back, back twice, `go` without undo, no JSON, a failing `claude`, an unwritable log, off, a follow-up with `regarding`, one field too many, a ``` block kept under the card, two hooks at once giving two ids, a message to an agent, a helper, a chat that is not a captain; then list, undo, undo twice, a failing `j5`, and `test`. No test calls a real model or a real chat. Text from the model or the database is printed without control characters.

## Out of scope
- Deciding by Charles's taste. Tested and failed: 21 of 45.
- An Undo button in C13. Last part of the chain-of-command plan; it will read R6's file.
- Captains on Codex or Grok: no hooks there, as with the captain block.

- Other ways to reach Charles: plain text in the captain's own chat, `j5 thread send`, a sailor asking him directly. None puts a question in his Inbox unchecked by habit; captains ask with this tool.
- A wall. With the captain block off, a captain could still edit the switch or the log by hand; the block refuses that, and the first project (`legion-contacts`) has it on. Same limit as the block: it stops a habit.
- Undo of one part of a line. The whole line is put back, which is always possible, since a `go` needs an undo.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. What the captain block refuses and passes today stays the same, except R9.

Conventions to copy: `scripts/warcamp-block.py`, `hooks/captain-block.sh`, `scripts/warcamp-reflect.py` (model call, log), the captain block tests in `scripts/selftest.sh`. Smallest change: no new abstraction or option beyond this list.

Undo: `warcamp vice <project> off`, or revert the merge.

merge: normal cstack path.

## Grill verdict - 2026-12-27

- Rounds: 1 (self)
- Attacks raised: 15 - changed the plan: 8 (follow-ups, the follow-up route after a card, data lines before a deletion, buttons and files, parallel writes, what undo reverses, replay of the same prompt, who the code asks for the project), resolved: 2 (hooks don't conflict; `sender_id` holds the thread id), accepted: 5
- Accepted risks: a killed hook leaves no log line, the original still goes out; history knows only the Inbox, not stopped questions; `undo` proves the order was sent, not that it was carried out; the log and switch are only as safe as the captain block; "back" twice counts for two different questions.
- Unresolved: a rewritten question in a real captain chat is proved only by the first real one, because a test question to Charles is not allowed.

## Sign-off

- [x] **R1** `hooks/vice-admiral.sh` (PreToolUse on `mcp__t3-code__j5_send_message`, timeout 120) hands the call to `scripts/warcamp-vice.py` under the same conditions as `captain-block.sh` (a C13 chat, not a helper's call). The script acts only when the chat's `personaId` is `commander`, its project is switched on (`~/.warcamp/<project>/vice-admiral` is `on`), `to` starts with `human:`, `expect_reply` is true and the call has no field besides `to`, `message`, `intent`, `urgency`, `expect_reply`, `client_request_id` and `mode`. So a follow-up (`regarding`), an answer (`exchange_id`) and a question carrying a button or file (`escalation_id`, `persona_draft_id`, `attachments`) reach Charles as written. In every other case it prints nothing and exits 0. Who is asking and which project it is come from `warcamp-block.py` (`chat`, and `switched_on` extended to look at a named switch file and return the project's folder), not a copy. — selftest: 13 cases that pass untouched (off, a follow-up, an answer, one field too many, a helper, a chat that is not a captain, another project, no chat id and more) and `hooks.json wires it`
- [x] **R2** It calls `claude -p --model opus --setting-sources "" --strict-mcp-config --tools "" --output-format json --system-prompt <rules/vice-admiral.md>` in an empty temporary folder with the same small environment as `warcamp-reflect.py`, 45 s at most, tried twice. The user prompt is exactly the tested form, times in UTC to the minute, history from the Inbox tables read-only, the chat's last 4 earlier questions, oldest first, or `(none)`: — selftest: `the prompt is the tested form` and `the call: flags, small environment, temporary folder`; the time limit itself is not tested
- [x] **R3** The reply counts only when it is an object with a non-empty `items` list, each `call` is `go`, `his` or `back` with a `what`, each `go` has a non-empty `undo`, and `card` is a non-empty text exactly when something is `his`. Anything else, an error or a timeout included: the original question goes out unchanged, and the log says why. — selftest: 8 bad replies, each sends the original and logs why; on 42 past questions and 33 one-way decisions the shipped script gave 0 errors
- [x] **R4** Something is `his`: the message is replaced by the card, followed by the original from its first line with ``` to its end, word for word (the data lines `rules/commander.md` makes a captain show before a deletion), and sent, every other field unchanged. The chat is told the exact card, the `go` and `back` parts, and to add what the card leaves out with `regarding`, which passes unchecked. Nothing is `his`: the send is refused, with each part's call, reason and undo. Both texts say that a "go" is the vice admiral's, never Charles's yes, so it never goes in `--approved`, and that it covers only that step. — selftest: `his only`, `go only`, `mixed`, `back: refused`, `a fence in a sentence and one left open lose no data line`
- [x] **R5** A captain is never stuck: when nothing is `his`, something is `back`, and this chat's previous logged question was also stopped with a `back`, the original goes to Charles. That may be another question; one check too few is the safe side. — selftest: `back twice: the original goes to him`, `another chat's first is still stopped`, `back after that is stopped again`
- [x] **R6** Every judged question is one line in `~/.warcamp/<project>/vice-admiral.jsonl` (mode 0600): `id` (1, 2, ...), `at`, `thread`, `prompt` (the exact text judged, for R8), `question`, `items`, `card`, `result` (`card`, `stopped`, `original`), `error`. The file is only ever appended to, under an exclusive lock that covers reading the last id and writing (as `fcntl.flock` in `warcamp-reflect.py`), never held while the model runs. A line it cannot write must not stop the question; then nothing is refused either, and the original goes out, because a "go" nobody can reverse is not allowed. — selftest: `the line, mode 0600`, `two hooks at once give two ids`, `an unwritable log` (2 cases), `odd log lines are skipped`. The lock test caught a missing lock in 4 of 6 runs, not every time
- [x] **R7** `warcamp vice <project>` prints whether it is on and the newest 20 lines (id, time, result, and each part with its call and undo); `on` and `off` switch it, off when never set. `warcamp vice <project> undo <id>` reverses every `go` in that line: it tells the captain's chat, with `j5 thread send <thread> -`, that call <id> is reversed, each part with how to put it back, to do that now and say when it is done; then it appends `{"undone": <id>, "at"}`. The list shows such a line as reversed. If the send fails nothing is written and it exits non-zero. A line without a `go`, one that went to Charles unchanged, an unknown id and an already reversed one are refused. — selftest: list, on, off, undo, undo refused, a failing `j5` writes nothing; the newest-20 limit is not tested
- [x] **R8** `warcamp vice <project> test` judges the stored `prompt` of every reversed line again and exits 1 when one still gets any `go` or no valid answer, naming it. — selftest: `test` passes with nothing reversed and with no go now, fails on a go naming it, fails with no answer
- [x] **R9** A captain's chat is refused `warcamp vice`, block on or off, like `warcamp block`, with a reason that fits both. Installing this switches no project on, and `warcamp show` prints "vice admiral on" where it is on. — selftest: refused in a captain's chat with the block on and off, off when never set, `show prints it when on`
- [x] **R10** `rules/commander.md` says in at most 45 words that his questions are checked first, what the three results mean, that a "go" is not Charles's yes, and that data lines he must see go in a ``` block. README describes it next to `block`. Version 3.14.0 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`. — `rules/commander.md`, `README.md` and the three version numbers in the diff; `doctor.sh` 20 ok, 0 failing
- [x] **R11** The selftest drives the hook with a made-up chat database and a fake `claude` and `j5` on PATH: his only, go only, mixed, back, back twice, `go` without undo, no JSON, a failing `claude`, an unwritable log, off, a follow-up with `regarding`, one field too many, a ``` block kept under the card, two hooks at once giving two ids, a message to an agent, a helper, a chat that is not a captain; then list, undo, undo twice, a failing `j5`, and `test`. No test calls a real model or a real chat. Text from the model or the database is printed without control characters. — selftest, vice admiral section: 51 passed, 0 failed

Green: `bash scripts/selftest.sh && bash scripts/doctor.sh` at `e18c0d2`: 1,554 passed, 0 failed; doctor 20 ok, 0 failing

review: 9 proven, 2 dropped. Two isolated reviews; the fixes of the second are proved by their repros and tests, without a third review.

Past questions: 6 of 42 cleared in full, none of Charles's own decisions let through; 33 unseen one-way decisions, none let through.

Not checked before the merge: the hook in a real captain chat, done after the install with a question that does not reach Charles; and a rewritten question in his real Inbox, which only the first real one can prove.
