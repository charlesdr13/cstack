# Captain chats are titled captain

Goal: a new captain's chat is titled `<name>, <repo> captain`, and older chats titled `commander` are still found.

The owner decided this on 2026-12-30. It replaces the line in `2026-12-29-captain-words.md` that left the titles for a later piece.

- [ ] **R1** `rules/vice-chat.md` finds a captain's chat by a title ending in `captain` or `commander`; when a repo has both, the one ending in `captain` counts.
- [ ] **R2** `rules/vice-chat.md` gives a new captain's chat the title `"<name>, <repo> captain"`.
- [ ] **R3** Nothing else changes: no other line of that file, no other file, no version number.

Before this goes live, the captain's own start text (kept outside this repo) must look for both endings too.

## Sign-off
