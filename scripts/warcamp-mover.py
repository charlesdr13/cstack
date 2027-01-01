#!/usr/bin/env python3
"""warcamp-mover.py log <repo dir> --facts DIR | compare [<repo dir>] (run as `shipyard mover compare [<dir>]`)

For each card it writes down, without doing it, the next step that needs no judgment, or the decision that is the
captain's, in ~/.local/state/warcamp/<project>/mover.jsonl (card.state_dir). The stage and the step are `shipyard next`'s own: its facts and
the card made of them. `log` runs at the end of `next`; `compare` says what was really done after each line.
"""
import argparse
import calendar
import contextlib
import fcntl
import importlib.util
import json
import os
import re
import shlex
import sys
import tempfile
import time

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.realpath(__file__))
_spec = importlib.util.spec_from_file_location("card", os.path.join(_here, "warcamp-card.py"))
cards = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cards)
hand, roster, text = cards.hand, cards.roster, cards.roster.text

# money, sign-in, stored data, deleting, messages to people, access: words of the piece, never next's own text
# stems, so it flags too much on purpose
# shortcut: words and file names only, not the lines of the diff; read those too if a replay shows a miss
SENSITIVE = [(what, re.compile(r"\b(?:%s)" % stems, re.I)) for what, stems in (
    ("money", r"money|pay|paid|bill|invoic|pric|charg|refund|spend|cost|stripe|checkout|subscri|credit|budget|purchas"
              r"|buy|fees?\b"),
    ("sign-in", r"sign(?:ed|ing)? ?(?:in|up|out)|log(?:ged|ging)? ?(?:in|out)|auth|oauth|passw|session|token|sso\b"
                r"|cookie|credential|secret|api ?key|jwt|mfa\b|2fa\b"),
    ("stored data", r"database|dbs?\b|\w*sql|postgres|mongo|redis|migrat|schema|backup|(?:stored|user|member|customer) data"
                    r"|data loss|personal data"),
    ("deleting", r"delet|remov|drop|destroy|destruct|wip(?:e|ing)|purg|truncat|eras|rm\b"),
    ("messages to people", r"e ?mail|\w*mail|sms|notif|messag|publish|webhook|slack|telegram|newsletter|announc|invit"),
    ("access", r"access|permission|role|admin|acl|grant|privat|public|visibility"))]
PLACEHOLDER = re.compile(r"<[^<>\n]+>")


def about(values):
    """Which of the captain's own subjects these words touch."""
    words = re.sub(r"([a-z])([A-Z])", r"\1 \2", "\n".join(values))
    words = re.sub(r"[_\-/.]+", " ", words)
    return [what for what, pattern in SENSITIVE if pattern.search(words)]


def step(command, act, filled=None):
    """`command` is next's own line; `filled` what to run where that line is not it."""
    return {"kind": "step", "command": command, "act": act, "judged": True, **({"filled": filled} if filled else {})}


def ask(question, lines=(), judged=True):
    return {"kind": "captain", "question": question, "lines": list(lines), "judged": judged}


def unknown(why):
    return ask("the script cannot judge this: what is the next step?", [why], judged=False)


def uncommitted(folder):
    """[(git's two status letters, path)]; None when git cannot say."""
    out = roster.git(folder, "status", "--porcelain", "-z", "--no-renames", "--untracked-files=all", "--", ".",
                     ":(exclude).charles")
    return None if out is None else [(e[:2], e[3:]) for e in out.split("\0") if e]


def done(stage):
    return stage == "dropped" or stage.startswith("done")


def judge(card, folder):
    """The step or the decision for a card `next` has just confirmed."""
    found = by_stage(card, folder)
    template = found.pop("template", None) or found.get("filled") or found.get("command")  # before the piece's own words
    # one check for every stage: what still has a <blank> to fill is not a step
    if found["kind"] == "step" and found["act"] != "none" and PLACEHOLDER.search(template):
        return ask("the command has a blank only you can fill: what goes in it?", [found["command"]])
    return found


def by_stage(card, folder):
    stage, said, sailor = text(card, "stage"), text(card, "next"), text(card, "sailor")
    findings = [str(v) for v in card.get("findings") or []]
    reviews = [str(v) for v in card.get("decisions") or [] if str(v).startswith("review ")]
    still = re.search(r"\bopen: ([1-9]\d*)", reviews[-1]) if reviews else None
    if done(stage):
        return step(said, "none")
    if stage.startswith("cannot ") and "cstack:claude-reviewer" not in said:
        return unknown(stage)
    send = None
    if stage == "a finished review is not recorded" and any(f.startswith(("Critical:", "Required:")) for f in findings):
        send = ("send %s with j5_send_message, word for word, every Critical and Required finding of run %s in "
                ".charles/records.jsonl and every failed proof: run each Repro first; where it shows the fault, write a "
                "failing test and fix it; where not, change nothing and send back the command and its output"
                % (sailor, card.get("run")))
    # a dispute on record, once for every stage: a finding dropped, or the sailor's work on open findings
    if any(re.search(r"\b[1-9]\d* dropped", r) for r in reviews) or "worked after it" in said or (
            still and (stage == "soldier work after the last review" or stage.endswith("changed after the last review"))):
        return ask("is there a dispute between %s and the reviewer to settle first?" % sailor, [said, *reviews, *findings])
    if stage == "a finished review is not recorded":
        return dict(ask("how many findings and failed proofs are proven, dropped and open?", [said, *findings]),
                    **({"filled": send} if send else {}))
    if "cstack:claude-reviewer" in said:
        return step(said, "review")
    if stage in ("soldier working", "started, no result yet", "review running") or said.startswith("ship.sh is already"):
        return step(said, "wait")
    if stage.startswith("queued, waiting"):
        return step(said, "wait")
    if stage == "queued" or stage.startswith(("start not confirmed", "start failed")):
        return step(said, "handout", "shipyard handout" if said != "shipyard handout" else None)
    if stage == "uncommitted work" and "then: " in said and folder:
        changed = uncommitted(folder)
        if changed is None:
            return unknown("git status of %s cannot be read" % folder)
        wanted = [f.rstrip("/") for f in card.get("files") or []]
        stray = [p for _, p in changed if not any(p == f or p.startswith(f + "/") for f in wanted)]
        if stray:
            return ask("files outside the piece changed: keep them?", stray)
        return step(said, "commit", said.split("then: ", 1)[1])
    if stage == "findings open" and said.startswith("send every proven finding"):
        return step(said, "send")
    if stage.startswith("reviewed and not pushed") and said.startswith("shipyard push ") and " --title " in said:
        goal = roster.printable(str(card.get("goal") or ""), 2000)
        body = " ".join(shlex.quote(v) for v in [goal, *("- " + str(m) for m in card.get("must") or [])])
        push = said.split(" --title ", 1)[0]
        return dict(step(said, "push", 'f=$(mktemp) && printf \'%%s\\n\' %s > "$f" && %s --title %s --body-file "$f"'
                         % (body, push, shlex.quote(goal[:70]))), template=push)
    if re.fullmatch(r"pull request #\d+ open, checks (running|passed)", stage) and "/ship.sh " in said:
        # the merge carries the captain's own word (--commander): the script never writes it
        return ask("is a revert enough to undo this?", [said])
    if re.fullmatch(r"pull request #\d+ open, no checks yet", stage):
        return step(said, "wait", "sleep 60; shipyard next")
    if re.match(r"pull request #\d+ open, checks failed", stage):
        return ask("the checks are red: send it to %s, or is this status not the repo's tests?" % sailor, [stage, said])
    if stage.startswith("merged") and stage.endswith("run still open"):
        return ask("does this need a deploy by hand before the run is closed?", [stage, said])
    # every other stage `next` names leaves a choice: redo, remove, drop, change the approach
    if stage.startswith(("findings open", "soldier stopped", "failed to start", "its worktree is gone",
                         "run closed, not merged", "no commits beyond", "reviewed and not pushed")):
        return ask("%s: what now?" % stage, [said])
    return unknown("a stage the script does not know: %s" % stage)


def decide(repo, project, key, piece, facts, trees, why, seen):
    """One log entry, without its time."""
    branch = text(piece["start"] or {}, "branch")
    tip = roster.git(repo, "rev-parse", "--verify", "-q", "refs/heads/" + branch) if branch else None
    entry = {"id": key, "stage": "", "commit": "", "head": (tip or "").strip(), "branch": branch,
             "dir": trees.get(branch, ""), "run": ""}
    try:
        card = cards.load(project, key)
        if card is None:
            return dict(entry, **unknown("there is no card"))
        entry.update(stage=text(card, "stage"), commit=text(card, "commit"), run=text(card, "run"))
        fact = piece["start"] and facts.get(branch)
        # judged only when the card says what `next` found in this pass
        if not done(entry["stage"]) and card.get("source") == "next" and not fact:
            return dict(entry, **unknown("`shipyard next` did not read this piece now; its card is from %s" % card.get("updated")))
        now, fact = cards.current(repo, piece, fact, card, why.get(key), seen)
        if any(now.get(k) != card.get(k) for k in ("stage", "next", "commit", "run")):
            return dict(entry, **unknown("the card is not what `shipyard next` found now (%s): it was not rewritten" % now["stage"]))
        found = judge(now, entry["dir"])
        if done(entry["stage"]) or not found["judged"]:
            return dict(entry, **found)
        changed = []
        head = fact["head"] if fact else entry["commit"]  # past the reviewed commit too
        if head:
            ref = (roster.git(repo, "symbolic-ref", "-q", "refs/remotes/origin/HEAD") or "").strip() \
                or "refs/remotes/origin/main"
            out = roster.git(repo, "diff", "--name-status", "--no-renames", "-z", "%s...%s" % (ref, head), "--")
            if out is None:
                return dict(entry, **unknown("cannot tell what commit %s changes" % head))
            parts = out.split("\0")
            changed = list(zip(parts[::2], parts[1::2]))
        if entry["dir"]:
            loose = uncommitted(entry["dir"])
            if loose is None:
                return dict(entry, **unknown("git status of %s cannot be read" % entry["dir"]))
            changed += loose
        touched = about([str(v) for v in [now.get("goal"), now.get("order"), now.get("aim"), *(now.get("must") or []),
                                          *(now.get("target_block") or {}).values(), *(now.get("files") or []),
                                          *(now.get("findings") or []),
                                          # the review lines say "0 dropped" of findings, not of anything stored
                                          *(d for d in now.get("decisions") or [] if not str(d).startswith("review ")),
                                          *(name for _, name in changed)] if v])
        deleted = sorted({name for status, name in changed if "D" in status})
        if deleted and "deleting" not in touched:
            touched.append("deleting")
        if touched:
            would = [found.get("filled"), found.get("question")] if found["kind"] == "captain" \
                else [found.get("filled") or found["command"]]
            found = ask("this piece is about %s: what do you decide?" % ", ".join(touched),
                        [*filter(None, would), *["deleted: " + name for name in deleted], *found.get("lines", [])])
        # next's own line goes with every entry, whole: `lines` are cut
        return dict(entry, **dict({"command": text(now, "next")}, **found))
    except Exception as e:  # one bad card must not cost the others their line, and is never guessed
        return dict(entry, **unknown(str(e) if isinstance(e, cards.Damaged) else "%s: %s" % (type(e).__name__, e)))


def cut(lines, key):
    """A few printable lines for the captain; what is left out is said."""
    more = " (cut: shipyard card %s)" % key
    shown = [roster.printable(v, 2000) + (more if len(v) > 2000 else "") for x in lines for v in str(x).split("\n")]
    if len(shown) > 12:
        shown = shown[:12] + ["(%d more lines: shipyard card %s)" % (len(shown) - 12, key)]
    return shown


def log_path(project):
    return os.path.join(cards.state_dir(project), "mover.jsonl")


@contextlib.contextmanager
def locked(folder):
    """On the folder itself: the log stays the only file written."""
    fd = os.open(folder, os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def write(path, data):
    """Whole, flushed, then renamed: a kill leaves the old log or the new one."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".tmp-mover-")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.lexists(tmp):
            os.unlink(tmp)


def state(entry):
    return [entry.get(k) for k in ("stage", "commit", "kind", "command", "filled", "question", "lines")]


def log(repo, project, facts):
    # git is read before the lock: a slow read must not hold up another pass
    trees = hand.worktrees(repo)
    seen, why = cards.look(repo, project)
    entries = []
    for key, piece in hand.pieces(project).items():
        entry = decide(repo, project, key, piece, facts, trees, why, seen)
        if entry["kind"] == "captain":
            entry["lines"] = cut(entry["lines"], key)
        entries.append(entry)
    folder = cards.state_dir(project)
    os.makedirs(folder, exist_ok=True)
    with locked(folder):
        for name in os.listdir(folder):  # only a killed writer leaves one: they are made under this lock
            if name.startswith(".tmp-mover-"):
                os.unlink(os.path.join(folder, name))
        path = log_path(project)
        try:
            with open(path, "rb") as f:
                old = f.read()
        except FileNotFoundError:
            old = b""
        last = {r.get("id"): r for r in map(parsed, old.split(b"\n")) if r}
        new = [json.dumps(dict(e, time=hand.now())) + "\n" for e in entries
               if e["id"] not in last or state(last[e["id"]]) != state(e)]
        if new:
            if old and not old.endswith(b"\n"):
                old += b"\n"
            write(path, old + "".join(new).encode())


def parsed(line):
    try:
        r = json.loads(line)
    except (ValueError, RecursionError):
        return None
    return r if isinstance(r, dict) and isinstance(r.get("id"), str) else None


def seconds(stamp):
    try:
        return calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ"))
    except (TypeError, ValueError):
        return None


def commits_after(repo, branch, head, ref):
    """Times of the commits made on the branch after `head`, the tip when the line was written; None when git can no
    longer tell: the branch is gone or rewritten, or some of them are on main's own line (fast-forwarded either way)."""
    if not re.fullmatch(r"[0-9a-f]{40,64}", head) \
            or roster.git(repo, "merge-base", "--is-ancestor", head, "refs/heads/" + branch) is None:
        return None
    # the first parent only, no merges: what came in from main by a merge was not committed here
    own = roster.git(repo, "log", "--first-parent", "--no-merges", "--format=%H %ct", "%s..refs/heads/%s" % (head, branch), "--")
    main = roster.git(repo, "rev-list", "--first-parent", ref, "^" + head, "--")
    if own is None or main is None:
        return None
    own = dict(row.split() for row in own.splitlines())
    return None if set(own) & set(main.split()) else [int(when) for when in own.values()]


def events(repo, project, line, seen):
    """(time, action, done while the reviewer or sailor awaited still ran, head it names) of everything on record that
    was done to this piece; (None, "commits unknown", ...) when commits cannot be told."""
    dispatches, queue, landed, pushed, ref = seen
    branch, folder, run = text(line, "branch"), text(line, "dir"), text(line, "run")
    begin = seconds(line.get("time"))

    def mine(r):  # a folder is used again: a record that names its branch is judged by that
        return r.get("branch") == branch if branch and r.get("branch") else bool(folder) and r.get("dir") == folder

    ends = {(r.get("lane"), r.get("run")): seconds(r.get("ts")) for r in dispatches if r.get("event") == "end"}
    turns, running, found = [], [], []  # turns: the sailor's own time, what is committed in it is not the captain's
    for r in dispatches:
        act, when, lane = None, seconds(r.get("ts")), r.get("lane")
        if r.get("event") == "start" and lane in ("review", "implement") and mine(r):
            if lane == "review":
                act = "review"
            elif r.get("soldier"):
                # a first turn starts by the hand-out; a later one because the captain sent something
                act = "send" if turns else None
            else:
                continue
            if when is not None:
                end = ends.get((lane, r.get("run")))
                # with no end it counts as running for 2 hours, as `next` reads it
                running.append((when, end or when + 7200))
                if lane == "implement":
                    turns.append((when, end))
        elif r.get("event") == "warcamp" and r.get("action") in ("pushed", "refused") and mine(r):
            act = "push"
        if act:
            found.append((when, act, text(r, "head")))
    for r in queue:  # a start is not read: the hand-out also makes them by itself
        if r.get("id") == line["id"] and r.get("event") == "drop":
            found.append((seconds(r.get("at")), "drop", ""))
    if re.fullmatch(r"[A-Za-z0-9][\w.-]*", run):
        closed = re.search(r"^closed: (\S+)$", roster.maybe(os.path.join(repo, ".charles", "runs", run, "RUN.md")), re.M)
        if closed:
            found.append((seconds(closed.group(1)), "close", ""))
    unknown_commits = False
    if branch:
        made = commits_after(repo, branch, text(line, "head"), ref)
        unknown_commits = made is None
        for when in made or []:
            # in a turn it is the sailor's; at its very start or end, or in one that never ended, it may be either
            if any(end is not None and a < when < end for a, end in turns):
                continue
            if any(when >= a and (end is None or when == end or when == a) for a, end in turns):
                unknown_commits = True
            else:
                found.append((when, "commit", ""))
        found += [(when, "ship", "") for _, when in landed.get(pushed.get(branch), [])]
    # only a lane that already ran at the line's time was waited for; starting one is not acting while it runs
    awaited = [(a, b) for a, b in running if begin is not None and a <= begin < b]
    return [(when, act, when is not None and any(a < when < b for a, b in awaited), head) for when, act, head in found] \
        + [(None, "commits unknown", False, "")] * unknown_commits


def verdict(line, later, done):
    """(what was done, same | different | no record | nothing to do | captain | cannot judge)"""
    begin, end = seconds(line.get("time")), seconds(later.get("time")) if later else None
    act = line.get("act")
    unsure = any(a == "commits unknown" for _, a, _, _ in done)
    window = []  # (time, action, head it names, certainly after the line and before the next)
    for t, a, during, head in done:
        # nothing records a wait: only what was done before the reviewer or sailor had finished speaks against it
        if t is None or begin is None or (a == "commit" and act == "review") or (act == "wait" and not during):
            continue
        commit = a == "commit"  # read from the line's head on, so it came after whatever the clock says
        t = max(t, begin) if commit else t
        if t >= begin and (end is None or t <= end):
            window.append((t, a, head, commit or (t > begin and t != end)))
    window.sort()
    first = next((t for t, _, _, sure in window if sure), None)
    earliest = [e for e in window if first is not None and e[0] <= first]
    acts = {a for _, a, _, _ in earliest}
    did = next((a for _, a, _, sure in window if sure), "no record")
    if line.get("kind") != "step":
        return did, "captain" if line.get("judged") else "cannot judge"
    if act == "none":
        return did, "nothing to do"
    # a commit nobody can see may have come first, unless what is on record names the head the line saw
    if unsure and act not in ("review", "wait") and not (line.get("head") and any(h == line["head"] for _, _, h, _ in earliest)):
        return did, "no record"
    # nothing on record is never counted as a match, and neither is a tie or the line's own second
    if not acts or (act in acts and len(acts) > 1):
        return did, "no record"
    return did, "same" if act in acts else "different"


def compare(repo, project):
    try:
        with open(log_path(project), "rb") as f:
            raw = [l for l in f.read().split(b"\n") if l.strip()]
    except FileNotFoundError:
        raw = []
    lines = [r for r in map(parsed, raw) if r]
    _, pushed = hand.log_of(repo)
    ref = (roster.git(repo, "symbolic-ref", "-q", "refs/remotes/origin/HEAD") or "").strip() or "refs/remotes/origin/main"
    seen = (list(hand.records(os.path.join(repo, ".charles", "dispatches.jsonl"))),
            list(hand.records(os.path.join(roster.HOME, project, "queue.jsonl"))), roster.merges(repo)[0], pushed, ref)
    later, after = [None] * len(lines), {}
    for i in range(len(lines) - 1, -1, -1):
        later[i], after[lines[i]["id"]] = after.get(lines[i]["id"]), lines[i]
    count = dict.fromkeys(("same", "different", "no record", "nothing to do", "captain", "cannot judge"), 0)
    for line, following in zip(lines, later):
        did, how = verdict(line, following, events(repo, project, line, seen))
        count[how] += 1
        print(roster.printable("%s %s [%s] would: %s | did: %s | %s" % (
            line.get("time"), line["id"], line.get("stage"),
            line.get("act") if line.get("kind") == "step" else "ask the captain", did, how), 500))
    print("steps: %d same, %d different, %d no record; nothing to do: %d; captain decisions: %d; cannot judge: %d"
          % (count["same"], count["different"], count["no record"], count["nothing to do"], count["captain"],
             count["cannot judge"]))
    if len(raw) != len(lines):
        print("damaged log lines, not compared: %d" % (len(raw) - len(lines)))


def main():
    os.environ["GIT_OPTIONAL_LOCKS"] = "0"  # `git status` must not rewrite the index
    sys.stdout.reconfigure(errors="replace")
    top = argparse.ArgumentParser(prog="shipyard mover")
    sub = top.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("log")
    p.add_argument("repo")
    p.add_argument("--facts", required=True)
    sub.add_parser("compare").add_argument("repo", nargs="?", default=".")
    args = top.parse_args()
    try:
        repo, project = cards.project_of(args.repo)
        if not project or not os.path.isfile(os.path.join(roster.HOME, project, "queue.jsonl")):
            raise hand.Refused("this folder's project has no list")
        if args.cmd == "log":
            log(repo, project, cards.read_facts(args.facts))
        else:
            compare(repo, project)
        return 0
    except hand.Refused as e:
        print("REFUSED: %s" % roster.printable(str(e), 300), file=sys.stderr)
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename), file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
