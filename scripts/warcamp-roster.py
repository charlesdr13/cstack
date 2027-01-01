#!/usr/bin/env python3
"""warcamp-roster.py show [<project>] [--json] | rank <project>/<soldier> <rank> --reason T
   | recruit <repo dir> <name> --agent-file F [--rank R]
   | page <project> [--file F] | ship <name> <repo dir>...
   | inspector <project> [<name>|off]     (run as `shipyard ...`)
warcamp-roster.py reviews <repo dir>   (writes <repo>/.charles/records.outcomes.json)

Points are worked out from each project's records on every `show` and never stored.
"""
import argparse
import codecs
import datetime
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

RANKS = ("rookie", "private", "sergeant", "lieutenant", "first mate")  # as stored in the rank file
SEA = ("deckhand", "sailor", "bosun", "second mate", "first mate")  # as people read them
NEEDS = (0, 10, 30, 60, 100)  # points at which each rank is reached
HOME = os.path.abspath(os.environ.get("WARCAMP_HOME") or os.path.expanduser("~/.warcamp"))
SETTINGS = os.environ.get("WARCAMP_C13_SETTINGS") or os.path.expanduser("~/.j5code/userdata/settings.json")
PROOF = re.compile(r"(?:^|\D)(\d+) proven, \d+ dropped; open: (\d+)\s*$")
OPEN = re.compile(r"(?:^|; )open: (\d+)\s*$")
PAGE_WORDS = 800
NAMES = """Ferdinand Magellan,James Cook,Zheng He,Ibn Battuta,Vasco da Gama,Leif Erikson,Roald Amundsen,Ernest Shackleton,
Gudrid Thorbjarnardottir,Jeanne Baret,Abel Tasman,Bartolomeu Dias,John Cabot,Francis Drake,Willem Barents,Henry Hudson,
Vitus Bering,Louis de Bougainville,Matthew Flinders,George Vancouver,Fridtjof Nansen,Robert Peary,Matthew Henson,Tupaia,
Ahmad ibn Majid,Pytheas,Hanno,Xu Fu,Rabban Bar Sauma,Juan Sebastian Elcano,Jacques Cartier,Samuel de Champlain,
Pedro Alvares Cabral,Amerigo Vespucci,Mary Kingsley,Isabella Bird,Freya Stark,Gertrude Bell,Ellen MacArthur,Joshua Slocum,
Robin Knox-Johnston,Naomi James,Tim Severin,Thor Heyerdahl,Jacques Cousteau,Sylvia Earle""".replace("\n", "").split(",")
PEOPLE = {n.lower().replace(" ", "-"): n for n in NAMES}  # a recruit's folder -> its person
# shortcut: known shapes only, it will not catch a bare random string
SECRET = re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY"
                    r"|(?<![A-Za-z0-9])(?:sk-|ghp_|gho_|github_pat_|xox[a-z]-)[A-Za-z0-9_-]{8,}"
                    r"|AKIA[0-9A-Z]{16}"
                    r"|eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\."
                    r"|(?i:password|token)[ \t]*=[ \t]*[\"']?[^\s\"'`]"
                    r"|://[^\s/@:]*:[^\s/@]+@")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def maybe(path):
    try:
        return read(path)
    except FileNotFoundError:
        return ""


def text(record, key):
    value = record.get(key)
    return value if isinstance(value, str) else ""


def printable(value, limit):
    """Records and model output are untrusted: printable characters only."""
    if not isinstance(value, str):
        return ""
    return "".join(c if c.isprintable() else " " for c in value)[:limit].strip()


def journal(folder):
    """run -> its newest reflection record, in the order those were written."""
    latest = {}
    for line in maybe(os.path.join(folder, "reflections.jsonl")).split("\n"):
        try:
            r = json.loads(line)
        except (ValueError, RecursionError):
            continue
        if isinstance(r, dict) and isinstance(r.get("run"), str) and r.get("state") in ("running", "done"):
            latest.pop(r["run"], None)
            latest[r["run"]] = r
    return latest


def reflections(folder):
    """The newest five for `show --json`: only known fields, each of its own type or null."""
    def string(value, limit):
        return printable(value, limit) if isinstance(value, str) else None

    def score(value):
        return value if isinstance(value, list) and len(value) == 2 and all(type(n) is int for n in value) else None

    def linked(item):
        url = item.get("url") if isinstance(item, dict) else None
        return (isinstance(url, str) and url.startswith("https://") and url.isprintable() and " " not in url
                and len(url) <= 2000)

    try:
        latest = journal(folder)
    except OSError:
        return []
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 1800))
    found = []
    for r in reversed(list(latest.values())):
        at = string(r.get("at"), 40)
        # a running record this old was left behind by a process that died
        if r["state"] == "running" and not (re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", at or "") and at >= since):
            continue
        read = r.get("read")
        found.append({
            "run": printable(r["run"], 200), "at": at, "state": r["state"], "wrong": string(r.get("wrong"), 90),
            "read": [{"title": string(i.get("title"), 200), "url": i["url"]} for i in read if linked(i)][:3]
                    if isinstance(read, list) else None,
            "check": string(r.get("check"), 300), "kept": string(r.get("kept"), 500),
            "tossed": string(r.get("tossed"), 500), "past": score(r.get("past")), "before": score(r.get("before")),
            "after": score(r.get("after")), "failed": r["failed"] if isinstance(r.get("failed"), bool) else None})
        if len(found) == 5:
            break
    return found


def git(repo, *args):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    done = subprocess.run(["git", "-c", "log.showSignature=false", "-C", repo, *args], env=env,
                          capture_output=True, encoding="utf-8", errors="replace")
    return done.stdout if done.returncode == 0 else None


def folders(path):
    return sorted(n for n in os.listdir(path) if not n.startswith(".") and os.path.isdir(os.path.join(path, n)))


def soldiers_of(project):
    path = os.path.join(HOME, project)
    return [n for n in folders(path) if os.path.isfile(os.path.join(path, n, "agent.md"))]


def rank_of(folder):
    lines = maybe(os.path.join(folder, "rank")).splitlines()
    rank = lines[0].rstrip() if lines else ""
    return rank if rank in RANKS else "rookie"


def field_of(agent):
    found = re.search(r"^Field:[ \t]*(\S.*?)\s*$", agent, re.M)
    return found.group(1) if found else None


def ship_of(project):
    return printable(maybe(os.path.join(HOME, project, "ship")), 200)


def mates(project):
    """The other repos of the project's ship: [(project, folder)]."""
    name = ship_of(project)
    records = [(n, os.path.join(HOME, n, "path")) for n in folders(HOME) if name and n != project and ship_of(n) == name]
    return [(n, maybe(record).strip() or record) for n, record in records]  # no folder: name the empty record


def inspector_of(project):
    """The ship's inspector: the project's own file, else a mate's; "" when there is none."""
    for name in [project] + [n for n, _ in mates(project)]:
        found = printable(maybe(os.path.join(HOME, name, "inspector")), 60)
        if found:
            return found
    return ""


# ---- records ---------------------------------------------------------------------------------------

def parse_run(md):
    """The parts of RUN.md a mission needs (same reading as mission.sh)."""
    run = {"goal": None, "started": "", "closed": "", "ship": "", "reviews": []}
    phase, fence, block = None, False, []
    head = md.split("\n## Open items", 1)[0]
    for line in head.split("\n"):
        if line.startswith("- ["):
            found = re.match(r"- \[\d\d:\d\dZ\] (review|ship)\b", line)
            phase, fence = found.group(1) if found else None, False
            if phase == "review":
                run["reviews"].append("")
        elif phase and line.startswith("  ```"):
            if fence:
                if phase == "review":
                    run["reviews"][-1] = block[-1] if block else ""
                else:
                    run["ship"] = "\n".join(block)
            fence, block = not fence, []
        elif fence:
            block.append(line)
    for key in ("goal", "started"):
        found = re.search(r"^- %s: (.*)$" % key, md, re.M)
        if found:
            run[key] = found.group(1)
    run["state"] = ("abandoned" if re.search(r"^## Abandoned$", md, re.M)
                    else "closed" if re.search(r"^## Outcome", md, re.M) else "open")
    closed = re.findall(r"^closed: (.*)$", md, re.M)
    if run["state"] != "open" and closed:
        run["closed"] = closed[-1]
    run["reopened"] = len(re.findall(r"^## Previous outcome \(superseded by reopen", md, re.M))
    return run


def merges(repo):
    """PR number -> [(sha, commit time)] and the reverted shas, on the local origin/<default>."""
    ref = (git(repo, "symbolic-ref", "-q", "refs/remotes/origin/HEAD") or "").strip()
    out = None
    for name in [ref] if ref else ["refs/remotes/origin/main", "refs/remotes/origin/master"]:
        out = git(repo, "log", "--format=%x01%H %ct%n%B", name)
        if out is not None:
            break
    landed, reverted = {}, set()
    for commit in (out or "").split("\x01")[1:]:
        first, _, body = commit.partition("\n")
        sha, _, when = first.partition(" ")
        found = re.search(r"\(#(\d+)\)\s*$", body.split("\n", 1)[0])
        if found and when.isdigit():
            landed.setdefault(found.group(1), []).append((sha, int(when)))
        reverted.update(re.findall(r"This reverts commit ([0-9a-f]{40,64})", body))
    return landed, reverted


def records_of(repo):
    """The dispatch log's records; a broken line is skipped."""
    records = []
    try:
        with open(os.path.join(repo, ".charles", "dispatches.jsonl"), encoding="utf-8", errors="replace") as log:
            for line in log:
                try:
                    record = json.loads(line)
                except (ValueError, RecursionError):
                    continue
                if isinstance(record, dict):
                    records.append(record)
    except FileNotFoundError:
        return []
    return records


def reviewing(repo):
    """Reviews that started at most 2 hours ago and have not ended."""
    records = records_of(repo)
    ended = {text(r, "run") for r in records if text(r, "event") == "end" and text(r, "lane") == "review"}
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 7200))
    return [{"branch": printable(r.get("branch"), 200) or None, "run": printable(r.get("flow_run_id"), 200) or None,
             "at": r["ts"], "inspector": printable(r.get("inspector"), 60) or None}
            for r in records if text(r, "event") == "start" and text(r, "lane") == "review"
            and text(r, "run") not in ended and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", text(r, "ts"))
            and r["ts"] >= since]


def queued_rows(project):
    """(sailor, branch) -> (when a piece was first handed out there, its work-log row or None), from the queue,
    which only grows. A branch name alone can belong to two pieces: s/ann-2-x is ann's 2-x and ann-2's x."""
    rows, found = {}, {}
    try:
        lines = read(os.path.join(HOME, project, "queue.jsonl")).split("\n")
    except OSError:
        return {}
    for line in lines:
        try:
            r = json.loads(line)
            event, key = r.get("event"), r.get("id")
            if event == "piece":
                row = r.get("row")
                rows[key] = row if isinstance(row, str) else None
            elif event == "start" and key in rows:
                found.setdefault((text(r, "sailor"), text(r, "branch")), (text(r, "at"), rows[key]))
        except (ValueError, RecursionError, AttributeError, TypeError):
            continue
    return found


def missions_of(repo, queued=None):
    """[(soldier names, mission)] for every run whose review was the first to grade a soldier's turn.
    With queued_rows(), a mission also has `row`; sailors of one run with different rows each get their own."""
    records = records_of(repo)
    turns, graded, greens, pushes, reviews, ended = {}, {}, {}, [], {}, {}
    for r in records:
        event, lane, folder = text(r, "event"), text(r, "lane"), text(r, "dir")
        if event == "start" and lane == "implement" and text(r, "soldier") and folder:
            turns.setdefault(folder, []).append(r)
        elif event == "end" and lane == "implement":
            ended[text(r, "run")] = text(r, "ts")
        elif event == "end" and lane == "review" and r.get("rc") == 0 and folder:
            run = text(r, "flow_run_id")
            if run and run not in (".", "..") and "/" not in run and "\0" not in run:
                graded.setdefault(run, {})[folder] = text(r, "branch")
                reviews.setdefault(folder, []).append((text(r, "ts"), run))
        elif event == "green" and folder:
            greens.setdefault(folder, []).append(r)
        elif event == "warcamp":
            pushes.append(r)
    def owner(turn):  # a reused folder holds turns of several runs: the first review after a turn decides
        done = ended.get(text(turn, "run")) or text(turn, "ts")
        after = [v for v in reviews.get(turn["dir"], []) if v[0] >= done]
        return min(after)[1] if after else None

    landed = None
    found = []
    for run_id, dirs in graded.items():
        if not any(d in turns for d in dirs):
            continue
        md = maybe(os.path.join(repo, ".charles", "runs", run_id, "RUN.md"))
        if not md:
            continue
        run = parse_run(md)
        end = run["closed"] or "9999"
        lanes = [r for d in dirs for r in turns.get(d, []) if text(r, "ts") <= end and owner(r) == run_id]
        if not lanes:
            continue
        first = min(text(r, "ts") for r in lanes)
        branches = [text(r, "branch") for r in lanes if text(r, "branch")] or [b for b in dirs.values() if b]
        mine = [p for p in pushes if text(p, "branch") in branches and first <= text(p, "ts") <= end]
        shipped = re.search(r"^pr: (\S+)", run["ship"], re.M)
        urls = [text(p, "pr") for p in mine if text(p, "action") == "pushed" and text(p, "pr")]
        pr = shipped.group(1) if shipped else urls[-1] if urls else None
        number = re.search(r"/pull/(\d+)", pr or "")
        commits = []
        if number:
            landed = landed or merges(repo)
            commits = landed[0].get(number.group(1), [])

        proofs = [(PROOF.search(p), OPEN.search(p)) for p in run["reviews"]]
        proven = [int(a.group(1)) if a else None for a, _ in proofs]
        clean = [bool(a and a.group(2) == "0") or bool(b and b.group(1) == "0") for a, b in proofs]
        points, why = 0, []
        if run["state"] == "closed":
            rules = []
            if clean and clean[0] and proven[0] == 0:
                rules.append((3, "clean first review"))
            elif clean and clean[-1]:
                rules.append((1, "review passed after fixes"))
            green = [g for d in dirs for g in greens.get(d, []) if first <= text(g, "ts") <= end]
            # ship.sh merges only when GitHub's checks passed, so its receipt counts as green
            github = all(re.search(r"^%s: \S" % key, run["ship"], re.M) for key in ("head", "merge commit"))
            if github or green and sorted(green, key=lambda g: text(g, "ts"))[-1].get("rc") == 0:
                rules.append((2, "green"))
            if any(sha in landed[1] for sha, _ in commits):
                rules.append((-6, "reverted"))
            elif any(time.time() - when >= 7 * 86400 for _, when in commits):
                rules.append((3, "merged 7 days, not reverted"))
            rules += [(-3, "reopened")] * run["reopened"]
            points = sum(n for n, _ in rules)
            why = ["%+d %s" % rule for rule in rules]
        mission = {
            "run": run_id, "goal": run["goal"], "branch": branches[0] if branches else None,
            "at": run["closed"] or run["started"] or None, "state": run["state"], "reviews": len(run["reviews"]),
            "proven": proven[-1] if proven else None,
            "first_clean": False if proven and proven[0] else True if proven[:1] == [0] and clean[0] else None,
            "points": points, "why": why, "pr": pr,
            "merged": bool(commits), "refused": sum(text(p, "action") == "refused" for p in mine)}
        own = {}  # sailor -> rows of the pieces this run's turns were handed out for
        for r in lanes:
            at, row = (queued or {}).get((text(r, "soldier"), text(r, "branch")), ("", None))
            # a turn that is not this piece's counts as no row: an earlier one on the branch is not its
            own.setdefault(text(r, "soldier"), set()).add(row if at and text(r, "ts") >= at else None)
        who = {}
        for name in sorted({text(r, "soldier") for r in lanes}):
            got = own[name]  # never another sailor's: no row is better than a wrong one
            who.setdefault(next(iter(got)) if len(got) == 1 else None, []).append(name)
        found += [(names, dict(mission, row=row) if row else mission) for row, names in who.items()]
    found.sort(key=lambda m: (m[1]["at"] or "", m[1]["run"]), reverse=True)
    return found


# ---- show --------------------------------------------------------------------------------------------

def collect(only):
    problems, projects = [], []
    try:
        names = folders(HOME)
    except FileNotFoundError:
        names = []
    except OSError as e:
        names, problems = [], ["%s: %s" % (HOME, e.strerror)]
    if only is not None:  # a project's name, or a ship's
        names = [n for n in names if n == only or (only and ship_of(n) == only)]
        if not names:
            problems.append("%s: no such project" % only)
    for project in names:
        base = os.path.join(HOME, project)
        try:
            soldiers = soldiers_of(project)
            blocked = maybe(os.path.join(base, "captain-block")).strip() == "on"
            vice = maybe(os.path.join(base, "vice-admiral")).strip() == "on"
            ship = ship_of(project)
        except OSError as e:
            problems.append("%s: %s" % (project, e.strerror))
            continue
        try:
            inspector = inspector_of(project)
        except OSError as e:
            inspector = ""
            problems.append("%s: %s" % (project, e.strerror))
        if not soldiers and not blocked and not vice and not ship and not inspector:
            continue
        path, missions, running = None, [], []
        try:
            path = maybe(os.path.join(base, "path")).strip() or None
            if path:
                if not os.path.isdir(path):
                    raise OSError("no folder at %s" % path)
                running = reviewing(path)
                missions = missions_of(path, queued_rows(project))
        except Exception as e:  # one bad project must not hide the others
            problems.append("%s: cannot read its records (%s)" % (project, e))
        entry = {"project": project, "path": path, "soldiers": []}
        if blocked:
            entry["captain_block"] = True
        if vice:
            entry["vice_admiral"] = True
        if ship:
            entry["ship"] = ship
        if inspector:
            entry["inspector"] = inspector
        if running:
            entry["reviewing"] = running
        for name in soldiers:
            folder = os.path.join(base, name)
            try:
                rank = rank_of(folder)
                field = field_of(read(os.path.join(folder, "agent.md")))
                lessons = [line.strip().removeprefix("- ") for line in maybe(os.path.join(folder, "lessons.md")).splitlines()
                           if line.strip() and not line.startswith("#")]
            except OSError as e:
                problems.append("%s/%s: %s" % (project, name, e.strerror))
                continue
            mine = [m for who, m in missions if name in who]
            points = sum(m["points"] for m in mine)
            above = RANKS.index(rank) + 1
            ready = RANKS[above] if above < len(RANKS) and points >= NEEDS[above] else None
            entry["soldiers"].append({"name": name, "field": field, "rank": rank, "points": points,
                                      "ready_for": ready, "lessons": lessons, "missions": mine[:40],
                                      "reflections": reflections(folder)})
        projects.append(entry)
    return {"projects": projects, "problems": problems}


def show(args):
    out = collect(args.project)
    if args.json:
        print(json.dumps(out))
        return 0
    lines = []
    for p in out["projects"]:
        lines.append("%s (%s)%s" % (p["project"], p["path"] or "no path",
                                    "  captain block on" if p.get("captain_block") else "")
                     + ("  vice admiral on" if p.get("vice_admiral") else "")
                     + ("  ship " + p["ship"] if p.get("ship") else "")
                     + ("  inspector " + p["inspector"] if p.get("inspector") else ""))
        for s in p["soldiers"]:
            lines.append("  %s  %s  %d points%s  %s" % (s["name"], SEA[RANKS.index(s["rank"])], s["points"],
                         "  ready for " + SEA[RANKS.index(s["ready_for"])] if s["ready_for"] else "", s["field"] or ""))
            lines += ["    %+d  %s  %s  %s" % (m["points"], m["run"], m["state"], m["goal"] or "") for m in s["missions"][:10]]
    lines += ["problem: " + p for p in out["problems"]]
    for line in lines or ["no soldiers"]:
        # records are untrusted: no terminal escapes
        print("".join(c if c.isprintable() else " " for c in line))
    return 0


# ---- rank, recruit -----------------------------------------------------------------------------------

def replace(path, data, mode, prefix=".tmp-"):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=prefix)
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    finally:
        if os.path.lexists(tmp):
            os.unlink(tmp)


def rank(args):
    project, _, name = args.soldier.partition("/")
    folder = os.path.join(HOME, project, name)
    bad = any(not n or n.startswith(".") or "/" in n for n in (project, name))
    if bad or not os.path.isfile(os.path.join(folder, "agent.md")):
        print("shipyard: unknown soldier %s" % args.soldier, file=sys.stderr)
        return 2
    if not args.reason.strip():
        print("shipyard: --reason is empty", file=sys.stderr)
        return 2
    old = set_rank(folder, args.rank, args.reason.strip())
    print("%s: %s -> %s" % (args.soldier, old, args.rank))
    return 0


def set_rank(folder, new, reason):
    """Logs the change, then writes it; returns the rank it was."""
    record = {"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
              "from": rank_of(folder), "to": new, "reason": reason}
    with open(os.path.join(folder, "ranks.jsonl"), "a", encoding="utf-8") as f:
        f.write(json.dumps(record) + "\n")
    replace(os.path.join(folder, "rank"), (new + "\n").encode(), 0o644)
    return record["from"]


def lowered(folder):
    """Whether the newest change on record lowered the rank: points must not undo that."""
    for line in reversed(maybe(os.path.join(folder, "ranks.jsonl")).split("\n")):
        try:
            r = json.loads(line)
            if r["to"] != r["from"]:
                return RANKS.index(r["to"]) < RANKS.index(r["from"])
        except (ValueError, KeyError, TypeError, RecursionError):
            continue
    return False


def promote():
    """One step up for each sailor whose points reach the next rank."""
    for p in collect(None)["projects"]:
        for s in p["soldiers"]:
            folder = os.path.join(HOME, p["project"], s["name"])
            who = "%s/%s" % (p["project"], s["name"])
            try:
                # read again: somebody may have raised it by hand since the points were counted
                if s["ready_for"] and RANKS.index(rank_of(folder)) < RANKS.index(s["ready_for"]) and not lowered(folder):
                    old = set_rank(folder, s["ready_for"], "points: %d" % s["points"])
                    print(printable("%s: %s -> %s (points: %d)" % (who, old, s["ready_for"], s["points"]), 500))
            except OSError as e:
                print(printable("problem: %s: %s" % (who, e.strerror), 500))


def stored(word):
    """The stored word for a sea name; any other word as it is."""
    return dict(zip(SEA, RANKS)).get(word, word)


class Refused(Exception):
    pass


def yours(agent):
    """The backticked paths under `## Yours`, as regexes over repo paths."""
    section = re.search(r"^## Yours[ \t]*$(.*?)(?=^## |\Z)", agent, re.M | re.S)
    patterns = []
    for line in (section.group(1) if section else "").split("\n"):
        tokens = re.findall(r"`([^`\s]+)`", line.split(" except ")[0])
        # "`scripts/`: `engine-*.sh`" narrows the folder to the names after it
        if len(tokens) > 1 and re.match(r"\s*-\s*`[^`]*/`:", line):
            tokens = [tokens[0] + t for t in tokens[1:]]
        for token in tokens:
            parts = re.split(r"(\*\*/|\*\*|\*|\?)", token.rstrip("/"))
            wild = {"**/": "(?:.*/)?", "**": ".*", "*": "[^/]*", "?": "[^/]"}
            patterns.append(re.compile("".join(wild.get(p, re.escape(p)) for p in parts) + r"(?:/.*)?\Z", re.S))
    return patterns


def matched(patterns, files):
    return {f for f in files if any(p.match(f) for p in patterns)}


def is_recruit(name):
    """A sailor the script made for a piece that named none: a person of NAMES, or `deckhand-<n>`."""
    return name in PEOPLE or bool(re.fullmatch(r"deckhand-\d+", name))


def script_recruit(name, soldiers):
    """A recruit, or a numbered twin of another sailor of the project."""
    found = re.fullmatch(r"(.+)-\d+", name)
    return is_recruit(name) or bool(found) and found.group(1) in soldiers


def enlist(args):
    name = args.name
    if not re.fullmatch(r"[a-z][a-z0-9-]*", name):
        raise Refused("bad soldier name: use [a-z][a-z0-9-]*")
    trees = git(args.repo, "worktree", "list", "--porcelain")
    if not trees:
        raise Refused("%s is not a git repository" % args.repo)
    main = trees.split("\n", 1)[0].removeprefix("worktree ")
    project = os.path.basename(main)
    base = os.path.join(HOME, project)
    folder = os.path.join(base, name)
    known = maybe(os.path.join(base, "path")).strip()
    if known and os.path.realpath(known) != os.path.realpath(main):
        raise Refused("project %s already belongs to %s" % (project, known))
    # a deckhand a kill left half made, folder but no account, is finished by enlisting it again
    half = args.deckhand and os.path.isdir(folder)
    for other in folders(HOME) if os.path.isdir(HOME) else []:
        if os.path.lexists(os.path.join(HOME, other, name)) and not (half and other == project):
            raise Refused("the name %s is already used in project %s" % (name, other))
    try:
        with open(args.agent_file, "rb") as f:
            agent = f.read()
    except OSError:
        raise Refused("cannot read the agent file %s" % args.agent_file)
    body = agent.decode("utf-8", "replace").replace("\r\n", "\n")
    if not field_of(body):
        raise Refused("the agent file has no Field: line")
    patterns = yours(body)
    if not patterns:
        raise Refused("the agent file has no backticked path under ## Yours")
    soldiers = soldiers_of(project) if os.path.isdir(base) else []
    own = [n for n in soldiers if not script_recruit(n, soldiers)]
    if len(own) >= 5 and not args.deckhand:
        raise Refused("%s already has five soldiers or more" % project)
    listed = git(main, "ls-files", "-z")
    if listed is None:
        raise Refused("cannot list the files of %s" % main)
    files = listed.split("\0")[:-1]
    new = matched(patterns, files)
    for other in [] if args.deckhand else own:
        shared = new & matched(yours(maybe(os.path.join(base, other, "agent.md"))), files)
        if new and len(shared) * 10 >= len(new) * 7:
            raise Refused("%d%% of its files are already %s's" % (100 * len(shared) // len(new), other))

    link = os.path.join(folder, "claude")
    settings, target, mode = None, os.path.realpath(SETTINGS), 0
    if os.path.exists(SETTINGS):
        # never put the file's text or a parser message in an error: it can hold keys
        try:
            with open(target, encoding="utf-8") as f:  # strict: broken bytes are refused, never rewritten
                old = f.read()
            data = json.loads(old)
            accounts = data.setdefault("providerInstances", {})
            if not isinstance(accounts, dict):
                raise ValueError
            mode = os.stat(target).st_mode & 0o7777
        except (OSError, ValueError, AttributeError, RecursionError):
            raise Refused("cannot read C13's settings file %s" % SETTINGS)
        if "soldier-" + name in accounts:
            raise Refused("the C13 account soldier-%s already exists" % name)
        shown = re.search(r"^Name:[ \t]*([^(\n]*)", body, re.M)
        shown = shown and shown.group(1).strip() or name
        accounts["soldier-" + name] = {"driver": "claudeAgent", "displayName": shown, "enabled": True,
                                       "config": {"binaryPath": link}, "environment": []}
        pretty = "\n" in old.strip()
        new_text = json.dumps(data, indent=2 if pretty else None,
                              separators=None if pretty else (",", ":"))
        settings = (new_text + ("\n" if old.endswith("\n") else "")).encode()

    os.makedirs(base, exist_ok=True)
    os.makedirs(folder, exist_ok=bool(half))
    try:
        replace(os.path.join(folder, "agent.md"), agent, 0o644)
        if not (half and os.path.isfile(os.path.join(folder, "rank"))):
            replace(os.path.join(folder, "rank"), (args.rank + "\n").encode(), 0o644)
        if not (half and os.path.islink(link)):
            os.symlink(os.path.expanduser("~/.local/bin/warcamp-claude"), link)
        replace(os.path.join(base, "path"), (main + "\n").encode(), 0o644)
        if settings is not None:
            replace(target, settings, mode)  # last: nothing to undo after it
    except BaseException:
        if not half:
            shutil.rmtree(folder)
        if not known and os.path.exists(os.path.join(base, "path")):
            os.unlink(os.path.join(base, "path"))
        raise
    print("RECRUITED %s/%s (%s)%s" % (project, name, args.rank, "" if settings else ", no C13 settings file"))
    return 0


def recruit(args):
    try:
        return enlist(args)
    except Refused as e:
        print("REFUSED: %s" % e)
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


# ---- ship --------------------------------------------------------------------------------------------

def assemble(name, repos):
    if not re.fullmatch(r"[a-z][a-z0-9-]{0,63}", name):
        raise Refused("bad ship name: use [a-z][a-z0-9-]*, at most 64 characters")
    wanted = {}
    for repo in repos:  # everything is checked before anything is written
        trees = os.path.isdir(repo) and git(repo, "worktree", "list", "--porcelain")
        if not trees:
            raise Refused("%s is not a git repository" % repo)
        main = trees.split("\n", 1)[0].removeprefix("worktree ")
        project = os.path.basename(main)
        other = wanted.get(project, maybe(os.path.join(HOME, project, "path")).strip())
        if other and os.path.realpath(other) != os.path.realpath(main):
            raise Refused("project %s already belongs to %s" % (project, other))
        if ship_of(project) not in ("", name):
            raise Refused("%s is already in ship %s" % (project, ship_of(project)))
        wanted[project] = main
    gone = [n for n in (folders(HOME) if os.path.isdir(HOME) else []) if n not in wanted and ship_of(n) == name]
    for project, main in wanted.items():
        base = os.path.join(HOME, project)
        os.makedirs(base, exist_ok=True)
        replace(os.path.join(base, "path"), (main + "\n").encode(), 0o644)
        replace(os.path.join(base, "ship"), (name + "\n").encode(), 0o644)
    for project in gone:
        os.unlink(os.path.join(HOME, project, "ship"))
    print(printable("ship %s: %s" % (name, ", ".join(sorted(wanted)) or "no repos"), 4000))


def ship(args):
    try:
        assemble(args.name, args.repos)
        return 0
    except Refused as e:
        print("REFUSED: %s" % printable(str(e), 4000))
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


# ---- inspector ---------------------------------------------------------------------------------------

def appoint(project, name):
    """`inspector <project> [<name>|off]`: print, set or remove."""
    if project.startswith(".") or "/" in project or not project or not os.path.isdir(os.path.join(HOME, project)):
        raise Refused("unknown project %s" % project)
    path = os.path.join(HOME, project, "inspector")
    if name is None:
        print(inspector_of(project) or "none")
    elif name == "off":
        if os.path.lexists(path):
            os.unlink(path)
    else:
        if not name.strip() or len(name) > 60 or not name.isprintable():
            raise Refused("bad inspector name: 1 to 60 printable characters")
        for other, _ in mates(project):
            if maybe(os.path.join(HOME, other, "inspector")).strip():
                raise Refused("%s of this ship already has an inspector" % other)
        replace(path, (name.strip() + "\n").encode(), 0o644)


def inspector(args):
    try:
        appoint(args.project, args.name)
        return 0
    except Refused as e:
        print("REFUSED: %s" % printable(str(e), 4000))
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


def past_mistakes(project):
    """The newest 12 different `wrong` lines from the reflections of all the sailors of the project's ship."""
    records = []
    for repo in [project] + [n for n, _ in mates(project)]:
        for soldier in soldiers_of(repo):
            records += reversed(list(journal(os.path.join(HOME, repo, soldier)).values()))
    records.sort(key=lambda r: text(r, "at"), reverse=True)
    return list(dict.fromkeys(w for w in (printable(r.get("wrong"), 90) for r in records) if w))[:12]


def inspect(_args):
    """For codex-run.sh: the inspector of the current folder's ship, then the crews' newest past mistakes."""
    # by main checkout, not by where the folder lies: a linked worktree counts, a namesake repo does not
    trees = git(".", "worktree", "list", "--porcelain")
    if not trees:
        return 0
    main = trees.split("\n", 1)[0].removeprefix("worktree ")
    project = os.path.basename(main)
    known = maybe(os.path.join(HOME, project, "path")).strip()
    name = known and os.path.realpath(known) == os.path.realpath(main) and inspector_of(project)
    if not name:
        return 0
    print("\n".join([name] + ["- " + w for w in past_mistakes(project)]))
    return 0


# ---- page --------------------------------------------------------------------------------------------

def page_text(project):
    """What `page <project>` prints."""
    try:
        with open(os.path.join(HOME, project, "page.md"), "rb") as f:
            body, written = f.read().decode(), os.fstat(f.fileno()).st_mtime
    except FileNotFoundError:
        return "No page yet for %s: write one with shipyard page %s --file F" % (project, project)
    return "Page of %s, written %s\n%s" % (project, time.strftime("%Y-%m-%d", time.gmtime(written)), body.rstrip("\n"))


def store(project, source):
    try:
        with open(source, "rb") as f:
            data = f.read()
    except OSError:
        raise Refused("cannot read %s" % source)
    try:
        body = data.decode()
    except UnicodeDecodeError:
        raise Refused("the page is not UTF-8 text")
    words = len(body.split())
    if not words:
        raise Refused("the page is empty")
    if words > PAGE_WORDS:
        raise Refused("the page has %d words, the limit is %d" % (words, PAGE_WORDS))
    for number, line in enumerate(body.split("\n"), 1):
        if SECRET.search(line):
            raise Refused("line %d looks like a secret" % number)
    path = os.path.join(HOME, project, "page.md")
    try:
        with open(path, "rb") as f:
            if f.read() == data:
                print("%s: page unchanged" % project)
                return
    except FileNotFoundError:
        pass
    record = {"ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
              "words": words, "text": body}
    with open(os.path.join(HOME, project, "page.jsonl"), "a", encoding="utf-8") as f:  # history first
        f.write(json.dumps(record) + "\n")
    replace(path, data, 0o644)
    print("%s: page stored, %d words" % (project, words))


def page(args):
    name = args.project
    if not name or name.startswith(".") or "/" in name or not os.path.isdir(os.path.join(HOME, name)):
        print("shipyard: unknown project %s" % name, file=sys.stderr)
        return 2
    try:
        if args.file is None:
            print(page_text(name))
        else:
            store(name, args.file)
        return 0
    except Refused as e:
        print("REFUSED: %s" % e)
    except UnicodeDecodeError:
        print("FAILED: page.md of %s is not UTF-8 text" % name)
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


def worktrees(repo):
    lines = (git(repo, "worktree", "list", "--porcelain") or "").split("\n")
    return {os.path.realpath(t.removeprefix("worktree ")) for t in lines if t.startswith("worktree ")}


def current():
    """The project the current folder belongs to, or None."""
    cwd = os.path.realpath(os.getcwd())
    paths = {}
    for name in folders(HOME):
        path = maybe(os.path.join(HOME, name, "path")).strip()
        if path:
            paths[name] = os.path.realpath(path)
    found = [n for n, p in paths.items() if os.path.commonpath([p, cwd]) == p]
    if not found:  # a linked worktree lies elsewhere
        trees = worktrees(cwd)
        found = [n for n, p in paths.items() if p in trees]
    return max(found, key=lambda n: len(paths[n])) if found else None


def here(args):
    """For `shipyard rules`: the current project's page and the other repos of its ship, or nothing."""
    project = current()
    if not project:
        return 0
    print("\n" + page_text(project))
    others = mates(project)
    if others:
        print("\nShip %s, one captain. Also yours:" % ship_of(project))
    for name, path in others:
        folder, q = shlex.quote(path), shlex.quote(name)
        print(printable("- %s: shipyard page %s, shipyard show %s, shipyard next %s, shipyard queue %s --file F"
                        % (path, q, q, folder, folder), 4000))
    return 0


def mates_cmd(args):
    """For `shipyard next`: `project<TAB>folder` of each other repo of the current project's ship."""
    project = current()
    # another repo inside the project's folder is not of its ship
    if not project or os.path.realpath(maybe(os.path.join(HOME, project, "path")).strip()) not in worktrees(os.getcwd()):
        return 0
    for name, path in mates(project):
        print("%s\t%s" % (printable(name, 200), printable(path, 4000)))
    return 0


# ---- reviews -----------------------------------------------------------------------------------------

HUNK = re.compile(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
OUTCOME = re.compile(r"\s*finding (\d+): (proven|wrong)\s*")
SERIOUS = ("Critical", "Required")


def seen_of(diff):
    """path -> [blob, [[first, last], ...]]: the new-side lines a review's diff showed."""
    seen, blob, path, old, new = {}, None, None, 0, 0
    for line in diff.split("\n"):
        if old > 0 or new > 0:  # a hunk's body: it may look like a header
            old -= line[:1] in ("-", " ", "")
            new -= line[:1] in ("+", " ", "")
            continue
        found = HUNK.match(line)
        if found:
            old, start, new = int(found.group(2) or 1), int(found.group(3)), int(found.group(4) or 1)
            if path and blob and new:
                seen.setdefault(path, [blob, []])[1].append([start, start + new - 1])
        elif line.startswith("diff --git "):
            blob, path = None, None
        elif line.startswith("index "):
            found = re.match(r"index [0-9a-f]+\.\.([0-9a-f]+)", line)
            blob = found.group(1) if found else None
        elif line.startswith("+++ "):
            name = line[4:].rstrip("\t")
            if len(name) > 1 and name[0] == name[-1] == '"':
                name = codecs.escape_decode(name[1:-1].encode())[0].decode("utf-8", "replace")
            # shortcut: the default and mnemonic prefixes only; with diff.noprefix a folder b/ loses its name
            path = None if name == "/dev/null" else re.sub(r"^[bw2]/", "", name)
    return seen


def seen_cmd(_args):
    """For the receipt hook: the review box's diff on stdin."""
    print(json.dumps(seen_of(sys.stdin.buffer.read().decode("utf-8", "replace"))))
    return 0


def kept_seen(value):
    """The end event's `seen` with every entry of the wrong shape left out."""
    if not isinstance(value, dict):
        return {}
    return {name: v for name, v in value.items()
            if isinstance(v, list) and len(v) == 2 and isinstance(v[0], str) and re.fullmatch(r"[0-9a-f]{4,64}", v[0])
            and isinstance(v[1], list)
            and all(isinstance(x, list) and len(x) == 2 and all(type(n) is int for n in x) for x in v[1])}


def log_of(repo, name, problems):
    """The records of a .charles log; a line that cannot be read is said."""
    records = []
    try:
        lines = read(os.path.join(repo, ".charles", name)).split("\n")
    except FileNotFoundError:
        return []
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            r = json.loads(line)
        except (ValueError, RecursionError):
            r = None
        if isinstance(r, dict):
            records.append(r)
        else:
            problems.append("%s line %d cannot be read" % (name, number))
    return records


def review_phases(md):
    """(the recorded review phases of RUN.md, {merge commit ship.sh recorded: how many of them came before it})."""
    phases, ships, current, fence, shipping = [], {}, None, False, False
    for line in md.split("\n"):
        if fence:
            if line.startswith("  ```"):
                fence = False
            elif current:
                current["proof"].append(line)
            elif shipping and line.startswith("merge commit: "):
                ships.setdefault(line[len("merge commit: "):].strip(), len(phases))
        elif line.startswith("  ```"):
            fence = True
        elif line == "## Open items":
            break
        elif line.startswith("- ["):
            current, shipping = None, re.match(r"- \[\d\d:\d\dZ\] ship", line) is not None
            if re.match(r"- \[\d\d:\d\dZ\] review", line):
                current = {"proof": [], "of": None}
                phases.append(current)
        elif current and line.startswith("  review-of: "):
            current["of"] = line[len("  review-of: "):].strip()
    for p in phases:
        p["passed"] = (bool(p["proof"]) and not any("CANNOT TELL" in x for x in p["proof"])
                       and re.search(r"(?:^|; )open: 0\s*$", p["proof"][-1]) is not None)
    return phases, ships


def place_of(finding, seen, roots=()):
    """(path as the diffs name it, first line, last line); the lines None when the finding names none."""
    name = text(finding, "file")
    suffix = re.search(r":(\d+)(?:-(\d+))?(?::\d+)*$", name)
    if name not in seen and suffix:
        name = name[:suffix.start()]
    for root in roots:
        if root and name.startswith(root + "/"):
            name = name[len(root) + 1:]
            break
    if name not in seen:
        name = re.sub(r"^(\./|b/)", "", name)
    line = finding.get("line")
    span = re.match(r"\s*(\d+)(?:\s*-\s*(\d+))?", line) if isinstance(line, str) else None
    first = last = line if type(line) is int else None
    if span:
        first, last = int(span.group(1)), int(span.group(2) or span.group(1))
    if suffix:
        low, high = int(suffix.group(1)), int(suffix.group(2) or suffix.group(1))
        if first is None:
            first, last = low, high
        elif low <= first <= high:
            last = max(last, high)
    return name, first, None if first is None else max(first, last)


def seen_before(repo, old, ranges, new, first, last):
    """The numbers in blob `old` of lines first..last of blob `new`, [] unless `ranges` showed every one of them
    and none changed; None: cannot tell."""
    diff = git(repo, "diff", "--no-color", "--no-ext-diff", "--no-textconv", "-U0", old, new, "--")
    if diff is None or "\nBinary files " in diff:
        return None
    hunks = [(int(h.group(2) or 1), int(h.group(3)), int(h.group(4) or 1))
             for h in filter(None, map(HUNK.match, diff.split("\n")))]
    found = []
    for line in range(first, last + 1):  # stops at the first unseen line, however long the reported range is
        before = line + sum(removed - added for removed, start, added in hunks if line >= start + max(added, 1))
        changed = any(added and start <= line < start + added for _, start, added in hunks)
        if changed or not any(a <= before <= b for a, b in ranges):
            return []
        found.append(before)
    return found


def later_misses(repo, rounds, problems):
    """R3c: a proven finding of a later round on a line an earlier round saw, did not report, and that did not change."""
    missed = {}
    for at, later in enumerate(rounds):
        for f in later["findings"]:
            if f["outcome"] != "proven" or f["severity"] not in SERIOUS or not at:
                continue
            what = "%s finding %d" % (later["review"], f["n"])
            name, line, end = place_of(f, later["seen"], later.get("roots", ()))
            blob = later["seen"].get(name, [None])[0]
            if blob is None and later["commit"]:
                blob = (git(repo, "rev-parse", "--verify", "-q", "%s:%s" % (later["commit"], name)) or "").strip()
            if line is None or not blob:
                problems.append("%s: cannot tell whether an earlier round missed it (no line in a known file)" % what)
                continue
            passed = None
            for early in rounds[:at]:
                if not early["seen"] or early["unread"]:
                    problems.append("%s: cannot tell whether %s missed it (what it saw or said was not kept)"
                                    % (what, early["review"]))
                    continue
                if name not in early["seen"]:
                    continue
                old, ranges = early["seen"][name]
                before = seen_before(repo, old, ranges, blob, line, end)
                if before is None:
                    problems.append("%s: cannot tell whether %s missed it (git has not its file)" % (what, early["review"]))
                if not before:
                    continue
                said = [(g["title"], place_of(g, early["seen"], early.get("roots", ()))) for g in early["findings"]]
                said = [(title, first, last) for title, (at_name, first, last) in said if at_name == name]
                if any(title and title == f["title"] or first is not None and any(first <= n <= last for n in before)
                       for title, first, last in said):
                    continue
                if any(first is None for _, first, _ in said):
                    problems.append("%s: cannot tell whether %s reported it (a finding of that file has no line), "
                                    "so nobody is blamed" % (what, early["review"]))
                    passed = None
                    break
                passed = (early["review"], before[0])
            if passed:  # two later rounds proving one line are one fault
                missed.setdefault((passed[0], name, passed[1]),
                                  {"cause": "later round", "by": later["review"], "finding": f["n"]})
    return [(key[0], miss) for key, miss in missed.items()]


def score(repo):
    """Every finished review of the run root `repo`, its findings' outcomes and the faults it passed."""
    problems, reviews, ends = [], {}, {}
    for r in log_of(repo, "dispatches.jsonl", problems):
        if text(r, "event") == "end" and text(r, "lane") == "review":
            ends.setdefault(text(r, "run"), r)
    for r in log_of(repo, "records.jsonl", problems):
        run = text(r, "run")
        if text(r, "kind") != "review" or r.get("rc") != 0:
            continue
        findings, end = r.get("findings"), ends.get(run, {})
        unread = not (isinstance(findings, list) and all(isinstance(f, dict) for f in findings))
        if not run or unread:
            problems.append("review %s: its findings cannot be read, so it is not scored" % (run or "with no run id"))
        reviews[run] = {
            "review": run, "flow_run_id": text(r, "flow_run_id") or None, "round": r.get("round"),
            "reviewer": text(r, "reviewer") or None,
            "commit": text(r, "commit"), "ts": text(r, "ts"), "unread": unread,
            "seen": kept_seen(end.get("seen")), "missed": [], "roots": [text(end, "dir"), repo],
            "findings": [] if unread else [
                {"n": n, "severity": f.get("severity"), "title": f.get("title"), "file": f.get("file"),
                 "line": f.get("line"), "outcome": "unknown"} for n, f in enumerate(findings, 1)]}

    # only reviews of this version on have `seen`: older ones never had a record to lose
    for run, end in ends.items():
        if "seen" in end and end.get("rc") == 0 and run not in reviews:
            problems.append("review %s: no record of it was kept, so it is not scored" % run)

    flows = {}
    for review in reviews.values():
        if review["flow_run_id"]:
            flows.setdefault(review["flow_run_id"], []).append(review)
    prs = {m["run"]: m["pr"] for _, m in missions_of(repo) if m["pr"]}
    landed = None
    for flow, rounds in sorted(flows.items()):
        rounds.sort(key=lambda v: (v["ts"], v["round"] if type(v["round"]) is int else 0))
        folder = os.path.join(repo, ".charles", "runs", flow)
        try:
            if flow in (".", "..") or "/" in flow or "\0" in flow:
                raise OSError
            md = read(os.path.join(folder, "RUN.md"))
        except OSError:
            problems.append("run %s: its RUN.md cannot be read" % flow)
            continue
        phases, ships = review_phases(md)
        by = {v["review"]: v for v in rounds}
        said = {}
        for p in phases:
            for line in p["proof"]:
                # anything that reads as an outcome is parsed or named, never passed over
                if not re.match(r"[\W_]*finding\W*\d+(?:[*_`\s)]*(?:[:=\u2013\u2014-]|proven\b|wrong\b))", line, re.I):
                    continue
                found, review = OUTCOME.fullmatch(line), by.get(p["of"])
                if not found or not review or not 0 < int(found.group(1)) <= len(review["findings"]):
                    problems.append("run %s: outcome line %r names no finding or cannot be read" % (flow, line.strip()))
                    continue
                said.setdefault((p["of"], int(found.group(1))), set()).add(found.group(2))
        for (run, n), outcomes in said.items():
            if len(outcomes) == 1:
                by[run]["findings"][n - 1]["outcome"] = outcomes.pop()
            else:
                problems.append("review %s finding %d: recorded both proven and wrong" % (run, n))

        def known(p):
            v = by.get(p["of"])
            return v if v and not v["unread"] else None

        def time_of(p):  # its record's time, else the local time its id starts with
            if p["of"] in by:
                return by[p["of"]]["ts"]
            try:
                started = time.mktime(time.strptime((p["of"] or "")[:15], "%Y%m%d-%H%M%S"))
            except (ValueError, OverflowError):
                return ""
            return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(started))

        def until(stamp):  # the phases before the first review known to be later
            return phases[:next((i for i, p in enumerate(phases) if time_of(p) > stamp), len(phases))]

        def blame(before, miss, what):  # only the last review before the event, never an older one in its place
            last = before[-1] if before else None
            if last and last["passed"] and known(last):
                known(last)["missed"].append(miss)
            else:
                problems.append("run %s: %s, but the last review before it did not pass or is not on record, "
                                "so nobody is blamed" % (flow, what))

        # R3b: a reopened run, unless what was reopened had been abandoned
        abandoned = set(re.findall(r"^## Previous abandoned marker \(superseded by reopen (\S+)\)$", md, re.M))
        reopens = sorted(set(re.findall(r"^## Previous outcome \(superseded by reopen (\S+)\)$", md, re.M)) - abandoned)
        for stamp in reopens:
            blame(until(stamp), {"cause": "reopened", "at": stamp}, "reopened at %s" % stamp)
        # R3a: a merged change was reverted
        try:
            mission = json.loads(maybe(os.path.join(folder, "mission.json")) or "{}")
            if not isinstance(mission, dict):
                raise ValueError
        except (OSError, ValueError, RecursionError):
            mission = {}
            problems.append("run %s: its mission.json cannot be read" % flow)
        shas = {text(mission, "merge_commit")} | set(ships)
        numbers = {n for url in (text(mission, "pr"), prs.get(flow, "")) for n in re.findall(r"/pull/(\d+)", url)}
        shas.discard("")
        if shas or numbers:
            landed = landed or merges(repo)
            if not landed[0] and not landed[1]:
                problems.append("run %s: no history of origin here, so a revert cannot be seen" % flow)
            shas |= {sha for n in numbers for sha, _ in landed[0].get(n, [])}
            gone = sorted(s for s in landed[1] if any(len(sha) >= 7 and s.startswith(sha) for sha in shas))
            for commit in gone:
                count = next((n for sha, n in ships.items() if len(sha) >= 7 and commit.startswith(sha)), None)
                when = (git(repo, "log", "-1", "--format=%ct", commit, "--") or "").strip()
                # ship.sh's record says which review came before its merge; else the merge's time, and no later than a reopen
                if count is not None:
                    before = phases[:count]
                elif when.isdigit():
                    before = until(min([time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(int(when)))] + reopens[:1]))
                else:
                    before = []
                blame(before, {"cause": "reverted", "commit": commit}, "merge %s was reverted" % commit[:12])
        for run, miss in later_misses(repo, rounds, problems):
            by[run]["missed"].append(miss)

    keys = ("review", "flow_run_id", "round", "reviewer", "findings", "missed")
    return {"reviews": [{k: v[k] for k in keys} for v in reviews.values() if not v["unread"] and v["review"]],
            "problems": list(dict.fromkeys(problems))}


def reviews_cmd(args):
    try:
        trees = git(args.repo, "worktree", "list", "--porcelain")
        repo = trees.split("\n", 1)[0].removeprefix("worktree ") if trees else args.repo
        if not os.path.isfile(os.path.join(repo, ".charles", "records.jsonl")):
            print("no review records in %s" % printable(repo, 4000))
            return 0
        out = score(repo)
        name = os.path.join(".charles", "records.outcomes.json")
        # titles are private: the record writer's ignore rule must cover this file too
        if trees and git(repo, "check-ignore", "-q", name) is None:
            print("FAILED: git does not ignore %s, so it is not written" % name, file=sys.stderr)
            return 1
        replace(os.path.join(repo, name), (json.dumps(out, indent=1) + "\n").encode(), 0o600, "records.")
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename), file=sys.stderr)
        return 1
    for problem in out["problems"]:
        print(printable("problem: " + problem, 500), file=sys.stderr)
    print(printable("%d reviews scored in %s" % (len(out["reviews"]), os.path.join(repo, name)), 4000))
    return 0


def main():
    sys.stdout.reconfigure(errors="replace")
    top = argparse.ArgumentParser(prog="shipyard")
    sub = top.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("show")
    p.add_argument("project", nargs="?")
    p.add_argument("--json", action="store_true")
    p.set_defaults(run=show)
    p = sub.add_parser("rank")
    p.add_argument("soldier", metavar="project/soldier")
    p.add_argument("rank", type=stored, choices=RANKS)
    p.add_argument("--reason", required=True)
    p.set_defaults(run=rank)
    p = sub.add_parser("page")
    p.add_argument("project")
    p.add_argument("--file")
    p.set_defaults(run=page)
    sub.add_parser("here").set_defaults(run=here)
    sub.add_parser("mates").set_defaults(run=mates_cmd)
    sub.add_parser("inspect").set_defaults(run=inspect)
    sub.add_parser("seen").set_defaults(run=seen_cmd)
    p = sub.add_parser("reviews")
    p.add_argument("repo")
    p.set_defaults(run=reviews_cmd)
    p = sub.add_parser("inspector")
    p.add_argument("project")
    p.add_argument("name", nargs="?")
    p.set_defaults(run=inspector)
    p = sub.add_parser("ship")
    p.add_argument("name")
    p.add_argument("repos", nargs="*")
    p.set_defaults(run=ship)
    p = sub.add_parser("recruit")
    p.add_argument("repo")
    p.add_argument("name")
    p.add_argument("--agent-file", required=True)
    p.add_argument("--rank", type=stored, choices=RANKS, default="rookie")
    p.set_defaults(run=recruit, deckhand=False)
    args = top.parse_args()
    return args.run(args)


if __name__ == "__main__":
    sys.exit(main())
