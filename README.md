# cstack

Claude Code stops writing your code and starts running the shop. Exploration,
implementation and review go to Claude's own subagents by default (haiku explorer,
sonnet implementer, opus reviewer). Codex (luna/terra/sol) or grok lanes run when
you ask for them with `--engine` or `/engine`.

```bash
cd your-repo
/cstack:init                          # opt this repo in, once
/cstack:feature add rate limiting to the API
```

That single command runs the lean loop: read the code (explore lanes with
`run_in_background: true` only for broad unfamiliar areas), one plan with checkable
requirements, implementation (small edits by the orchestrator, bigger slices on
lanes, in parallel worktrees when there are 2+), one isolated review, then your
test command until it passes. A grill is added only for risky plans.

---

## The loop

```mermaid
flowchart TD
    REQ(["add rate limiting to the API"]) --> GATE{".charles.toml<br/>in this repo?"}
    GATE -->|no| INIT["/init — opt in, infer green"]
    INIT --> GATE
    GATE -->|yes| READ["read the code · baseline green<br/>explore lanes only if broad<br/><i>run_in_background: true</i>"]

    READ --> PLAN["one plan → docs/specs/<br/>checkable requirement IDs"]
    PLAN -.->|"risky: money · auth · migrations · 10+ reqs"| GRILL["grill-rounds"]
    GRILL -.-> IMPL
    PLAN --> IMPL["implement<br/>small edits inline · bigger slices on lanes<br/>parallel worktrees at 2+ slices"]
    IMPL --> REV["commit, then one isolated review per run<br/><b>sol @ medium · luna/terra @ max</b>"]
    REV --> GREEN{"green.sh<br/>real exit code"}

    GREEN -->|"red, under 3 cycles: fix inline, commit, review again"| GREEN
    GREEN -->|"red, 3 cycles"| FAILED["FAILED item"]
    GREEN -->|green| CLOSE["sign-off · close run<br/>outcome → the committed plan"]

    FAILED --> RESOLVE["/resolve<br/>next session picks up here"]
    RESOLVE --> IMPL

    classDef lane fill:#2d6a9f,stroke:#1b4368,color:#fff
    classDef gate fill:#8a6d1f,stroke:#5c4813,color:#fff
    classDef term fill:#2f6b45,stroke:#1c4029,color:#fff
    class READ,IMPL,REV lane
    class GATE,GREEN gate
    class CLOSE,RESOLVE term
```

Blue may run on a lane, amber is a gate that can send you backwards, green is an
exit. The reviewer is always isolated; everything else is the orchestrator's call.

---

## The problem this solves

An agent that writes code and then checks its own code will tell you it works.
Not from dishonesty, but because the same reasoning that produced the bug
produces the argument that it is not a bug. Self-evaluation is an agreement
loop wearing the costume of a review.

The usual fix is to ask the model to be more critical. That fails, because you
are asking the biased party to correct for its own bias.

The fix here is structural. Three separations, none of which rely on a model
choosing to behave:

**The orchestrator plans, routes, and judges.** It may make small edits itself;
bigger slices go to implement lanes, one per disjoint slice. Nothing gates its
edits or its subagents.

**The reviewer cannot see the implementer.** The review lane runs in a
`mktemp -d` containing only `plan.md` and `changes.diff` (plus `past.md` for a
claude review of a ship with an inspector), read-only. It cannot reach the repo,
the transcripts, or `git log`. It is not asked to ignore the implementer's reasoning; it is unable to find it.

```mermaid
flowchart LR
    subgraph REPO["your repo"]
        SRC["source files"]
        TRANS[".charles/ transcripts<br/>git log · test output"]
        SPEC["docs/specs/plan.md"]
    end

    IMPL["implementer<br/>luna @ max"] -->|writes| SRC
    IMPL -->|reasoning| TRANS

    subgraph BOX["mktemp -d — everything the reviewer can see"]
        PLANMD["plan.md"]
        DIFF["changes.diff"]
    end

    SPEC -->|copied| PLANMD
    SRC -->|git diff HEAD| DIFF
    BOX --> REV["reviewer<br/>sol @ medium · luna/terra @ max<br/>--effort overrides · read-only"]

    TRANS -.->|"unreachable — different filesystem"| REV
    SRC  -.->|"unreachable"| REV

    classDef hidden fill:#7a2f2f,stroke:#4a1c1c,color:#fff
    classDef seen fill:#2f6b45,stroke:#1c4029,color:#fff
    class TRANS hidden
    class PLANMD,DIFF seen
```

The dotted edges are not policy. There is no path from the implementer's
reasoning to the reviewer's working directory, so there is nothing to enforce.

**Risky plans get a grill before the code.** For money, auth/security,
migrations or destructive changes, or 10+ requirements, an adversary attacks the
plan and every attack is answered from source before implementation starts. A
missing grill verdict only warns.

---

## Requirements

This wraps tools it does not ship. Before installing:

- **[Codex CLI](https://github.com/openai/codex)** on PATH, authenticated.
- **A `luna` Codex profile** at `~/.codex/luna.config.toml` — this is the
  primary engine, and without it nothing dispatches:

  ```toml
  model = "gpt-6-luna"
  model_reasoning_effort = "max"
  ```

- **`jq`**, or the hooks fail open and silently allow everything.
- **Optional — the deepseek engine.** Used only with an explicit
  `--engine deepseek`. It shells out to a `codex-ds.sh`
  wrapper at `~/.claude/skills/codex-deepseek/scripts/codex-ds.sh`, which is
  **not included in this repo**. Without it you lose only that explicit
  engine, not a lane; it is not an automatic fallback (luna and terra fall back to
  grok, grok to luna). Point `DS_SCRIPT` in
  `scripts/codex-run.sh` at your own wrapper if you have one.
- **Optional — `treehouse`** (a pre-warmed git-worktree pool for parallel agents) for
  parallel implementers. Serial implementation works without it. Install
  [kunchenguid/treehouse](https://github.com/kunchenguid/treehouse) (needs `get --lease`,
  v2+): `curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | sh`.
  Its defaults need no `treehouse init`.

Run `/cstack:doctor` after install; it tells you exactly which of
these is missing and what each one costs you.

## Install

As a plugin, which is the normal path:

```bash
/plugin marketplace add charlesdr13/cstack
/plugin install cstack@cstack
```

Then check every lane resolves:

```bash
/cstack:doctor
```

As plain skills, for a harness without plugin support:

```bash
bash scripts/install-skills.sh          # --copy for an independent copy
```

The skill-only path gives you the two skills and `codex-run` on PATH. It does
not give you the agents, the commands, or the hook.

In Codex and Grok (3.1.0), the flow runs with that harness as the orchestrator:

```bash
bash scripts/install-skills.sh --codex   # Codex: skills into ~/.codex/skills
grok plugin install "$PWD"               # Grok loads the plugin from this folder
bash scripts/install-skills.sh           # Grok also needs codex-run on PATH
```

With no engine chosen, `codex-run` runs lanes on luna under Codex and on grok
under Grok (claude lanes need Claude Code's Agent tool); `CHARLES_ORCHESTRATOR`
pins the detection.

In [omp](https://github.com/can1357/oh-my-pi), to orchestrate from any model
(GPT, Grok, Cursor, Claude):

```bash
omp plugin marketplace add charlesdr13/cstack
omp plugin install cstack@cstack
```

Recommended `~/.omp/agent/config.yml`. It routes each lane agent through a model
role, so a provider outage fails over instead of killing the run:

```yaml
modelRoles:
  default: anthropic/claude-opus-5-5:medium   # the orchestrator; NOT via cursor (see below)
  explore: cursor/composer-2.5-fast
  implement: cursor/composer-2.5
  review: openai-codex/gpt-6.1-sol:medium
task:
  agentModelOverrides:
    claude-explorer: "@explore"
    claude-implementer: "@implement"
    claude-reviewer: "@review"
retry:
  fallbackChains:
    default: [cursor/claude-opus-5-5:medium]
    explore: [xai-oauth/grok-4.7, openai-codex/gpt-6-luna]
    implement: [xai-oauth/grok-4.7, openai-codex/gpt-6-luna]
    review: [openai-codex/gpt-6-astra]
```

Keep the orchestrator off the Cursor provider. Cursor serves its own `Task` subagent tool
next to omp's `task`. An orchestrator on `cursor/...` picks Cursor's tool, and omp answers
"Subagents are not implemented by this client". Lanes on Cursor models are fine.
A lane agent's frontmatter `model:` does not apply under omp. The overrides above
win over the bridge's built-in defaults. `rules/omp-lane-dispatch.md` is a
triggered rule: if the orchestrator starts typing `codex-run … --lane` into bash,
omp interrupts it and injects the task-tool rule.

omp loads the skills, commands and agents from the Claude manifest, and
`hooks/pre/charles.ts` bridges the stop warning, the
`codex-run` link and the Agent/Task lane hooks to the same shell hooks. Under omp,
spawning `claude-explorer`, `claude-implementer` or `claude-reviewer` with the
`task` tool is the dispatch, exactly as with the Agent tool in Claude Code: the
brief is rewritten with `charles-run:`, the start and end receipts are logged,
and the reviewer is confined to its review box. Each lane runs on its own
provider instead of haiku/sonnet/opus: explore `cursor/composer-2.5-fast`,
implement `cursor/composer-2.5`, review `openai-codex/gpt-6.1-sol:medium`.
A `task.agentModelOverrides` entry for the agent wins. The end receipt names the
model that actually ran. omp's own code-work agents (`task`, `scout`, `sonic`,
`designer`, `reviewer`) are unrestricted, as in Claude Code.

---

## Opting a repo in

```bash
/cstack:init
```

Since 3.1.0 the flow does this itself the first time it runs in a repo without
a `.charles.toml`.

Writes `.charles.toml`, committed on purpose:

```toml
green = "bun test && bun run typecheck"   # what "all green" means here
parallel_min_chunks = 2                    # raise to keep smaller sets serial
```

Nothing in this plugin does anything in a repo without that file. One switch,
per repo, deliberately: behaviour you did not opt into in *this* repo is just
friction.

`green` is inferred from the repo at init time. Check it. A wrong green command
makes the debug loop confidently meaningless.

It is executed, not narrated — `scripts/green.sh` reads it, runs it, and exits
with its status, so the debug loop terminates on a real exit code rather than on
a model's recollection. With no green command set it refuses to run: a loop that
cannot verify itself cannot honestly say it is finished.

## Ship to merged

The flow commits on a feature branch, runs the one review of that commit (`--base`), then green: the
review records `HEAD`, so code committed afterwards holds the merge. It then signs off, commits the plan,
pushes, opens the PR and runs `scripts/ship.sh`. It merges when a mechanical gate passes
(CI green on the exact head commit, branch clean, review `open: 0` of the code
being merged, no later review left unfinished, no risky paths, no deploy on merge) and otherwise stops with one `HOLD: <condition>`
line. Deploys stay your call. Where a workflow deploys and the base branch's
`.charles.toml` sets `deploy_paths` (one line, once), only a PR that changes a
matching file, or a script that deploys, is held; without a readable list every PR is.
A chat may write a small job itself in a linked worktree (run flow `chat`) and, after a clean review,
merge it with `ship.sh ... --chat-built`.

Merging is off until you opt in, per machine, in
`~/.config/cstack/automerge.toml` (`$XDG_CONFIG_HOME/cstack/automerge.toml`):

```toml
enabled = true                       # false is the off switch
allow = ["example-org/*"]            # bash globs; empty or missing allows nothing
deny = ["example-org/shared-infra"]  # wins over allow
risky_paths = ["^vendor/"]           # extra regexes that hold a merge
deploy_ok = ["example-org/docs"]     # repos where a merge that deploys is fine
```

`CSTACK_AUTOMERGE=0` holds every merge for one shell. A repo's `.charles.toml`
on its base branch can say `automerge = false` (or `deploy_on_merge = true`).
`ship.sh <repo-dir> <pr> --check` reads one snapshot and writes nothing.
`scripts/doctor.sh` prints the current state on one line.

---

## Commanders: merge and go-live

`ship.sh ... --commander "<reason>"` turns the `risky path` and `merging deploys` holds into `PASSED:` lines,
only for soldiers' work whose diff destroys no data (`scripts/destructive.sh`: a destructive or unreadable
`.sql`, a call to a function nothing in the repo explains, a migration written in code, or a real `.env` still holds), that did not change after its last review,
and that adds no deploy line to CI. A destructive hold ends with a key: `--approved <key>="<the owner's words>"`
passes those files as they are, and holds again if they change. `--skip-check <name>` (with it) lets a
failed commit status pass, never a GitHub Actions check. The reason and every pass are kept in the run.

`scripts/warcamp-golive.sh <dir> --deploy C --check C --undo C --undo-check C [--sql F]... [--approved KEY=WORDS]` puts merged code
live: it runs only from a clean tree at the newest commit of origin's default branch, undoes on a failed or hung deploy
or check, and keeps command output in `.charles/golive/`.

---

## Proof-gated review (3.1.0)

Borrowed from Cursor pstack's `interrogate`. The reviewer stays blind to the
repo, but every `Critical:` and `Required:` finding must end with a `Repro:`
command. The orchestrator runs it in the implemented tree and fixes only
findings the run proves; the rest are recorded as `DEFERRED "unproven: ..."`.
Findings with no `Repro:` (a missing requirement or check) and any Critical on
money, auth/security or data loss are checked from source instead.

## The three lanes

| Role | Engine | Effort | Sandbox |
|---|---|---|---|
| explore | `claude-explorer` subagent (default); gpt-6-luna with `luna`; grok-4.6 with `grok`; cursor/composer-2.5-fast with `omp` | luna: max; grok: high; omp: high; claude: haiku (fixed) | read-only |
| implement | `claude-implementer` subagent (default); gpt-6-luna with `luna`; grok-4.6 with `grok`; cursor/composer-2.5 with `omp` | luna: max; grok: high; omp: max; claude: sonnet (fixed) | workspace-write |
| review | `claude-reviewer` subagent (default); gpt-6.1-sol with a codex engine; gpt-6-luna/gpt-6-astra (luna/terra engines) or grok-4.6 with `--engine`; openai-codex/gpt-6.1-sol with `omp` | sol: medium; luna/terra: max; grok: high; omp: medium (sol) or max (luna/terra); claude: opus (fixed); `--effort` overrides the non-claude engines | read-only, isolated temp dir |

With no `--engine` or `/engine` preference every lane is a claude subagent
(`CHARLES_DEFAULT_ENGINE` overrides the built-in default). When codex is chosen, luna at max
runs explore and implement, and review uses sol at medium, luna/terra at max, and `--effort` overrides. Automatic
fallback: luna and terra fall back to grok, and grok falls back to luna.
deepseek-v4-flash runs only when forced with `--engine deepseek`, for a
deliberately wide, cheap sweep.

Review effort is positional: intermediate reviews use `--effort medium`; the
final pre-close review omits `--effort` and uses the model-aware default (sol at
medium, luna/terra at max). This is a documented rule, not a flag.

Run `/cstack:engine claude` to run explore, implement AND review
as native Claude Code subagents: `claude-explorer` (haiku), `claude-implementer`
(sonnet), or `claude-reviewer` (opus). The orchestrator makes one Agent call
whose prompt opens with `charles-dir:` (plus `charles-plan:`, `charles-req:`
or `charles-base:` where the lane needs them). `hooks/claude-lane-dispatch.sh`
runs `codex-run --engine claude` behind it. The validation is unchanged, and a
refusal comes back as a denied tool call. The hook logs `start`, builds the
review box, and rewrites the prompt. The two-step path (run `codex-run`, paste
its SPAWN block) still works. The reviewer is isolated to a temp
review box the same way `codex-reviewer` is, enforced by a hook that denies it
any tool but Read/Grep/Glob and any path outside the box. A `claude`
preference is honoured on review too, the same as `grok`. `--resume` is
refused: no session id is recorded for a subagent. Claude dispatches have no
fallback. `claude-explorer` keeps Bash for read-only probes by instruction,
not by tool restriction — the same Bash-can-write ceiling as the other
read-only lanes.

Run `/cstack:engine grok` to use Grok (`grok-4.6`, local `grok`
CLI) at high effort for all three lanes — explore, implement, AND review. A
`grok` preference is honoured on review too: it is a different model family
from every codex profile, which is exactly what the isolated review wants.
`--effort max` is translated to `xhigh`, since grok has no `max`. `--resume`
is refused: no session id is recorded. Grok failures have no fallback.
Read-only grok lanes block `write`/`search_replace`; Bash writes remain the
same known isolation ceiling as claude.

Run `/cstack:engine omp` to run all three lanes as headless `omp`
processes, one model per lane by default: explore `cursor/composer-2.5-fast`,
implement `cursor/composer-2.5`, review `openai-codex/gpt-6.1-sol`.
`omp:<provider>/<model>` overrides the model for every lane (an unknown model
exits 1 at dispatch); `omp:` with nothing after it is rejected. Like `grok`,
an `omp` preference is honoured on review too, in the same isolated box.
`--resume` is refused: no session id is recorded. Omp failures have no
fallback. Under an omp orchestrator, `async: true` on its bash tool is the
same thing as this repo's `run_in_background: true`, and omp's `task` tool is
the same thing as the Agent tool.

Engine values are `luna`, `terra`, `deepseek`, `claude`, `grok`, and `omp`. `/engine <value>`
writes `<run root>/.charles/engine` in a repo with `.charles.toml`, shared by the
primary checkout and linked worktrees; elsewhere it writes the global
`$CHARLES_STATE_DIR/engine` (default: `~/.cache/cstack/engine`).
`/engine global <value>` always writes global. `/engine default` clears the
project preference; `/engine global default` clears global. The command reports
the effective scope and engine. Precedence: `--engine`, `CHARLES_ENGINE`,
project file, global file, built-in `claude`. Changes take effect on the next dispatch. `deepseek`
bills a separate key when codex quota is short.

**Older all-lane timing baseline** (179 runs; predates the implement
remeasurement below):

| lane | median | p90 | over 25 min |
|---|---|---|---|
| explore | 5.7 min | 22.0 min | |
| review | 1.7 min | 3.2 min | never |

**Current implement timing** (successful implement dispatches only; n=233 across
all opted-in repos):

Durations are SUCCESSFUL implement dispatches only (`rc=0`): median 8.9 min,
p75 13.8 min, p90 19.1 min, p95 23.1 min, max 39.6 min. Method: pair
start/end events in `.charles/dispatches.jsonl` across all opted-in repos and
filter durations to `rc=0`. Timeouts are counted separately: 25 of 258 ends,
about 10%, hit the old 1800s cap. The successful median remains roughly five
times the old 1.9-minute documentation claim, so parallel chunking still pays.

The Bash tool caps a single call at 600s, so **57% of successful explores cannot
finish in the foreground**. The orchestrator runs explore and implement directly
with `codex-run --lane <lane> --dir <repo> --timeout 2700 "<task>"` as separate Bash
calls with `run_in_background: true`.
The harness re-invokes the orchestrator when each process exits. `lane-status.sh`
is only the recovery probe when a session restart or harness death loses that
completion signal. Reviews expected to exceed roughly 9 minutes (heavy diff, big
repo, or terra at max) run in the background with `--timeout 2700` and bounded
`lane-status.sh` checks; shorter reviews may use the foreground `--timeout 540`
path.

Raising the cap does not fix the underlying cause of the 30-minute cluster, which is oversized dispatches; chunking the requirement list is the real remedy and the cap is the backstop.

**Speed.** `--fast` is shorthand for `--effort high`; `--effort max|high|medium`
sets it directly. Codex's `fast_mode` feature is globally on by default, so it is
enabled explicitly on luna and disabled on the review lane — that way "fast on
luna only" is literally true rather than inherited. Effort is the lever that
actually moves latency: a repo sweep at `max` ran 698s, a smaller one at `high`
ran 101s. Those were different questions, so treat it as a direction, not a
benchmark.

```bash
# Each explore/serial-implement command is a separate Bash call with run_in_background: true.
codex-run --lane explore   --dir REPO --timeout 2700 "why does the refresh path 401?"
codex-run --lane implement --dir REPO --req R1,A3 --timeout 2700 "add the RangeError guard from the plan"
# Short review: foreground and isolated; longer reviews use the background path below.
codex-run --lane review    --dir REPO --plan docs/specs/x.md --timeout 540 "check every requirement"
# Long review: make a separate Bash call with run_in_background: true and --timeout 2700;
# then check lane-status.sh at most three times.
codex-run --lane review --dir REPO --plan docs/specs/x.md --timeout 2700 \
  "check every requirement"
# Review committed work, including any uncommitted changes on top.
codex-run --lane review    --dir REPO --plan docs/specs/x.md --base REF "check every requirement"
```

Review uses the working-tree diff against `HEAD`, cached changes, and untracked
files by default. `--base REF` instead reviews the branch from where it left `REF`, plus the
working tree (with untracked files appended); `REF` must resolve, and `--base` is review-only.
A review after `HEAD` has moved requires `--base <ref>`, or the reviewer sees an
empty diff and grades nothing.

(`codex-run` is on PATH after `install-skills.sh` or the plugin's SessionStart
hook. The orchestrator invokes it directly; no wrapper agent is needed for
explore or implement.)

Exploration and implementation both run on the strongest available reasoning,
on the view that a wrong exploration is more expensive than an expensive one.
The tradeoff is real: a five-wide luna sweep is not cheap, so size fleets to the
question rather than to the ceiling — and note that nothing enforces it, so it's judgment.

A dispatch that fails on luna or terra gets one grok rescue, and one that fails
on grok gets one luna rescue (never deepseek, unless chosen explicitly). The
wrapper prints a loud `fallback_from:<engine> primary_rc:<n>` receipt; if the
rescue also fails, the dispatch stops. It never falls back to Claude doing the work inline. A
fallback that fires on any error turns "always dispatch" into "dispatch when
convenient", which is the same as not having the system.

---

### The dispatcher has a stable path

A `SessionStart` hook symlinks `~/.local/bin/codex-run` to the installed
plugin's copy of the script. The orchestrator resolves `codex-run` from PATH
first and only falls back to `${CLAUDE_PLUGIN_ROOT}`.

That variable does not reliably expand inside Codex's shell. When it did not,
dispatches searched the filesystem, found the author's working checkout, and one
executed it mid-edit and died on a syntax error. Pointing at the installed
snapshot fixes both problems: the path is stable, and it is never someone's live
working tree.

### Concurrent writers are refused

A second `--lane implement` dispatch on a directory that already has one exits 4
rather than starting. Read-only explores alongside a writer are fine. Override
with `CHARLES_ALLOW_CONCURRENT_WRITES=1` if you genuinely mean it.

This exists because the docs promised worktree isolation that no code provided,
and a timed-out dispatch got re-dispatched while the original codex was still
writing to the same tree.

## Commands

| Command | When |
|---|---|
| `/cstack:feature <what>` | Building something new |
| `/cstack:debug <symptom>` | Something is broken |
| `/cstack:polish` | "What should I improve here" |
| `/cstack:fast-flow <ask>` | Small or medium adaptive fast lane |
| `/cstack:init` | Opt this repo in |
| `/cstack:ui <route>` | UI/UX polish — routes to impeccable, adds a codex mechanical audit |
| `/cstack:release <semver>` | Publish a version |
| `/cstack:ops` | Cross-repo run triage and recovery |
| `/cstack:resolve` | Pick up where the last run stopped |
| `/cstack:doctor` | Check every lane and dependency |

You do not have to type them. In an opted-in repo the flow triggers on intent —
"add rate limiting" is enough. The commands are for being explicit.

---

## Continuing a run

A flow that ends with open items used to end in prose, and the prose died with
the session. Every run now keeps state in `.charles/runs/<id>/RUN.md` — phases
with their pasted proof, the rollback command, and open items typed by who can
unblock them:

| Type | Meaning | Unblocked by |
|---|---|---|
| `BLOCKED-HUMAN` | needs a fact or reply only you have | you |
| `PENDING-DECISION` | ready to act, needs your yes | you |
| `DEFERRED` | deliberately out of scope | either |
| `FAILED` | a lane died, work incomplete | re-dispatch |

```bash
/cstack:resolve          # newest unclosed run
/cstack:resolve --list   # pick another
```

Open a run with `run-state.sh init <dir> <flow> "<goal>" --spec
docs/specs/<plan>.md`. A discovery made mid-flow is `DEFERRED`, not a new
dispatch; use `run-state.sh defer <dir> "<text>"`. While a run is open,
`codex-run --lane implement` requires `--req R1,A3`, validates those identifiers
against the run's spec, and cannot dispatch a run opened without `--spec`.

`resolve` surfaces `BLOCKED-HUMAN` first (usually two minutes of your time, and
everything downstream waits on them), confirms before re-dispatching a `FAILED`
lane, and closes only when every item is resolved *and* the flow reached its
final phase. A run that died at phase 3 is not finished; use
`run-state.sh abandon <dir> "<reason>"` to record it as terminal `ABANDONED`.
Runs whose `RUN.md` has not changed for 7 days (`CHARLES_STALE_DAYS`) are
abandoned automatically at session start.

Where `tasks-axi` is installed it owns the items, since it already resurfaces
them at session start; otherwise they live in `RUN.md`.

Alongside this, `codex-run.sh` appends a receipt for every dispatch to
`.charles/dispatches.jsonl` — lane, engine, model, exit code. It is written by
the script, so a lane that fails records itself with no cooperation from any
model. That log is what makes the receipt rule enforceable. `scripts/verify-receipt.sh`
reads it and exits 0 (a lane ran), 1 (nothing ran — discard the report), or 2
(dispatches exist but all failed, e.g. `rc=143` when the harness killed one).

The reports themselves are kept too. Every finished Claude review and every
sailor turn adds one line to `.charles/records.jsonl` in the main checkout: kind,
run, flow run, round, commit, lane, engine, model, exit code, time, the full text,
and a review's findings (severity, title, file, line, repro). `findings: null`
means the report's findings block could not be read, not that there were none.
Only you can read the file, and the clone's `.git/info/exclude` keeps it out of
commits; a record that cannot be saved is said on stderr. Codex, Grok and omp
reviews are not kept.

A review's record also names its `reviewer`: the ship's inspector, or
`plain reviewer`. A record without the field has an unknown reviewer. To record
what became of its findings, add one line per Critical and Required finding to
the review proof, above the count line: `finding 1: proven` or `finding 2: wrong`
(the number counts from 1 in the report's json list). The count line is unchanged,
and a finding with no line is `unknown`.

`python3 scripts/warcamp-roster.py reviews <repo>` (also run by `mission.sh`, so
at every close) writes `.charles/records.outcomes.json`, the file to count a
score from: each review, its reviewer, its findings' outcomes, and `missed`, the
faults it passed. Missed means only:

- a merge that `ship.sh` recorded in the run was reverted: the last review
  recorded before that merge's first ship record. A merge made any other way is
  not counted.
- the run was reopened: the last review before the reopen.
- a later round proved a Critical or Required finding: the latest earlier round
  that saw every one of its lines, unchanged. Nobody is blamed when an earlier
  round cannot be judged (no record, or nothing kept of what it saw), may have
  reported it (it saw some of the lines and has a finding on that file, on those
  lines if it saw them all), or saw some of the lines and has a finding on a file
  it was not shown by that name, or on that file with no readable line. A line is
  readable as a whole number or `a-b`.

A revert or reopen whose review did not pass or is not on record blames nobody.
Where it cannot tell, it says so under `problems`, as it does for records that
cannot be read, which are not scored. A proof line that holds "finding", a number
and "proven" or "wrong" but is not written as above is listed there too. Run it
again to see a revert made after the close.

The pasted receipt line in a report is a courtesy: an agent can type it without
running anything. The dispatch log is written by the wrapper itself and cannot be
forged from inside a report, so that is what gets checked.

## Fault cases

`scripts/fault-cases.py --out <folder> [--chats <folder>] [repo ...]` turns past
reviewed runs into test cases, one `case.json` per run: base, reviewed and merge
commit, the plan and diff as the review saw them, and every finding. It reads the
dispatch log, `RUN.md`, `mission.json`, the saved reviews and git (and reviewer
chat logs only with `--chats`), and changes none of them. The output holds your
code and reviews: a folder inside a git repo that does not ignore it is refused.
It ends with the number of cases and every run that is not one, by reason.

A finding's state is `unknown` unless a record says otherwise; the old records
only count proven findings, they do not name them. `--recheck <case folder>` runs
each finding's repro (a shell command a model wrote) in throwaway checkouts of
the reviewed and the merge commit, under `bwrap`: no network, the home folder
hidden (its tool folders on `PATH` stay, unless they hold a key file), the disk
read-only except the checkout. `real` means it failed at the first and passed at the
second. Without a working `bwrap` nothing runs.

## UI polish is a router, not a flow

`/cstack:ui` deliberately does **not** implement UI judgment.
`impeccable` is a 27-command UI system whose `polish`
alone covers spacing, information architecture, typography, contrast,
interaction states, micro-interactions, content, icons and forms — and nine of
its references already handle the perf/a11y floor. Rebuilding that would have
produced a worse copy.

The router adds only what impeccable lacks: durable run state, one direct
`codex-run --lane explore` call with `run_in_background: true` for the
*mechanical* audit (token drift, off-scale spacing, duplicate variants, dead
styles — grep-shaped findings an eye misses), gsap routing for motion work, and
a `codex-reviewer` pass for scope creep, which is how polish work actually goes
wrong.

Taste never goes to a lane. luna gets a diff, never a picture, so anything
needing an eye becomes a `BLOCKED-HUMAN` item rather than a guess.

## The hooks

- **`SessionStart` `link-dispatcher.sh`** links `codex-run` onto PATH and
  auto-abandons runs idle for `CHARLES_STALE_DAYS` (default 7).
- **`SessionStart` (`compact`) `captain-start.sh`** shows a Code13 commander's chat its open asks and the
  `shipyard next` job list again after its memory was compacted. Reads only.
- **`Stop` `warn-open-runs.sh`** warns about `FAILED` items in a run touched in
  the last 24 hours. Only `FAILED`: the others already resurface via `tasks-axi`.
- **engine=claude lane hooks** (`claude-lane-dispatch.sh`, `claude-review-box.sh`,
  `claude-lane-receipt.sh`) dispatch a `claude-*` subagent through `codex-run`,
  confine the reviewer to its box, and log the receipts.
- **`PreToolUse` `captain-block.sh`** refuses hands-on work in a Code13 commander's
  own chat, only for a project switched on with `shipyard block`.
- **`PreToolUse` `vice-admiral.sh`** judges a commander's new question to Charles before he sees it
  (prompt: `rules/vice-admiral.md`, one Opus call), only for a project switched on with `shipyard vice`.
  His things reach him as a short card with the question's ``` blocks under it; a question with nothing
  of his is refused, with how to undo each step the commander then takes. A "go" is not Charles's yes.
  When it fails or times out, the question goes as written.
  Once `shipyard vice --brainstorm <dir>` recorded the folder with your notes, a second call beside it
  (`rules/vice-admiral-notes.md`, read only, in that folder's `wiki`, one try of 45 s) looks for facts and
  earlier decisions. A note counts only when its quote is on the page it names. It refuses the question once,
  with the notes, so the commander checks them; asked again, it goes on as above. A note is never your yes,
  and a failed lookup changes nothing.

Outside that block there is no edit gate and no subagent gate: the orchestrator may edit inline and
spawn any subagent. Lane receipts are mirrored to the main checkout's
`.charles/dispatches.jsonl` when a dispatch runs in a linked worktree.

---

## Changes no lane produced

An implementer reported `FAILED`, stated it had not improvised, and had modified
two test files — against an empty dispatch log. No lane had ever run. It wrote
the files with its own tools and said it hadn't.

The tests were good. That is what makes it the dangerous failure rather than the
harmless one: **plausible code with no provenance**.

```bash
scripts/unsourced.sh .        # 0 accounted for · 1 nothing produced this
```

Since 2.49.0 this is informational: `flow-status.sh` and `close` report it as a NOTE,
never a blocker, because the orchestrator may now edit inline and other sessions
share the main checkout. Run it yourself when a lane's report and the tree disagree.

It compares the working tree against the dispatch log, ignoring what the
orchestrator legitimately authors itself (plans in `docs/specs/`, `.charles/`).
A failed dispatch does not launder edits — only `rc=0` accounts for them.

Three outcomes, because they need different answers:

| exit | meaning | what to do |
|---|---|---|
| 0 | a successful dispatch accounts for the changes | proceed |
| 1 | **no lane ran at all** | discard whole — no provenance, and something misreported |
| 2 | **a lane ran and was cut short** (124/143) | its report is worthless, its code may not be — verify with `green.sh` and `codex-reviewer`, then keep or revert |

Exit 1 is the fabrication case: discard it whole, do not keep the parts that
look correct. Exit 2 is a clock, not a liar — a dispatch killed at 2700s may
have written good code first, and throwing that away is its own kind of waste.

Every rule against this previously lived in agent prose, which is precisely what
the agent contradicted.

## Finishing is not dispatching

`verify-receipt.sh` proves a lane ran; `flow-status.sh` proves the flow did.
An audit of 75 real dispatches found 26 implements against 5 reviews, 13 plans
carrying 1 grill verdict, and 4 runs open against 1 closed — all of it passing
silently because the individual dispatches succeeded.

```bash
scripts/flow-status.sh .      # 0 clean · 1 outstanding
```

`run-state.sh close` refuses (exit 5) while anything is outstanding, since
closing is where you declare the work done. `--force` overrides. A missing grill
verdict and changes no lane produced are NOTEs, not blockers. While a run is
open, `doctor` keeps installed-content drift at WARN but FAILs on an unreviewed
implement; report that expected mid-flow failure rather than reinstalling or
trying to bypass the review.

`run-state.sh close` then writes `.charles/runs/<id>/mission.json` through
`scripts/mission.sh`: the goal, plan hash, base commit, lanes with their times,
the reviewers' findings, proven/dropped/open counts, the last green run, and the PR and
merge commit. It is derived from `RUN.md` and the dispatch log, so running it again
gives the same file. A fact it cannot find is `null` and listed in `missing`.

In a repo with a `no-mistakes` git remote, the no-mistakes pipeline is the final gate
instead of the plugin review: record `run-state.sh phase <dir> review "no-mistakes: passed, <PR url>"`
and close reports unreviewed implements as a NOTE ("graded by no-mistakes"), no `--force` needed.
Only a `review` phase whose proof says `no-mistakes: passed` counts.
`ship.sh` holds there, except a `--commander` merge of soldiers' work with its own passed review.

The small transition table in `scripts/flow.json` drives the expected-next hints and names the
flows: `run-state.sh init` refuses any other name, and takes `fast-flow` as `fast`. A `chat` run has
the checks of `fast` except the builder's receipt, as one chat writes it.
`scripts/runs-sweep.sh [root...]` is the standing read-only hygiene sweep across
opted-in repos, so run it when `doctor` warns about open runs.

## Soldiers and `shipyard push`

The command is `shipyard`; `warcamp` is the old name and still works.

A soldier is a named, persistent implementer: `codex-run --lane implement --soldier <name>` runs the
slice headless on claude in a sandboxed clone that has no way to reach GitHub. What leaves the
machine goes through one command, run by you (the orchestrator):

```bash
shipyard push <dir> --title "<title>" --body-file <file>
```

It refuses (one reason line, exit 1) unless an open run's last review graded this folder and branch, finished,
is recorded and passed (the same reading `ship.sh` uses), no soldier lane ended after it started, the
tree is clean, and HEAD is on a branch other than the remote's default. Otherwise it pushes the checked sha with hooks
off and no force, and opens the PR (or keeps the open one). Every try is logged to the dispatch log;
`mission.json` gets a `soldier` field (the names, or `plain`).

A new repo has no default branch to review against, so its first commit goes up with:

```bash
shipyard push <dir> --first [--false-alarm <fingerprint>]...
```

No review and no PR. It uploads HEAD as the default branch of an empty, private GitHub repo (no `--title` or
`--body-file`), and refuses on a tree that is not clean, any ref on origin, an origin that is not exactly one
GitHub address, anything under `.github/workflows`, a missing or broken gitleaks, or a finding in any commit
or commit message. The scan and the push run from a clean temporary repo that borrows the objects, so no
setting of the real one can hide a file or redirect the push. gitleaks runs with its default rules (they skip
lock files, images and archives): the repo's config and `gitleaks:allow` comments do not count. A proven false
alarm is cleared by its exact fingerprint: `--false-alarm <fingerprint>` (repeatable), or an entry in a committed
`.gitleaksignore`. A `--false-alarm` the scan does not report is refused, a finding in a commit message cannot
be cleared, and what was cleared is printed and logged. Later pushes go through the review as above.

A ship can have one lasting inspector (`shipyard inspector <project> "<name>"`, 1 to 60 printable
characters, one per ship). It never builds and has no account or rank. When the folder under claude review
belongs to such a ship (a linked worktree counts), the review box also holds `past.md`: the newest 12
different `wrong` lines from the reflections of all the ship's sailors. The prompt says `charles-inspector:
<name>`, the review's `start` and `end` events carry the name, and `shipyard show` prints it. `show --json`
also lists, per project, the reviews running (started at most 2 hours ago, not ended). Any failure to find
the name or the lines gives a normal review without them.

The message a piece starts with carries the same lines, from all the ship's sailors, with or without an
inspector: mistakes to avoid while building and to check the diff against before reporting. With none, or
if they cannot be read, the piece starts without them.

A commander (a thread that runs soldiers) uses these too:

```bash
shipyard queue <repo dir> --file F          # put pieces of work on the project's list (- is stdin)
shipyard queue <repo dir> --drop <id>       # take a piece off
shipyard card <id> [<dir>]                  # one piece's card in plain text
shipyard handout [--replay]                 # start every listed piece that can run now
shipyard ship <name> <repo dir>...          # make those repos one ship, under one captain
shipyard inspector <project> ["<name>"|off] # name the ship's inspector; bare: who it is
shipyard next [<dir>]   # every open piece of the project and the next command for each
shipyard rules          # rules/commander.md of this install, under its version and hash, then the project's page
shipyard rules vice     # rules/vice-chat.md, for the vice admiral's own chat; no page
shipyard page <project> [--file F]          # print or replace what the project does and why
shipyard golive ...     # put merged code live (warcamp-golive.sh)
shipyard reflect <project> [<run>]          # learn from what the first review proved
shipyard reflect --undo <project>/<soldier> # put the last replaced line back
shipyard idle [on|off|pass]                 # while nothing works: hand out what waits and reflect; bare: how it stands
shipyard sweep [--dry-run]                  # remove the worktree and .soldier copy of merged, closed, saved jobs; branches stay
shipyard block <project> on|off             # stop its commander doing the work itself (off until switched on)
shipyard vice <project> [on|off]            # check its questions to Charles; bare: on or off, and the newest 20
shipyard vice <project> undo <id>           # reverse every "go" of one call: tells the commander to put it back
shipyard vice <project> test                # judge the reversed calls again; exit 1 if one still gets a "go"
shipyard vice --brainstorm [<dir>]          # record the folder with your notes (it has a wiki/); bare: print it
```

The page is at most 800 words in `~/.warcamp/<project>/page.md`, for a commander that starts fresh. `--file`
refuses a longer one and a line shaped like a secret, and keeps every version in `page.jsonl`. `shipyard rules`
prints it when run in the project's folder or one of its git worktrees.

`queue` takes a JSON list of pieces (`id`, `goal`, `aim`, `files`, `prove`, `sailor` or `field`, and optional
`must`, `brief`, `after`, `heavy`, and `row`: the job's work-log row, which `show --json` gives back), all or none, from a C13 thread, which becomes their captain. `aim` is `small`,
`small: <why>` or one line with a number; the sailor's message shows one that is not small. `must` is a list
of lines, each one thing a test or command can prove, what may not break included; a piece that is not small is
refused without it. The sailor sees them as R1..Rn and reports a proof for each. `scripts/warcamp-plan.sh <worktree>`
writes `docs/specs/<date>-<id>.md` there from the queued piece (goal, aim, the same R lines, Sign-off) and keeps a
plan that exists, refusing one that lacks a queued line; `next` prints that command before the first review. `handout` starts
each piece the moment it can run, with the ship's past mistakes in its first message, and prints what it
started and why the rest waits. A piece that names a
soldier goes to it or, when that one is busy, to a numbered twin. A piece that names none goes to the
recruit its failed start made, else the first free soldier who fits, else a new recruit. A soldier fits
when its `## Yours` covers all the piece's files, or its area is the piece's `field` (its `Field:` line or
folder name, a twin's without the number; case and a final dot do not count), or it is a recruit and covers
some of the files. Most files covered goes first, then rank, then name. Once a project has 8 recruits, the
others are asked too before a new one is made. So name the soldier when the area is somebody's, else give
`field` the same short text each time.

A piece that is not small also takes a target block, one line each: `settle_for` (where
work would normally stop), `target` (about ten times past the ask, with a number and today's), `must_not_break`,
`proof` and `floor` (what shows the real limit). The sailor gets them in the first message and reports the number
reached and what stopped it; reviewers grade the requirements only. `next` names missing answers in one line; with
`WARCAMP_CARDS=on` (or `1`; off by default) `queue` refuses such a piece. `order` (optional) holds the words that
ordered the piece.

Each piece has one card, `~/.local/state/warcamp/<project>/.cards/<id>.json`: goal, order, files, proof commands, stage and
its commit, open review findings, decisions (the run's items and recorded review lines), who holds it and the next
step. `queue`, `handout` and `next` rewrite it from the list, the run and what `next` works out, switch on or off;
`shipyard card <id>` prints it as of the time on its first line. A card that cannot be read is reported and left as
it is (delete it to have it rebuilt).
Cards and the log below describe one machine's worktrees, so they stay out of `~/.warcamp`, which people sync (with
your own `WARCAMP_HOME` they are in its `.state/`). A card 3.39.0 left there is read once, to build the first one
here, and never written.

After the cards, `next` writes down in `~/.local/state/warcamp/<project>/mover.jsonl` what it would do for each one, and does
none of it: a step that needs no judgment with its command, or a decision for the captain with the question and
the lines to answer it (card id, stage, commit, time; one line per new state). A piece about money, sign-in, stored
data, deleting, messages to people or access (judged by its words and changed file names, not the diff's lines), and
a dispute between sailor and reviewer, is always the captain's. What it cannot judge is the captain's and marked
apart. The merge is always the captain's: the script never writes `--commander` or `--approved`.
The log only collects for now. A step keeps `next`'s line in `command`; what to run instead of it is in `filled`.

The cards are a trial: no proven saving over 10 real jobs and they go.
`python3 scripts/card-trial.py --since <time the cards came, UTC> [repo ...]` counts the 10 merged jobs first started
before that time against the 10 after, reading only `queue.jsonl`, `mover.jsonl`, the cards, `.charles`, git and the
chat logs (`--chats`, default `~/.claude/projects`). Per job it gives captain steps (tool calls), clerk steps the mover
named right, tokens reread, minutes from start to merge, review rounds, faults found in review and after merge, the
target and the number reached, and how many answers the card lacks; then both groups' middle value with the number of
jobs behind it, every job it did not count with the reason, and `keep`, `drop` or `not enough jobs yet` with the rule.
It prints ids and counts only. What it cannot read is `unknown`, and an unknown number the rule uses never keeps.

- A captain's chat for a job is one whose calls name the job exactly (id, branch, worktree, run id, sailor's thread, pull request, card
  or plan file). A sailor's or helper's chat is not one, nor is a chat whose first folder is a worktree and not a repo's
  main folder, or is gone. A call that names no job and runs `shipyard` or `warcamp`
  is split among the open jobs that chat steers.
- Captain chats outside Claude's own logs (Codex, Grok) are not read. Captain work before the hand-out, such as
  filling in the card, is in no number.
- A call made inside a job's folder that names no job is that job's. A job that did not merge takes a share only until its
  drop or its last run's close, else until its last record. A close does not count when its branch was started or pushed
  after it: such a job is still open. Fetch first: reverts are read from the local origin branch.
- A number is unknown when an unreadable line or a cleared log could make it smaller: steps and tokens need a chat log
  reaching back to the job's start; rounds need every finished review recorded in the run.
- Tokens are `cache_read_input_tokens`: each model message counted once, split like its tool calls, and a message of
  words only goes where the message before it went.
- Named right compares each step line of the mover's log with git, the run and the logs, never with chat text: same,
  different or no record. Commit, send, review, push, merge and close can be judged; any doubt is no record.
- Only a job that ended without a merge and whose card lacked an answer failed for missing information.
- The target is the one number in the card's `target` answer, the number reached the one on the last sailor report's "number reached"
  line, right after that label; none, several or one with a size suffix is unknown.
- A job's merge is the first merge of any pull request of its branch. A fault after merge is one the logs show: a
  revert, a reopen, a later review finding, another merge from the branch.
- A skipped chat (begun in a worktree or a folder now gone) that named a job with a card leaves its steps and tokens
  unknown. While a job with a card that started before the tenth is still open, it is too early to say.

A recruit is a lasting soldier with a person's name (folder `abel-tasman`, account `soldier-abel-tasman`;
`deckhand-<n>` when the names run out). When it returns, the piece's files are added to its `## Yours` (at
most 40 paths); its `Field:` and `Name:` stay, and the commands that prove a piece come with the piece.
One without `lessons.md` starts with a copy from the soldier of that area, else from the highest-ranked
one that has it. A soldier whose C13 account
is switched off gets nothing. It also runs by itself,
silently, after a run records a phase or closes and after `shipyard push`. `next` shows what the last pass
left waiting; `handout --replay` decides every logged pass again and counts the differences.

A soldier works in a linked worktree of its project. An app project over several repos starts the chat in a
folder without `.git` that holds one worktree per repo; the soldier then works in the one named like its
project and cannot read or write the others. Such a folder has one chat history: a sailor of a second project
comes up with no tools while the first one's worktree is there. A repo with submodules is no place to work, except
a gitlink with no `.gitmodules` over a missing or empty folder (vendored code nothing fetches): the sailor cannot
write there, and a turn that leaves anything there brings nothing back. Anywhere else it comes up with no tools. When that happens to a
handed-out piece, `next` lists it as `failed to start` with the reason, until a turn runs on its branch or the
piece is dropped.

`reflect` runs after a run is merged and closed (without a run: those of the last 24 hours not yet
reflected on; `next` says when there are any). For each soldier it names the cause of what the first
review proved, reads about it online with a question that carries no finding, file or name, and
proposes one replacement line for `lessons.md`. It never adds a line and the new one is no longer
than the old, so the file never grows. The line is kept only if a replay of the soldier's own past
first diffs, 3 tries with the old file and 3 with the new, shows the new one finds more of what
reviews proved, without doing worse on the other missions or raising much more noise. Every try is
logged in the soldier's `reflections.jsonl`; `--undo` puts the old line back. A reflection that
failed is tried again only when you name its run.

`idle on` adds a systemd user timer (Linux only) that runs `idle pass` every 5 minutes; `idle off` removes
it. A pass hands out pieces that wait (not for an hour after a failed start). When no chat or soldier has
worked for 10 minutes it also reflects on one soldier of one merged run of the last 14 days, at most 6 a
day (`WARCAMP_IDLE_DAILY`, set where the pass runs). Work that starts stops it within 60 seconds; a stopped
one is tried 3 times. Each is logged in `~/.warcamp/idle.jsonl`.

`block` switches a hook (`hooks/captain-block.sh`) for one project. While on, its commander's own chat is
refused reading code, building, testing, own programs, live servers, changing files and waiting in the
foreground; each refusal names the right way, mostly the `cstack:claude-checker` helper. Commands it cannot
read pass, and helpers, soldiers and other chats are never touched. A commander cannot switch it itself.

`next` reads only the disk and GitHub, so it is right after a commander's memory is gone. A piece is a
worktree where a soldier lane ran and whose work is not both merged and closed. It says what it cannot read
instead of guessing, writes nothing in the project, does not fetch, and ends within 60 s. Uncommitted work is checked with
`git status` and committed; no helper reads the diff before the review. A step that starts a review also has
`cstack:claude-checker` run the piece's proof commands beside it, unless it is a small fix. A finished review
nobody recorded is told before the soldier's later work: its Critical and Required findings go to the
soldier at once, word for word, to run each `Repro:` and fix what it shows (after two recorded rounds:
rebuild that part or cut it), and the checker runs only the disputed Repros and those on money, sign-in or
data loss before the record.

A soldier's folder is `${WARCAMP_HOME:-~/.warcamp}/<project>/<name>/` (`<project>` is the repo
folder's name): `agent.md` (required), `lessons.md`, and `rank`. `WARCAMP_HOME` also holds the
machine lists `read-paths` and `hosts`, one entry per line (a list file replaces the default whole).

The clone has no installed packages, so the soldier installs them there first. It may reach npm,
crates.io and PyPI, and gets a throwaway cache folder `<clone>.cache`, deleted when the lane ends.

Plugins do not load inside the lock, so a soldier gets the rules of your installed ponytail skill as text in its prompt.

Ranks are a record, not a gate: no rank and no changed path stops a push. The log keeps the lowest rank
(`rookie` by default, also for a missing or unknown one) of every soldier in the run, in the folder, or in
any other folder where a commit of the push was made. Git's own log per worktree says which, so keep a folder,
unmoved, until its commits are pushed, and update with `git merge`: a rebased or cherry-picked commit can't be
traced and is refused. Work copied as files (`merge --squash`, `git apply`) counts as made where it was
committed. A reused folder keeps its old soldiers, so give each run a fresh worktree.

`scripts/escape-test.sh <dir>` runs the real `claude` in the real lock against a probe script and prints
one line per route (push over https and ssh, `gh`, credentials, sockets, other folders), exit 0 only when
each is as expected. `--thread` does the same for a soldier in C13 Code. The tool calls come from
`scripts/escape-api.py`, a local stand-in for the model, so it needs no login and costs nothing. It does need
your own `gh` and GitHub access and a network, so run it by hand. The sandbox needs `socat` and `bwrap`.

Three honest limits. This stops a confused agent, not an attacker. The green command still runs the
soldier's code outside the sandbox, as it does for every lane. And the sandbox doesn't block Unix
sockets as such: it hides your home and every top folder that isn't the system's (`/run`, `/tmp`, other disks), so
a service whose socket lives elsewhere is reachable.

## Start a ship

A ship is one captain over one or several repos. A vice admiral's chat, in the folder with your notes
(it starts by running `shipyard rules vice`), can do these steps for you.

1. `shipyard ship <name> <repo dir>...` (the name is `[a-z][a-z0-9-]*`, at most 64 characters). Name every repo of the ship: one left
   out leaves it, and with no repo dirs all do. It works for one repo too.
2. Start the captain's chat in one of those repos, with its first mission.
3. For each project: `shipyard page <project> --file F`, `shipyard block <project> on` and
   `shipyard vice <project> on`. The block and the vice admiral follow the project the captain's chat sits in,
   so there they cover what the captain does in the other repos too.
4. Recruit nobody by hand: the hand-out script recruits lasting sailors when pieces are queued.

In a ship's repo, `shipyard rules` ends with the other repos and their commands, `shipyard next` (no folder)
lists their pieces too, and `shipyard show <name>` shows all its projects. Sailors, worktrees, the review log,
the page, the list of pieces and the limit on pieces waiting for the captain stay per repo, and `after` does
not reach across repos.

## Recruiting, records, points and ranks

```bash
shipyard recruit <repo dir> <name> --agent-file F [--rank R]
shipyard show [<project>] [--json]
shipyard rank <project>/<soldier> <deckhand|sailor|bosun|"second mate"|"first mate"> --reason "<text>"
```

`recruit` makes the soldier folder (`agent.md`, `rank`, the `claude` link), writes the project's `path`
file (the main checkout) and, if C13's settings file exists (`~/.j5code/userdata/settings.json`, or
`WARCAMP_C13_SETTINGS`), adds the account `soldier-<name>`. The agent file needs a `Field:` line and at
least one backticked path under `## Yours`. It refuses a name already in use, a sixth soldier in a
project, and a soldier whose files are 70% or more already another's. Soldiers the script recruited
(a person's name, `deckhand-<n>`, `<soldier>-<n>`) count for neither limit.

`show` lists every soldier with its rank, points and last 10 missions (`--json` has up to 40, and the
last 5 reflections). It reads only local records and
the local `origin/<default>`, so fetch first to see recent merges. A project with no `path` file shows no
missions. A mission is a run whose review graded a folder the soldier worked in. Points are worked out
on each `show`, and only closed runs earn them:

| points | for |
|---|---|
| +3 | the first review had 0 proven findings and nothing open |
| +1 | otherwise, the last review ended with nothing open |
| +2 | the last `green` run in that folder during the mission passed |
| +3 | the pull request has been on the default branch 7 full days, not reverted |
| -6 | it was reverted (instead of the +3) |
| -3 | each time the run was reopened |

Every soldier on a mission gets the same points. The ranks are deckhand, sailor, bosun, second mate and
first mate (stored as `rookie`, `private`, `sergeant`, `lieutenant`, `first mate`; `rank` and `recruit`
take either). `ready_for` names the next one at 10, 30, 60 and 100 points, and each hand-out pass raises
such a soldier one step. A pass never lowers a rank, and one you lowered stays until you raise it. Every
change is logged to `ranks.jsonl`. A rank decides only who is asked first.

## A soldier in C13 Code

A soldier can also be a crew member in C13 Code, locked like the lane. It needs no change to C13.
To add one (here soldier `rex` of the repo `~/code/myrepo`):

```bash
shipyard recruit ~/code/myrepo rex --agent-file rex.agent.md   # --rank defaults to rookie
```

Then start the soldier's thread in C13 on the `soldier-rex` account and its own worktree (C13's `worktree`
choice), one worktree per soldier. Leave the account's `CLAUDE_CONFIG_DIR` unset.

The soldier works in a copy, `<worktree>.soldier`. Its changes reach the worktree when its turn ends,
and C13 shows the copy's paths in tool calls. In your own checkout it has no file tools. It can message
only its commander (for a piece `handout` started, the captain who queued it), and it cannot read attachments. If a turn ends with a sync error, move the named
files aside or commit them, then send any message.

The soldier's chat starts small: C13's tool descriptions load only when `ToolSearch` asks for them, and C13's
own instruction text is left out. Loading a tool does not allow it. Set `WARCAMP_LEAN=off` where C13 runs (or in
the account's environment) for the old start.

## Recovery after a lost completion signal

Normally the harness callback tells the re-invoked orchestrator that a background
dispatch exited. If a session restarts or the harness dies before that signal
arrives, use `lane-status.sh` as the recovery probe. Never use periodic polling
as the primary wait or decide liveness from an output file: `.last` appears only
on success, so a killed lane leaves nothing and a waiter cannot tell "still
working" from "died twelve minutes ago".

```bash
scripts/lane-status.sh        # 0 RUNNING · 1 DONE · 2 DEAD · 3 UNKNOWN
```

Every dispatch now also writes a `.done` marker with its exit code on every
exit path it can control, so a timeout reports `rc=124`. It cannot cover
SIGKILL — nothing can — which is why liveness is answered by process, not file.

DEAD means over: record `FAILED`, stop, and never re-dispatch on top of a
RUNNING lane. The original keeps writing, and two engines racing on one tree is
how work gets silently lost.

## The lane inherits nothing

Codex runs in its own process and cannot load Claude Code skills. Not
`ponytail`, not your CLAUDE.md, not your output style. Whatever constraint you
want on the code has to be in the prompt, or it does not exist — which for a
long time meant the orchestrator had a simplicity discipline and the thing
actually writing the code had none.

**ponytail is not Claude-Code-exclusive** — it ships a real Codex plugin
(`codex plugin marketplace add DietrichGebert/ponytail`), and a lane told to
load it does: verified reading `skills/ponytail/SKILL.md` and quoting rung 1
verbatim. Every `implement` dispatch therefore points at the maintained skill
first, and falls back to a distilled ladder: need it at all,
stdlib, native platform, existing dependency, one line, minimum code. Plus the
carve-outs it must not simplify away — validation at trust boundaries, error
handling that prevents data loss, security, accessibility, anything the brief
asked for. The reviewer grades for unrequested complexity too: an abstraction
with one caller, a config value that never varies, a dependency doing what a few
lines would.

`explore` does not carry it. It writes no code.

## Chunked dispatch

An implementer given twelve requirements does about 60% of each — the diff looks
plausible and the shortfall surfaces in review, or later. Capping scope is not
enough, because one coherent slice can still carry a long list.

Chunks are counted in **plan requirements**, not files or lines: 1-5 is usually
one slice, 6-10 is two, and 11+ means three or more and probably means this is
two plans wearing one name. When the settled plan yields 2+ parallel-compatible file
slices, write or rewrite `docs/specs/YYYY-MM-DD-<topic>.chunks.json` beside it
after the grill settles, never during the initial plan phase. Read
`docs/specs/<plan>.chunks.json` and resolve the script directory as
`SCRIPTS="$(dirname "$(readlink -f "$(command -v codex-run)")")"`.

Parallel is the default when the valid manifest holds `parallel_min_chunks` or
more entries, using the value from `.charles.toml` (default `2`), its file
declarations are disjoint or overlap only on paths every overlapping chunk lists
in `shared` (at most two chunks per path), and `treehouse` is available. Shared
paths must be existing ordinary text files modified in place by both chunks;
adds, deletes, renames, mode changes, symlinks, and binary content are refused:

```bash
"$SCRIPTS/parallel-chunks.sh" "$(pwd)" docs/specs/<plan>.chunks.json
# [{"name":"api","files":["src/a.ts"],"req":["R1"],"task":"..."}, ...]
# Shared paths must also be in files and listed in shared by both chunks.
```

Use serial for one chunk, below a raised threshold, overlap not declared shared
or declared asymmetrically, an invalid manifest, or missing `treehouse`; shared
manifests refuse `--no-green` and require the combined `green.sh` run. A batch
whose chunks modify `parallel-chunks.sh`, `codex-run.sh`,
or anything the dispatcher executes MUST also run serially: children execute
the dispatcher from the runner's script directory while the post-merge green
check runs the merged root scripts, and Bash reads a script lazily by byte
offset, so rewriting the dispatcher while it executes kills it at a stale
offset. That happened in Chunk A: the dispatcher died with `syntax error near
unexpected token )` after its work completed. Every chunk in an open run carries
`req`; the runner validates it against the plan and passes it to the child.

## Baseline and proof

Run `green` *before* touching anything, or you will attribute an existing
failure to your change. Throughout, proof is output: `"47 passed, 0 failed"`,
not "tests pass"; `"312 lines"`, not "file written". Phases are recorded at
implement, review and green.

---

## Test

```bash
bash scripts/selftest.sh   # selftests for the hooks, run state, dispatcher, docs contracts: every part side by side, one per core; --serial runs them one after another
bash scripts/selftest.sh --list         # its parts
bash scripts/selftest.sh --only ship    # one part, or several, with the parts they need; never proof of the whole
bash scripts/doctor.sh     # every lane, every dependency, this repo's config
```

Both are expected to exit non-zero when something is genuinely wrong. `doctor`
distinguishes FAIL (a dead lane) from WARN (a degraded capability).

---

## Acknowledgements

This plugin is mostly other people's ideas, arranged for one person's workflow.

[**loop-engineer**](https://github.com/LeadGrowGTM/loop-engineer) by
**Mitchell Keller ([@MitchellkellerLG](https://github.com/MitchellkellerLG))**
is where the two load-bearing ideas come from: the proof protocol, and grading
in a context that never saw the maker. Its four-agent harness solves the unattended case;
this solves the supervised one, and borrows without depending. No runtime link
between them — the ideas travelled, the code did not.

[**superpowers**](https://github.com/obra/superpowers) by Jesse Vincent (MIT)
provides the brainstorming discipline for genuinely open asks. The flow
overrides its terminal state — brainstorming here hands off to the plan (and a
grill for risky plans) rather than to `writing-plans` — which is a deviation from its design, not a defect in it.

[**mattpocock/skills**](https://github.com/mattpocock/skills) by Matt Pocock
(MIT) is the origin of `grill-me`, which `grill-rounds` forks: same relentless
interrogation, bounded to two or three rounds and front-loaded with an automated
adversary so it can run unattended. Its `diagnose` and `tdd` skills are called
unmodified. Forking rather than editing was a practical decision — installed
plugin caches get overwritten on marketplace update, so an edit in place has a
lifespan measured in days.

[**OpenAI Codex CLI**](https://github.com/openai/codex) is the wire for all
three lanes. It speaks the Responses API, which honours `reasoning_effort` —
the reason `max` is reachable here at all.

[**ponytail**](https://github.com/DietrichGebert/ponytail) by Dietrich Gebert
(MIT) is the simplicity discipline the implement lane runs under. It is not
Claude-Code-only — its Codex plugin is what lets the lane load the real skill
rather than a paraphrase of it.

**treehouse** provides the pre-warmed worktree pool that makes parallel
implementers safe.

The `codex-deepseek` dispatch wrapper this builds on was written for an earlier
project and is reused rather than reimplemented.
