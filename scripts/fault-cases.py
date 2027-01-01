#!/usr/bin/env python3
"""fault-cases.py --out DIR [--chats DIR] [REPO ...]   |   fault-cases.py --recheck CASE_FOLDER [--timeout S]

Turns past reviewed runs into fault test cases: DIR/<repo>-<id>/<run>/case.json. A case holds the base,
reviewed and merge commits, the plan and diff the review saw, and its findings. A finding is `unknown`
until a record says otherwise; no old record does, only --recheck writes one. Every source is read only,
and the output is private: a folder inside a git repo that does not ignore it is refused.

--recheck runs each finding's repro (model-written shell) in throwaway checkouts of the reviewed and the
merge commit, under bwrap: no network, no home folder, the disk read-only except the checkout. Without bwrap
nothing runs.
"""
import argparse
import contextlib
import hashlib
import importlib.util
import json
import os
import pwd
import re
import resource
import signal
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True  # Output goes only to --out: not even a __pycache__ beside the scripts
_spec = importlib.util.spec_from_file_location(
    "reflect", os.path.join(os.path.dirname(os.path.realpath(__file__)), "warcamp-reflect.py"))
reflect = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(reflect)
roster = reflect.roster
git, text, maybe = roster.git, roster.text, roster.maybe

KEPT = 100_000  # bytes of a repro's output that are saved
MOST = 50_000_000  # bytes any one file of a running repro may reach
KEYS = re.compile(r"\.env(\..*)?|.*\.env|\.envrc|secrets?\..*|\.netrc|\.npmrc|\.pgpass|\.(git-)?credentials(\.json|\.toml)?|credentials(\.json|\.toml)?"
                  r"|auth\.json|hosts\.yml|id_(rsa|dsa|ecdsa|ed25519)([_.-].*)?|.*\.(pem|key|p12|pfx)")
SEVERITIES = ("Critical", "Required", "Nit")


def die(message):
    print("fault-cases: " + message, file=sys.stderr)
    sys.exit(2)


def refusal(path):
    """Why nothing may be written into `path` (a real path), or None."""
    top = path
    while not os.path.isdir(top):
        if os.path.lexists(top):
            return "%s is not a folder" % top
        top = os.path.dirname(top)
    parts = top.split(os.sep)
    marked = any(os.path.lexists(os.path.join(os.sep.join(parts[:n]) or os.sep, ".git")) for n in range(1, len(parts) + 1))
    found = (git(top, "rev-parse", "--is-inside-git-dir", "--is-bare-repository") or "").split()
    if not found:
        return "git cannot read the repo around %s" % path if marked else None
    if "true" in found:
        return "%s is inside a git directory" % path
    if git(top, "check-ignore", "-q", path + "/") is None or git(top, "--literal-pathspecs", "ls-files", "--", path) != "":
        return "%s is inside a git repo that does not ignore it" % path
    return None


def write(root, path, data):
    """Atomic and private. A link inside the output folder must not lead the write elsewhere."""
    folder = os.path.dirname(path)
    if os.path.realpath(folder) != folder or os.path.commonpath([root, folder]) != root:
        die("%s is a link; nothing more is written" % folder)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    temp = os.path.join(folder, "." + os.path.basename(path) + ".tmp")
    with contextlib.suppress(FileNotFoundError):
        os.unlink(temp)  # left by a run that was killed
    with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(temp, path)


def dump(value):
    return (json.dumps(value, indent=1, sort_keys=True) + "\n").encode()  # ASCII: a lone surrogate stays writable


def load(path):
    try:
        value = json.loads(maybe(path) or "null")
    except (ValueError, RecursionError):
        return None
    return value


# ---- the sources -----------------------------------------------------------------------------------

def valid(findings):
    """The reviewer's findings form, as the receipt hook checks it; None when it cannot be read."""
    if not isinstance(findings, list) or not all(
            isinstance(f, dict) and f.get("severity") in SEVERITIES
            and all(f.get(k) is None or isinstance(f[k], str) for k in ("title", "file", "repro"))
            and (f.get("line") is None or type(f["line"]) in (int, float, str)) for f in findings):
        return None
    return findings


def reported(final):
    """The findings of a reviewer's report: its last ```json block, none of them cut off."""
    closed = re.findall(r"(?:^|\n)```json[ \t]*\r?\n([\s\S]*?)\n```[ \t]*\r?(?=\n|$)", final)
    if not closed or len(closed) != len(re.findall(r"(?:^|\n)```json[ \t]*\r?(?=\n|$)", final)):
        return None
    try:
        data = json.loads(closed[-1])
    except (ValueError, RecursionError):
        return None
    if not isinstance(data, dict) or data.get("verdict") not in ("SATISFIES PLAN", "GAPS FOUND", "CANNOT TELL"):
        return None
    return valid(data.get("findings"))


def said(message):
    content = message.get("content") if isinstance(message, dict) else None
    if isinstance(content, str):
        return content
    return "\n".join(p["text"] for p in content if isinstance(p, dict) and p.get("type") == "text"
                     and isinstance(p.get("text"), str)) if isinstance(content, list) else ""


def chats(folder):
    """review run id -> findings, from reviewer transcripts: the prompt names the run, the last text is the report."""
    found = {}
    for top, dirs, files in os.walk(folder):
        dirs.sort()
        for name in sorted(files):
            if not name.endswith(".jsonl"):
                continue
            run, final = None, ""
            try:
                with open(os.path.join(top, name), encoding="utf-8", errors="replace") as log:
                    for line in log:
                        try:
                            record = json.loads(line)
                        except (ValueError, RecursionError):
                            continue
                        if not isinstance(record, dict):
                            continue
                        message = record.get("message")
                        if record.get("type") == "assistant":
                            final = said(message) or final
                        elif run is None and isinstance(message, dict) and message.get("role") != "assistant":
                            head = re.search(r"^charles-run: (\S+)[ \t\r]*$", said(message), re.M)
                            run = head.group(1) if head else None
            except OSError as e:
                print("fault-cases: cannot read a chat log: %s" % e, file=sys.stderr)
                continue
            findings = reported(final) if run else None
            if findings is not None:
                found[run] = findings
    return found


def reviews_of(repo, records):
    """review run id -> what the dispatch log and the saved reviews say about it."""
    found = {}

    def entry(r):
        return found.setdefault(text(r, "run"), {
            "run": text(r, "run"), "flow": "", "head": "", "dir": "", "ts": "", "spec": "", "done": False,
            "logged": None, "saved": None})

    def fill(e, r, **names):
        for key, name in names.items():
            e[key] = e[key] or text(r, name)

    for r in records:
        if text(r, "lane") != "review" or text(r, "event") not in ("start", "end") or not text(r, "run"):
            continue
        e = entry(r)
        fill(e, r, flow="flow_run_id", head="head", dir="dir", ts="ts", spec="spec_path")
        if r["event"] == "end" and r.get("rc") == 0:
            e["done"] = True
            if isinstance(r.get("review"), dict):
                e["logged"] = valid(r["review"].get("findings"))
    for line in maybe(os.path.join(repo, ".charles", "records.jsonl")).split("\n"):
        try:
            r = json.loads(line)
        except (ValueError, RecursionError):
            continue
        if not isinstance(r, dict) or r.get("kind") != "review" or not text(r, "run"):
            continue
        e = entry(r)
        fill(e, r, flow="flow_run_id", head="commit", ts="ts")
        if r.get("rc") == 0:
            e["done"] = True
            e["saved"] = valid(r.get("findings"))
    return found


def lost_lines(repo):
    """Lines of the two logs that reviews_of cannot put under a review run: broken ones, and reviews with no run id."""
    lost = 0
    for name, field, value in (("dispatches.jsonl", "lane", "review"), ("records.jsonl", "kind", "review")):
        for line in maybe(os.path.join(repo, ".charles", name)).split("\n"):
            try:
                r = json.loads(line) if line.strip() else {}
            except (ValueError, RecursionError):
                r = None
            lost += not isinstance(r, dict) or text(r, field) == value and not text(r, "run")
    return lost


# ---- the cases -------------------------------------------------------------------------------------

def commit(repo, sha):
    return bool(re.fullmatch(r"[0-9a-f]{7,64}", sha)) and git(repo, "cat-file", "-e", sha + "^{commit}") is not None


def before(repo, head, reviewed):
    """Is `head` a strict ancestor of the reviewed commit? A lane that ran after the review is not its base."""
    return (commit(repo, head) and git(repo, "merge-base", "--is-ancestor", head, reviewed) is not None
            and git(repo, "merge-base", "--is-ancestor", reviewed, head) is None)


def finding(repo, review, f):
    # findings_of makes the file relative to the review's folder; a made-up title keeps it from dropping the entry
    where = reflect.findings_of(repo, "", {"dir": review["dir"], "review": {"findings": [{"title": "-", "file": f.get("file")}]}})
    line, at = f.get("line"), re.search(r":(\d+)", f.get("file") or "")  # findings_of cuts "path:line" to the path
    if line is None and at:
        line = int(at.group(1))
    return {"severity": f["severity"], "title": f.get("title"), "file": where[0]["file"] or None, "line": line,
            "repro": f.get("repro"), "state": "unknown", "review": review["run"], "reviewed": review["head"]}


def plan_of(repo, spec, review):
    """The plan as it was in git at the reviewed commit; text None when it was not there."""
    path = spec or review["spec"]
    if not path:
        return None
    inside = path
    for top in (review["dir"], repo):
        if top and path.startswith(top.rstrip("/") + "/"):
            inside = path[len(top.rstrip("/")) + 1:]
            break
    inside = os.path.normpath(inside)
    outside = os.path.isabs(inside) or inside.split("/")[0] == ".."
    return {"path": inside, "text": None if outside else git(repo, "show", "%s:%s" % (review["head"], inside))}


def diff_for(repo, base, head):
    """The work the review saw: from the run's own base, since a squash merge leaves the merge-base far back."""
    if not (base and commit(repo, base)):
        return reflect.diff_of(repo, {"head": head})
    out = git(repo, "diff", "--no-ext-diff", "--no-textconv", base, head)
    return out if out and len(out) <= reflect.MAX_DIFF else None


def case_of(repo, run, records, reviews, chat):
    """(case, None) or (None, why this run is not one)."""
    folder = os.path.join(repo, ".charles", "runs", run)
    md = maybe(os.path.join(folder, "RUN.md"))
    parsed = roster.parse_run(md)
    if not reviews:
        return None, ("RUN.md names a review, but there is no review event or saved review" if parsed["reviews"]
                      else "no review")
    done = sorted((r for r in reviews if r["done"]), key=lambda r: (r["ts"], r["run"]))
    if not done:
        return None, "no review finished"
    if not any(r["head"] for r in done):
        return None, "no reviewed commit recorded"
    usable = [r for r in done if commit(repo, r["head"])]
    if not usable:
        return None, "reviewed commit is not in the repo"
    findings, seen = None, []
    unread = sorted(r["run"] for r in reviews if not r["done"])  # named, so that no review drops out unseen
    for r in done:  # also one whose commit is gone: its findings are recorded all the same
        got = next((g for g in (r["saved"], r["logged"], chat.get(r["run"])) if g is not None), None)
        if got is None:
            unread.append(r["run"])
            continue
        findings = (findings or []) + [finding(repo, r, f) for f in got]
        seen.append((r, bool(got)))
    # the case's own commit is one the repo still has
    held = [(r, some) for r, some in seen if r in usable]
    first = next((r for r, some in held if some), held[0][0] if held else usable[0])
    mission = load(os.path.join(folder, "mission.json"))
    mission = mission if isinstance(mission, dict) else {}
    starts = sorted((text(r, "ts"), text(r, "head")) for r in records if text(r, "event") == "start"
                    and text(r, "lane") == "implement" and text(r, "flow_run_id") == run and text(r, "head"))
    shipped = re.search(r"^merge commit: (\S+)", parsed["ship"], re.M)
    spec = re.search(r"^- spec: (.*)$", md, re.M)
    # mission.sh copies its base from the first lane, so it is checked like one
    base = next((h for h in [text(mission, "base"), *(h for _, h in starts)] if before(repo, h, first["head"])), None)
    return {"repo": repo, "run": run,
            "base": base,
            "reviewed": first["head"],
            "merge_commit": text(mission, "merge_commit") or (shipped.group(1) if shipped else None),
            "plan": plan_of(repo, spec.group(1).strip() if spec else "", first),
            "diff": diff_for(repo, base, first["head"]),
            "proof": parsed["reviews"],
            "findings": findings, "unread_reviews": unread}, None


def same(a):
    return json.dumps([a.get(k) for k in ("review", "title", "repro", "reviewed", "merge_commit")])


def apply(case, rechecked):
    """The only record that names a finding's state is a recheck of it."""
    real = {same(r) for r in rechecked if isinstance(r, dict) and r.get("state") == "real"} \
        if isinstance(rechecked, list) else set()
    for f in case["findings"] or []:
        f["state"] = "real" if same(dict(f, merge_commit=case["merge_commit"])) in real else "unknown"


def main_checkout(path):
    common = git(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if common is None:
        die("%s is not a git repo" % path)
    common = common.rstrip("\n")
    return os.path.realpath(os.path.dirname(common) if os.path.basename(common) == ".git" else path)


def build(out, repos, chat_folder):
    out = os.path.realpath(out)
    why = refusal(out)
    if not why:  # ignored by git, but a source all the same
        for repo in [*repos, *map(main_checkout, repos)]:
            records = os.path.realpath(os.path.join(repo, ".charles"))
            if os.path.commonpath([records, out]) == records:
                why = "%s is inside the records that are read" % out
    if why:
        die(why + "; nothing was written")
    if chat_folder and not os.path.isdir(chat_folder):
        die("no folder at %s" % chat_folder)
    repos = sorted({main_checkout(r) for r in repos})
    chat = chats(chat_folder) if chat_folder else {}
    cases = real = outside = past = lost_in_logs = 0
    skipped, logged = {}, set()
    for repo in repos:
        records = roster.records_of(repo)
        reviews = reviews_of(repo, records)
        logged.update(reviews)
        lost_in_logs += lost_lines(repo)
        runs = {text(r, "flow_run_id") for r in records} | {r["flow"] for r in reviews.values()}
        with contextlib.suppress(FileNotFoundError):
            runs |= set(roster.folders(os.path.join(repo, ".charles", "runs")))
        # "soldier:<name>" is the log's stand-in for a sailor's turn, not a run
        outside += sum(not r["flow"] or r["flow"].startswith("soldier:") for r in reviews.values())
        name = "%s-%s" % (os.path.basename(repo), hashlib.sha256(os.fsencode(repo)).hexdigest()[:8])
        runs = sorted(r for r in runs if r and not r.startswith("soldier:"))
        past += len(runs)
        for run in runs:
            label = roster.printable("%s/%s" % (os.path.basename(repo), run), 200)
            if run.startswith(".") or "/" in run or "\0" in run:
                skipped.setdefault("unsafe run id", []).append(label)
                continue
            try:
                case, why = case_of(repo, run, records, [r for r in reviews.values() if r["flow"] == run], chat)
            except OSError as e:
                case, why = None, "cannot read its files (%s)" % e.strerror
            if why:
                skipped.setdefault(why, []).append(label)
                continue
            folder = os.path.join(out, name, run)
            apply(case, load(os.path.join(folder, "recheck.json")))
            write(out, os.path.join(folder, "case.json"), dump(case))
            cases += 1
            real += any(f["state"] == "real" for f in case["findings"] or [])
    lost = sum(map(len, skipped.values()))
    print("cases: %d" % cases)
    print("cases with a real finding: %d" % real)
    print("skipped runs: %d" % lost)
    for why in sorted(skipped):
        print("  %s: %d" % (why, len(skipped[why])))
        for label in skipped[why]:
            print("    " + label)
    print("past runs: %d" % past)
    if outside:
        print("reviews outside any run (not counted): %d" % outside)
    if lost_in_logs:
        print("log lines that cannot be read or name no review run: %d" % lost_in_logs)
    if set(chat) - logged:
        print("chat reports of a review that no log names: %d" % len(set(chat) - logged))


# ---- recheck ---------------------------------------------------------------------------------------

def keyless(folder):
    return not any(KEYS.fullmatch(n) for _, dirs, files in os.walk(folder) for n in dirs + files)


def sandbox(side, objects):
    """No network, no other process, nothing writable but this checkout and its own /tmp, and no home folder."""
    homes = {os.path.realpath(h) for h in (os.path.expanduser("~"), pwd.getpwuid(os.getuid()).pw_dir)
             if os.path.isdir(h)}
    if "/" in homes:
        die("the home folder is /, which cannot be hidden; nothing was run")
    path = os.environ.get("PATH", os.defpath)
    # shortcut: only the PATH folders themselves come back, so a tool that needs files beside them (node's lib,
    # rustup's toolchains) is missing and its repro stays unknown; bind those when real cases need them
    tools = []
    for folder in dict.fromkeys(os.path.normpath(p) for p in path.split(os.pathsep) if os.path.isabs(p)):
        real = os.path.realpath(folder)
        if (os.path.isdir(real) and any((p + "/").startswith(h + "/") for h in homes for p in (folder, real))
                and not any((h + "/").startswith(real.rstrip("/") + "/") for h in homes) and keyless(real)):
            tools += ["--ro-bind", real, folder]
    return ["bwrap", "--unshare-all", "--die-with-parent", "--new-session", "--ro-bind", "/", "/", "--dev", "/dev",
            "--proc", "/proc", "--tmpfs", "/tmp", "--tmpfs", "/run", *(a for h in sorted(homes) for a in ("--tmpfs", h)),
            *tools, "--ro-bind", objects, objects, "--bind", side, side,
            "--chdir", side, "--clearenv", "--setenv", "PATH", path,
            "--setenv", "HOME", "/tmp", "--setenv", "LANG", "C.UTF-8", "--"]


def bare_env():
    """What bwrap is started with: it is process 1 inside, and a repro can read /proc/1/environ."""
    return {"PATH": os.environ.get("PATH", os.defpath)}


def run_repro(command, limit, log):
    """The exit code, or None when it ran over the time limit or filled its output limit."""
    with open(log, "wb") as f:
        child = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=f, stderr=subprocess.STDOUT,
                                 start_new_session=True, env=bare_env(),
                                 preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_FSIZE, (MOST, MOST)))
        try:
            code = child.wait(timeout=limit)
            # the writer gets SIGXFSZ, but `yes; false` would hide that: the full file is what shows it
            return None if os.fstat(f.fileno()).st_size >= MOST else code
        except subprocess.TimeoutExpired:
            return None
        finally:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(child.pid, signal.SIGKILL)
            child.wait()


def tail(log):
    with open(log, "rb") as f:
        size = f.seek(0, os.SEEK_END)
        f.seek(max(0, size - KEPT))
        data = f.read()
    return (b"[cut: the first %d bytes are not kept]\n" % (size - KEPT) if size > KEPT else b"") + data


def check(repo, objects, f, merge, limit):
    """(state, why, output): real only when the repro fails at the reviewed commit and passes at the merge."""
    repro = (f.get("repro") or "").strip()
    if re.fullmatch(r"`[^`]*`", repro):  # one pair around the whole command, not a substitution inside it
        repro = repro[1:-1].strip()
    if not repro or re.match(r"none\b", repro, re.I):
        return "unknown", "no repro command", b""
    if not commit(repo, f.get("reviewed") or ""):
        return "unknown", "reviewed commit is not in the repo", b""
    if not commit(repo, merge or ""):
        return "unknown", "no merge commit in the repo", b""
    output, codes = b"", []
    with tempfile.TemporaryDirectory(prefix="fault-cases-") as tmp:
        tmp = os.path.realpath(tmp)
        for label, sha in (("reviewed", f["reviewed"]), ("merge", merge)):
            side, log = os.path.join(tmp, label), os.path.join(tmp, label + ".log")
            # a shared clone, not `git worktree add`: neither this script nor the repro can touch the source repo
            if (git(tmp, "clone", "-q", "--shared", "--no-checkout", repo, side) is None
                    or git(side, "-c", "core.hooksPath=/dev/null", "checkout", "-q", "--detach", sha) is None):
                return "unknown", "cannot check out the %s commit" % label, output
            code = run_repro(sandbox(side, objects) + ["bash", "-c", repro], limit, log)
            output += b"== %s %s: %s\n" % (label.encode(), sha.encode(),
                                           b"over the time or output limit" if code is None else b"exit %d" % code) + tail(log) + b"\n"
            codes.append(code)
            # 126/127: the command could not run; below 0 or 128 and up: killed
            if code is None or not 0 <= code < 126:
                return "unknown", "the repro did not finish at the %s commit" % label, output
            if label == "reviewed" and code == 0:
                return "unknown", "no fault shows at the reviewed commit", output
    if codes[1]:
        return "unknown", "the fault still shows at the merge commit", output
    return "real", "fails at the reviewed commit, passes at the merge", output


def recheck(folder, limit):
    folder = os.path.realpath(folder)
    why = refusal(folder)
    if why:
        die(why + "; nothing was run")
    case = load(os.path.join(folder, "case.json"))
    if not (isinstance(case, dict) and isinstance(case.get("repo"), str) and isinstance(case.get("findings"), (list, type(None)))):
        die("no readable case.json in %s" % folder)
    repo, merge = case["repo"], case.get("merge_commit")
    common = git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if common is None:
        die("%s is not a git repo" % repo)
    objects = os.path.realpath(os.path.join(common.rstrip("\n"), "objects"))
    with tempfile.TemporaryDirectory(prefix="fault-cases-") as probe:
        try:
            works = subprocess.run(sandbox(probe, objects) + ["true"], capture_output=True, timeout=60,
                                   env=bare_env()).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            works = False
    if not works:
        die("bwrap cannot make a sandbox without network here; nothing was run")
    results = []
    for n, f in enumerate(case["findings"] or [], 1):
        state, why, output = check(repo, objects, f, merge, limit)
        saved = "recheck-%d.txt" % n if output else None
        if saved:
            write(folder, os.path.join(folder, saved), output)
        results.append(dict({k: f.get(k) for k in ("review", "title", "repro", "reviewed")},
                            merge_commit=merge, state=state, why=why, output=saved))
        print("finding %d: %s (%s): %s" % (n, state, why, roster.printable(f.get("title"), 200)))
    write(folder, os.path.join(folder, "recheck.json"), dump(results))
    apply(case, results)
    write(folder, os.path.join(folder, "case.json"), dump(case))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("repos", nargs="*", metavar="REPO", help="repos whose past runs are read (default: .)")
    p.add_argument("--out", help="private folder for the cases")
    p.add_argument("--chats", help="also read reviewer reports from Claude chat logs under this folder")
    p.add_argument("--recheck", metavar="CASE_FOLDER", help="run the case's repros; never done unless asked")
    p.add_argument("--timeout", type=int, default=300, help="seconds for one repro (default 300)")
    a = p.parse_args()
    if bool(a.out) == bool(a.recheck) or a.recheck and (a.repos or a.chats):
        p.error("give --out DIR [REPO ...], or --recheck CASE_FOLDER alone")
    if a.timeout < 1:
        p.error("--timeout must be at least 1")
    for s in (signal.SIGTERM, signal.SIGHUP):  # unwind, so the child is stopped and the checkouts removed
        signal.signal(s, lambda number, _frame: sys.exit(128 + number))
    if a.recheck:
        recheck(a.recheck, a.timeout)
    else:
        build(a.out, a.repos or ["."], a.chats)


if __name__ == "__main__":
    main()
