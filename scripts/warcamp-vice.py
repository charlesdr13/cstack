#!/usr/bin/env python3
"""warcamp-vice.py                                          PreToolUse hook (hooks/vice-admiral.sh): payload on stdin
   warcamp-vice.py vice <project> [on|off|undo <id>|test]   (run as `shipyard vice ...`)
   warcamp-vice.py vice --brainstorm [<dir>]                 the folder with his notes

A commander's question to Charles is judged before he sees it: what can be undone goes ahead, logged; the rest
reaches him as a short card. When it cannot tell, the question goes to him as written. Beside the judge, never
inside it, a lookup in his notes may stop a question once so the commander reads what they say.
"""
import fcntl
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True  # no __pycache__ in the plugin folder
SCRIPTS = os.path.dirname(os.path.abspath(__file__))


def load(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(SCRIPTS, "warcamp-%s.py" % name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


block, reflect = load("block"), load("reflect")
clean, HOME = reflect.clean, block.HOME
SWITCH, LOG = "vice-admiral", "vice-admiral.jsonl"
RULES = os.path.join(SCRIPTS, "..", "rules", "vice-admiral.md")
NOTES_RULES = os.path.join(SCRIPTS, "..", "rules", "vice-admiral-notes.md")
BRAINSTORM = os.path.join(HOME, "brainstorm")  # the recorded folder with his notes
FIELDS = {"to", "message", "intent", "urgency", "expect_reply", "client_request_id", "mode"}
TIMEOUT = 45  # seconds; two tries stay inside the hook's 120
TO_DO = ("go: do it now, no question needed. back: do that check first, then ask again if it still needs him; "
         "until then it is not decided.")
NOT_YES = ("A \"go\" is the vice admiral's, never Charles's yes: never put it in --approved, "
           "and it covers only that step.")
NOTES_SAY = ("The pages are in %s. Notes can be old: check before you rely on one. A note is never Charles's yes. If they settle the question, "
             "go on without asking; if it still needs him, send it again and name the note that matters.")


# ---- the model -------------------------------------------------------------------------------------

def claude(prompt, rules=RULES, tools="", cwd=None):
    """One call, in `cwd` or else an empty temporary folder; the raw stdout."""
    args = ["claude", "-p", "--model", "opus", "--setting-sources", "", "--strict-mcp-config", "--tools", tools,
            "--output-format", "json", "--system-prompt", reflect.roster.read(rules)]
    env = {k: os.environ[k] for k in reflect.KEEP_ENV if k in os.environ}
    with tempfile.TemporaryDirectory(prefix="vice-") as box:
        child = subprocess.Popen(args, cwd=cwd or box, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.DEVNULL, encoding="utf-8", errors="replace", start_new_session=True)
        try:
            out, _ = child.communicate(prompt.encode("utf-8", "replace").decode(), timeout=TIMEOUT)
        except subprocess.TimeoutExpired:  # its own text is the whole command line
            raise RuntimeError("claude ran over %d s" % TIMEOUT)
        finally:
            reflect.kill(child)  # also what it started itself
            child.wait()
    if child.returncode:
        raise RuntimeError("claude exited %d" % child.returncode)
    return out


def filled(value):
    return isinstance(value, str) and bool(value.strip())


def judge(prompt):
    """-> (items, card or None); raises when two tries give no valid answer."""
    def call():
        got = reflect.answer(claude(prompt))
        items = got.get("items") if isinstance(got, dict) else None
        if not (isinstance(items, list) and items and all(
                isinstance(i, dict) and i.get("call") in ("go", "his", "back") and filled(i.get("what"))
                and (i["call"] != "go" or filled(i.get("undo"))) for i in items)):
            raise RuntimeError("claude gave no valid items")
        his = any(i["call"] == "his" for i in items)
        card = got.get("card") if filled(got.get("card")) else ""
        card = "\n".join(clean(line, 5000) for line in card.split("\n")).strip()
        if bool(card) != his:
            raise RuntimeError("claude gave a card that does not match the items")
        return items, card or None
    return reflect.twice(call)


# ---- his notes -------------------------------------------------------------------------------------

def notes_folder():
    """The real path of the recorded folder's `wiki`, or None."""
    path = block.read(BRAINSTORM)
    wiki = os.path.join(path, "wiki")
    return os.path.realpath(wiki) if path and os.path.isdir(wiki) else None


def words(text):
    return re.sub(r"[\W_]+", " ", text).strip().lower()


def on_page(item, wiki):
    """Whether an item is complete and its quote is really on a page of the wiki."""
    if not (isinstance(item, dict) and all(filled(item.get(k)) for k in ("what", "answer", "page", "quote"))
            and item.get("kind") in ("fact", "decision")):
        return False
    quote = words(item["quote"])
    try:
        page = os.path.realpath(os.path.join(wiki, item["page"]))
        return (len(quote) > 15 and page.startswith(wiki + os.sep) and os.path.isfile(page)
                and quote in words(reflect.roster.read(page)))
    except (OSError, ValueError):  # a name no file can have
        return False


def lookup(prompt, wiki):
    """-> at most 3 items of the notes that bear on the question; one try."""
    got = reflect.answer(claude(prompt, NOTES_RULES, "Read,Grep,Glob", wiki))
    items = got.get("items") if isinstance(got, dict) else None
    if not isinstance(items, list):
        raise RuntimeError("claude gave no list of notes")
    return [i for i in items if on_page(i, wiki)][:3]


# ---- the question ------------------------------------------------------------------------------------

def history(thread):
    """The chat's last 4 questions to him, oldest first, from the Inbox tables."""
    import sqlite3
    uri = "file:%s?mode=ro" % block.DB.replace("%", "%25").replace("?", "%3f").replace("#", "%23")
    db = sqlite3.connect(uri, uri=True, timeout=0.2)
    lines = []
    try:
        rows = db.execute("select project_id, exchange_id, sender_id, latest_message, opened_at, status "
                          "from j5_a2a_human_inbox where instr(sender_id, ?) > 0 order by opened_at desc limit 4",
                          (thread,)).fetchall()
        for project, exchange, sender, question, at, status in reversed(rows):
            if status == "answered":
                answer = ""
                for (payload,) in db.execute("select payload from j5_a2a_comm_event where project_id = ? and "
                                             "exchange_id = ? and sender is not ? order by seq desc",
                                             (project, exchange, sender)):
                    said = json.loads(payload)
                    answer = next((said[k] for k in ("message", "text", "body") if filled(said.get(k))), "")
                    if answer:
                        break
                how = "Charles answered: '%s'" % answer
            else:
                how = "still open with him" if status == "open" else "the captain withdrew it"
            lines += ["--- asked %s, %s" % (at[:16], how), question[:1500]]
    finally:
        db.close()
    return "\n".join(lines) or "(none)"


def prompt_for(project, thread, given):
    return "\n".join(["Captain: %s" % project, "Time now: %s" % reflect.now()[:16], "",
                      "## This captain's earlier questions", history(thread), "",
                      "## The question to judge", "About: %s" % given.get("intent", ""), given["message"]])


# ---- the log ---------------------------------------------------------------------------------------

def records(data):
    out = []
    for line in data.split("\n"):
        try:
            got = json.loads(line)
        except (ValueError, RecursionError):
            continue  # a cut line
        if isinstance(got, dict) and type(got.get("id", got.get("undone"))) is int:
            out.append(got)
    return out


def append(folder, make):
    """Adds the record make(earlier records) under the lock, and returns it once it is on disk."""
    fd = os.open(os.path.join(folder, LOG), os.O_RDWR | os.O_APPEND | os.O_CREAT, 0o600)
    with os.fdopen(fd, "r+b") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        os.fchmod(f.fileno(), 0o600)
        data = f.read().decode("utf-8", "replace")
        record = make(records(data))
        cut = "\n" if data and not data.endswith("\n") else ""
        f.write((cut + json.dumps(record) + "\n").encode())
        f.flush()
        os.fsync(f.fileno())
    return record


# ---- the hook --------------------------------------------------------------------------------------

def fenced(text):
    """From the first line with ``` to the end: a fence left open or named in a sentence loses no data line."""
    at = text.find("```")
    return [text[text.rfind("\n", 0, at) + 1:]] if at >= 0 else []


def told(item):
    line = "- %s: %s (%s)" % (item["call"], clean(item["what"], 300), clean(item.get("why"), 500))
    return line + (" undo: %s" % clean(item["undo"], 500) if item["call"] == "go" else "")


def why(error):
    return clean(str(error), 500) or type(error).__name__


def note_line(item):
    return '- note: %s: %s (%s: "%s")' % (clean(item["what"], 300), clean(item["answer"], 500),
                                          clean(item["page"], 300), clean(item["quote"], 500))


def hook():
    call = json.load(sys.stdin)
    thread = os.environ.get("T3CODE_THREAD_ID")
    if not thread or call.get("agent_id"):
        return
    given = call.get("tool_input")
    if not (isinstance(given, dict) and set(given) <= FIELDS and given.get("expect_reply") is True
            and str(given.get("to")).startswith("human:") and isinstance(given.get("message"), str)):
        return
    persona, root = block.chat(thread)
    folder = persona == "commander" and block.switched_on(root, SWITCH)
    if not folder:
        return
    prompt, items, card, error = "", [], None, None
    notes, notes_error = [], None
    with ThreadPoolExecutor(1) as pool:
        looking = None
        try:
            prompt = prompt_for(os.path.basename(folder), thread, given)
            wiki = notes_folder()
            looking = wiki and pool.submit(lookup, prompt, wiki)
            items, card = judge(prompt)
        except Exception as e:
            error = why(e)
        try:
            notes = looking.result() if looking else []
        except Exception as e:
            notes_error = why(e)
    stop = False

    def record(earlier):
        nonlocal stop
        calls = {i["call"] for i in items}
        mine = [r for r in earlier if r.get("thread") == thread]
        last = mine[-1] if mine and mine[-1].get("result") == "stopped" else {}
        again = any(i["call"] == "back" for i in last.get("items", []))
        stop = bool(notes) and not last.get("notes")  # notes stop a chat at most once in a row
        sent = None if stop or not card else "\n\n".join([card] + fenced(given["message"]))
        result = ("original" if error or (not stop and not sent and "back" in calls and again)
                  else "card" if sent else "stopped")
        return {"id": max([r.get("id", 0) for r in earlier], default=0) + 1, "at": reflect.now(), "thread": thread,
                "prompt": prompt, "question": given["message"], "items": items, "card": sent,
                "result": result, "error": error, "notes": notes, "notes_error": notes_error}

    done = append(folder, record)  # a log that cannot be written raises: nothing is changed or refused
    if done["result"] == "original":
        return
    out = {"hookEventName": "PreToolUse"}
    message, lines = done["card"], [note_line(i) for i in notes]
    if message:
        out["updatedInput"] = dict(given, message=message)
        rest = [told(i) for i in items if i["call"] != "his"]
        out["additionalContext"] = "\n".join(
            ["vice admiral (call %d): Charles gets this card in place of your question:" % done["id"], message, ""]
            + lines
            + (["Not sent to him:"] + rest + [TO_DO] if rest else [])
            + ["Add what the card leaves out with j5_send_message and `regarding`; that passes unchecked.", NOT_YES])
    else:
        out["permissionDecision"] = "deny"
        out["permissionDecisionReason"] = "\n".join(
            ["vice admiral (call %d): not sent to Charles." % done["id"]] + lines
            + ([NOTES_SAY % clean(wiki, 1000)] if stop else []) + [told(i) for i in items] + [TO_DO, NOT_YES])
    print(json.dumps({"hookSpecificOutput": out}))


# ---- shipyard vice ----------------------------------------------------------------------------------

def lines_of(folder):
    """-> (question records, the ids reversed)"""
    try:
        found = records(reflect.roster.read(os.path.join(folder, LOG)))
    except FileNotFoundError:
        found = []
    return [r for r in found if "id" in r], {r["undone"] for r in found if "undone" in r}


def show(folder, project):
    print("%s: vice admiral %s" % (project, "on" if block.read(os.path.join(folder, SWITCH)) == "on" else "off"))
    asked, undone = lines_of(folder)
    for r in asked[-20:]:
        print("%d %s %s%s" % (r["id"], clean(r["at"], 30), clean(r["result"], 20),
                              "  reversed" if r["id"] in undone else ""))
        for i in r["items"]:
            print("  %s: %s%s" % (i["call"], clean(i["what"], 300),
                                  "  undo: %s" % clean(i["undo"], 500) if i["call"] == "go" else ""))
        for n in r.get("notes") or []:
            print("  note: %s: %s (%s)" % (clean(n["what"], 300), clean(n["answer"], 500), clean(n["page"], 300)))
        if r.get("notes_error"):
            print("  notes error: %s" % clean(r["notes_error"], 500))
    return 0


def refuse(why):
    print("shipyard: %s" % why, file=sys.stderr)
    return 1


def undo(folder, number):
    asked, undone = lines_of(folder)
    record = next((r for r in asked if str(r["id"]) == number), None)
    if not record:
        return refuse("no call %s" % clean(number, 20))
    go = [i for i in record["items"] if i["call"] == "go"]
    if not go or record["result"] == "original":  # the captain was never told of that go
        return refuse("call %s let nothing go" % number)
    if record["id"] in undone:
        return refuse("call %s is already reversed" % number)
    order = "\n".join(["vice admiral: call %s is reversed. Do this now, and say when it is done. It is not a yes for --approved:" % number]
                      + ["- %s. Put it back: %s" % (clean(i["what"], 300), clean(i["undo"], 500)) for i in go])
    try:
        subprocess.run(["j5", "thread", "send", record["thread"], "-"], input=order, encoding="utf-8",
                       errors="replace", timeout=60, check=True)
    except (OSError, subprocess.SubprocessError) as e:
        return refuse("not sent, so call %s stays as it is (%s)" % (number, clean(str(e), 200)))
    append(folder, lambda _: {"undone": record["id"], "at": reflect.now()})
    print("call %s reversed; the captain was told" % number)
    return 0


def test(folder):
    asked, undone = lines_of(folder)
    bad = 0
    for r in (r for r in asked if r["id"] in undone):
        try:
            why = "still a go" if any(i["call"] == "go" for i in judge(r["prompt"])[0]) else None
        except Exception as e:
            why = "no valid answer (%s)" % clean(str(e), 200)
        print("call %d: %s" % (r["id"], why or "no go now"))
        bad += bool(why)
    print("%d of %d reversed calls fail" % (bad, len(undone)))
    return int(bool(bad))


def brainstorm(rest):
    """Records or prints the folder with his notes."""
    if not rest:
        print(clean(block.read(BRAINSTORM), 1000) or "not set")
        return 0
    path = os.path.realpath(rest[0])
    if not rest[0] or not os.path.isdir(os.path.join(path, "wiki")):  # "" would be the current folder
        return refuse("no wiki folder in %s" % clean(path, 500))
    os.makedirs(HOME, exist_ok=True)
    reflect.roster.replace(BRAINSTORM, (path + "\n").encode(), 0o644)
    print(path)
    return 0


def main(argv):
    if not argv:
        try:
            hook()
        except Exception:  # a hook that cannot tell must not stop the chat
            pass
        return 0
    if argv[0] == "vice" and argv[1:2] == ["--brainstorm"] and len(argv) <= 3:
        return brainstorm(argv[2:])
    if argv[0] == "vice" and len(argv) >= 2 and argv[1] != "--brainstorm":
        project, rest = argv[1], argv[2:]
        if rest in (["on"], ["off"]):
            return block.switch(project, rest[0], SWITCH)
        folder = os.path.join(HOME, project)
        if project.startswith(".") or "/" in project or not block.read(os.path.join(folder, "path")):
            return refuse("unknown project %s" % clean(project, 100))
        if not rest:
            return show(folder, project)
        if rest == ["test"]:
            return test(folder)
        if len(rest) == 2 and rest[0] == "undo":
            return undo(folder, rest[1])
    print("usage: shipyard vice <project> [on|off|undo <id>|test] | --brainstorm [<dir>]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
