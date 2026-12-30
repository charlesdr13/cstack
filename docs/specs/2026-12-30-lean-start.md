# A sailor's chat starts small

Goal: a sailor's first turn loads 25,000 tokens or less, down from about 62,000. The app's tool descriptions load only when needed, and the app's own long instruction text is left out. Nothing a sailor may or may not do changes.

Why: on 12 measured starts, about 36,600 tokens were descriptions of 87 app tools, of which a sailor may call one, and about 5,000 were the app's own text.

- [ ] **R1** ToolSearch is in the sailor's tool list and `ENABLE_TOOL_SEARCH=true` reaches the sailor's claude process.
- [ ] **R2** The app's `appendSystemPrompt` is no longer added after ours; ours stays whole. Anything in it a sailor needs to work or to stay safe is named and kept.
- [ ] **R3** A sailor can still call `mcp__t3-code__j5_send_message` to its own captain and to nobody else. Permission mode and the hook that pins the captain do not change. Finding a tool with ToolSearch never makes it allowed. A refused tool and a refused receiver are tested.
- [ ] **R4** The text that tells the sailor about `j5_send_message` also says to load it with ToolSearch first, by its exact name.
- [ ] **R5** `WARCAMP_LEAN=off` brings back the old start with no code change; unset means lean. Both are tested.
- [ ] **R6** Idle mode (empty tool list) and the captain's own start stay exactly as they were.
- [ ] **R7** Tests that asserted the old tool list, env names and append text now assert the new values; none is removed or loosened.
- [ ] **R8** The inspector tests pass under both a C and a UTF-8 locale (`LC_ALL=C` on the one `ls -A` that is compared).

What the app's text holds, read by the sailor from its own prompt (R2): file link and image formatting; linking and watching pull requests; playbooks, helpers, crews, peers and personas; thread and machine tools; charts and preview; background waits, messages to the user and secrets; how crew members group their updates. All but the last two groups of manners need tools a sailor is refused. No work or safety rule in it is missing from our own text, so nothing is kept.

- [ ] **R9** The plugin version is 3.29.0 in all three places and in the self-test that pins it.

Not in this change: the live token count of a real sailor start. It is measured after the merge and before the install is relied on; `WARCAMP_LEAN=off` is the way back.

## Sign-off
