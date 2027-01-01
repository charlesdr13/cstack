#!/usr/bin/env python3
"""warcamp-card.py show <repo dir> <id> (run as `shipyard card <id> [<dir>]`) | refresh <repo dir> [--facts DIR] [--next]

One card per queued piece, ~/.local/state/warcamp/<project>/.cards/<id>.json (state_dir): all a captain with no memory
needs to take the next step. It is rebuilt from the queue, the run's RUN.md and review records, and what `shipyard next` worked
out (--facts); nothing on it is typed a second time.
"""
import argparse
import importlib.util
import json
import os
import re
import sys
import time

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.realpath(__file__))
_spec = importlib.util.spec_from_file_location("handout", os.path.join(_here, "warcamp-handout.py"))
hand = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(hand)
roster, text = hand.roster, hand.roster.text

FACTS = ("stage", "next", "tree", "branch", "head", "run", "reviewed", "sailor")  # as warcamp-next.sh writes them
REVIEW = re.compile(r"^- \[\d\d:\d\dZ\] review")


class Damaged(Exception):
    pass


def project_of(repo):
    trees = roster.git(repo, "worktree", "list", "--porcelain")
    if not trees:
        raise hand.Refused("%s is not a git repository" % repo)
    main = trees.split("\n", 1)[0].removeprefix("worktree ")
    project = os.path.basename(main)
    path = roster.maybe(os.path.join(roster.HOME, project, "path")).strip()
    # another repo of the same name must not write these cards
    return main, project if path and os.path.realpath(path) == os.path.realpath(main) else None


def state_dir(project):
    """This machine's folder for what describes its own worktrees: cards, the mover's log. ~/.warcamp is synced
    between machines; a run with its own WARCAMP_HOME keeps them in that home."""
    own = os.path.realpath(roster.HOME) != os.path.realpath(os.path.expanduser("~/.warcamp"))
    base = os.path.join(roster.HOME, ".state") if own else os.path.expanduser("~/.local/state/warcamp")
    return os.path.join(base, project)


def card_path(project, key):
    return os.path.join(state_dir(project), ".cards", key + ".json")


def load(project, key):
    """The card, None when there is none; Damaged when it is there and cannot be read."""
    path = card_path(project, key)
    try:
        card = json.loads(roster.read(path))
        if not (isinstance(card, dict) and card.get("id") == key):
            raise Damaged("cannot read card %s: %s holds something else; left as it is" % (key, path))
    except FileNotFoundError:
        return None
    except (OSError, ValueError, RecursionError):
        raise Damaged("cannot read card %s: %s is damaged; left as it is" % (key, path))
    return card


def left_behind(project, key):
    """The card 3.39.0 wrote in the synced folder, only to build the first one here; never written. One that
    cannot be used counts as none."""
    try:
        card = json.loads(roster.read(os.path.join(roster.HOME, project, ".cards", key + ".json")))
    except (OSError, ValueError, RecursionError):
        return None
    good = isinstance(card, dict) and card.get("id") == key \
        and all(isinstance(card.get(k, ""), str) for k in ("branch", "stage", "next", "commit", "run", "source", "updated"))
    return card if good else None


def read_facts(folder):
    """branch -> what `shipyard next` said of the piece there."""
    found = {}
    for name in os.listdir(folder):
        if not re.fullmatch(r"card\.\d+", name):
            continue
        path = os.path.join(folder, name)
        values = roster.read(path).split("\0")
        if len(values) == len(FACTS) + 1:  # one cut short is not used
            fact = dict(zip(FACTS, values), at=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(os.path.getmtime(path))))
            found[fact["branch"]] = fact
    return found


def finished(card, branch):
    """True when this card already found the piece on this branch merged: nothing later undoes that."""
    return bool(card and branch) and card.get("branch") == branch and str(card.get("stage")).startswith(("done", "merged"))


def run_notes(repo, run):
    """(findings still open, decisions) of a run, from its RUN.md and the kept reviews."""
    if not run:
        return [], []
    try:
        lines = roster.read(os.path.join(repo, ".charles", "runs", run, "RUN.md")).split("\n")
    except OSError:
        return ["cannot read RUN.md of run %s" % run], ["cannot read RUN.md of run %s" % run]
    decided, recorded, still, review, items = [], 0, 0, False, False
    for line in lines:
        if line.startswith("## "):
            items, review = line == "## Open items", False
        elif items and line.startswith("- ["):
            decided.append(line.replace("**", "")[2:])
        elif REVIEW.match(line):
            recorded, review = recorded + 1, True
        elif line.startswith("- ["):
            review = False
        elif review:
            found = roster.OPEN.search(line.strip())
            if found:
                still = int(found.group(1))
                decided.append("review %d: %s" % (recorded, line.strip()))
    try:
        kept = [r for r in hand.records(os.path.join(repo, ".charles", "records.jsonl"))
                if r.get("kind") == "review" and r.get("flow_run_id") == run]
    except OSError:
        return ["cannot read .charles/records.jsonl"], decided
    if not (still or len(kept) > recorded):
        return [], decided
    return open_list(kept, still, len(kept) > recorded), decided


def open_list(kept, still, unrecorded):
    """A reviewer's list is what it reported, not what is open: where it and the recorded count differ, both are said."""
    if not kept:
        return ["%d open; their text was not kept" % still]
    listed, earlier = [], False
    for review in reversed(kept):
        findings = review.get("findings")
        if not isinstance(findings, list):
            return ["%sthe reviewer's list could not be read: see .charles/records.jsonl"
                    % ("%d open; " % still if still else "")]
        listed = ["%s: %s (%s:%s)" % (f.get("severity"), f.get("title"), f.get("file"), f.get("line"))
                  for f in findings if isinstance(f, dict) and f.get("severity") in ("Critical", "Required")]
        # an empty list closes nothing while the record says some are open
        if listed or not still:
            break
        earlier = True
    if unrecorded:
        said = "%d open at the last record; the list is not recorded yet" % still if still else ""
    elif len(listed) > still:
        said = "%d open of these %d reported" % (still, len(listed))
    elif len(listed) < still:
        said = "%d open; the last list names only %d" % (still, len(listed))
    else:
        said = ""
    if earlier:
        said = "%d open; from an earlier review:" % still if listed else "%d open; no review lists them" % still
    return ([said] if said else []) + listed


def place(repo, p, fact, old, why, seen):
    """Where the piece stands: stage, next, commit, run, holds, source."""
    trees, landed, pushed, worked = seen
    start = p["start"] or {}
    branch, sailor = text(start, "branch"), text(start, "sailor")
    captain = "captain (%s)" % p.get("captain")
    queue = "shipyard queue %s" % repo
    merged = bool(branch) and pushed.get(branch) in landed

    # a dropped piece or a gone worktree does not undo its commit and run
    was = old if old and start and old.get("branch") == branch else {}
    if fact:
        was = {"commit": fact["head"], "run": fact["run"]}

    def at(stage, step, holds=captain):
        return {"stage": stage, "next": step, "commit": was.get("commit", ""), "run": was.get("run", ""),
                "holds": holds, "source": "queue"}

    if p["dropped"] and not (fact and fact["stage"].startswith("merged")):
        return at("dropped", "nothing: it was dropped", "nobody")
    if fact:
        stage = fact["stage"]
        holds = ("nobody" if stage == "done" else fact["sailor"] if stage == "soldier working"
                 else "the reviewer" if stage == "review running"
                 else "ship.sh" if fact["next"].startswith("ship.sh is already") else captain)
        about_review = re.match(r"review running|findings open|a finished review is not recorded", stage)
        return {"stage": stage, "next": fact["next"], "run": fact["run"], "holds": holds, "source": "next",
                "commit": about_review and fact["reviewed"] or fact["head"]}
    if not start:
        if p["failed"]:
            return at("start failed", "shipyard handout tries it again%s" % (": " + why if why else ""))
        if why:
            return at("queued, waiting: " + why, "nothing to run: the hand-out starts it when it can (shipyard handout)",
                      "the hand-out")
        return at("queued", "shipyard handout", "the hand-out")
    if branch not in trees:
        # `next` asks GitHub and the default branch; the recorded push here is only part of that
        if merged or finished(old, branch):
            return at("done: merged", "nothing: this piece is done", "nobody")
        if branch in worked:
            return at("its worktree is gone", "first find out whether it merged (gh pr list --head %s --state all) or is "
                      "still worked on; only if neither and it is still wanted: %s --drop %s, then queue it under a new id"
                      % (branch, queue, p["id"]))
    if old and old.get("source") == "next" and old.get("branch") == branch:
        # whole, with its time: fresh findings beside an old step would contradict it
        return {k: old.get(k, "") for k in ("stage", "next", "commit", "run", "holds", "source",
                                             "findings", "decisions", "updated")}
    if merged:
        return at("done: merged", "nothing: this piece is done", "nobody")
    if p["idle"] and branch not in worked:
        return at("failed to start: " + p["idle"], "%s --drop %s, then queue it under a new id" % (queue, p["id"]))
    if not p["seated"]:
        return at("start not confirmed", "shipyard handout", "the hand-out")
    return at("started, no result yet", "wait for %s: call t3_thread_wait on its thread" % sailor, sailor)


def build(repo, p, fact, old, why, seen):
    start = p["start"] or {}
    card = {"id": p["id"], "project": p["project"], "goal": p.get("goal"), "order": p.get("order"), "aim": p.get("aim"),
            "must": p.get("must"), "files": p["files"], "prove": p.get("prove"), "target_block": hand.answers(p),
            "missing": hand.missing(p), "branch": text(start, "branch"), "sailor": text(start, "sailor")}
    card.update(place(repo, p, fact, old, why, seen))
    if "findings" not in card:
        card["findings"], card["decisions"] = run_notes(repo, card["run"])
    return card


def look(repo, project):
    """(what build needs of the repo, why each queued piece waits), read once for a pass."""
    worked, pushed = hand.log_of(repo)
    seen = hand.worktrees(repo), roster.merges(repo)[0], pushed, worked
    why = dict(re.findall(r"^waiting: (\S+)  (.*)$",
                          roster.maybe(os.path.join(roster.HOME, project, "waiting")), re.M))
    return seen, why


def current(repo, p, fact, old, why, seen):
    """(the card as it stands now, the fact it was made from)"""
    if fact and fact["stage"].startswith("cannot ") and finished(old, text(p["start"], "branch")):
        fact = None
    return build(repo, p, fact or None, old, why, seen), fact


def refresh(repo, project, facts, only=None):
    """Writes the cards of the project's list; returns (cards by id, damaged cards, cards not written)."""
    cards, damaged, failed = {}, [], []
    os.makedirs(os.path.dirname(card_path(project, "x")), exist_ok=True)
    # one writer at a time, so a pass that read an older card cannot write it over a newer one
    with hand.locked(os.path.join(state_dir(project), ".cards", ".lock")):  # absolute, so not under HOME
        # read under the lock, so a writer that waited does not write what it saw before the wait
        seen, why = look(repo, project)
        for key, p in hand.pieces(project).items():
            if only not in (None, key):
                continue
            try:
                mine = load(project, key)
                old = mine or left_behind(project, key)
                fact = p["start"] and facts.get(text(p["start"], "branch"))
                # a `next` that waited for the lock holds older news than the card
                if fact and mine and str(mine.get("updated")) > fact["at"]:
                    cards[key] = mine
                    continue
                card, fact = current(repo, p, fact, old, why.get(key), seen)
                cards[key] = card
                same = {k: v for k, v in (mine or {}).items() if k != "updated"} \
                    == {k: v for k, v in card.items() if k != "updated"}
                if fact or not same:  # what next has confirmed is as of when it read it
                    card = dict(card, updated=fact["at"] if fact else card.get("updated") or hand.now())
                    roster.replace(card_path(project, key), json.dumps(card).encode(), 0o600)
            except Damaged as e:
                damaged.append(str(e))
            except Exception as e:  # one bad piece must not cost the others their cards
                failed.append("card %s not written: %s" % (key, e))
    return cards, damaged, failed


def render(card):
    def one(value):
        return roster.printable(value, 2000) if isinstance(value, str) else ""

    def block(title, values):
        values = values if isinstance(values, list) else []
        return [title + ":", *["  - " + one(str(v)) for v in values]] if values else [title + ": none"]

    target = card.get("target_block") or {}
    missing = card.get("missing") or []
    step = str(card.get("next")).split("\n")  # a reviewer's prompt has several lines
    return "\n".join([
        "piece %s/%s  (as of %s)" % (card.get("project"), card["id"], card.get("updated")),
        "goal: " + one(card.get("goal")),
        "ordered with: " + (one(card.get("order")) or "not recorded"),
        "aim: " + (one(card.get("aim")) or "none"),
        *(block("must", card["must"]) if card.get("must") else []),
        *["%s: %s" % (k, one(v)) for k, v in target.items()],
        *(["missing answers: " + ", ".join(missing)] if missing else []),
        "files: " + one(", ".join(card.get("files") or [])),
        *block("proof commands", card.get("prove")),
        "stage: " + one(card.get("stage")),
        "commit: " + (one(card.get("commit")) or "none yet"),
        "sailor: " + (one(card.get("sailor")) or "none yet"),
        "holds it: " + one(card.get("holds")),
        *block("open findings", card.get("findings")),
        *block("decided", card.get("decisions")),
        "next: " + "\n".join(one(line) for line in step)])


def main():
    sys.stdout.reconfigure(errors="replace")
    top = argparse.ArgumentParser(prog="shipyard")
    sub = top.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("show")
    p.add_argument("repo")
    p.add_argument("id")
    p = sub.add_parser("refresh")
    p.add_argument("repo")
    p.add_argument("--facts")
    p.add_argument("--next", action="store_true")
    sub.add_parser("dir").add_argument("project")  # state_dir, for shell
    args = top.parse_args()
    if args.cmd == "dir":
        print(state_dir(args.project))
        return 0
    # a refresh rides on another command's output: what goes wrong with it is said beside that, not in it
    out = sys.stderr if args.cmd == "refresh" else sys.stdout
    try:
        repo, project = project_of(args.repo)
        if args.cmd == "refresh":
            if project:
                cards, damaged, failed = refresh(repo, project, read_facts(args.facts) if args.facts else {})
                lacking = ["%s (%s)" % (key, ", ".join(c["missing"])) for key, c in cards.items()
                           if c["missing"] and c["stage"] != "dropped" and not c["stage"].startswith(("done", "merged"))]
                if args.next and lacking:
                    print("targets missing: " + "; ".join(lacking))
                for problem in damaged:
                    print(roster.printable(problem, 500))
                for problem in failed:
                    print(roster.printable(problem, 500), file=sys.stderr)
            return 0
        if not project or args.id not in hand.pieces(project):
            raise hand.Refused("%s is not on the list of this folder's project" % roster.printable(args.id, 50))
        card = load(project, args.id)
        if card is None:  # queued before cards
            damaged, failed = refresh(repo, project, {}, args.id)[1:]
            card = load(project, args.id)
            if card is None:
                raise hand.Refused("; ".join(damaged + failed))
        print(render(card))
        return 0
    except hand.Refused as e:
        print("REFUSED: %s" % roster.printable(str(e), 300), file=out)
    except Damaged as e:
        print("FAILED: %s" % roster.printable(str(e), 500), file=out)
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename), file=out)
    return 1


if __name__ == "__main__":
    sys.exit(main())
