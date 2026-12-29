# Captains and sailors are called that in the text agents read

The app says captain, sailor and ship. The rules agents read still said commander and soldier, so
captains repeated the old words to Charles. Charles, 2026-12-29: "why its still named warcamp and its
saying soldiers instead of sailors", then "yeah" to changing the words now, and "the naming of captain
should be relevent on the project they hold ... remove the "must be soldier like name" and instead name
them after famous person of such field."

Only words agents read change. Names that programs match on stay: the `warcamp` command, `~/.warcamp`,
the persona id `commander`, chat titles ending in `<repo> commander`, `--commander`, `--soldier`,
`soldier-<name>` accounts, log fields and the state words `warcamp next` prints. Renaming those is a
later piece.

Grill waived: wording only, no behaviour changes.

## Requirements

- [ ] **R1** `rules/commander.md` and `agents/claude-checker.md` say sailor wherever they said soldier, and the rules' heading is "Captain rules". Quotes of Charles and commands are unchanged.
- [ ] **R2** `rules/commander.md` and `rules/vice-chat.md` each tell the reader to say captain and sailor.
- [ ] **R3** `rules/vice-chat.md` names a new captain after a famous person of the project's field, no longer alive, whom nobody else (captain or sailor) is named after. No rule asks for a naval or army leader.
- [ ] **R4** What `scripts/warcamp-claude.sh` tells a sailor about itself says sailor and captain.
- [ ] **R5** `rules/commander.md` stays at or under 1647 words and `rules/vice-chat.md` at or under 700, with no rule dropped.
- [ ] **R6** `scripts/selftest.sh` fails if the word soldier returns to the captain's rules or the checker outside the R2 line, or if the naming rule of R3 is gone.
- [ ] **R7** Version 3.25.3 wherever 3.25.2 stands as the plugin's version.

## Sign-off

Self-test on 4eacc90: 1986 passed, 0 failed. review: 3 proven, 0 dropped.

- [x] **R1** `rules/commander.md` and `agents/claude-checker.md` say sailor wherever they said soldier, and the rules' heading is "Captain rules". Quotes of Charles and commands are unchanged. — no "soldier" in either file; heading is "Captain rules"; the quote of 2026-12-24 is unchanged in the diff
- [x] **R2** `rules/commander.md` and `rules/vice-chat.md` each tell the reader to say captain and sailor. — both files carry "Say captain and sailor; commands keep the old names.", checked by the self-test
- [x] **R3** `rules/vice-chat.md` names a new captain after a famous person of the project's field, no longer alive, whom nobody else (captain or sailor) is named after. No rule asks for a naval or army leader. — `rules/vice-chat.md` step 5, checked by the self-test; no naval or army wording left in `rules/` or `agents/`
- [x] **R4** What `scripts/warcamp-claude.sh` tells a sailor about itself says sailor and captain. — the two strings in `scripts/warcamp-claude.sh` changed in 34f039b
- [x] **R5** `rules/commander.md` stays at or under 1647 words and `rules/vice-chat.md` at or under 700, with no rule dropped. — 1647 and 674 words; the two rules the review found weakened are back
- [x] **R6** `scripts/selftest.sh` fails if the word soldier returns to the captain's rules or the checker outside the R2 line, or if the naming rule of R3 is gone. — fails with the word put back (0 false passes in 200), with the file missing, and with the R2 line gone
- [x] **R7** Version 3.25.3 wherever 3.25.2 stands as the plugin's version. — the version check in the self-test passes
