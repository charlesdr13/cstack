#!/usr/bin/env python3
"""warcamp-handout.py queue <repo dir> (--file F | --drop ID) | handout [--replay]   (run as `shipyard ...`)
warcamp-handout.py plan [--command] <worktree>   (run as `warcamp-plan.sh <worktree>`)

The captain lists pieces of work once; a pass starts each one the moment it can run, on its sailor or a
new recruit. A sailor is what the code calls a soldier, the captain what it calls the commander.
"""
import argparse
import calendar
import contextlib
import fcntl
import glob
import importlib.util
import io
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import traceback

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.realpath(__file__))
_spec = importlib.util.spec_from_file_location("roster", os.path.join(_here, "warcamp-roster.py"))
roster = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(roster)
clean, maybe, Refused = roster.printable, roster.maybe, roster.Refused

J5 = os.environ.get("WARCAMP_J5") or os.path.expanduser("~/.local/bin/j5")
MODEL = "claude-sonnet-5-6"
ID = re.compile(r"[a-z][a-z0-9-]{0,39}")
TARGET = ("settle_for", "target", "must_not_break", "proof", "floor")  # the target block of a piece that is not small
KEYS = {"id", "goal", "files", "prove", "brief", "after", "sailor", "field", "heavy", "aim", "row", "must", "order", *TARGET}
SMALL = re.compile(r"small( *: *\S.*)?", re.I)
EXAMPLE = 'e.g. "aim": "200 files/s", "must": ["an empty file gives no rows"]'
HEADER = re.compile(r"^(\(detached \w+\)|\S+)  (\S+)  (.+?)  \(review rounds: [^)]*\)$")
# states of `shipyard next` in which a piece waits for the captain
CAPTAIN = re.compile(r"uncommitted work|never reviewed|soldier work after|.* changed after the last review|cannot tell what the "
                     r"last review|a finished review is not recorded|reviewed and not pushed|soldier stopped")
CALLED = "(only what people call you on screen; work and write as usual)"


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


# ---- the list --------------------------------------------------------------------------------------

@contextlib.contextmanager
def locked(name=".list.lock", how=fcntl.LOCK_EX):
    """One lock for all projects: `.list.lock` only while a list is written, `.handout.lock` for a whole pass
    or a removal by the sweep, `.handout.live` while a process is there to look at the mark.
    Yields the fd so a j5 child can keep holding it, or None when `how` does not wait and it is taken."""
    os.makedirs(roster.HOME, exist_ok=True)
    fd = os.open(os.path.join(roster.HOME, name), os.O_RDWR | os.O_CREAT, 0o644)
    try:
        try:
            fcntl.flock(fd, how)
        except BlockingIOError:
            yield None
        else:
            yield fd
    finally:
        os.close(fd)


def records(path):
    for line in maybe(path).split("\n"):
        try:
            r = json.loads(line)
        except (ValueError, RecursionError):
            continue
        if isinstance(r, dict):
            yield r


def add(project, *new):
    with locked():
        append(project, *new)


def append(project, *new):
    """Under `locked()`. Rewritten whole, so a kill leaves all of it or none."""
    path = os.path.join(roster.HOME, project, "queue.jsonl")
    old = maybe(path)
    lines = "".join(json.dumps(dict(r, at=now())) + "\n" for r in new)
    roster.replace(path, (old + ("\n" if old and not old.endswith("\n") else "") + lines).encode("utf-8", "replace"), 0o644)


def pieces(project):
    """id -> piece with what happened to it, in the order listed."""
    found = {}
    for r in records(os.path.join(roster.HOME, project, "queue.jsonl")):
        event, key = r.get("event"), r.get("id")
        if not (isinstance(key, str) and ID.fullmatch(key)):
            continue
        if event == "piece" and isinstance(r.get("files"), list):
            found[key] = dict(r, project=project, dropped=False, start=None, seated=False, failed="", last=None, idle="")
        elif key in found:
            p = found[key]
            if event == "drop":
                p["dropped"] = True
            elif event == "start":
                p.update(start=r, seated=False, idle="")
            elif event == "seated":
                p["seated"] = True
            elif event == "idle":
                p["idle"] = str(r.get("why"))
            elif event == "failed":
                p.update(start=None, last=p["start"], failed=str(r.get("at")), idle="")
    return found


def begin(project, start):
    """Writes a `start`, unless the piece was dropped since the pass read the list."""
    with locked():
        if pieces(project)[start["id"]]["dropped"]:
            return False
        append(project, start)
    return True


AGAIN = os.path.join(roster.HOME, ".handout.again")  # a request no pass has begun to serve


def since(record):
    try:
        return time.time() - calendar.timegm(time.strptime(record["at"], "%Y-%m-%dT%H:%M:%SZ"))
    except (KeyError, ValueError, TypeError):
        return float("inf")


def age(path):
    try:
        return time.time() - os.stat(path).st_mtime
    except OSError:
        return float("inf")


def one_line(value):
    return isinstance(value, str) and value.strip() and len(value.splitlines()) == 1


def bigger(p):
    aim = p.get("aim")  # pieces queued before aim have none
    return isinstance(aim, str) and bool(aim.strip()) and not SMALL.fullmatch(aim.strip())


def answers(p):
    """The target block's answers that are there, each one line."""
    return {k: p[k] for k in TARGET if bigger(p) and one_line(p.get(k)) and p[k].splitlines() == [p[k]]}


def missing(p):
    return [k for k in TARGET if k not in answers(p)] if bigger(p) else []


def literal(path):
    if not (one_line(path) and path.isprintable()) or re.search(r"[*?\[\]{}\\]", path) or path.startswith("/"):
        return False
    return not {"", ".", "..", ".git"} & set(path.removesuffix("/").split("/"))


def check(new, known, sailors):
    if not isinstance(new, list) or not new or not all(isinstance(p, dict) for p in new):
        raise Refused("give a JSON list of pieces")
    try:
        json.dumps(new, ensure_ascii=False).encode()
    except UnicodeEncodeError:
        raise Refused("the text holds half a character")
    seen = set()
    for p in new:
        key = p.get("id")
        if not (isinstance(key, str) and ID.fullmatch(key)):
            raise Refused("bad id: use [a-z][a-z0-9-]{0,39}")
        if key in known or key in seen:
            raise Refused("%s: the id is already used" % key)
        seen.add(key)

        def need(ok, what):
            if not ok:
                raise Refused("%s: %s" % (key, what))

        need(not set(p) - KEYS, "unknown key %s" % clean(", ".join(sorted(set(p) - KEYS)), 100))
        need(one_line(p.get("goal")), "goal must be one line")
        aim = p.get("aim")
        need(one_line(aim) and (SMALL.fullmatch(aim.strip()) or re.search(r"\d", aim)),
             'aim must be "small" or one line with a number, ' + EXAMPLE)
        must = p.get("must")
        need("must" not in p and SMALL.fullmatch(aim.strip()) or isinstance(must, list) and must
             and all(one_line(m) and m.splitlines() == [m] for m in must),
             "must lists one line per provable thing%s, %s"
             % ("" if SMALL.fullmatch(aim.strip()) else ", unless aim is small", EXAMPLE))
        if os.environ.get("WARCAMP_CARDS") in ("1", "on"):
            need(not missing(p), "missing answers: %s. A piece whose aim is not small gives each in one line"
                 % ", ".join(missing(p)))
        need(isinstance(p.get("files"), list) and p["files"] and all(map(literal, p["files"])),
             "files must list literal repo paths, or folders ending in /")
        need(isinstance(p.get("prove"), list) and p["prove"]
             and all(isinstance(c, str) and c.strip() for c in p["prove"]), "prove needs at least one command")
        if "sailor" in p:
            need(p["sailor"] in sailors, "no such sailor")
        else:
            need(one_line(p.get("field")), "without a sailor, field must say in one line what a new one is for")
        need("field" not in p or one_line(p["field"]), "field must be one line")
        # a line break at the end passes one_line; the id must come back character for character
        need("row" not in p or one_line(p["row"]) and p["row"].splitlines() == [p["row"]], "row must be one line")
        need(isinstance(p.get("brief", ""), str), "brief must be text")
        need(isinstance(p.get("order", ""), str), "order must be text")
        need(isinstance(p.get("heavy", False), bool), "heavy must be true or false")
        need(isinstance(p.get("after", []), list) and all(isinstance(a, str) for a in p.get("after", [])),
             "after must list ids")
    for p in new:
        for a in p.get("after", []):
            if a not in known and a not in seen:
                raise Refused("%s: after %s, which is not on the list" % (p["id"], clean(a, 50)))
    left = {p["id"]: set(p.get("after", [])) & seen for p in new}
    while left:
        free = [k for k, after in left.items() if not after & set(left)]
        if not free:
            raise Refused("after makes a cycle: %s" % ", ".join(left))
        for k in free:
            del left[k]


def queue(args):
    trees = roster.git(args.repo, "worktree", "list", "--porcelain")
    if not trees:
        raise Refused("%s is not a git repository" % args.repo)
    main = trees.split("\n", 1)[0].removeprefix("worktree ")
    project = os.path.basename(main)
    base = os.path.join(roster.HOME, project)
    thread = os.environ.get("T3CODE_THREAD_ID", "")
    new = None
    if args.drop is None:
        if not re.fullmatch(r"\S+", thread):
            raise Refused("T3CODE_THREAD_ID is not set: run this from the captain's chat")
        try:
            new = json.loads(sys.stdin.read() if args.file == "-" else roster.read(args.file))
        except (OSError, ValueError, RecursionError):
            raise Refused("cannot read JSON from %s" % args.file)
    with locked():
        path = maybe(os.path.join(base, "path")).strip()
        if path and os.path.realpath(path) != os.path.realpath(main):
            raise Refused("project %s already belongs to %s" % (project, path))
        known = pieces(project)
        if new is None:
            if args.drop not in known:
                raise Refused("%s is not on the list of %s" % (clean(args.drop, 50), project))
            append(project, {"event": "drop", "id": args.drop})
            print("DROPPED %s/%s" % (project, args.drop))
        else:
            check(new, known, roster.soldiers_of(project) if os.path.isdir(base) else [])
            os.makedirs(base, exist_ok=True)
            roster.replace(os.path.join(base, "path"), (main + "\n").encode(), 0o644)
            append(project, *[dict(p, event="piece", captain="agent:j5:a2a:" + thread) for p in new])
            print("QUEUED %s: %s" % (project, ", ".join(p["id"] for p in new)))
    wake()  # first: a kill while the cards are written must not leave a piece without a start
    cards(main)
    return 0


def cards(repo):
    """Rewrites the project's cards; a card that cannot be is said, and stops nothing."""
    try:
        done = run([sys.executable, "-I", os.path.join(_here, "warcamp-card.py"), "refresh", repo], 30)
        print(done.stdout, end="", flush=True)
        print(done.stderr, end="", file=sys.stderr)
        if done.returncode:
            print("cards not written", file=sys.stderr)
    except (OSError, subprocess.TimeoutExpired):
        print("cards not written", file=sys.stderr)


def wake():
    """A pass of its own; this process does not wait for it."""
    open(AGAIN, "a").close()  # before returning, so the request stands even if the process below dies early
    subprocess.Popen([sys.executable, "-I", os.path.realpath(__file__), "handout"], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def idle(args):
    """A sailor's chat came up without tools: record it on the piece whose start message it just got."""
    text = sys.stdin.buffer.read().decode("utf-8", "replace")
    with locked():
        # a goal can be queued again: the message is that of the newest start still wanted
        mine = [(roster.text(p["start"], "at"), i, key, p) for i, (key, p) in enumerate(pieces(args.project).items())
                if not p["dropped"] and p["start"] and roster.text(p["start"], "sailor") == args.sailor
                and "Goal: %s\n" % p.get("goal") in text and "your captain, %s," % p.get("captain") in text]
        key, p = max(mine, default=(None,) * 4)[2:]
        if not p or p["idle"]:
            return 0
        append(args.project, {"event": "idle", "id": key, "why": args.why})
    wake()
    return 0


# ---- the decision ----------------------------------------------------------------------------------

def overlap(a, b):
    a, b = a.rstrip("/"), b.rstrip("/")
    return a == b or a.startswith(b + "/") or b.startswith(a + "/")


def decide(s):
    """Pure: the same snapshot gives the same starts and reasons."""
    busy, taken = dict(s["busy"]), set(s["taken"])
    at_work, heavy, room = s["at_work"], s["heavy_at_work"], max(0, int(s["mem_gb"] - 4))
    held = {name: list(p["held"]) for name, p in s["projects"].items()}
    starts, waiting = [], []
    for piece in s["pieces"]:
        project, key, named = piece["project"], piece["id"], piece["sailor"]
        p = s["projects"][project]
        unmet = [a for a in piece["after"] if a not in p["merged"]]
        clash = next(([f, who] for f in piece["files"] for g, who in held[project] if overlap(f, g)), None)
        sailor, new = None, False
        if named:
            mates = sorted((int(n[len(named) + 1:]), n) for n in p["sailors"] if re.fullmatch(re.escape(named) + r"-\d+", n))
            sailor = next((n for n in [named] + [n for _, n in mates] if n in p["sailors"] and n not in busy), None)
        else:  # the recruit its failed start made, else whoever fits
            again = [n for n in [piece.get("again")] if n and roster.is_recruit(n)]
            sailor = next((n for n in again + piece.get("fits", []) if n in p["sailors"] and n not in busy), None)
        why = (p["blocked"] if p["blocked"]
               else "after %s, which %s" % (unmet[0], "was dropped" if unmet[0] in p["dropped"] else "is not merged") if unmet
               else "shares %s with %s" % tuple(clash) if clash
               else "the load is 32 or more" if s["load"] >= 32
               else "less than 5 GB free for worktrees" if s["free_gb"] < 5
               else "8 sailors are at work" if at_work >= 8
               else "%d pieces wait for the captain" % p["captain"] if p["captain"] >= 2
               else "2 heavy pieces are at work" if piece["heavy"] and heavy >= 2
               else "the account of %s is switched off" % named if named in p.get("off", [])
               else "no sailor %s with a C13 account" % named if named and named not in p["sailors"]
               else "no memory for a new sailor" if not sailor and room < 1
               else None)
        if why:
            waiting.append({"project": project, "id": key, "why": why})
            continue
        if not sailor:
            sailor = None if named else next((n for n in s.get("free", []) if n not in taken), None)
            if not sailor:
                n = 2 if named else 1
                while "%s-%d" % (named or "deckhand", n) in taken:
                    n += 1
                sailor = "%s-%d" % (named or "deckhand", n)
            new = True
            taken.add(sailor)
            room -= 1
        busy[sailor] = "%s/%s" % (project, key)
        held[project] += [[f, key] for f in piece["files"]]
        at_work += 1
        heavy += piece["heavy"]
        starts.append({"project": project, "id": key, "sailor": sailor, "new": new})
    return {"starts": starts, "waiting": waiting}


# ---- the snapshot ----------------------------------------------------------------------------------

def run(args, timeout, **kw):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    return subprocess.run(args, env=dict(env, GIT_TERMINAL_PROMPT="0"), capture_output=True, encoding="utf-8",
                          errors="replace", timeout=timeout, **kw)


def default_branch(repo):
    ref = (roster.git(repo, "symbolic-ref", "-q", "refs/remotes/origin/HEAD") or "").strip()
    names = [ref.removeprefix("refs/remotes/origin/")] if ref else ["main", "master"]
    return next((n for n in names if roster.git(repo, "rev-parse", "-q", "--verify", "refs/remotes/origin/" + n)), None)


def log_of(repo):
    """(branch -> folders a sailor worked in, branch -> pull request number of its push)"""
    worked, pushed = {}, {}
    for r in records(os.path.join(repo, ".charles", "dispatches.jsonl")):
        branch = roster.text(r, "branch")
        if r.get("event") == "start" and r.get("lane") == "implement" and roster.text(r, "soldier"):
            worked.setdefault(branch, []).append(roster.text(r, "dir"))
        elif r.get("event") == "warcamp" and r.get("action") == "pushed":
            number = re.search(r"/pull/(\d+)", roster.text(r, "pr"))
            if number:
                pushed[branch] = number.group(1)
    return worked, pushed


def next_lines(repo):
    """[(branch, sailors, state)] from `shipyard next`, or None when it cannot list them all."""
    try:
        done = run(["bash", os.path.join(_here, "warcamp-next.sh"), repo], 90)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if done.returncode or re.search(r"^cannot list pieces: |  cannot read it: ", done.stdout, re.M):
        return None
    return [(m.group(1), m.group(2).split(","), m.group(3)) for m in map(HEADER.match, done.stdout.split("\n")) if m]


def worktrees(repo):
    """branch as `shipyard next` names it -> folder"""
    found = {}
    for block in (roster.git(repo, "worktree", "list", "--porcelain") or "").split("\n\n"):
        row = dict(line.partition(" ")[::2] for line in block.split("\n"))
        if "worktree" in row:
            name = row.get("branch", "").removeprefix("refs/heads/") or "(detached %s)" % row.get("HEAD", "")[:12]
            found[name] = row["worktree"]
    return found


def changed(folder, default):
    base = (roster.git(folder, "merge-base", "origin/" + default, "HEAD") or "").strip()
    out = (roster.git(folder, "diff", "--name-only", "--no-renames", "-z", base or "HEAD") or "") \
        + (roster.git(folder, "ls-files", "--others", "--exclude-standard", "-z") or "")
    return sorted({f for f in out.split("\0") if f and not f.startswith(".charles/")})


def project_state(project, listed, busy, names, off):
    """What a project with waiting pieces holds; adds its busy sailors to `busy`."""
    repo = maybe(os.path.join(roster.HOME, project, "path")).strip()
    state = {"blocked": None, "sailors": [], "off": [], "captain": 0, "merged": [], "dropped": [], "held": []}
    if not os.path.isdir(repo):
        state["blocked"] = "no folder for this project"
        return state
    for n in roster.soldiers_of(project):
        if "soldier-" + n in off:
            state["off"].append(n)
        elif names is None or "soldier-" + n in names:
            state["sailors"].append(n)
    try:
        fetched = run(["git", "-c", "core.hooksPath=/dev/null", "-C", repo, "fetch", "-q", "origin"], 60).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        fetched = False
    default = default_branch(repo) if fetched else None
    if not default:
        state["blocked"] = "cannot fetch origin" if not fetched else "cannot tell the default branch"
        return state
    lines = next_lines(repo)
    if lines is None:
        state["blocked"] = "shipyard next cannot list pieces"
        return state
    landed = roster.merges(repo)[0]
    worked, pushed = log_of(repo)
    trees, over, open_ = worktrees(repo), set(), {}
    for key, p in listed.items():
        start = p["start"] or {}
        branch = roster.text(start, "branch")
        if branch and pushed.get(branch) in landed:
            state["merged"].append(key)
        elif p["dropped"] or branch in worked and not any(map(os.path.isdir, worked[branch])):
            state["dropped"].append(key)
        elif branch:
            open_[branch] = p
            continue
        else:
            continue
        over.add(branch)
    holds = {branch: (p["id"], [roster.text(p["start"], "sailor")], list(p["files"])) for branch, p in open_.items()}
    for branch, sailors, what in lines:
        if branch in over or what.startswith("merged"):
            continue
        state["captain"] += bool(CAPTAIN.match(what))
        label, who, files = holds.get(branch, (branch, [], []))
        holds[branch] = (label, who + sailors, files)
    for branch, (label, sailors, files) in holds.items():
        if branch in trees:
            files = files + changed(trees[branch], default)
        state["held"] += [[f, label] for f in files]
        for sailor in sailors:
            busy[sailor] = "%s/%s" % (project, label)
    return state


def accounts():
    """(names of C13's accounts, its worktrees folder, names switched off); nothing else: the file can hold keys."""
    try:
        data = json.loads(roster.read(roster.SETTINGS))
        found = data.get("providerInstances", {})
        off = {n for n, a in found.items() if isinstance(a, dict) and a.get("enabled") is False}
        return set(found), data.get("worktreesDirectory"), off
    except (OSError, ValueError, AttributeError, TypeError, RecursionError):
        return None, None, set()


def natural(name):
    return [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", name)]  # deckhand-2 before deckhand-10


def same_area(field, name, agent, sailors):
    def plain(value):
        return (value or "").strip().removesuffix(".").strip().lower()

    twin = re.fullmatch(r"(.+)-\d+", name)
    name = twin.group(1) if twin and twin.group(1) in sailors else name
    return bool(plain(field)) and plain(field) in (plain(name), plain(roster.field_of(agent)))


def fits(project, sailors, files, field):
    """Who is asked first for a piece that names no sailor: by its files or its area; in a full project, any recruit."""
    everybody = roster.soldiers_of(project)
    full = sum(map(roster.is_recruit, everybody)) >= 8  # or odd field texts would recruit without end
    found, rest = [], []
    for n in sailors:
        folder = os.path.join(roster.HOME, project, n)
        try:
            agent = maybe(os.path.join(folder, "agent.md"))
            covered = len(roster.matched(roster.yours(agent), files))
            key = (-covered, -roster.RANKS.index(roster.rank_of(folder)), natural(n), n)
        except OSError:  # one that cannot be read is not asked
            continue
        hand = roster.is_recruit(n)
        if covered == len(set(files)) or same_area(field, n, agent, everybody) or hand and covered:
            found.append(key)
        elif hand and full:
            rest.append(key)
    return [key[-1] for key in sorted(found) + sorted(rest)]


def used_names():
    """Every `Name:` any sailor of any project has."""
    used = set()
    for path in glob.glob(os.path.join(glob.escape(roster.HOME), "*", "*", "agent.md")):
        try:
            found = re.search(r"^Name:[ \t]*([^(\n]*)", maybe(path), re.M)
        except OSError:
            continue
        if found:
            used.add(found.group(1).strip())
    return used


def machine(trees_dir):
    fake = os.environ.get("WARCAMP_HANDOUT_LIMITS")  # "load free_gb mem_gb", for the selftest
    if fake:
        return [float(n) for n in fake.split()]
    path = os.path.expanduser(trees_dir if isinstance(trees_dir, str) and trees_dir else "~")
    while not os.path.exists(path) and path != os.path.dirname(path):
        path = os.path.dirname(path)
    memory = re.search(r"^MemAvailable:\s*(\d+)", roster.read("/proc/meminfo"), re.M)
    return [os.getloadavg()[0], shutil.disk_usage(path).free / 2 ** 30, int(memory.group(1)) / 2 ** 20]


def snapshot(lists):
    names, trees_dir, off = accounts()
    load, free, memory = machine(trees_dir)
    taken = {n.removeprefix("soldier-") for n in names or ()}
    for project in roster.folders(roster.HOME):
        taken.update(roster.folders(os.path.join(roster.HOME, project)))
    busy, turns, at_work = {}, set(), 0
    for path in sorted(glob.glob(os.path.join(glob.escape(roster.HOME), ".threads", "*", "turn"))):
        # one a crash left behind: its worktree is gone, or it is older than `shipyard next` calls working
        if not os.path.isdir(maybe(os.path.join(os.path.dirname(path), "worktree")).strip()) or age(path) > 7200:
            continue
        at_work += 1
        turn = next(records(path), {})
        sailor = roster.text(turn, "soldier")
        turns.add((sailor, roster.text(turn, "branch")))
        busy[sailor] = "a turn"
    heavy, waiting, projects = 0, [], {}
    for project, listed in lists.items():
        try:
            worked = log_of(maybe(os.path.join(roster.HOME, project, "path")).strip())[0]
        except OSError:  # project_state says why the project starts nothing
            worked = {}
        for p in listed.values():
            start = p["start"]
            if not start:
                if not p["dropped"]:
                    waiting.append(p)
                continue
            branch = roster.text(start, "branch")
            turning = (roster.text(start, "sailor"), branch) in turns
            # a chat that has not begun after 10 minutes is not at work
            coming = not turning and not p["dropped"] and branch not in worked and since(start) < 600
            at_work += coming
            heavy += bool(p.get("heavy")) and (turning or coming)
    for project in sorted({p["project"] for p in waiting}):
        projects[project] = project_state(project, lists[project], busy, names, off)
    waiting.sort(key=lambda p: (str(p.get("at")), p["project"]))  # stable: file order breaks ties
    used = used_names()
    free_names = [slug for slug, name in roster.PEOPLE.items() if name not in used and slug not in taken]
    asked = []
    for p in waiting:
        one = {"project": p["project"], "id": p["id"], "files": p["files"], "after": p.get("after", []),
               "sailor": p.get("sailor"), "again": roster.text(p["last"] or {}, "sailor"), "heavy": bool(p.get("heavy"))}
        if not one["sailor"]:
            one["fits"] = fits(p["project"], projects[p["project"]]["sailors"], p["files"],
                               roster.text(p, "field"))
        asked.append(one)
    return {"load": load, "free_gb": free, "mem_gb": memory, "at_work": at_work, "heavy_at_work": heavy,
            "busy": busy, "taken": sorted(taken), "free": free_names, "projects": projects, "pieces": asked}


# ---- starting a piece ------------------------------------------------------------------------------

class Failed(Exception):
    pass


class Unsure(Exception):
    """A chat may or may not exist: nothing is recorded, the next pass looks it up."""


PROVE = "The commands that prove a piece come with each piece.\n"


def section(agent, title, fill):
    """`agent` with the text under `## title` replaced by fill(old text); added at the end when missing."""
    # a fenced block is taken whole: a line in it that looks like a heading ends nothing
    found = re.search(r"^## %s[ \t]*$\n?((?:\s*^(`{3,}).*?^\2`*[ \t]*$)?.*?)(?=^## |\Z)" % title, agent, re.M | re.S)
    if not found:
        agent = agent.rstrip("\n") + "\n\n## %s\n" % title
        return agent + fill("")
    after = agent[found.end():]
    return agent[:found.start()] + "## %s\n" % title + fill(found.group(1)) + ("\n" if after else "") + after


def refit(agent, p):
    """A returning recruit's files grow by this piece's; its field and name stay."""
    def owned(old):
        lines = old.strip("\n").split("\n") if old.strip("\n") else []
        new = list(dict.fromkeys("- `%s`" % f for f in p["files"]))
        add = [line for line in new if line not in lines]
        paths = [line for line in lines if re.fullmatch(r"- `.*`", line)]
        older = [line for line in paths if line not in new]
        gone = older[:max(0, len(paths) + len(add) - 40)]  # the oldest go, never one of this piece
        return "".join(line + "\n" for line in lines + add if line not in gone)

    return section(section(agent, "Yours", owned), "Test", lambda _: PROVE)


def lessons_for(project, field):
    """The lessons a new recruit begins with: from its area's sailor, else from the highest-ranked one."""
    sailors, found = roster.soldiers_of(project), []
    for n in sailors:
        folder = os.path.join(roster.HOME, project, n)
        lessons = os.path.join(folder, "lessons.md")
        try:
            if os.path.isfile(lessons):
                found.append((not same_area(field, n, maybe(os.path.join(folder, "agent.md")), sailors),
                              -roster.RANKS.index(roster.rank_of(folder)), natural(n), maybe(lessons)))
        except OSError:
            continue
    return min(found)[-1] if found else None


def make_sailor(repo, p, sailor):
    """Enlists the sailor a start names, or fits a returning recruit to the piece; True when it enlisted."""
    project, named = p["project"], p.get("sailor")
    folder = os.path.join(roster.HOME, project, sailor)
    twin = named and sailor != named
    recruit = not twin and roster.is_recruit(sailor)
    if not twin and not recruit:  # a captain's sailor is never remade or rewritten
        return False
    agent_path, names = os.path.join(folder, "agent.md"), accounts()[0]
    source = os.path.join(roster.HOME, project, named) if twin else None
    made = not os.path.isfile(agent_path) or names is not None and "soldier-" + sailor not in names
    if made:
        # also the people this pass is still recruiting
        used = used_names() | {roster.PEOPLE.get(n) for n in p.get("coming", ())}
        # a twin takes from the end, the other end than the recruits
        name = roster.PEOPLE.get(sailor) or next(
            (n for n in (reversed(roster.NAMES) if twin else roster.NAMES) if n not in used), sailor)
        if os.path.isfile(agent_path):  # half made: keep what was written
            agent = maybe(agent_path)
        elif source:
            agent = maybe(os.path.join(source, "agent.md"))
            old = re.search(r"^Name:[^(\n]*(\(.*)?$", agent, re.M)
            line = "Name: %s %s" % (name, old and old.group(1) or CALLED)
            agent = agent[:old.start()] + line + agent[old.end():] if old else line + "\n\n" + agent
        else:
            agent = "# %s\n\nName: %s %s\n\nField: %s\n\n## Yours\n%s\n## Test\n%s" % (
                sailor, name, CALLED, p.get("field"), "".join("- `%s`\n" % f for f in p["files"]), PROVE)
        with tempfile.NamedTemporaryFile("w", encoding="utf-8") as f:
            f.write(agent)
            f.flush()
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    roster.enlist(argparse.Namespace(repo=repo, name=sailor, agent_file=f.name, rank="rookie",
                                                     deckhand=True))
            except (Refused, OSError) as e:
                raise Failed("cannot recruit %s: %s" % (sailor, e))
    elif recruit:
        old = maybe(agent_path)
        new = refit(old, p)
        if new != old:
            roster.replace(agent_path, new.encode("utf-8", "replace"), 0o644)
    lessons = os.path.join(folder, "lessons.md")
    if not os.path.exists(lessons):
        text = lessons_for(project, p.get("field")) if recruit else \
            maybe(os.path.join(source, "lessons.md")) if os.path.isfile(os.path.join(source, "lessons.md")) else None
        if text is not None:
            roster.replace(lessons, text.encode(), 0o644)
    return made


def mistakes(project):
    """The message lines on the crew's past mistakes; none when there are none or they cannot be read."""
    try:
        wrong = roster.past_mistakes(project)
    except Exception:  # a hint: no record may fail a start
        return []
    head = "Mistakes this crew made before: avoid them while building, and check your diff against them before you report."
    return [head, *["- " + w for w in wrong], ""] if wrong else []


def requirements(p):
    """[(R number, the words)] of a piece's `must`: the sailor's message and the plan file both read this."""
    must = p.get("must")  # rows queued before must have none
    return [("R%d" % n, m) for n, m in enumerate(must, 1)] if isinstance(must, list) else []


def kept(spec, wanted):
    """A plan that is there must hold each queued line, ticked or not: the reviewer grades that file."""
    with open(spec, encoding="utf-8", errors="replace", newline="\n") as f:
        there = {re.sub(r"^- \[[xX]\]", "- [ ]", line.rstrip("\r\n")) for line in f}
    lacks = [(n, line) for n, line in ((n, "- [ ] **%s** %s" % (n, words)) for n, words in wanted) if line not in there]
    if lacks:
        raise Refused("the plan lacks %s: %s (in %s, left as it is)" % (", ".join(n for n, _ in lacks), lacks[0][1], spec))
    print("KEPT %s" % spec)
    return 0


def plan(args):
    """Writes docs/specs/<date>-<id>.md from the queued row of the piece on this worktree's branch.
    --command only prints that path and the commands `shipyard next` shows for it."""
    top = (roster.git(args.dir, "rev-parse", "--show-toplevel") or "").rstrip("\n")
    trees = roster.git(args.dir, "worktree", "list", "--porcelain")
    branch = (roster.git(args.dir, "symbolic-ref", "--short", "-q", "HEAD") or "").strip()
    if not top or not trees or not branch:
        raise Refused("%s is not a git worktree on a branch" % args.dir)
    main = trees.split("\n", 1)[0].removeprefix("worktree ")
    project = os.path.basename(main)
    path = maybe(os.path.join(roster.HOME, project, "path")).strip()
    mine = [p for p in pieces(project).values() if p["start"] and roster.text(p["start"], "branch") == branch] \
        if path and os.path.realpath(path) == os.path.realpath(main) else []
    if not mine or not requirements(mine[-1]):
        raise Refused("no queued piece with must on branch %s: write the plan by hand" % branch)
    p = mine[-1]
    day = re.match(r"\d{4}-\d\d-\d\d", roster.text(p["start"], "at"))  # of the start, so every run names one file
    folder = os.path.join(top, "docs", "specs")
    spec = os.path.join(folder, "%s-%s.md" % (day.group() if day else now()[:10], p["id"]))
    if args.command:
        print(spec)
        print("bash %s %s && bash %s init %s fast-flow %s --spec %s" % tuple(map(shlex.quote, (
            os.path.join(_here, "warcamp-plan.sh"), top, os.path.join(_here, "run-state.sh"), top, p["goal"], spec))))
        return 0
    # the sailor wrote this folder: a link in it must not lead the write outside
    if not os.path.realpath(folder).startswith(os.path.realpath(top) + os.sep):
        raise Refused("%s leads outside the worktree" % folder)
    os.makedirs(folder, exist_ok=True)
    text = "\n".join(["# " + p["id"], "", "Goal: " + p["goal"], "Aim: " + p.get("aim", ""), "", "## Requirements", "",
                      *["- [ ] **%s** %s" % r for r in requirements(p)], "", "## Sign-off", ""])
    with tempfile.NamedTemporaryFile(dir=folder, prefix=".tmp-") as f:
        f.write(text.encode("utf-8", "replace"))
        f.flush()
        os.chmod(f.name, 0o644)
        try:
            os.link(f.name, spec)  # whole or not at all, and never over a plan that is there
        except FileExistsError:
            return kept(spec, requirements(p))
    print("PLAN %s" % spec)
    return 0


def message(p):
    aim = p.get("aim", "").strip()  # pieces queued before aim have none
    return "\n".join([
        "Goal: " + p["goal"],
        *(["Aim: " + aim, "The goal is what must be done; the aim is how far to push the same line, in the same files, "
           "no new scope." + ("" if answers(p) else " Report the number you reached and what stopped you: an unclear "
           "goal, a missing check or a real limit.")] if aim and not SMALL.fullmatch(aim) else []), "",
        *(["Aim this high, never wider: no extra features, no more spend.",
           *["%s: %s" % a for a in answers(p).items()],
           "End your report with the number you reached and, if it is short of the target, which stopped you: "
           "unclear goal, missing check or real limit.", ""] if answers(p) else []),
        *(["Build against each requirement, and give a proof for each by its number in your report:",
           *["%s %s" % r for r in requirements(p)], ""] if requirements(p) else []),
        "Change only these files (a path ending in / is a folder); nothing else may change:",
        *["- " + f for f in p["files"]], "",
        *([p["brief"], ""] if p.get("brief") else []),
        "Prove it with:", *p["prove"], "",
        *mistakes(p["project"]),
        "Report to your captain, %s, with j5_send_message." % p.get("captain"),
        "Read your lessons.md and check each line against your diff before you report.",
        "Run only the tests for what you changed.", ""])


def seated(p, start, thread):
    add(p["project"], {"event": "seated", "id": p["id"], "thread": thread})
    print("STARTED %s/%s %s %s" % (p["project"], p["id"], start.get("sailor"), start.get("branch")), flush=True)


def seat(repo, p, start, lock, resumed=False):
    """Makes the chat of a written `start` and records it."""
    sailor = roster.text(start, "sailor")
    if "soldier-" + sailor in accounts()[2]:  # switched off since the start was written
        raise Failed("the account of %s is switched off" % sailor)
    new = make_sailor(repo, p, sailor) or resumed and sailor != p.get("sailor")
    default = default_branch(repo)
    if not default:
        raise Failed("cannot tell the default branch")
    tries = 2 if new else 1  # C13 may not have read a new account yet
    while True:
        with tempfile.TemporaryFile() as text:  # a file, not a pipe: a kill cannot cut the message short
            text.write(message(p).encode("utf-8", "replace"))
            text.seek(0)
            try:
                # the child holds the lock while it lives, so no other pass acts on a half-made chat
                done = run([J5, "thread", "start", repo, "-", "--title", start["title"], "--provider", "soldier-" + sailor,
                            "--model", MODEL, "--reasoning", "medium", "--worktree", "origin/" + default, "--branch", start["branch"], "--json"],
                           120, stdin=text, pass_fds=[lock])
            except subprocess.TimeoutExpired:
                add(p["project"], start)  # C13 may still be making it: the 30 s before the lookup count from here
                raise Unsure("j5 did not answer")
            except OSError as e:
                raise Failed("cannot run j5: %s" % e.strerror)
        if done.returncode == 0:
            break
        tries -= 1
        time.sleep(30 if tries else 3)
        thread = find_chat(repo, start["title"])  # j5 can fail after C13 made the chat
        if thread:
            return seated(p, start, thread)
        if not tries:
            raise Failed(clean(done.stderr.strip() or done.stdout.strip(), 200) or "j5 exited %d" % done.returncode)
        add(p["project"], start)
    try:
        thread = json.loads(done.stdout)["thread_id"]
    except (ValueError, KeyError, TypeError):
        raise Unsure("j5 gave no thread id")
    seated(p, start, thread)


def find_chat(repo, title):
    try:
        done = run([J5, "thread", "list", "--project", repo, "--json"], 60)
        chats = json.loads(done.stdout) if done.returncode == 0 else None
        return next((c["threadId"] for c in chats if c.get("title") == title), "")
    except (OSError, subprocess.TimeoutExpired, ValueError, TypeError, KeyError, AttributeError):
        raise Unsure("cannot list the chats")


def attempt(p, lock, start=None):
    """One start, new or left unfinished. Returns why the piece still waits, or None."""
    repo = maybe(os.path.join(roster.HOME, p["project"], "path")).strip()
    resumed = start is None
    try:
        if not os.path.isdir(repo):
            raise Unsure("no folder for this project")
        earlier = p["start"] if resumed else p["last"]
        if earlier:
            time.sleep(min(30, max(0, 30 - since(earlier if resumed else {"at": p["failed"]}))))
            thread = find_chat(repo, earlier.get("title"))
            if thread:
                if not resumed:
                    add(p["project"], earlier)
                return seated(p, earlier, thread)
        start = p["start"] if resumed else start
        # again for a resumed one: a second stop is looked up 30 s after this
        if not begin(p["project"], start):
            return None
        seat(repo, p, start, lock, resumed)
    except Unsure as e:
        return "start not confirmed: %s" % e
    except (Failed, OSError, KeyError, ValueError) as e:
        why = "start failed: %s" % clean(str(e), 250)
        add(p["project"], {"event": "failed", "id": p["id"], "why": why})
        return why
    return None


def one_pass(lock):
    """Starts what can run; returns the repos whose cards are then to be written."""
    def listed():
        return {n: pieces(n) for n in roster.folders(roster.HOME)
                if os.path.isfile(os.path.join(roster.HOME, n, "queue.jsonl"))}

    lists, why, ended = listed(), {}, False
    for p in [p for found in lists.values() for p in found.values()]:
        if p["start"] and not p["seated"] and not p["dropped"]:
            problem = "a start failed in this pass" if ended else attempt(p, lock)
            if problem:
                # only a failed start ends the pass: a chat that cannot be looked up must not stop every project
                why[p["project"], p["id"]], ended = problem, ended or problem.startswith("start failed")
    lists = listed()
    state = snapshot(lists)
    decision = decide(state)
    why = {**{(w["project"], w["id"]): w["why"] for w in decision["waiting"]}, **why}
    if decision["starts"] and not ended:
        with open(os.path.join(roster.HOME, "handout.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps({"at": now(), "snapshot": state, "decision": decision}) + "\n")
    # one that failed goes last, the latest failure at the very end, so it cannot end every pass ahead of the others
    coming = [s["sailor"] for s in decision["starts"] if s["new"]]
    for s in sorted(decision["starts"], key=lambda s: lists[s["project"]][s["id"]]["failed"]):
        p, key = dict(lists[s["project"]][s["id"]], coming=coming), (s["project"], s["id"])
        if ended:
            why.setdefault(key, "a start failed in this pass")
            continue
        start = {"event": "start", "id": p["id"], "sailor": s["sailor"], "at": now(),
                 "branch": "s/%s-%s" % (s["sailor"], p["id"]), "title": "%s: %s" % (s["sailor"], p["id"])}
        problem = attempt(p, lock, start)
        if problem:
            why[key], ended = problem, problem.startswith("start failed")
    repos = []
    for project, found in lists.items():
        try:
            worked = log_of(maybe(os.path.join(roster.HOME, project, "path")).strip())[0]
        except OSError:  # a log that cannot be read hides nothing
            worked = {}
        for key, p in pieces(project).items():  # read again: a chat can come up idle during the pass
            if p["idle"] and not p["dropped"] and roster.text(p["start"] or {}, "branch") not in worked:
                why[project, key] = "failed to start: " + p["idle"]
        mine = [(key, clean(why[project, key], 300)) for key in found if (project, key) in why]
        roster.replace(os.path.join(roster.HOME, project, "waiting"),
                       "".join("waiting: %s  %s\n" % w for w in mine).encode("utf-8", "replace"), 0o644)
        for w in mine:
            print("waiting: %s/%s  %s" % ((project,) + w))
        repo = maybe(os.path.join(roster.HOME, project, "path")).strip()
        if os.path.isdir(repo):
            repos.append(repo)
    roster.promote()
    return repos


def handout():
    """Runs a pass, or leaves a mark for the one running and returns at once."""
    os.makedirs(roster.HOME, exist_ok=True)
    open(AGAIN, "a").close()
    while True:
        crash, repos = None, []
        with locked(".handout.live", fcntl.LOCK_EX | fcntl.LOCK_NB) as alone:  # no child inherits it: taken means alive
            if alone is None:
                print("a hand-out is running: it will do one more pass")
                return 0
            with locked(".handout.lock") as lock:  # waits for a j5 that outlived its pass, or for a sweep's removal
                with contextlib.suppress(FileNotFoundError):
                    os.remove(AGAIN)
                try:
                    repos = one_pass(lock) or []
                except Exception as e:
                    crash = e
            for repo in repos:  # outside the hand-out lock: a slow card holds up no start
                cards(repo)
        # looked at after the release, so a mark left at any earlier moment is seen
        if not os.path.exists(AGAIN):
            if crash:
                raise crash
            return 0
        if crash:
            traceback.print_exception(crash)


def replay():
    total = different = 0
    for line in maybe(os.path.join(roster.HOME, "handout.jsonl")).split("\n"):
        if not line:
            continue
        total += 1
        try:
            r = json.loads(line)
            different += decide(r["snapshot"]) != r["decision"]
        except Exception:  # a record that cannot be decided again is a difference
            different += 1
    print("%d decisions, %d differences" % (total, different))
    return 1 if different else 0


def main():
    sys.stdout.reconfigure(errors="replace")
    top = argparse.ArgumentParser(prog="shipyard")
    sub = top.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("queue")
    p.add_argument("repo")
    what = p.add_mutually_exclusive_group(required=True)
    what.add_argument("--file")
    what.add_argument("--drop")
    p = sub.add_parser("handout")
    p.add_argument("--replay", action="store_true")
    p = sub.add_parser("plan")  # warcamp-plan.sh, not a command of `shipyard`
    p.add_argument("dir")
    p.add_argument("--command", action="store_true")
    p = sub.add_parser("idle")  # warcamp-filter.py, not a command of `shipyard`
    for name in ("project", "sailor", "why"):
        p.add_argument(name)
    args = top.parse_args()
    try:
        if args.cmd == "queue":
            return queue(args)
        if args.cmd == "plan":
            return plan(args)
        if args.cmd == "idle":
            return idle(args)
        return replay() if args.replay else handout()
    except Refused as e:
        print("REFUSED: %s" % clean(str(e), 300))
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


if __name__ == "__main__":
    sys.exit(main())
