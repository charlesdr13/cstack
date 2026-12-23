# Soldiers get the ponytail rules

Goal: every soldier works by the ponytail rules, the way Charles's own chats and the commanders do.

Charles, 2026-12-24: "is the ponytail and all also acuired by the commadner and the soldiers?"
Commanders: yes, they load his plugins. Soldiers: no. The lock starts claude with `--setting-sources ""`, so no plugin or
hook loads. Their prompt still says "If a skill named `ponytail` is available, load and follow it", and a commander
reported soldiers looking for it and not finding it. Turning plugins on is not an option: hooks run outside the lock.

## Requirements

- [x] **R1** `box_implementer` in `scripts/soldier-box.sh` puts the body (no front matter) of the installed ponytail skill in the soldier's prompt, in place of the implementer's "If a skill named `ponytail` is available" paragraph. Both callers (`soldier-lane.sh`, `warcamp-claude.sh`) get it with no change of their own. Source: the highest version under `$HOME/.claude/plugins/cache/ponytail/ponytail/*/skills/ponytail/SKILL.md`. The soldier's `agent.md` and `lessons.md` still come after it.
- [x] **R2** With no ponytail installed, the prompt is byte for byte what it is today, and nothing fails under `set -euo pipefail`.
- [x] **R3** `scripts/selftest.sh` checks both, beside the existing `system.md` order check for `soldier-lane.sh`: installed (two versions, 9.0.0 and 10.0.0: only the 10.0.0 text is there, its front matter is not, the "If a skill named" paragraph is not, order is implementer, ponytail, agent.md) and not installed.
- [x] **R4** README's soldier section says in one sentence that soldiers get the ponytail rules as text because plugins do not load inside the lock.

Out of scope: other plugins or hooks for soldiers, the ultra level (its extra is to question the request, which is the commander's job), any change to what the lock allows.

Must keep working: `bash scripts/selftest.sh && bash scripts/doctor.sh`.

Grill waived: text only, from a file Charles installed; nothing the soldier may do changes.

## Sign-off

- [x] **R1** `box_implementer` in `scripts/soldier-box.sh` puts the body (no front matter) of the installed ponytail skill in the soldier's prompt, in place of the implementer's "If a skill named `ponytail` is available" paragraph. Both callers (`soldier-lane.sh`, `warcamp-claude.sh`) get it with no change of their own. Source: the highest version under `$HOME/.claude/plugins/cache/ponytail/ponytail/*/skills/ponytail/SKILL.md`. The soldier's `agent.md` and `lessons.md` still come after it. — selftest "the newest ponytail body replaces the implementer's ponytail paragraph, before agent.md"; failed before the change (12 passed, 1 failed), passes after. `warcamp-claude.sh` calls the same `box_implementer`; the C13 path has no test of its own
- [x] **R2** With no ponytail installed, the prompt is byte for byte what it is today, and nothing fails under `set -euo pipefail`. — selftest "without ponytail the system prompt keeps the implementer body as it is"; the old awk program runs unchanged in that case
- [x] **R3** `scripts/selftest.sh` checks both, beside the existing `system.md` order check for `soldier-lane.sh`: installed (two versions, 9.0.0 and 10.0.0: only the 10.0.0 text is there, its front matter is not, the "If a skill named" paragraph is not, order is implementer, ponytail, agent.md) and not installed. — both cases are in selftest.sh after the system.md order check
- [x] **R4** README's soldier section says in one sentence that soldiers get the ponytail rules as text because plugins do not load inside the lock. — README, "Soldiers and `warcamp push`"

review: 0 proven, 0 dropped. Three nits left as they are: the fallback when the paragraph is reworded is not in the plan and has no selftest (tried by hand), and the not-installed case compares the implementer part only.
green: 862 passed, 0 failed; doctor needed the version bump (3.8.2), rerun after it.
