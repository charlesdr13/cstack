#!/usr/bin/env python3
"""warcamp-sweep.py [--dry-run]                                        (run as `shipyard sweep`)

Removes the worktree and the `.soldier` copy of a sailor's job that is merged, closed, idle and holds nothing
unsaved. Branches stay. Whatever cannot be proved or read keeps the pair.

Nothing is altered in place: after a first full look both folders are renamed aside, looked at again and only
then deleted. `~/.warcamp/.sweeping/` says how far each came, so that the next run finishes or undoes it.
"""
import calendar
import contextlib
import errno
import fcntl
import filecmp
import glob
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.realpath(__file__))
_spec = importlib.util.spec_from_file_location("handout", os.path.join(_here, "warcamp-handout.py"))
handout = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(handout)
roster, clean, HOME = handout.roster, handout.clean, handout.roster.HOME


ASIDE = ".sweeping"
# ignored, and made again by the tools
REBUILT = ("node_modules", "__pycache__", ".pytest_cache", ".ruff_cache", ".mypy_cache", "dist", "target",
           "test-results", "__shots__", ".wrangler", ".cc-writes", "gen/schemas")


class Keep(Exception):
    pass


class Stuck(Exception):
    """Half way: neither kept as it was nor gone."""


def git(folder, *args, at=None, data=None):
    """stdout as bytes. `at` = (git dir, index) reads `folder` as that work tree: a copy's own .git is never used."""
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    env.update(GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0")
    if at:
        env.update(GIT_DIR=at[0], GIT_WORK_TREE=folder, GIT_INDEX_FILE=at[1])
    done = subprocess.run(["git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-C", folder, *args],
                          env=env, input=data, capture_output=True, timeout=300)
    # git only warns about a folder it cannot open, and leaves its files out
    if done.returncode or args[0] in ("status", "ls-files") and done.stderr:
        raise Keep("git %s failed: %s" % (args[0], done.stderr.decode("utf-8", "replace").split("\n")[0]))
    return done.stdout


def line(folder, *args):
    return os.fsdecode(git(folder, *args)).rstrip("\n")


def inside(path, folder):
    return path == folder or path.startswith(folder.rstrip("/") + "/")


def worktrees(repo):
    return [dict(row.partition(" ")[::2] for row in block.split("\n"))
            for block in line(repo, "worktree", "list", "--porcelain").split("\n\n") if block]


# ---- the proofs ------------------------------------------------------------------------------------

def linked(repo, folder, others):
    """The git dir of `folder`, once it is proved to be a linked worktree of `repo` that is safe to name."""
    if os.path.realpath(folder) != folder or not os.path.isdir(folder):
        raise Keep("its folder is gone or reached through a link")
    if any(inside(other, folder) or inside(other, folder + ".soldier") for other in others + [repo, HOME]):
        raise Keep("another checkout lies inside it")
    dot = os.path.join(folder, ".git")
    if os.path.islink(dot) or not os.path.isfile(dot):
        raise Keep("not a linked worktree")
    gitdir = line(folder, "rev-parse", "--absolute-git-dir")
    common = line(folder, "rev-parse", "--path-format=absolute", "--git-common-dir")
    back = roster.maybe(os.path.join(gitdir, "gitdir")).strip()
    if (gitdir == common or os.path.realpath(common) != os.path.realpath(line(repo, "rev-parse", "--path-format=absolute",
                                                                            "--git-common-dir"))
            or os.path.realpath(os.path.join(gitdir, back)) != dot):
        raise Keep("not a linked worktree of the project")
    return gitdir


def started(project, repo, branch):
    queued = any(r.get("event") == "start" and r.get("branch") == branch and roster.text(r, "sailor")
                 for r in handout.records(os.path.join(HOME, project, "queue.jsonl")))
    if not queued and branch not in handout.log_of(repo)[0]:
        raise Keep("no sailor's job started this branch")


def copy_of(folder):
    """The `.soldier` folder, or None when there is none."""
    copy = folder + ".soldier"
    if not os.path.lexists(copy):
        return None
    dot = os.path.join(copy, ".git")
    if (os.path.islink(copy) or not os.path.isdir(copy) or os.path.islink(dot) or not os.path.isfile(dot)
            or not filecmp.cmp(dot, os.path.join(folder, ".git"), shallow=False)):
        raise Keep("the .soldier folder is a link or not this worktree's copy")
    return copy


def states(folder, branch, copy):
    """The state folders of this worktree; refuses a running turn and work that never landed."""
    top, found = os.path.join(HOME, ".threads"), []
    for name in os.listdir(top) if os.path.lexists(top) else []:
        state = os.path.join(top, name)
        if not os.path.isdir(state):
            continue
        mine = os.path.realpath(roster.maybe(os.path.join(state, "worktree")).strip() or "/") == folder
        turn = os.path.join(state, "turn")
        if os.path.lexists(turn) and (mine or handout.age(turn) < 7200
                                      and next(handout.records(turn), {}).get("branch", branch) == branch):
            raise Keep("a chat turn is running on this branch")
        if mine:
            if os.path.lexists(os.path.join(state, "unlanded")):
                raise Keep("the copy holds work that never landed (unlanded)")
            found.append(state)
    if copy and not found:
        raise Keep("the copy has no state, so its work cannot be told to have landed")
    return found


def job_runs(repo, folder, branch):
    """The plans of the job's runs (paths in the repo), once every run of it is closed."""
    ids, mine = set(), (folder, folder + ".soldier")
    for r in handout.records(os.path.join(repo, ".charles", "dispatches.jsonl")):
        run = roster.text(r, "flow_run_id")
        if run and not run.startswith("soldier:") and (r.get("dir") in mine or r.get("branch") == branch):
            ids.add(run)
    for path in glob.glob(os.path.join(glob.escape(repo), ".charles", "runs", "*", "RUN.md")):
        if "- spec: %s/" % folder in roster.maybe(path):
            ids.add(os.path.basename(os.path.dirname(path)))
    if not ids:
        raise Keep("no run found for this job")
    plans = set()
    for run in ids:
        text = roster.maybe(os.path.join(repo, ".charles", "runs", run, "RUN.md"))
        if not text or roster.parse_run(text)["state"] != "closed":
            raise Keep("run %s is not closed" % run)
        for spec in (s for s in text.split("\n") if s.startswith("- spec: ")):
            spec = spec.removeprefix("- spec: ").strip()
            for root in (folder, folder + ".soldier", repo):
                spec = spec.removeprefix(root + "/")
            spec = os.path.normpath(spec)
            if spec.startswith("docs/specs/"):
                plans.add(spec)
    return plans


def merged(folder, branch, head):
    """The number of a merged pull request that holds HEAD and is a day old."""
    holders = []
    for how in (["--head", branch], ["--search", head]):  # its commits may have gone in through another branch
        done = handout.run(["gh", "pr", "list", *how, "--state", "merged", "--limit", "10",
                            "--json", "number,state,headRefOid,commits,mergedAt"], 30, cwd=folder)
        if done.returncode:
            raise Keep("cannot read GitHub: %s" % done.stderr.split("\n")[0])
        try:
            holders = [(calendar.timegm(time.strptime(p["mergedAt"], "%Y-%m-%dT%H:%M:%SZ")), p["number"])
                       for p in json.loads(done.stdout)
                       if p["state"] == "MERGED" and (p["headRefOid"] == head or any(c["oid"] == head for c in p["commits"]))]
        except (ValueError, KeyError, TypeError):
            raise Keep("cannot read GitHub: unreadable reply")
        if holders:
            break
    if not holders:
        raise Keep("no merged pull request holds its HEAD")
    when, number = max(holders)
    if time.time() - when < 86400:
        raise Keep("#%s merged less than 24 hours ago" % number)
    return number


def mounts(text):
    """(device, path inside its filesystem, where it is) of every mount in a mountinfo text."""
    for row in text.split("\n"):
        f = [re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), w) for w in row.split(" ")]
        if len(f) > 4:
            yield f[2], f[3], f[4]


def bound(theirs, ours, folders):
    """True when a mount in `theirs` (mountinfo text) shows one of `folders`, or something in it."""
    here = list(mounts(ours))
    # a mount's root is a path inside its filesystem: our own mounts of that device say where it is here
    return any(dev == mine and inside(root, top) and any(inside(os.path.normpath(os.path.join(at, root[len(top):].lstrip("/"))), f)
                                                         for f in folders)
               for dev, root, _ in mounts(theirs) for mine, top, at in here)


def in_use(folders):
    def under(path):
        return any(inside(path, f) for f in folders)

    ours = roster.read("/proc/self/mountinfo")
    seen = {ours}  # many processes share one mount table
    if any(under(at) for _, _, at in mounts(ours)):  # deleting the folder would empty what is mounted there
        raise Keep("something is mounted inside it")
    for pid in filter(str.isdigit, os.listdir("/proc")):
        proc, named = "/proc/" + pid, False
        try:
            used = [os.readlink(proc + "/cwd"), os.readlink(proc + "/exe")]
            for fd in os.listdir(proc + "/fd"):
                with contextlib.suppress(FileNotFoundError):
                    used.append(os.readlink(proc + "/fd/" + fd))
            named = any(map(under, used))
        except (FileNotFoundError, ProcessLookupError):
            continue
        except PermissionError:
            # shortcut: other users' and privileged processes (systemd --user, containers) cannot be looked into,
            # and keeping for them would keep everything: their command line and mounts are checked, so one that
            # only has its working folder (or an open file) inside is missed
            try:
                with open(proc + "/cmdline", "rb") as f:
                    words = os.fsdecode(f.read())
                named = any(re.search(re.escape(f) + r"(?![\w.-])", words) for f in folders)
            except (FileNotFoundError, ProcessLookupError):
                continue
            except PermissionError:
                pass
        try:  # a sandbox sees the folder under another name, so its own paths do not tell
            with open(proc + "/mountinfo", "rb") as f:
                theirs = os.fsdecode(f.read())
            if theirs not in seen:
                seen.add(theirs)
                named = named or bound(theirs, ours, folders)
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            pass
        except OSError as e:
            if e.errno != errno.EINVAL:  # a zombie has no mounts left to read
                raise
        if named:
            raise Keep("process %s is using it" % pid)


def walked(folder):
    """Raises on a repository below the top (git may not name it), and on a folder this user cannot empty."""
    def fail(error):
        raise error

    for here, dirs, files in os.walk(folder, onerror=fail):
        below = os.path.relpath(here, folder)
        if os.lstat(here).st_uid != os.geteuid():
            raise Keep("another user's folder inside it: %s" % below)
        if below != "." and ".git" in dirs + files and not any("/%s/" % n in "/%s/" % below for n in REBUILT):
            raise Keep("a repository inside it: %s" % below)


def blob(folder, path):
    """The object id of what is at `path`; a link is its text and is never followed."""
    full = os.path.join(folder, path)
    if os.path.islink(full):
        return git(folder, "hash-object", "--stdin", "--no-filters", data=os.fsencode(os.readlink(full))).decode().strip()
    if not os.path.isfile(full):
        raise Keep("unsaved: %s" % path)
    return line(folder, "hash-object", "--no-filters", "--", path)


def unsaved(folder, gitdir, scratch, have, plans):
    """{unsaved plan: its object id}; raises on any other content that is in no branch."""
    at = (gitdir, os.path.join(scratch, "index"))
    # a fresh index: the real one can hide files (assume-unchanged, skip-worktree)
    git(folder, "read-tree", "HEAD", at=at)
    out = git(folder, "status", "--porcelain", "-z", "--untracked-files=all", "--no-renames",
              "--ignore-submodules=none", at=at)
    planned = {}
    for entry in filter(None, os.fsdecode(out).split("\0")):
        code, path = entry[:2], entry[3:]
        if code == "??" and path.startswith(".charles/"):
            continue  # saved whole, as records
        if path.endswith("/"):
            raise Keep("a repository inside it: %s" % path)
        if not os.path.lexists(os.path.join(folder, path)):
            continue
        sha = blob(folder, path)
        if sha in have:
            continue
        if path not in plans or os.path.islink(os.path.join(folder, path)):
            raise Keep("unsaved: %s" % path)
        planned[path] = sha
    return planned


def ignored(repo, folder, gitdir, scratch, have):
    """Raises on an ignored file that no tool rebuilds and that exists nowhere else."""
    at = (gitdir, os.path.join(scratch, "index"))  # as `unsaved` left it
    out = git(folder, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", at=at)
    for path in filter(None, os.fsdecode(out).split("\0")):
        full, main = os.path.join(folder, path), os.path.join(repo, path)
        parents = "/%s/" % os.path.dirname(path)
        if (path.startswith(".charles/") or any("/%s/" % name in parents for name in REBUILT)
                or os.path.islink(full) and os.path.basename(path) in REBUILT):
            continue
        if os.path.islink(full):
            same = os.path.islink(main) and os.readlink(main) == os.readlink(full)
        else:  # a link on the way could lead back into what is deleted
            same = (os.path.isfile(full) and os.path.isfile(main) and os.path.realpath(main) == main
                    and filecmp.cmp(full, main, shallow=False))
        if not same and (path.endswith("/") or not os.path.isfile(full) and not os.path.islink(full)
                         or blob(folder, path) not in have):
            raise Keep("unsaved: %s (ignored)" % path)


def staged(folder, have, planned):
    """The real index goes with the worktree: what is only there must be saved too."""
    if git(folder, "ls-files", "-u"):
        raise Keep("unsaved: a merge is unfinished")
    out = os.fsdecode(git(folder, "diff-index", "--cached", "--no-renames", "-z", "HEAD")).split("\0")
    for meta, path in zip(out[::2], out[1::2]):
        sha = meta.split()[3]
        if sha.strip("0") and sha not in have and not (
                path in planned and sha == line(folder, "hash-object", "--", path)):
            raise Keep("unsaved: %s (staged)" % path)


# ---- saving and removing ---------------------------------------------------------------------------

def free_name(stem, suffix, same):
    """`stem.suffix`, or the next number: an earlier save is never written over."""
    n, path = 1, stem + suffix
    while os.path.lexists(path) and not same(path):
        n += 1
        path = "%s.%d%s" % (stem, n, suffix)
    return path


def large(path):
    return path.endswith((".log", ".jsonl")) and not os.path.islink(path) and os.path.getsize(path) > 1024 * 1024


def tree(top):
    """(what of a run record folder gets saved, in a form to compare; the logs left out for their size)"""
    def fail(error):
        raise error

    found, left = {}, []
    if os.path.isdir(top) and not os.path.islink(top):
        for here, dirs, files in os.walk(top, onerror=fail):
            for name in dirs + files:
                path = os.path.join(here, name)
                key = os.path.relpath(path, top)
                if os.path.islink(path):
                    found[key] = os.readlink(path)
                elif os.path.isdir(path):
                    found[key] = None
                elif not os.path.isfile(path):
                    raise Keep("unsaved: .charles/%s" % key)
                elif large(path):
                    left.append(key)
                else:
                    with open(path, "rb") as f:
                        found[key] = hashlib.sha256(f.read()).digest()
    return found, sorted(left)


def save(folder, gitdir, scratch, planned, stem):
    saved = []
    if planned:
        at = (gitdir, os.path.join(scratch, "patch-index"))
        git(folder, "read-tree", "HEAD", at=at)
        git(folder, "--literal-pathspecs", "add", "-f", "--", *planned, at=at)
        patch = git(folder, "--literal-pathspecs", "diff", "--cached", "--binary", "--no-ext-diff", "--no-textconv",
                    "--no-color", "HEAD", "--", *planned, at=at)

        def same(path):
            with open(path, "rb") as f:
                return f.read() == patch

        path = free_name(stem, ".patch", same)
        roster.replace(path, patch, 0o644)
        if not patch or not same(path):
            raise Keep("the patch of its plan could not be saved")
        saved.append(path)
    records = os.path.join(folder, ".charles")
    if os.path.lexists(records):
        if os.path.islink(records) or not os.path.isdir(records):
            raise Keep(".charles is not a folder")

        def check(source, copied):
            shutil.copy2(source, copied)
            if not filecmp.cmp(source, copied, shallow=False):
                raise OSError("the copy of %s differs" % source)

        wanted = tree(records)[0]
        path = free_name(stem, ".charles", lambda p: not os.path.islink(p) and os.path.isdir(p) and tree(p)[0] == wanted)
        if not os.path.lexists(path):
            shutil.copytree(records, path, symlinks=True, copy_function=check,
                            ignore=lambda top, names: [n for n in names if large(os.path.join(top, n))])
        saved.append(path)
    return saved


def remove(folder):
    if os.path.islink(folder) or not os.path.isdir(folder):
        raise OSError("%s is not a folder" % folder)

    def writable(path):  # tools leave read-only folders
        if not os.path.islink(path):
            with contextlib.suppress(OSError):
                os.chmod(path, os.stat(path).st_mode | 0o700)

    writable(folder)
    for top, dirs, _ in os.walk(folder):
        for name in dirs:
            writable(os.path.join(top, name))
    shutil.rmtree(folder)


def restore(progress, job):
    """Gives both folders their old names back."""
    folders = job["record"]["folders"]
    for folder in folders:
        if os.path.lexists(folder + ASIDE):
            if os.path.lexists(folder):
                raise Stuck("%s is in the way of putting %s back" % (folder, folder + ASIDE))
            os.rename(folder + ASIDE, folder)
    entry, was = job["entry"]  # not `git worktree repair`: it rewrites other worktrees too
    if roster.maybe(entry) not in ("", was):
        roster.replace(entry, os.fsencode(was), 0o644)
    os.unlink(progress)


def finish(progress, job):
    """Deletes a checked pair; every step may already have been done."""
    record = job["record"]
    for folder in record["folders"]:
        if os.path.lexists(folder + ASIDE):
            remove(folder + ASIDE)
    aside = record["folders"][0] + ASIDE
    if any(t.get("worktree") == aside for t in worktrees(job["repo"])):
        git(job["repo"], "worktree", "remove", aside)  # never `prune`: it drops other people's entries too
    log = os.path.join(HOME, "sweep.jsonl")
    if record not in handout.records(log):
        with open(log, "a", encoding="utf-8") as f:
            f.write(json.dumps(record) + "\n")
    os.unlink(progress)


def resume(dry):
    """What an earlier sweep left half way."""
    for progress in sorted(glob.glob(os.path.join(glob.escape(HOME), ".sweeping", "*.json"))):
        said = progress
        try:
            job = json.loads(roster.read(progress))
            said = job["record"]["folders"][0]
            if dry:
                said = "unfinished: %s  a sweep stopped half way; the next real one goes on" % said
            elif job["stage"] == "checked":
                finish(progress, job)
                said = "removed: %s (finished an earlier sweep)" % said
            else:
                with handout.locked(".handout.lock"):
                    restore(progress, job)
                said = "kept: %s  an earlier sweep stopped before its last check; put back" % said
        except Exception as e:
            said = "unfinished: %s  %s" % (said, e)
        print(clean(said, 1000), flush=True)


@contextlib.contextmanager
def sessions(found):
    """Holds the lock every live session of the copy holds, so none starts during a removal."""
    held = []
    try:
        for state in found:
            path = os.path.join(state, "lock")
            if os.path.lexists(path):
                held.append(os.open(path, os.O_RDONLY))
                try:
                    fcntl.flock(held[-1], fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError:
                    raise Keep("a live session holds it")
        yield
    finally:
        for fd in held:
            os.close(fd)


def proofs(project, repo, folder, branch, others):
    """Everything that can be told from the records: (git dir, the folders, their states, the job's plans)."""
    gitdir = linked(repo, folder, others)
    if os.path.lexists(os.path.join(gitdir, "index.lock")):
        raise Keep("it has an index.lock")
    listed = git(folder, "ls-files", "-s", "-z").split(b"\0") + git(folder, "ls-tree", "-r", "-z", "HEAD").split(b"\0")
    if os.path.lexists(os.path.join(gitdir, "modules")) or any(e.startswith(b"160000 ") for e in listed):
        raise Keep("it has a submodule")
    started(project, repo, branch)
    copy = copy_of(folder)
    found = states(folder, branch, copy)
    return gitdir, [folder] + [copy] * bool(copy), found, job_runs(repo, folder, branch)


def look(repo, pair, gitdir, scratch, have, plans, names=()):
    """Nothing uses the folders and nothing in them is lost; returns each one's unsaved plans."""
    in_use(pair + list(names))
    if not have:
        have.update(s.split(" ")[0] for s in
                    os.fsdecode(git(repo, "rev-list", "--objects", "--branches", "--remotes")).split("\n"))
    planned = []
    for folder in pair:
        walked(folder)
        planned.append(unsaved(folder, gitdir, scratch, have, plans))
        ignored(repo, folder, gitdir, scratch, have)
    staged(pair[0], have, planned[0])
    return planned


def progress_of(folder):
    return os.path.join(HOME, ".sweeping", hashlib.sha256(os.fsencode(folder)).hexdigest()[:24] + ".json")


def sweep(project, repo, folder, branch, head, others, have, dry):
    """Removes one pair and returns the words for its line; raises Keep or Stuck."""
    gitdir, pair, found, plans = proofs(project, repo, folder, branch, others)
    with sessions(found):  # only asked: held through the slow look it would hold up a starting session
        pass
    number = merged(folder, branch, head)
    with tempfile.TemporaryDirectory() as scratch:
        look(repo, pair, gitdir, scratch, have, plans)  # slow on a big folder, so also before the lock
    said = "%s%s (branch %s, #%s)" % (folder, " and its copy" * (len(pair) > 1), branch, number)
    if dry:
        return said
    progress = progress_of(folder)
    with handout.locked(".handout.lock"):  # a start and a removal never overlap
        blocks = worktrees(repo)
        now = next((b for b in blocks if b.get("worktree") == folder), {})
        if now.get("branch") != "refs/heads/" + branch or now.get("HEAD") != head or "locked" in now:
            raise Keep("it changed while it was looked at")
        others = [b.get("worktree", "") for b in blocks if b is not now]
        gitdir, pair, found, plans = proofs(project, repo, folder, branch, others)
        with sessions(found), tempfile.TemporaryDirectory() as scratch:
            fresh = set()
            planned = look(repo, pair, gitdir, scratch, fresh, plans)
            records = [tree(os.path.join(f, ".charles")) for f in pair]
            asides = [f + ASIDE for f in pair]
            if any(map(os.path.lexists, asides + [progress])):
                raise Keep("an earlier sweep's folder is in the way")
            os.makedirs(os.path.join(HOME, project, "kept"), exist_ok=True)
            stem, saved, left = os.path.join(HOME, project, "kept", branch.replace("/", "-")), [], []
            for f, plan, (_, big), suffix in zip(pair, planned, records, ("", ".copy")):
                saved += save(f, gitdir, scratch, plan, stem + suffix)
                left += [os.path.join(f, ".charles", name) for name in big]
            entry = os.path.join(gitdir, "gitdir")
            job = {"stage": "aside", "repo": repo, "entry": [entry, roster.read(entry)], "record": {
                "at": handout.now(), "project": project, "branch": branch, "head": head, "pr": number,
                "folders": pair, "saved": saved, "left_out": left}}
            os.makedirs(os.path.dirname(progress), exist_ok=True)
            roster.replace(progress, json.dumps(job).encode(), 0o644)
            os.sync()  # the saves must outlive a power cut that the deletion outlives
            try:
                git(repo, "worktree", "move", folder, asides[0])
                for f, aside in zip(pair[1:], asides[1:]):
                    os.rename(f, aside)
                if (look(repo, asides, gitdir, scratch, fresh, plans, pair) != planned
                        or [tree(os.path.join(f, ".charles")) for f in asides] != records):
                    raise Keep("it changed during the sweep")
                if (line(asides[0], "rev-parse", "--symbolic-full-name", "HEAD") != "refs/heads/" + branch
                        or line(asides[0], "rev-parse", "HEAD") != head):
                    raise Keep("its HEAD moved during the sweep")
                job["stage"] = "checked"
                roster.replace(progress, json.dumps(job).encode(), 0o644)
                os.sync()
            except BaseException:
                try:
                    restore(progress, job)
                except Exception as e:
                    raise Stuck("could not be put back: %s" % e)
                raise
    try:
        finish(progress, job)  # without the lock: deleting takes long
    except Exception as e:
        raise Stuck("its removal could not finish, the next sweep goes on: %s" % e)
    return said


def main(argv):
    if argv not in ([], ["--dry-run"]):
        print("usage: shipyard sweep [--dry-run]", file=sys.stderr)
        return 2
    sys.stdout.reconfigure(errors="replace")
    dry, seen = bool(argv), set()
    if not dry:
        os.makedirs(HOME, exist_ok=True)
        only = os.open(os.path.join(HOME, ".sweep.lock"), os.O_RDWR | os.O_CREAT, 0o644)  # held until exit
        try:
            fcntl.flock(only, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("another sweep is running")
            return 0
    resume(dry)
    for project in roster.folders(HOME) if os.path.isdir(HOME) else []:
        try:
            repo = roster.maybe(os.path.join(HOME, project, "path")).strip()
            if not repo or not os.path.isdir(repo) or os.path.realpath(repo) in seen:
                continue
            repo = os.path.realpath(repo)
            seen.add(repo)
            blocks = worktrees(repo)
        except (Keep, OSError, subprocess.SubprocessError) as e:
            print(clean("kept: project %s  %s" % (project, e), 500))
            continue
        have = set()
        for block in blocks[1:]:  # the first is the main checkout
            folder = block.get("worktree", "")
            branch = block.get("branch", "").removeprefix("refs/heads/")
            try:
                if folder == repo:
                    continue
                if folder.endswith(ASIDE):
                    if os.path.lexists(progress_of(folder.removesuffix(ASIDE))):
                        continue  # `resume` spoke for it
                    raise Keep("its name ends in %s, but no sweep put it aside" % ASIDE)
                if not branch or "locked" in block:
                    raise Keep("it is locked" if branch else "no branch")
                others = [b.get("worktree", "") for b in blocks if b is not block]
                said = "removed: " + sweep(project, repo, folder, branch, block.get("HEAD", ""), others, have, dry)
            except Keep as e:
                said = "kept: %s  %s" % (folder, e)
            except Stuck as e:
                said = "unfinished: %s  %s" % (folder, e)
            except Exception as e:  # whatever cannot be read keeps the pair, and the next one is still looked at
                said = "kept: %s  cannot tell: %s" % (folder, e)
            print(clean(said, 1000), flush=True)
    if dry:
        print("dry run: nothing changed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
