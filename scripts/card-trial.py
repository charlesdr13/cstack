#!/usr/bin/env python3
"""card-trial.py --since TIME [--chats DIR] [REPO ...]

Counts the 10 merged jobs started before the job cards (TIME) against the 10 started after, from the logs already on
disk, and ends with keep, drop or not enough jobs yet. It reads only, and prints ids and counts, never text.

Fetch first: reverts are read from the local origin branch.

captain chat      a chat that did not begin in a worktree (or a folder now gone), is not a sailor's or a helper's, and
                  whose calls name the job exactly: id, branch, worktree, run id, sailor's thread, pull request, card or plan file.
captain step      one tool call of such a chat between the job's first start and its merge. A call that names jobs is
                  shared among them; one made inside a job's folder that names no job is that job's; one that names none
                  and runs `shipyard` (or `warcamp`), among the open jobs its chat steers. A job that did not merge is open until its
                  drop or its last run's close, else only to its last record; a close followed by a start
                  or push of its branch does not count. Unknown when a log line of its time is
                  unreadable or no chat log reaches back to its start.
                  A job's merge is its first; a later merge of its branch counts as a fault after merge. A skipped chat
                  that named a job with a card leaves its steps and tokens unknown.
tokens reread     cache_read_input_tokens, each model message once, shared like its tool calls; a message of words only,
                  like the call before it.
named right       each "step" line of mover.jsonl against git, the run and the logs: same, different or no record.
                  Same only when they prove it. Shown as same/(same + different).
faults in review  the "N proven" of the run's recorded reviews.  after merge: reverts, reopens, later review findings
                  and later merges.
target, reached   the one number in the card's target answer, and on the "number reached" line of the last sailor
                  report, right after that label; none, several or one with a size suffix is unknown.
card missing      how many answers or basic fields the job's card lacks. A job FAILED for missing information when it
                  ended without a merge and its card lacked one.
"""
import argparse
import datetime
import importlib.util
import json
import math
import os
import re
import statistics
import sys
from collections import Counter
from fractions import Fraction

sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location(
    "card", os.path.join(os.path.dirname(os.path.realpath(__file__)), "warcamp-card.py"))
cards = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(cards)
hand, roster, text = cards.hand, cards.roster, cards.roster.text

GROUP = 10
RULE = ("keep only when captain steps and tokens reread both went down, no fault was missed that the old way caught "
        "(read as: 0 faults found after merge in jobs with cards), no job failed for missing information, and there "
        "are %d jobs in each group. An unknown number this rule uses never keeps." % GROUP)
ACTS = ("commit", "send", "review", "push", "merge", "close")  # what the records can show was done
COMMITS = ("commit", "merge commit", "sailor commit")
MEASURES = (("steps", "captain steps"), ("right", "clerk steps named right"), ("tokens", "tokens reread"),
            ("minutes", "minutes start to merge"), ("rounds", "review rounds"), ("proven", "faults found in review"),
            ("after", "faults found after merge"))
# the lines warcamp-card.py writes where an answer is missing, matched whole: a finding may use the same words
LACKS = re.compile("|".join((
    r"cannot read (?:RUN\.md of run .+|\.charles/records\.jsonl)",
    r"\d+ open; their text was not kept",
    r"(?:\d+ open; )?the reviewer's list could not be read: see \.charles/records\.jsonl",
    r"\d+ open at the last record; the list is not recorded yet",
    r"\d+ open; the last list names only \d+",
    r"\d+ open; no review lists them")))
REACHED = re.compile(r"^\W*(?:the )?number (?:i |you )?reached\b[ \t:*_]*(.*)$", re.I | re.M)
NUMBER = re.compile(r"(?<![\w.,])\d+(?:[.,]\d+)*")  # a digit inside a word (p95, v1.2) is part of its name
SCALE = re.compile(r"\s*(?:thousand|million|billion)\b|\s+[a-z]\b", re.I)  # also a lone letter: "10 k"
EVER = (-math.inf, math.inf)


def when(value):
    """Seconds of a UTC time; None when it is not one."""
    try:
        at = datetime.datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return None
    return (at if at.tzinfo else at.replace(tzinfo=datetime.timezone.utc)).timestamp()


def one_number(value):
    """The one number in a line; None for none, for several, since which one is meant cannot be told, and for one that
    is not the whole figure: a size suffix or word, an exponent, "~" or a minus."""
    found = list(NUMBER.finditer(value)) if isinstance(value, str) else []
    if len(found) != 1:
        return None
    before, number, after = value[:found[0].start()], found[0].group(0), value[found[0].end():]
    if before.endswith(("~", "-")) or after[:1].isalnum() or after[:1] == "_" or SCALE.match(after):
        return None
    return number if len(number) <= 12 else None


def reached_in(report):
    """The number right after the label on the report's last "number reached" line; None without one there."""
    lines = REACHED.findall(report)
    return one_number(lines[-1]) if lines and NUMBER.match(lines[-1]) else None


def read_log(path, stamp):
    """([(time, record)], gaps): a gap is the span of time an unreadable line can be from."""
    found, gaps, last, torn = [], [], -math.inf, False
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if not line.strip():
                    continue
                try:
                    r = json.loads(line)
                    if not isinstance(r, dict):
                        raise ValueError
                except (ValueError, RecursionError):
                    torn = True
                    continue
                at = when(r[stamp]) if stamp in r else None
                if at is None:
                    # a chat holds records with no time (its title, its mode): they are not broken
                    torn = torn or stamp != "timestamp"
                    if stamp != "timestamp":
                        continue
                else:
                    if torn:
                        gaps.append((min(last, at), max(last, at)))  # lines can be out of time order
                        torn = False
                    last = at
                found.append((at, r))
    except FileNotFoundError:
        pass
    except (OSError, ValueError):
        return [], [EVER]
    if torn:
        gaps.append((last, math.inf))
    return found, gaps


def hit(gaps, start, end):
    return any(lo <= end and hi >= start for lo, hi in gaps)


# ---- the captain's chats ---------------------------------------------------------------------------

def under(path, folder):
    return path == folder or path.startswith(folder + os.sep)


def in_worktree(folder, mains):
    """A linked worktree, or a folder that is gone and so cannot be shown to be a repo's main folder."""
    if folder in mains:
        return False
    if not os.path.isdir(folder):
        return True
    while not os.path.exists(os.path.join(folder, ".git")) and folder != os.path.dirname(folder):
        folder = os.path.dirname(folder)
    return os.path.isfile(os.path.join(folder, ".git"))


def uses(record):
    """[(a tool call of the record, its input)]"""
    message = record.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    return [(p, p["input"] if isinstance(p.get("input"), dict) else {}) for p in content
            if isinstance(p, dict) and p.get("type") == "tool_use"] if isinstance(content, list) else []


def words_of(given):
    # the values as they are: in JSON a line break would stick an "n" to the next word
    return "\n".join(v if isinstance(v, str) else json.dumps(v, ensure_ascii=False) for v in given.values())


def chats(folder, mains):
    """({model message id: message}, [chat], [calls of a skipped chat], the oldest time in any chat): the chats are
    those that are not a sailor's or a helper's; skipped are those begun in a worktree or a folder now gone."""
    messages, found, tools = {}, [], {}  # a resumed chat holds its earlier lines again
    skipped, oldest = [], math.inf

    def shut(e):  # whose chats are in there cannot be told, so it hides a line of any job
        if not isinstance(e, FileNotFoundError):
            found.append({"gaps": [EVER], "cwds": set(), "tools": []})

    for top, dirs, files in os.walk(folder, onerror=shut):
        dirs[:] = sorted(d for d in dirs if d != "subagents")
        for name in sorted(files):
            if not name.endswith(".jsonl"):
                continue
            rows, gaps = read_log(os.path.join(top, name), "timestamp")
            oldest = min([oldest, *(at for at, _ in rows if at is not None)])
            cwds = [r["cwd"] for _, r in rows if isinstance(r.get("cwd"), str)]
            first = os.path.realpath(cwds[0]) if cwds else None
            # where a chat began says whose it is; only a soldier's own folder says a sailor's
            if first and any(p.endswith(".soldier") for p in first.split(os.sep)):
                continue
            if first and in_worktree(first, mains):
                skipped.append([{"at": at, "cwd": first, "all": words_of(given)}
                                for at, r in rows if at is not None for _, given in uses(r)])
                continue
            chat = {"gaps": gaps, "cwds": {os.path.realpath(c) for c in set(cwds)}, "tools": []}
            found.append(chat)
            previous = None
            for at, r in rows:
                m = r.get("message")
                if r.get("type") != "assistant" or r.get("isSidechain") or at is None or not isinstance(m, dict) \
                        or not isinstance(m.get("id"), str):
                    continue
                call = messages.get(m["id"])
                if call is None:
                    call = messages[m["id"]] = {"at": at, "read": None, "tools": [], "after": previous, "id": m["id"]}
                previous = call
                usage = m.get("usage")
                read = usage.get("cache_read_input_tokens") if isinstance(usage, dict) else None
                if call["read"] is None and type(read) is int:
                    call["read"] = read
                for part, given in uses(r):
                    tool = tools.get(str(part.get("id")))
                    if tool is None:
                        tool = tools[str(part.get("id"))] = {
                            "at": at, "command": str(given.get("command", "")), "chats": set(),
                            "cwd": os.path.realpath(str(r.get("cwd") or first or os.sep)),
                            "all": words_of(given)}
                        call["tools"].append(tool)
                    tool["chats"].add(len(found) - 1)
                    chat["tools"].append(tool)
    return messages, found, skipped, oldest


def names(tool, job):
    """True when the call names this very job."""
    said = tool["all"]
    if any(w in said for w in job["words"]) and job["names"].search(said):
        return True
    # a bare number is another repo's pull request too, unless the call was made in this one
    return bool(job["number"] and under(tool["cwd"], job["real"])
                and re.search(r"\bgh\s+pr\s+[a-z]+\s+(?:%s)\b" % job["number"], said))


def open_at(job, at):
    return job["start"] <= at <= job["end"]


def share(messages, talk, jobs):
    """Fills each job's steps, tokens and the chats that steer it; returns how many tool calls were no job's."""
    for chat_number, chat in enumerate(talk):
        for tool in chat["tools"]:
            if "mine" not in tool:
                live = [j for j in jobs if open_at(j, tool["at"])]
                mine = [j for j in live if names(tool, j)]
                # made from inside a job's folder: that job's, unless it names another
                inside = [j for j in live if any(under(tool["cwd"], d) for d in j["dirs"])]
                if not mine and inside and not any(names(tool, j) for j in jobs):
                    mine = inside
                tool["mine"] = mine
            for j in tool["mine"]:
                j["chats"].add(chat_number)
    nobody, given = 0, {}
    for call in sorted(messages.values(), key=lambda c: c["at"]):
        parts = []
        for tool in call["tools"]:
            mine = tool["mine"]
            # a call that names a job which is not open is not shared out to others
            if not mine and re.search(r"(?<![\w.-])(?:shipyard|warcamp)(?![\w/-])", tool["command"]) and not any(names(tool, j) for j in jobs):
                mine = [j for j in jobs if open_at(j, tool["at"]) and j["chats"] & tool["chats"]]
            nobody += not mine and any(j["counted"] and j["chats"] & tool["chats"] for j in jobs)
            for j in mine:
                j["steps"] += Fraction(1, len(mine))
            parts.append(mine)
        if not call["tools"]:  # words only: reread for what the call before it was doing
            parts = [[j for j in mine if open_at(j, call["at"])]
                     for mine in given.get(call["after"]["id"] if call["after"] else None, [])]
        given[call["id"]] = parts
        for mine in parts:
            for j in mine:
                if call["read"] is None:
                    j["unread"] = True
                else:
                    j["tokens"] += Fraction(call["read"], len(parts) * len(mine))
    return nobody


# ---- the mover -------------------------------------------------------------------------------------

def commits_after(repo, head, tip, ref):
    """[(time, is a merge)] of the commits made on the branch after `head` up to `tip`; None when git can no longer
    tell: the branch is gone or rewritten, or some of them are on main's own line (fast-forwarded either way)."""
    if not re.fullmatch(r"[0-9a-f]{40,64}", head):
        return None
    if tip == head:
        return []
    if roster.git(repo, "merge-base", "--is-ancestor", head, tip) is None:
        return None
    # the first parent only: what came in from main was not committed here, the merge that brought it in was
    own = roster.git(repo, "log", "--first-parent", "--format=%H %ct %P", "%s..%s" % (head, tip), "--")
    main = roster.git(repo, "rev-list", "--first-parent", ref, "^" + head, "--")
    if own is None or main is None:
        return None
    own = [row.split() for row in own.splitlines()]
    if {row[0] for row in own} & set(main.split()):
        return None
    return [(int(row[1]), len(row) > 3) for row in own]


def events(job, line, later):
    """([(time, action, head it names)] of all on record that was done to this piece, whether commits cannot be told).
    "?" is a record that cannot be laid to anyone."""
    branch, folder = text(line, "branch"), text(line, "dir")

    def mine(r):  # a folder is used again: a record with no branch may be another job's
        if r.get("branch"):
            return r.get("branch") == branch
        return None if folder and r.get("dir") == folder else False

    ends = {(r.get("lane"), str(r.get("run"))): (at, r.get("rc")) for at, r in job["dispatches"] if r.get("event") == "end"}
    turns, unsure, found = [], [], []  # turns: the sailor's own time; unsure: time a commit may not be the captain's
    # a second hand-out writes the start line again, so a later turn is then no proof of a send
    again = sum(r.get("event") == "start" for _, r in job["queue"]) > 1
    for at, r in job["dispatches"]:
        event, lane, act = r.get("event"), r.get("lane"), None
        if event == "start" and lane in ("review", "implement"):
            own, end = mine(r), ends.get((lane, str(r.get("run"))))
            if lane == "review":
                act = "?" if end and end[1] != 0 else "review"
            elif r.get("soldier") and own:
                # a first turn starts by the hand-out; a later one because the captain sent something
                act = ("?" if again else "send") if turns else None
                turns.append((at, end[0] if end else None))
            else:  # a helper's run, or a turn that may be this job's: its commits are not surely the captain's
                act = "?"
                if own is not False:
                    unsure.append((at, end[0] if end else None))
        elif event == "warcamp" and r.get("action") in ("pushed", "refused"):
            own, act = mine(r), "push" if r.get("action") == "pushed" else "?"
        if act and own is not False:
            found.append((at, act if own else "?", text(r, "head")))
    found += [(at, "drop", "") for at, r in job["queue"] if r.get("event") == "drop"]
    run = text(line, "run")
    if re.fullmatch(r"[A-Za-z0-9][\w.-]*", run):
        md = roster.maybe(os.path.join(job["main"], ".charles", "runs", run, "RUN.md"))
        closed = re.search(r"^closed: (\S+)$", md, re.M)
        if closed and when(closed.group(1)) is not None:
            found.append((when(closed.group(1)), "close", ""))
    found += [(at, "merge", "") for at in job["merges"]]
    # nothing was committed for this line after the next line of the piece was written
    tip = text(later, "head") if later else "refs/heads/" + branch
    made = commits_after(job["main"], text(line, "head"), tip, job["ref"]) if branch else None
    for at, merge in made or []:
        # in a turn it is the sailor's; at its very start or end, or in one that never ended, it may be either
        if any(end is not None and a < at < end for a, end in turns):
            found.append((at, "sailor commit", ""))
        elif any(at >= a and (end is None or at == end or at == a) for a, end in turns) \
                or any(a <= at and (end is None or at <= end) for a, end in unsure):
            found.append((at, "?", ""))
        else:
            found.append((at, "merge commit" if merge else "commit", ""))
    return found, made is None


def verdict(line, later, done, lost):
    """same | different | no record, for one step line against what was done after it."""
    act, head = line.get("act"), text(line, "head")
    begin, end = when(line.get("time")), when(later.get("time")) if later else None
    if line.get("judged") is not True or act not in ACTS or begin is None:
        return "no record"
    window = []  # (time, action, head it names, certainly after the line and before the next)
    for at, did, on in done:
        if did in COMMITS:  # git's range between the two lines holds it, whatever the clock says
            at = max(at, begin) if end is None else min(max(at, begin), end)
            window.append((at, did, on, True))
        elif begin <= at and (end is None or at <= end):
            window.append((at, did, on, begin < at and at != end))
    window.sort(key=lambda e: e[0])
    captains = [e for e in window if e[1] != "sailor commit"]
    first = next((e for e in captains if e[3]), None)
    if not first:
        return "no record"
    earliest = [e for e in captains if e[0] <= first[0]]
    acts = {e[1] for e in earliest}
    if acts & {"?", "merge commit"} or (act in acts and len(acts) > 1):  # a tie has no known order
        return "no record"
    if first[1] == "commit":
        # a commit the line's own command asks for is part of the step, not another thing
        if act != "commit" and "commit everything" in text(line, "command"):
            return "no record"
    else:
        on = {e[2] for e in earliest if e[2]}
        # another head: something came in between, and git does not show it; unseen commits: only a named head is proof
        if on - {head} or head not in on and lost:
            return "no record"
    if act not in acts:
        return "different"
    if act in ("review", "push"):
        return "same" if head and {e[2] for e in earliest} == {head} else "no record"
    if act != "commit" and (lost or any(e[1] in COMMITS and e[0] <= first[0] for e in window)):
        return "no record"
    return "same"


def compare(job):
    """{verdict: how many} over the job's step lines; only `kind` makes a line a step."""
    lines = [r for _, r in sorted(job["entries"], key=lambda e: e[0])]
    count = dict.fromkeys(("same", "different", "no record"), 0)
    for n, line in enumerate(lines):
        if line.get("kind") != "step":
            continue
        later = lines[n + 1] if n + 1 < len(lines) else None
        count[verdict(line, later, *events(job, line, later))] += 1
    return count


# ---- a project's jobs ------------------------------------------------------------------------------

def carded(project, piece):
    """(how many answers or fields the job's card lacks, its target number); (None, None) when there is no card."""
    try:
        card = cards.load(project, piece["id"])
    except cards.Damaged:
        card = None
    if card is None:
        return None, None
    notes = [v for k in ("findings", "decisions") for v in (card.get(k) if isinstance(card.get(k), list) else [])]
    answers = card.get("missing") if isinstance(card.get("missing"), list) else []
    lacking = set(hand.missing(piece)) | {str(a) for a in answers} \
        | {k for k in ("goal", "files", "prove", "stage", "next") if not card.get(k)}
    block_ = card.get("target_block")
    target = block_.get("target") if isinstance(block_, dict) else None
    return len(lacking) + sum(bool(LACKS.fullmatch(str(v))) for v in notes), one_number(target)


def jobs_of(main, project, broken):
    """Every piece on the project's list, with what its logs say; chats are added by share()."""
    logs = {}
    for key, path, stamp in (
            ("queue", os.path.join(roster.HOME, project, "queue.jsonl"), "at"),
            ("dispatches", os.path.join(main, ".charles", "dispatches.jsonl"), "ts"),
            ("records", os.path.join(main, ".charles", "records.jsonl"), "ts"),
            ("mover", os.path.join(cards.state_dir(project), "mover.jsonl"), "time")):
        logs[key] = read_log(path, stamp)
        if logs[key][1]:
            broken.append("%s: %s.jsonl has unreadable lines" % (project, key))
    # later review findings are kept only here: no file is not "none found"
    if not os.path.exists(os.path.join(main, ".charles", "records.jsonl")):
        logs["records"] = [], [EVER]
    landed, reverted = roster.merges(main)
    # with no branch to read, a merge cannot be shown not reverted
    readable = any(roster.git(main, "rev-parse", "-q", "--verify", r) for r in
                   ("refs/remotes/origin/HEAD", "refs/remotes/origin/main", "refs/remotes/origin/master"))
    trees = hand.worktrees(main)
    ref = (roster.git(main, "symbolic-ref", "-q", "refs/remotes/origin/HEAD") or "").strip() or "refs/remotes/origin/main"
    jobs, pieces = [], hand.pieces(project)
    odd = [(at, at) for at, r in logs["queue"][0] if r.get("event") == "piece" and text(r, "id") not in pieces]
    if odd:
        broken.append("%s: queue.jsonl has jobs that cannot be read" % project)
    for key, piece in pieces.items():
        mine = [(at, r) for at, r in logs["queue"][0] if r.get("id") == key]
        starts = [(at, r) for at, r in mine if r.get("event") == "start"]
        job = {"project": project, "id": key, "piece": piece, "main": main, "real": os.path.realpath(main),
               "start": min((at for at, _ in starts), default=None), "merge": None, "merges": [], "dropped": piece["dropped"],
               "ended": piece["dropped"], "counted": False, "dirs": set()}
        jobs.append(job)
        if not starts:
            continue
        branches = {text(r, "branch") for _, r in starts} - {""}
        lanes = [(at, r) for at, r in logs["dispatches"][0] if text(r, "branch") in branches and at >= job["start"]]
        runs = sorted({text(r, "flow_run_id") for _, r in lanes} - {""})
        runs = [r for r in runs if re.fullmatch(r"[^/\0:]+", r) and r not in (".", "..")]
        mds = [roster.maybe(os.path.join(main, ".charles", "runs", r, "RUN.md")) for r in runs]
        parsed = [roster.parse_run(md) for md in mds]
        # every pull request ever pushed from its branch, and every merge ship.sh wrote into its runs
        links = {text(r, "pr") for _, r in lanes if r.get("action") == "pushed"} \
            | {m for run in parsed for m in re.findall(r"^pr: (\S+)", run["ship"], re.M)}
        links = {u for u in links if re.search(r"/pull/\d+$", u)}
        numbers = sorted({u.rsplit("/", 1)[1] for u in links})
        commits = dict(c for n in numbers for c in landed.get(n, []))
        for run in parsed:
            for sha in re.findall(r"^merge commit: ([0-9a-f]{7,64})\s*$", run["ship"], re.M):
                # the whole hash: a revert names it in full
                found = (roster.git(main, "show", "-s", "--format=%H %ct", sha, "--") or "").split()
                if len(found) == 2 and found[1].isdigit():
                    commits[found[0]] = int(found[1])
        commits = sorted((c for c in commits.items() if c[1] >= int(job["start"])), key=lambda c: c[1])
        job["merges"] = [at for _, at in commits]
        if commits:
            job["merge"] = commits[0][1]  # the first one; what came after is a fault after merge
        # closed runs end a job only when its branch shows nothing later; in doubt it is still open
        closes = [when(run["closed"]) if run["state"] != "open" else None for run in parsed]
        shut = max(closes) if closes and None not in closes else None
        if shut is not None and (hit(logs["dispatches"][1], shut, math.inf) or any(
                at > shut for at, r in starts + lanes if r.get("event") == "start" or r.get("action") == "pushed")):
            shut = None
        job["ended"] = job["ended"] or shut is not None
        entries = [(at, r) for at, r in logs["mover"][0] if r.get("id") == key]
        end = job["merge"]
        if not end:
            # the drop, or the last run's close; one with neither stays open only as long as records speak of it
            stops = [at for at, r in mine if r.get("event") == "drop"][:1]
            if shut is not None:
                stops.append(shut)
            lane_runs = {text(r, "run") for _, r in lanes} - {""}
            end = min(stops) if stops else max(
                at for at, _ in mine + entries + lanes
                + [(at, r) for at, r in logs["dispatches"][0] if text(r, "run") in lane_runs])
        job["dirs"] = {text(r, "dir") for _, r in lanes} | {text(r, "dir") for _, r in entries} \
            | {trees.get(b, "") for b in branches}
        job["dirs"] = {os.path.realpath(d) for d in job["dirs"] if d} - {job["real"]}
        # the sailor's name is left out: sailors are reused
        words = {text(r, "branch") for _, r in starts} | set(runs) | job["dirs"] | links \
            | {text(r, "dir") for _, r in lanes} | {text(r, "thread") for _, r in mine if r.get("event") == "seated"}
        words -= {"", main, job["real"]}
        either = [r"(?<![\w-])%s(?![\w-])" % re.escape(w) for w in sorted(words)]
        # the id is a plain word: not as a part of a path, a file or a longer name
        either.append(r"(?<![\w./-])%s(?![\w/-]|\.\w)" % re.escape(key))
        # its own files are named for it: the card, old place or new, and the plan
        # shortcut: another project's card of the same id matches too and splits the step; add the folder if ids repeat
        either.append(r"(?<![\w-])(?:\.cards/{0}\.json|\d{{4}}-\d\d-\d\d-{0}\.md)(?![\w-]|\.\w)".format(re.escape(key)))
        job.update(end=end, names=re.compile("|".join(either)), words=sorted(words | {key}),
                   number="|".join(numbers), steps=Fraction(0), tokens=Fraction(0), unread=False,
                   chats=set(), ref=ref, dispatches=logs["dispatches"][0], queue=mine, entries=entries)

        turns = {text(r, "run") for _, r in lanes} - {""}
        reports = [r for _, r in logs["records"][0] if r.get("kind") == "sailor" and text(r, "run") in turns]
        lost = hit(logs["records"][1], job["start"], math.inf)
        # a later turn whose report was not kept may have said something else
        ended = [text(r, "run") for _, r in logs["dispatches"][0]
                 if r.get("event") == "end" and r.get("lane") == "implement" and text(r, "run") in turns]
        unsaved = ended and ended[-1] not in {text(r, "run") for r in reports}
        job["reached"] = reached_in(text(reports[-1], "text")) if reports and not lost and not unsaved else None

        # a run that cannot be read, or a log line that hides one, leaves its counts unknown
        whole = runs and all(mds) and not hit(logs["dispatches"][1], job["start"], end)
        phases = [p for run in parsed for p in run["reviews"]]
        proofs = [roster.PROOF.search(p) for p in phases]
        # a run with a review that started and no round recorded has rounds nobody wrote down
        begun = {text(r, "flow_run_id") for _, r in lanes if r.get("event") == "start" and r.get("lane") == "review"}
        told = whole and all(run["reviews"] for r, run in zip(runs, parsed) if r in begun)
        # a finished review the run never wrote down; a failed, stopped or never-ended one is not finished
        asked = {text(r, "run"): text(r, "flow_run_id") for _, r in logs["dispatches"][0]
                 if r.get("event") == "start" and r.get("lane") == "review"
                 and (text(r, "branch") in branches or text(r, "flow_run_id") in runs)}
        done = {text(r, "run") for at, r in logs["dispatches"][0] if r.get("event") == "end" and r.get("rc") == 0
                and text(r, "run") in asked and at >= job["start"]}
        written = {r: len(run["reviews"]) for r, run in zip(runs, parsed)}
        told = told and all(n <= written.get(flow, 0) for flow, n in Counter(asked[r] for r in done).items())
        job["rounds"] = len(phases) if told else None
        job["proven"] = sum(int(p.group(1)) for p in proofs) if told and proofs and all(proofs) else None
        job["after"] = None
        # a review begun after the merge whose findings were never kept
        kept = {text(r, "run") for _, r in logs["records"][0] if r.get("kind") == "review"}
        unkept = job["merge"] and any(r.get("lane") == "review" and at > job["merge"]  # its start or its end
                                      and text(r, "run") not in kept and text(r, "run") in asked
                                      for at, r in logs["dispatches"][0])
        # what came after the merge can be anywhere later in the log
        if whole and job["merge"] and readable and not lost and not unkept \
                and not hit(logs["dispatches"][1], job["start"], math.inf):
            reopened = [when(s) for md in mds
                        for s in re.findall(r"^## Previous outcome \(superseded by reopen (\S+?)\)", md, re.M)]
            later = [f for at, r in logs["records"][0]
                     if r.get("kind") == "review" and at > job["merge"]
                     and (text(r, "flow_run_id") in runs or text(r, "run") in asked)
                     for f in (r.get("findings") if isinstance(r.get("findings"), list) else [None])
                     if f is None or isinstance(f, dict) and f.get("severity") in ("Critical", "Required")]
            if None not in later and None not in reopened:
                job["after"] = len(later) + sum(at > job["merge"] for at in reopened) + len(commits) - 1 \
                    + any(sha in reverted for sha, _ in commits)
        # records that a hidden line would change make no comparison
        job["mover_gap"] = any(hit(logs[k][1], job["start"], math.inf) for k in ("mover", "dispatches", "queue"))
        # a hidden list line after the job was queued may be its first start; a hidden log line, a name or folder
        listed = min(at for at, _ in mine)
        job["unlisted"] = any(lo <= end and hi > listed for lo, hi in logs["queue"][1])
        job["blind"] = job["unlisted"] or hit(logs["dispatches"][1], job["start"], end)
    return jobs, logs["queue"][1] + odd


def measure(job, talk, oldest):
    """The numbers of a merged job that are counted last; None is unknown, never 0."""
    gaps = [g for n, chat in enumerate(talk) if n in job["chats"] or job["real"] in chat["cwds"] or not chat["cwds"]
            for g in chat["gaps"]]
    # no chat log reaching back to the start: the old ones have been cleared away
    # a skipped chat that named it holds calls that were not counted; too low only matters for a job with a card
    seen = job["steps"] and not job["unheard"] and not job["blind"] and oldest <= job["start"] and not hit(gaps, job["start"], job["end"])
    count = compare(job) if job["entries"] and not job["mover_gap"] else None
    job["mover"] = count
    judged = count and count["same"] + count["different"]
    job["right"], job["judged"] = (count["same"], judged) if judged else (None, None)
    job["steps"] = job["steps"] if seen else None
    job["tokens"] = job["tokens"] if seen and not job["unread"] else None
    job["minutes"] = None if job["unlisted"] else Fraction(int(job["merge"] - job["start"]), 60)


# ---- the two groups --------------------------------------------------------------------------------

def show(value):
    if value is None:
        return "unknown"
    return str(int(value)) if value == int(value) else "%.1f" % value


def line(job, group):
    right = "unknown" if job["right"] is None else "%d/%d" % (job["right"], job["judged"])
    if job["mover"]:
        right += " no-record=%d" % job["mover"]["no record"]
    card = "-" if group == "without" else "unknown" if job["lacks"] is None else str(job["lacks"])
    return ("%-7s %s/%s  steps=%s named-right=%s tokens=%s minutes=%s rounds=%s faults-review=%s faults-after-merge=%s "
            "target=%s reached=%s card-missing=%s" % (
                group, job["project"], job["id"], show(job["steps"]), right, show(job["tokens"]), show(job["minutes"]),
                show(job["rounds"]), show(job["proven"]), show(job["after"]),
                job["target"] or "unknown", job["reached"] or "unknown", card))


def middle(jobs, key):
    """(middle value or None, the words for it)"""
    known = [j[key] for j in jobs if j[key] is not None]
    if not known:
        return None, "unknown (0 of %d known)" % len(jobs)
    mid = statistics.median(known)
    return mid, "%s from %d of %d jobs (%s to %s)" % (show(mid), len(known), len(jobs), show(min(known)), show(max(known)))


def trial(jobs, since, queue_gap):
    """(lines to print, verdict, why it is not keep)"""
    out, skipped, ready = [], [], {"without": [], "with": []}
    failed = []
    for j in sorted(jobs, key=lambda j: (j["start"] or math.inf, j["project"], j["id"])):
        new_way = j["start"] is not None and j["start"] >= since
        j["lacks"], j["target"] = carded(j["project"], j["piece"])
        # a merged job did not fail, whatever its card lacked
        lost = new_way and j["merge"] is None and j["ended"]
        if lost and j["lacks"] != 0:
            failed.append(j)
        why = ("never started" + (", dropped" if j["dropped"] else "") if j["start"] is None
               else "no merge found" + (", dropped" if j["dropped"] else "") if j["merge"] is None
               else "started before the cards and merged after" if not new_way and j["merge"] >= since else None)
        if why:
            skipped.append((j, why + (", card missing information: FAILED" if lost and j["lacks"] else
                                      ", card unknown" if lost and j["lacks"] is None else "")))
        else:
            ready["with" if new_way else "without"].append(j)
    # the ten nearest the day the cards came
    for group, cut in (("without", slice(None, -GROUP)), ("with", slice(GROUP, None))):
        for j in ready[group][cut]:
            skipped.append((j, "not among the %d jobs %s the cards nearest to them" % (
                GROUP, "before" if group == "without" else "after")))
    old, new = ready["without"][-GROUP:], ready["with"][:GROUP]
    out += [line(j, "without") for j in old] + [line(j, "with") for j in new]
    out += ["not counted: %s/%s  %s" % (j["project"], j["id"], why) for j, why in skipped]
    out += ["", "%-26s %-36s %s" % ("middle value (spread)", "without cards (%d)" % len(old), "with cards (%d)" % len(new))]
    mids = {}
    for key, label in MEASURES:
        (a, left), (b, right) = middle(old, key), middle(new, key)
        mids[key] = a, b
        out.append("%-26s %-36s %s" % (label, left, right))

    marks = [j["mover"] for j in old + new if j["mover"]]
    out.append("mover steps: " + (", ".join("%d %s" % (sum(m[k] for m in marks), k)
                                              for k in ("same", "different", "no record"))
               + ", from %d of %d jobs" % (len(marks), len(old + new)) if marks else "unknown"))
    why = []
    for key, label in (("steps", "captain steps"), ("tokens", "tokens reread")):
        a, b = mids[key]
        if any(j[key] is None for j in old + new) or a is None or b is None:
            why.append("%s are unknown for at least one job" % label)
        elif not b < a:
            why.append("%s did not go down" % label)
    if any(j["after"] is None for j in new):
        why.append("faults after merge are unknown for a job with a card")
    elif any(j["after"] for j in new):
        why.append("a fault was found after merge in a job with a card")
    if failed:
        why.append("%d job(s) with a card failed for missing information" % len(failed))
    if any(j["lacks"] is None for j in new + failed):
        why.append("a card could not be read")
    first = min((j["start"] for j in old + new), default=math.inf)
    if queue_gap and hit(queue_gap, first, math.inf):
        why.append("a list has unreadable lines, so a job may not be counted or listed")
    # slow jobs must not drop out of "the first ten" by being slow
    open_ = [j for j in jobs if new and j["start"] is not None and since <= j["start"] < new[-1]["start"]
             and j["merge"] is None and not j["ended"]]
    if len(old) < GROUP or len(new) < GROUP:
        return out, "not enough jobs yet", ["%d without cards and %d with, of %d each" % (len(old), len(new), GROUP)]
    if open_:
        return out, "not enough jobs yet", why + ["job(s) with a card started before the tenth are still open: %s"
                                                  % " ".join("%s/%s" % (j["project"], j["id"]) for j in open_)]
    return out, "drop" if why else "keep", why


def main():
    os.environ["GIT_OPTIONAL_LOCKS"] = "0"
    sys.stdout.reconfigure(errors="replace")
    top = argparse.ArgumentParser(prog="card-trial.py", description=__doc__,
                                  formatter_class=argparse.RawDescriptionHelpFormatter)
    top.add_argument("repo", nargs="*", default=["."], help="the repos whose jobs are counted (default: this one)")
    top.add_argument("--since", required=True, help="UTC time the cards came, e.g. 2027-01-01T11:00:00Z: a job first "
                     "started from then on had a card")
    top.add_argument("--chats", default=os.path.expanduser("~/.claude/projects"),
                     help="folder of the chat logs (default: ~/.claude/projects)")
    args = top.parse_args()
    since = when(args.since)
    if since is None:
        top.error("--since is not a time")
    try:
        projects = {}
        for repo in args.repo:
            main_, project = cards.project_of(repo)
            if not project or not os.path.isfile(os.path.join(roster.HOME, project, "queue.jsonl")):
                raise hand.Refused("%s has no list" % repo)
            projects[os.path.realpath(main_)] = main_, project
        broken, jobs, queue_gaps, mains = [], [], [], set(projects)
        for _, (main_, project) in sorted(projects.items()):
            found, gaps = jobs_of(main_, project, broken)
            queue_gaps += gaps
            jobs += found
        counted = list(jobs)
        # every other list too: a call about their jobs is not one of these, whichever repos were asked for
        for project in sorted(roster.folders(roster.HOME)):
            main_ = roster.maybe(os.path.join(roster.HOME, project, "path")).strip()
            if main_ and os.path.realpath(main_) not in mains \
                    and os.path.isfile(os.path.join(roster.HOME, project, "queue.jsonl")):
                mains.add(os.path.realpath(main_))
                jobs += jobs_of(main_, project, [])[0]
        for j in counted:
            j["counted"] = True
        started = [j for j in jobs if j["start"] is not None]
        messages, talk, left, oldest = chats(args.chats, mains)
        nobody = share(messages, talk, started)
        named = [j for j in counted if j["start"] is not None
                 and any(open_at(j, t["at"]) and names(t, j) for calls in left for t in calls)]
        for j in counted:
            if j["start"] is not None and j["merge"] is not None:
                j["unheard"] = j in named and j["start"] >= since
                measure(j, talk, oldest)
        unread = sum(len(chat["gaps"]) for n, chat in enumerate(talk) if not chat["cwds"]
                     or any(j["counted"] and (j["real"] in chat["cwds"] or n in j.get("chats", ())) for j in jobs))
        jobs = counted
        nobody = "unknown" if not talk else "at least %d" % nobody if unread else nobody
        out, verdict, why = trial(jobs, since, queue_gaps)
    except hand.Refused as e:
        print("REFUSED: %s" % roster.printable(str(e), 300))
        return 2
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
        return 2
    print("\n".join(out))
    print()
    for problem in broken + (["%d unreadable spot(s) in the captain's chats" % unread] if unread else []):
        print(problem)
    print("captain tool calls that were no job's: %s" % nobody)
    ids = sorted("%s/%s" % (j["project"], j["id"]) for j in named)
    print("skipped chats (begun in a worktree or a folder now gone) that named a counted job: %d%s"
          % (len(ids), " (%s)" % " ".join(ids) if ids else ""))
    for reason in why:
        print("not keep: " + reason)
    print("%s  [rule: %s]" % (verdict, RULE))
    return 0


if __name__ == "__main__":
    sys.exit(main())
