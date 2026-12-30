# A sailor's chat starts small

Goal: a sailor's first turn loads 25,000 tokens or less, down from about 62,000. The app's tool descriptions load only when needed, and the app's own long instruction text is left out. Nothing a sailor may or may not do changes.

Why: on 12 measured starts, about 36,600 tokens were descriptions of 87 app tools, of which a sailor may call one, and about 5,000 were the app's own text.

- [x] **R1** ToolSearch is in the sailor's tool list and `ENABLE_TOOL_SEARCH=true` reaches the sailor's claude process.
- [x] **R2** The app's `appendSystemPrompt` is no longer added after ours; ours stays whole. Anything in it a sailor needs to work or to stay safe is named and kept.
- [x] **R3** A sailor can still call `mcp__t3-code__j5_send_message` to its own captain and to nobody else. Permission mode and the hook that pins the captain do not change. Finding a tool with ToolSearch never makes it allowed. A refused tool and a refused receiver are tested.
- [x] **R4** The text that tells the sailor about `j5_send_message` also says to load it with ToolSearch first, by its exact name.
- [x] **R5** `WARCAMP_LEAN=off` brings back the old start with no code change; unset means lean. Both are tested.
- [x] **R6** Idle mode (empty tool list) and the captain's own start stay exactly as they were.
- [x] **R7** Tests that asserted the old tool list, env names and append text now assert the new values; none is removed or loosened.
- [x] **R8** The inspector tests pass under both a C and a UTF-8 locale (`LC_ALL=C` on the one `ls -A` that is compared).

What the app's text holds, read by the sailor from its own prompt (R2): file link and image formatting; linking and watching pull requests; playbooks, helpers, crews, peers and personas; thread and machine tools; charts and preview; background waits, messages to the user and secrets; how crew members group their updates. Formatting and the message manners only concern style. Everything else, the secrets part included, explains tools a sailor is refused. A sailor needs none of it to work or to stay safe, so nothing is kept.

- [x] **R9** The plugin version is 3.29.0 in all three places and in the self-test that pins it.

Not in this change: the live token count of a real sailor start. It is measured after the merge, together with one real message to the captain, before the install is relied on; `WARCAMP_LEAN=off` is the way back.

## Sign-off

Reviewed at 5a2e7aa: satisfies the plan, 0 Critical, 0 Required, 3 nits (1 fixed here, 1 is the live check above, 1 left: the off and idle texts are compared by fragments).

- R1: argument and env asserts in the thread section (49 passed, 0 failed).
- R2: the dropped text is described above; a lean start's text equals our own file exactly, and the test fails with extra text in front.
- R3: a tool found with ToolSearch and any other receiver are refused; mode, hook and allow list are unchanged.
- R4: the text names the tool and the `select:` query.
- R5, R6: `off`, unset, any other value and idle mode are each tested.
- R7: assertions updated, none removed; whole self-test on 2e178f6: 2064 passed, 0 failed.
- R8: inspector section 37 passed, 0 failed, under C and en_US.UTF-8.
- R9: 3.29.0 in both files, and the pinning test is green.

Way back: `WARCAMP_LEAN=off`, or revert the merge.
