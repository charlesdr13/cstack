---
name: charles-flow
description: Use FIRST, before brainstorming, debugging or TDD skills, for any bug report, feature, UI pass, or build/fix-all request in a git repo, in Claude Code, Codex or Grok. Triggers include "parallel agents", "sonnet fleet", "you be the orchestrator and reviewer", "fix all of these", "sdr flagged", "use the flow", "dispatch a fleet". Plan, implement, one isolated review, green, sign-off, close. In Claude Code its own subagents explore and implement by default (codex, grok or omp only when asked); an isolated reviewer grades the diff against the plan and only findings a run proves get fixed. Auto-trigger skips small asks; an explicit /cstack:* command always runs the full loop.
---

# The flow

Default loop: **plan, implement, one isolated review, green, ship.** The orchestrator
reads code and makes small edits itself; lanes are for breadth and parallelism.

When this skill auto-triggers, small asks skip the flow; an explicit `/cstack:*` command always runs the full loop (run-state init, worktree implement lane or step 4's chat-built route, one isolated review, verify, sign-off, ship). The one exception: `/cstack:debug` on a small, low-risk bug fix takes the short path at the top of `commands/debug.md`, which still opens and closes a run. `SCRIPTS="$(dirname "$(readlink -f "$(command -v codex-run)")")"`
(no `codex-run` on PATH: stop, "run cstack's scripts/install-skills.sh"). No `.charles.toml`?
Run `"$SCRIPTS/init-repo.sh" "$(pwd)"` (infers green), say so in one line, carry on.

## Select by work-kind

| Work-kind | Destination |
|---|---|
| Build something new | `/cstack:feature` |
| Something is broken | `/cstack:debug` |
| Improve existing behaviour | `/cstack:polish` |
| Small or medium ask, lean loop | `/cstack:fast-flow` |
| UI/UX work — router, not a flow | `/cstack:ui` |
| Publish a version | `/cstack:release` |
| Cross-repo run triage or recovery | `/cstack:ops` |

Feature, debug, polish and fast-flow run the loop below; each command says only what differs.

## The loop

1. **Understand.** Read the code yourself. Explore lanes only for broad,
   unfamiliar areas: several in parallel, one angle each, in the background.
   Baseline green first: `"$SCRIPTS/green.sh" "$(pwd)"`. An existing red is not
   yours.
2. **Anchor, then plan.** If the ask leaves a real fork (scope, user-visible
   behaviour, an irreversible choice), or is genuinely open, ask at most 3
   questions in one message, each with your recommended default, then carry on
   with the defaults without waiting; fold late answers into the plan. One plan,
   `docs/specs/YYYY-MM-DD-<topic>.md`, as checkable requirements (see Plans); no
   separate implementation plan.
3. **Open the run.** `run-state.sh init "$(pwd)" <flow> "<goal>" --spec docs/specs/<plan>.md` (flow `chat` for step 4's chat route).
4. **Implement.** Through the implement lane (`cstack:claude-implementer`) in a linked worktree, one per
   disjoint slice, in parallel worktrees for 2 or more (see Parallel), with `--req <IDs>`; `phase review` needs it.
   Or a chat writes a small job itself: flow `chat`, `git worktree add -b <branch> <new folder> origin/<default>`, commit, review `--dir <worktree> --base origin/<default>`; after a clean review `ship.sh ... --chat-built`; keep the worktree until the merge.
5. **Commit, then review once.** Commit on a feature branch first: the review records `HEAD`, and code
   committed after it holds the merge; review with `--base origin/<default>`. One isolated review per
   run after the last implement, never one per lane (plus one per fix slice, below). A GAPS verdict that
   only asks for more tests becomes a `DEFERRED` item. Never feed the reviewer the implementer's output.
   **Prove before fixing:** run each `Critical:`/`Required:` finding's `Repro:` in the
   implemented tree. Fix only proven ones (the run shows the failure), inline; a fix
   that needs a lane is a new fix slice with its own review. A fix is proved by its
   `Repro:` passing plus `green.sh`; commit the fixes and review that commit (and record it) before ship,
   which holds on code no review saw. Unproven ones become `DEFERRED "unproven: <finding>"`. Check from source instead: findings with no
   `Repro:` line (a missing requirement or check), and any `Critical:` on money,
   auth/security or data loss. Sign-off: `review: <n> proven, <m> dropped`.
   In a no-mistakes repo (`git remote get-url no-mistakes` succeeds), except a captain's piece, skip this
   review: run `green.sh` first, then commit on a feature branch and push through
   `/no-mistakes` with the plan's goal and requirements as `--intent`; its review,
   tests and CI are the gate, and any later fix goes back through it. Then
   `run-state.sh phase "$(pwd)" review "no-mistakes: passed, <PR url>"`.
6. **Green, sign off, ship, close.** `green.sh`, `## Sign-off`, commit the plan,
   push, open the PR, `ship.sh "$(pwd)" <pr> --run <id>` in the background. Close after it
   returns: `MERGE` then `run-state.sh close`, `HOLD` then stop with its line; "wait" kills
   it. The plan says `merge: hold <reason>` if told not to merge yet, to show someone
   first, or the repo is theirs. No-mistakes repos keep their own path, bar a captain's reviewed `--commander` merge.

Record `run-state.sh phase` at implement, review (proof is `<n> proven, <m> dropped; open: <n>`, and must end `open: <n>`, else refused: unfixed Critical plus
unfixed proven Required) and verify (the green run), with real output (`47 passed, 0 failed`).
A discovery you cannot finish now is `run-state.sh defer "$(pwd)" "<text>"`, not a dispatch.

On demand, not by default:

- **Grill** (`grill-rounds`): money, auth/security, migrations or destructive
  changes, 10+ requirements, or when the user asks. A missing grill verdict only
  warns; record `Grill waived: <reason>` in the plan when you skip it.
- **Two parallel reviewers** (sol and terra): only for security- or concurrency work; take the union.

## Plans

Write requirements: what must be true when done, which files are in scope, what
must keep working (the green command), and a nearby file to copy conventions from.
Checkable against a diff ("tighten card spacing"), never a step ("edit Card.tsx").

Requirement IDs are top-level bullets: `-`, optionally `[ ]`, `[x]`, or `[X]`, then `**ID` terminated by `**`, whitespace, or a dot followed by a non-digit or end of line. Example: `- [ ] **R1** — ...`. IDs below `## Sign-off` do not count for dispatch.

For 2+ parallel-compatible slices, commit `docs/specs/<plan>.chunks.json` with the plan:
`[{"name":"api","files":["src/a.ts"],"req":["R1"],"task":"..."}]`. None for a single slice.

## Lanes

| Role | Lane | Default engine | Sandbox |
|---|---|---|---|
| Explore | `--lane explore` | `claude-explorer` (haiku); luna @ max when asked | read-only |
| Implement | `--lane implement` | `claude-implementer` (sonnet); luna @ max when asked | workspace-write |
| Review | `--lane review` | `claude-reviewer` (opus); sol @ medium when asked | read-only, isolated temp dir |

Default engine: `claude`, your own subagents. Use `luna`, `terra`, `grok`, `omp` or
`deepseek` only when the user asks (`--engine`, or an `/engine` preference). Failed luna/terra lanes fall back to grok,
failed grok to luna, with a `fallback_from:<engine> primary_rc:<n>` receipt.

**engine=claude:** one Agent call is the whole dispatch, no `codex-run` in Bash.
Spawn `cstack:claude-explorer` (haiku), `claude-implementer` (sonnet) or
`claude-reviewer` (opus) with header lines, a blank line, then the task:

```
charles-dir: <repo, or the worktree for implement>
charles-plan: <spec path>        # implement and review
charles-req: R1,R2               # implement only
charles-base: <ref>              # review of committed work only
```

A hook runs `codex-run --engine claude` behind the call (validation, `start` log, the
reviewer's box, prompt rewrite); a refusal comes back as a denied call with the reason.
Foreground or background both work. Write no receipt and delete no box yourself.

**engine=omp:** headless `omp` lanes: explore `cursor/composer-2.5-fast`, implement
`cursor/composer-2.5`, review `openai-codex/gpt-6.1-sol` (medium).
`omp:<provider>/<model>` overrides every lane; `--resume` is refused; no fallback.
Under an omp orchestrator, bash `async: true` is `run_in_background: true`.

**Orchestrating from omp:** if your tools include `task` and not `Agent`, dispatch
every lane with `task` (never `codex-run --lane` in bash, never detach or poll):
one item per lane, `agent: "claude-explorer"`, `"claude-implementer"` or
`"claude-reviewer"`, opening with the `charles-*:` headers above; a fan-out is one
`tasks[]` batch. The bridge adds a `charles-run:` line; do not cancel over it.
Never call Cursor's own `Task` tool ("Subagents are not implemented by this
client" means wrong tool; run the orchestrator on `anthropic/claude-opus-5-5`).
`codex-run` stays the tool for `run-state.sh`, `verify-receipt.sh`, `green.sh`.

**Orchestrating from Codex or Grok:** no `/cstack:*` commands or Agent spawns. Run the
loop directly; every lane is a `codex-run --lane` Bash call (next section), which
picks luna under Codex and grok under Grok when no engine is chosen.

## Dispatching codex, grok or omp lanes

The Bash tool caps a call at 600s, and over half of real lane runs take longer, so
explore and implement run as a Bash call with `run_in_background: true`:

```bash
codex-run --lane <lane> --dir <repo> --timeout 2700 "<task>"
```

No output redirect, polling or wrapper loop; the harness re-invokes you when the
process exits. A fan-out is one background call per lane. A review expected under
about 9 minutes may run foreground with `--timeout 540`; a longer one runs in the
background with `--timeout 2700`. Never shorten a task to fit the cap, and never
re-dispatch on top of a RUNNING lane. `--fast` only for scoped lookups; keep `max`
where a wrong answer is expensive. Explorers: 3, at most 5. `codex-run` is on PATH (a
SessionStart hook links it); never hardcode a path into a checkout.

`--base <ref>` grades the branch from where it left `<ref>`, plus the working tree;
required once `HEAD` has moved, or the reviewer sees an empty diff.

Lanes inherit no skills: name one in the brief (`ponytail`) or it does not apply.
Never point an unattended lane at interview skills (`grill-me`).

Implement lanes never run in a main checkout by default; use a `treehouse` or
`git worktree`. A second implement on one directory is refused (exit 4). Override
only deliberately with `--allow-main-tree` or `CHARLES_ALLOW_MAIN_TREE=1`.

**Verify every receipt mechanically:**

```bash
"$SCRIPTS/verify-receipt.sh" "$(pwd)" --lane <explore|implement|review> --since 1800
```

Exit 0: a lane ran, the report is admissible. Exit 1: nothing ran; discard the
report whole and record a `FAILED` item. Exit 2: all dispatches failed (`rc=143`
means killed mid-flight); the work is incomplete. The lane report's `codex/<model>`
line can be typed without running anything; `.charles/dispatches.jsonl` cannot.

**Lost completion signal:** `lane-status.sh` is the recovery probe, never a wait
loop (0 RUNNING, 1 DONE, 2 DEAD, 3 UNKNOWN). DEAD: record `FAILED`, no re-dispatch.

## Parallel

An implementer given twelve requirements does about 60% of each: 1-5 is one
slice, 6-10 two chunks on a natural seam, 11+ is probably two plans.

Read `parallel_min_chunks` from `.charles.toml` (default 2). With a valid
`.chunks.json` at that size or more and `treehouse` available:

```bash
"$SCRIPTS/parallel-chunks.sh" "$(pwd)" docs/specs/<plan>.chunks.json
```

Each chunk gets its own worktree and declares the files it may touch; a chunk that
writes outside its declaration is rejected and never merged. Declarations must be
disjoint, or overlap only on paths every overlapping chunk lists in `shared` (at
most two sharers; existing ordinary text files modified in place, no adds, deletes,
renames, mode changes, symlinks or binaries). Shared overlap requires the combined
green check, so `--no-green` is refused. With a run open, each chunk declares its
`req` IDs. Run `green.sh` once on the merged result, then `verify-receipt.sh` per
chunk.

Go serial for one chunk, a count below the threshold, undeclared overlap, an invalid manifest, or no `treehouse`. A batch that edits the flow's own
machinery (`parallel-chunks.sh`, `codex-run.sh`, anything the dispatcher runs) must
be serial: Bash reads a script lazily by byte offset, so rewriting a running
dispatcher kills it.

## Run state and close

```bash
"$SCRIPTS/run-state.sh" init  "$(pwd)" <flow> "<goal>" --spec docs/specs/<plan>.md
"$SCRIPTS/run-state.sh" phase "$(pwd)" "<phase>" "<output>"
"$SCRIPTS/run-state.sh" item  "$(pwd)" <TYPE> "<text>"
"$SCRIPTS/run-state.sh" close "$(pwd)" "<outcome>" --spec docs/specs/<plan>.md
```

| Item type | Meaning |
|---|---|
| `BLOCKED-HUMAN` | needs a fact or reply only the user has |
| `PENDING-DECISION` | ready to act, needs their yes |
| `DEFERRED` | deliberately out of scope |
| `FAILED` | a lane died, work incomplete |

While a run is open, `codex-run --lane implement` requires `--req` and checks the
IDs against the run's spec. Close only when every item is resolved and the flow
reached its final phase; a run that died midway is abandoned (`/cstack:resolve`),
not finished. Runs idle for 7 days are abandoned automatically at session start.

`close` runs `flow-status.sh` and refuses (exit 5) on findings from this run:
implements with no later review, runs left open. Repo-wide backlog, a missing grill
verdict and changes no lane produced are NOTEs. Run it before saying you are done;
`--force` closes anyway.

**Sign-off.** Add `## Sign-off` to the plan, one line per requirement, copied
exactly, with pasted evidence:

```markdown
## Sign-off

- [x] <requirement, as written in the plan> — <evidence>
```

`close --spec` refuses (exit 6) when the section is missing or any `- [ ] ` line is
left; the gate matches single-spaced `- [x] ` / `- [ ] `. Append the closing
outcome to the committed plan; `.charles/` (run state, logs) is gitignored.

## Per-kind notes

- **Debug.** `commands/debug.md`: build the red loop on the exact symptom, rule out
  stale code or config, confirm the cause from source, then plan. Review asks "does
  this fix the cause and nothing else".
- **Polish.** One explore pass for gaps, must-haves and quality-of-life wins, one
  lens per call. Take the shortlist to the user, plan the survivor.
- **UI.** `/cstack:ui`. This one is a **router, not a flow**: `impeccable` owns taste. Route to
  one impeccable command; one explore lane for the mechanical audit only (token drift,
  off-scale spacing, dead styles with `file:line`); taste disagreements become
  `BLOCKED-HUMAN`. Contrast, focus, tab order and CLS must not regress; review for
  scope creep. Screenshots go to the user, never to a lane.
- **Release, ops.** `/cstack:release <semver>` and `:ops` own their steps.
  Never close, abandon or delete another repository's run without explicit human
  confirmation of repo, run id and action.
- **Fast.** `commands/fast-flow.md`: this loop on a small ask.

## Failure handling

Never do a failed lane's work inline (your own step-4 edits are not this): report
it and let the user decide. Cap green-fix cycles at 3, then `FAILED`, stop.
