#!/usr/bin/env python3
"""warcamp-idle.py [on|off|pass]                                   (run as `shipyard idle ...`)

Every 5 minutes, when switched on: hand out pieces that wait, and while nothing works let one soldier
reflect on a run it has not learned from yet. Work that starts stops the reflection.
"""
import calendar
import fcntl
import importlib.util
import json
import os
import signal
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True  # no __pycache__ in the plugin folder
SCRIPTS = os.path.dirname(os.path.realpath(__file__))


def load(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(SCRIPTS, "warcamp-%s.py" % name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


block, handout, reflect = load("block"), load("handout"), load("reflect")
roster, clean, HOME = reflect.roster, reflect.clean, block.HOME
LOG = os.path.join(HOME, "idle.jsonl")
POLL = float(os.environ.get("WARCAMP_IDLE_POLL") or 15)
QUIET = float(os.environ.get("WARCAMP_IDLE_QUIET") or 600)
DAILY = int(os.environ.get("WARCAMP_IDLE_DAILY") or 6)
GRACE, LONGEST, TRIES = 20, 40 * 60, 3
STOP = []


# ---- is anything working ---------------------------------------------------------------------------

def turn_where(where, delta):
    """Whether C13 has such a turn since `delta` seconds ago; raises when it cannot tell."""
    import sqlite3
    uri = "file:%s?mode=ro" % block.DB.replace("%", "%25").replace("?", "%3f").replace("#", "%23")
    db = sqlite3.connect(uri, uri=True, timeout=0.2)
    try:
        return bool(db.execute("select 1 from orchestration_v2_projection_runs where %s limit 1" % where,
                               (reflect.now(delta),)).fetchone())
    finally:
        db.close()


def active_turn():
    return turn_where("status not in ('completed','failed','cancelled','interrupted','rolled_back') "
                      "and requested_at >= ?", 86400)


def session_changed(since, skip=None):
    top = os.path.expanduser("~/.claude/projects")

    def failed(e):
        if not isinstance(e, FileNotFoundError):
            raise e

    for folder, dirs, files in os.walk(top, onerror=failed, followlinks=True):
        if folder == top and skip:
            dirs[:] = [d for d in dirs if not d.startswith(skip)]
        for name in files:
            if name.endswith(".jsonl"):
                try:
                    if os.stat(os.path.join(folder, name)).st_mtime >= since:
                        return True
                except FileNotFoundError:
                    pass
    return False


def soldier_turn():
    top = os.path.join(HOME, ".threads")
    try:
        names = os.listdir(top)
    except FileNotFoundError:
        return False
    for name in names:
        try:
            age = time.time() - os.stat(os.path.join(top, name, "turn")).st_mtime
        except (FileNotFoundError, NotADirectoryError):
            continue
        if age < 7200 and os.path.isdir(roster.maybe(os.path.join(top, name, "worktree")).strip()):
            return True
    return False


def busy():
    """Why it is not quiet, or None."""
    try:
        if active_turn():
            return "a chat is working"
        if turn_where("completed_at >= ?", QUIET):
            return "a chat ended a moment ago"
        if session_changed(time.time() - QUIET):
            return "a session file changed a moment ago"
        if soldier_turn():
            return "a soldier is at work"
    except Exception as e:  # whatever cannot be read is not quiet
        return clean("cannot tell: %s" % e, 300)
    return None


def started(since):
    """Why a running reflection has to stop, or None."""
    try:
        if active_turn() or session_changed(since, "-tmp-reflect-"):
            return "work started"
    except Exception as e:
        return clean("cannot tell: %s" % e, 300)
    return None


# ---- what waits, and the log -----------------------------------------------------------------------

def waits(folder, run):
    prior = reflect.journal(folder).get(run)
    if not prior:
        return True
    cut = prior["state"] == "running" or (prior.get("failed") is True
                                          and str(prior.get("note")).startswith("stopped by"))
    tries = sum(r.get("run") == run and r.get("state") == "running"
                for r in handout.records(os.path.join(folder, "reflections.jsonl")))
    return cut and tries < TRIES


def waiting():
    """[(closed at, project, run, soldier)], newest first."""
    since, found = reflect.now(14 * 86400), []
    for project in roster.folders(HOME) if os.path.isdir(HOME) else []:
        try:
            repo = roster.maybe(os.path.join(HOME, project, "path")).strip()
            if not os.path.isdir(repo):
                continue
            soldiers = roster.soldiers_of(project)
            for who, m in roster.missions_of(repo):
                if m["state"] == "closed" and m["merged"] and (m["at"] or "") >= since:
                    found += [(m["at"], project, m["run"], n) for n in who
                              if n in soldiers and waits(os.path.join(HOME, project, n), m["run"])]
        except OSError as e:  # one broken project must not stop the others
            print("%s: %s" % (project, e), file=sys.stderr)
    return sorted(found, reverse=True)


def log(event, project, run, **more):
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(json.dumps(dict(at=reflect.now(), event=event, project=project, run=run, **more)) + "\n")


def used():
    """Reflections of this local day that count: each start, unless its end says it was free."""
    count, mine = 0, False
    for r in handout.records(LOG):
        if r.get("event") == "start":
            try:
                at = calendar.timegm(time.strptime(r["at"], "%Y-%m-%dT%H:%M:%SZ"))
            except (KeyError, ValueError, TypeError):
                continue
            mine = time.localtime(at)[:3] == time.localtime()[:3]
            count += mine
        elif r.get("event") == "end":
            count -= mine and r.get("free") is True
            mine = False
    return count


# ---- one pass --------------------------------------------------------------------------------------

def kill_tree(pid):
    """SIGKILL to the group of `pid` and of all it started: each model call has a group of its own."""
    children = {}
    for name in os.listdir("/proc"):
        if name.isdigit():
            try:
                with open("/proc/%s/stat" % name, "rb") as f:
                    parent = int(f.read().rsplit(b")", 1)[1].split()[1])
            except (OSError, ValueError, IndexError):
                continue
            children.setdefault(parent, []).append(int(name))
    todo, groups = [pid], {pid}
    while todo:
        for child in children.get(todo.pop(), []):
            todo.append(child)
            try:
                groups.add(os.getpgid(child))
            except ProcessLookupError:
                pass
    for group in groups - {os.getpgrp()}:
        try:
            os.killpg(group, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass


def run_one(project, run, soldier, since):
    """One reflection, watched for work after `since`; True when it called no model, so the next one may start."""
    log("start", project, run)
    why = None
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        began = time.monotonic()
        child = subprocess.Popen([sys.executable, "-I", os.path.join(SCRIPTS, "warcamp-reflect.py"), project, run,
                                  "--soldier", soldier], stdin=subprocess.DEVNULL, stdout=out, stderr=err,
                                 start_new_session=True)
        look = began + POLL
        while child.poll() is None:
            if STOP:
                why = "stopped by %s" % signal.Signals(STOP[0]).name
            elif time.monotonic() - began > LONGEST:
                why = "ran over %d minutes" % (LONGEST // 60)
            elif time.monotonic() >= look:
                why, look = started(since), time.monotonic() + POLL
            if why:
                child.terminate()
                try:
                    child.wait(GRACE)
                except subprocess.TimeoutExpired:
                    kill_tree(child.pid)
                    child.wait()
                break
            time.sleep(min(1, POLL))
        out.seek(0), err.seek(0)
        lines = out.read().decode("utf-8", "replace").strip().split("\n")
        # the line reflect says right before its first model call
        free = b"finding the cause of run" not in err.read()
    if STOP and not why:
        why = "stopped by %s" % signal.Signals(STOP[0]).name
    log("end", project, run, result=clean(lines[-1], 300), stopped=why, **({"free": True} if free else {}))
    return free and not why


def sweep():
    """At most once an hour; a process of its own, so that its failure stops nothing."""
    stamp = os.path.join(HOME, ".sweep")
    if handout.age(stamp) < 3600:
        return
    try:
        with open(stamp, "w"):
            pass
        os.utime(stamp)
        subprocess.run([sys.executable, "-I", os.path.join(SCRIPTS, "warcamp-sweep.py")], timeout=30 * 60)
    except (OSError, subprocess.TimeoutExpired) as e:
        print("sweep: %s" % e, file=sys.stderr)


def one_pass():
    os.makedirs(HOME, exist_ok=True)
    lock = os.open(os.path.join(HOME, ".idle.lock"), os.O_RDWR | os.O_CREAT, 0o644)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return 0
    os.ftruncate(lock, 0)
    os.write(lock, b"%d" % os.getpid())  # for `off`
    for s in reflect.SIGNALS:
        if signal.getsignal(s) != signal.SIG_IGN:
            signal.signal(s, lambda number, _frame: STOP.append(number))
    sweep()  # before the hand-out: it frees the disk a start asks for
    projects = [os.path.join(HOME, n) for n in roster.folders(HOME)]
    # a piece that cannot start is not tried every few minutes
    if (any(roster.maybe(os.path.join(p, "waiting")).strip() for p in projects)
            and not any(r.get("event") == "failed" and handout.since(r) < 3600
                        for p in projects for r in handout.records(os.path.join(p, "queue.jsonl")))):
        subprocess.run([sys.executable, "-I", os.path.join(SCRIPTS, "warcamp-handout.py"), "handout"])
    since = time.time()  # before the look: work that starts from here on stops every reflection of this pass
    if STOP or used() >= DAILY or busy():
        return 0
    for _, project, run, soldier in waiting():
        if STOP or started(since) or not run_one(project, run, soldier, since):
            break
    return 0


# ---- the switch and the status ---------------------------------------------------------------------

def systemctl(*args):
    done = subprocess.run(["systemctl", "--user", *args], capture_output=True, text=True, errors="replace")
    if done.returncode:
        raise roster.Refused("systemctl --user %s: %s" % (" ".join(args), done.stderr or done.returncode))


def units():
    folder = os.path.expanduser("~/.config/systemd/user")
    return folder, os.path.join(folder, "warcamp-idle.service"), os.path.join(folder, "warcamp-idle.timer")


def on():
    folder, service, timer = units()
    link = os.path.expanduser("~/.local/bin/warcamp")
    if not os.path.exists(link):
        raise roster.Refused("%s does not exist" % link)

    def quoted(value):
        return '"%s"' % value.replace("\\", "\\\\").replace('"', '\\"').replace("%", "%%")

    os.makedirs(folder, exist_ok=True)
    roster.replace(service, ("[Unit]\nDescription=shipyard idle pass\n\n[Service]\nType=oneshot\nTimeoutStartSec=90min\nNice=10\n"
                             "IOSchedulingClass=idle\nEnvironment=%s\nExecStart=%s idle pass\n"
                             % (quoted("PATH=" + os.environ.get("PATH", "")), quoted(link))).encode(), 0o644)
    roster.replace(timer, b"[Unit]\nDescription=shipyard idle pass, every 5 minutes\n\n[Timer]\nOnActiveSec=5min\n"
                          b"OnUnitActiveSec=5min\n\n[Install]\nWantedBy=timers.target\n", 0o644)
    systemctl("daemon-reload")
    systemctl("enable", "--now", "warcamp-idle.timer")
    print("idle pass: on")


def stop_pass():
    """Ends a pass systemd did not start; only a running pass holds the lock."""
    try:
        lock = os.open(os.path.join(HOME, ".idle.lock"), os.O_RDONLY)
    except FileNotFoundError:
        return
    try:
        for second in range(GRACE + 10):
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return
            except BlockingIOError:
                pid = os.pread(lock, 20, 0)
            if second == 0 and pid.isdigit():
                os.kill(int(pid), signal.SIGTERM)
            time.sleep(1)
    except ProcessLookupError:
        return
    finally:
        os.close(lock)
    raise roster.Refused("a pass is still running, process %s" % pid.decode("ascii", "replace"))


def off():
    _, service, timer = units()
    if os.path.exists(timer):
        systemctl("disable", "--now", "warcamp-idle.timer")
    if os.path.exists(service):
        systemctl("stop", "warcamp-idle.service")
    for path in (service, timer):
        if os.path.exists(path):
            os.unlink(path)
    systemctl("daemon-reload")
    stop_pass()
    print("idle pass: off")


def status():
    try:
        systemctl("is-active", "--quiet", "warcamp-idle.timer")
        state = "on"
    except (roster.Refused, OSError):
        state = "off"
    why = busy()
    print("idle pass: %s" % state)
    print("quiet now: %s" % ("no, " + why if why else "yes"))
    print("reflections today: %d of %d" % (used(), DAILY))
    print("soldier-missions waiting: %d" % len(waiting()))
    for r in [r for r in handout.records(LOG) if r.get("event") == "end" and not r.get("free")][-5:]:
        line = "%s %s %s: %s" % (r.get("at"), r.get("project"), r.get("run"), r.get("result"))
        print(clean(line + (" (stopped: %s)" % r["stopped"] if r.get("stopped") else ""), 500))


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    command = {(): status, ("on",): on, ("off",): off, ("pass",): one_pass}.get(tuple(argv))
    if not command:
        print("usage: shipyard idle [on|off|pass]", file=sys.stderr)
        return 2
    try:
        return command() or 0
    except roster.Refused as e:
        print("FAILED: %s" % clean(str(e), 300))
    except OSError as e:
        print("FAILED: %s: %s" % (e.strerror, e.filename))
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
