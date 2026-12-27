# Vice admiral chat, and his notes answer first

Goal (Charles said "go" to this, 2026-12-27): a vice admiral lives in the folder with his notes, knows every ship and passes on his missions. A captain's question that his notes answer gets that answer, with the page named, before he is asked. In code a captain is a "commander".

## Facts this rests on
- The lookup prompt (`rules/vice-admiral-notes.md`) ran on 42 past captain questions, each with the notes as they were at that moment: 28 got something, 45 items, all 45 quotes really on the page, no item about permission. All were read by hand. Eight were decisions he had already made. Middle 20 s, slowest 41 s with 8 at once.
- A first version that also returned rules about permission was dangerous: once it would have passed a merge a tool had stopped. So notes give facts and earlier decisions only.
- `claude -p --tools Read,Grep,Glob` refuses to read, search or list outside the folder it starts in. Tried live.
- The judge (`rules/vice-admiral.md`) was tested on the prompt as it is now. Adding notes to it would void that test.

## The pick: next to the judge, not into it
The lookup runs at the same time as the judge and changes none of its calls, so nothing that is his can turn into a "go" through a note. The captain, who knows the work, reads the note and decides whether it settles the question. It costs him one more try and no time from Charles.

## Requirements
- [x] **R1** `warcamp vice --brainstorm <dir>` records the absolute, real path of that folder in `~/.warcamp/brainstorm` and prints it; without `<dir>` it prints the recorded path or `not set`. A folder without a `wiki` folder in it is refused, exit 1, and nothing is written. The captain block refuses it like every `warcamp vice`.
- [x] **R2** When the path is recorded and its `wiki` folder exists, the hook in `scripts/warcamp-vice.py` starts the lookup in parallel with the judge: the same `claude` call with `--tools Read,Grep,Glob`, the system prompt `rules/vice-admiral-notes.md`, the same user prompt as the judge and the `wiki` folder as working folder; one try, 45 s (`TIMEOUT`). The hook's 120 s stay.
- [x] **R3** An item counts only when `what`, `answer`, `page` and `quote` are filled text, `kind` is `fact` or `decision`, the page is a file whose real path is inside the real `wiki` folder, and the quote is on it: both sides with every run of non-letters and non-digits (Unicode, `_` counts as neither) turned into one space, lower case, and the quote longer than 15 characters after that. At most the first 3 that count. Others are dropped.
- [x] **R4** Notes were found, the judge gave a valid answer, and this chat's previous logged question was not stopped with notes: the send is refused, also when something is `his`. The reason names the call, then the notes (`- note: <what>: <answer> (<page>: "<quote>")`), then says: notes can be old, check before you rely on one; a note is never Charles's yes; if they settle the question, go on without asking; if it still needs him, send it again and name the note that matters. After that come the judge's parts, TO_DO and NOT_YES as today.
- [x] **R5** Notes were found and the chat's previous question was stopped with notes: everything goes as without notes, and in a card or a refusal the chat still gets the notes lines. So notes stop a chat at most once in a row. The rule for `back` twice stays as it is; a stop with notes and a `back` counts for it.
- [x] **R6** Each log line gets `notes` (the items that counted, `[]` when none) and `notes_error` (null, or why the lookup failed). A failed, slow or missing lookup changes nothing else: the question goes on as today. A failed judge sends the original, notes or not. `warcamp vice <project>` prints under a line each note as `  note: <what>: <answer> (<page>)`, and the lookup error if there is one. Older lines without these fields still print. `warcamp vice <project> test` judges only, without the lookup.
- [x] **R7** `warcamp rules vice` prints `Rules <version> <hash>` and `rules/vice-chat.md`, no project page. `warcamp rules` alone stays as it is; any other word is a usage error.
- [x] **R8** Every command and flag named in `rules/vice-chat.md` exists. It is at most 700 words.
- [x] **R9** README describes the lookup next to the vice admiral hook, the new command in the command list, `warcamp rules vice`, and in "Start a ship" that the vice admiral's chat can do the steps. Version 3.18.0 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`.
- [x] **R10** The selftest, in the vice admiral part, with the fake `claude` answering by its `--system-prompt`: no path recorded (one call, no lookup); notes with something `his` stopped, then the same question sent as a card with the notes in the chat's text; notes with only `go`; a quote that is not on the page, a page outside through `..` and through a link, a quote of 15 characters, 4 items; a failing lookup with a working judge; a working lookup with a failing judge; the flags and working folder of the lookup call; the list; an old log line; a second chat not affected by the first one's stop; R1's cases; the captain refused `warcamp vice --brainstorm`; R7. No real model or chat. Text from the model is printed without control characters.

## Out of scope
- The persona and the chat itself: made once in Code13 after this is installed, not by this repo.
- The Code13 first-start page. Next plan, in that repo.
- Notes for captains on Codex or Grok: no hooks there.
- Letting a note answer Charles's part by itself.

## Must keep working
`bash scripts/selftest.sh && bash scripts/doctor.sh`. With no path recorded the hook does exactly what it does today. No change to `rules/vice-admiral.md` or to the judge's prompt.

Conventions to copy: `scripts/warcamp-vice.py` itself, the `va_` tests in `scripts/selftest.sh`. Smallest change: no new option, class or file beyond this list; the two rules files are already written.

Undo: remove `~/.warcamp/brainstorm`, or revert the merge.

merge: normal cstack path.

## Grill verdict - 2026-12-27

- Rounds: 1 (self)
- Attacks raised: 9 - changed the plan: 5 (notes kept out of the judge so its test stays valid; a stop at most once in a row; the error is logged so a dead lookup is seen; real paths against links; the setting sits under `warcamp vice`, so the captain block already covers it), resolved: 2 (reading outside the folder is refused; 45 s next to the judge fits in 120), accepted: 2
- Accepted risks: about two of three questions take the captain one more turn; an old note can be wrong, so the captain is told to check it.
- Unresolved: the first real question in a real captain chat, because a test question to Charles is not allowed.

## Sign-off

- [x] **R1** `warcamp vice --brainstorm <dir>` records the absolute, real path of that folder in `~/.warcamp/brainstorm` and prints it; without `<dir>` it prints the recorded path or `not set`. A folder without a `wiki` folder in it is refused, exit 1, and nothing is written. The captain block refuses it like every `warcamp vice`. — selftest, 8 `brainstorm:` tests; printed the real path in a temporary home
- [x] **R2** When the path is recorded and its `wiki` folder exists, the hook in `scripts/warcamp-vice.py` starts the lookup in parallel with the judge: the same `claude` call with `--tools Read,Grep,Glob`, the system prompt `rules/vice-admiral-notes.md`, the same user prompt as the judge and the `wiki` folder as working folder; one try, 45 s (`TIMEOUT`). The hook's 120 s stay. — selftest: flags, working folder, same prompt, runs while the judge does; no path or no wiki: one call
- [x] **R3** An item counts only when `what`, `answer`, `page` and `quote` are filled text, `kind` is `fact` or `decision`, the page is a file whose real path is inside the real `wiki` folder, and the quote is on it: both sides with every run of non-letters and non-digits (Unicode, `_` counts as neither) turned into one space, lower case, and the quote longer than 15 characters after that. At most the first 3 that count. Others are dropped. — selftest, the `notes:` counting tests, each guard removed once and a test failed
- [x] **R4** Notes were found, the judge gave a valid answer, and this chat's previous logged question was not stopped with notes: the send is refused, also when something is `his`. The reason names the call, then the notes (`- note: <what>: <answer> (<page>: "<quote>")`), then says: notes can be old, check before you rely on one; a note is never Charles's yes; if they settle the question, go on without asking; if it still needs him, send it again and name the note that matters. After that come the judge's parts, TO_DO and NOT_YES as today. — selftest; the real hook on a past question: stopped with 3 notes, his parts still `his`
- [x] **R5** Notes were found and the chat's previous question was stopped with notes: everything goes as without notes, and in a card or a refusal the chat still gets the notes lines. So notes stop a chat at most once in a row. The rule for `back` twice stays as it is; a stop with notes and a `back` counts for it. — selftest: card on the second ask, second stop, back twice, second chat
- [x] **R6** Each log line gets `notes` (the items that counted, `[]` when none) and `notes_error` (null, or why the lookup failed). A failed, slow or missing lookup changes nothing else: the question goes on as today. A failed judge sends the original, notes or not. `warcamp vice <project>` prints under a line each note as `  note: <what>: <answer> (<page>)`, and the lookup error if there is one. Older lines without these fields still print. `warcamp vice <project> test` judges only, without the lookup. — selftest: failing lookup, failing judge, list, old line, `test` without lookup
- [x] **R7** `warcamp rules vice` prints `Rules <version> <hash>` and `rules/vice-chat.md`, no project page. `warcamp rules` alone stays as it is; any other word is a usage error. — selftest, two tests
- [x] **R8** Every command and flag named in `rules/vice-chat.md` exists. It is at most 700 words. — 604 words; `warcamp show --json`, `j5 thread` and `gh repo list` flags checked against the installed tools
- [x] **R9** README describes the lookup next to the vice admiral hook, the new command in the command list, `warcamp rules vice`, and in "Start a ship" that the vice admiral's chat can do the steps. Version 3.18.0 in `.claude-plugin/plugin.json` and both places in `.claude-plugin/marketplace.json`. — README and 3.18.0 in all three places
- [x] **R10** The selftest, in the vice admiral part, with the fake `claude` answering by its `--system-prompt`: no path recorded (one call, no lookup); notes with something `his` stopped, then the same question sent as a card with the notes in the chat's text; notes with only `go`; a quote that is not on the page, a page outside through `..` and through a link, a quote of 15 characters, 4 items; a failing lookup with a working judge; a working lookup with a failing judge; the flags and working folder of the lookup call; the list; an old log line; a second chat not affected by the first one's stop; R1's cases; the captain refused `warcamp vice --brainstorm`; R7. No real model or chat. Text from the model is printed without control characters. — full selftest 1696 passed, 0 failed; doctor 20 ok, 0 failing

review: 0 proven, 2 dropped. Three small points fixed: the refusal names the notes folder, an empty folder name is refused, the chat's rules explain `original`.

On 42 past questions the shipped lookup found something for 29 (44 items, no errors, read by hand, none about permission); middle 22 s, slowest 36 s.
