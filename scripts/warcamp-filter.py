#!/usr/bin/env python3
"""warcamp-filter.py CONFIG [claude args] - stands between C13 and a soldier's claude.

Started by warcamp-claude.sh with python3 -I. Arguments and stdin are allow lists; stdout passes
byte for byte except the result of a failed sync. Each turn is logged and synced.
"""
import ctypes
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import uuid

CFG = json.loads(sys.argv[1])
SOLDIER_MODE = CFG["mode"] == "soldier"
STATE = CFG["state"]
TOOL_FLAGS = ("--input-format", "--output-format", "--model", "--effort", "--thinking", "--thinking-display",
              "--max-thinking-tokens", "--session-id", "--resume", "--resume-session-at", "--name")
BARE_FLAGS = ("--verbose", "--fork-session", "--include-partial-messages", "--replay-user-messages",
              "--no-session-persistence")
LINES = ("user", "control_request", "control_response", "control_cancel_request", "keep_alive")
CONTROLS = ("interrupt", "set_model", "set_max_thinking_tokens", "stop_task", "mcp_status", "mcp_reconnect",
            "get_context_usage", "get_usage", "get_settings", "rename_session", "background_tasks",
            "list_permission_rules")
LOOPBACK = re.compile(r"https?://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]+)?(/[!-\[\]-~]*)?")
SPAWN = re.compile(r"(?:<j5_crew_delivery_context>\n)?<j5_spawn_context>\n(?:(?!</j5_spawn_context>).)*"
                   r"\n</j5_spawn_context>\n\n<j5_crew_context>\n((?:(?!</j5_crew_context>).)*)\n</j5_crew_context>", re.S)

LIBC, PR_SET_PDEATHSIG, PID = ctypes.CDLL(None), 1, os.getpid()
turn_lock = threading.Lock()  # one turn at a time, and one sync at a time
out_lock = threading.Lock()
turn = None       # the open turn's start record
turns = 0
session = ""
said = []         # what the open turn sent its captain
model = "sonnet"


def claude_args(argv):
    global model, session
    kept, i = [], 0
    while i < len(argv):
        flag, eq, value = argv[i].partition("=")
        i += 1
        if flag in BARE_FLAGS and not eq:
            kept.append(flag)
        elif flag in TOOL_FLAGS:
            if not eq:
                if i >= len(argv) or argv[i].startswith("-"):
                    continue
                value, i = argv[i], i + 1
            kept.append(f"{flag}={value}")
            if flag == "--model":
                model = value
            if flag in ("--session-id", "--resume"):
                session = value
    return kept + ["--setting-sources", "", "--strict-mcp-config", "--permission-mode", "dontAsk",
                   "--tools", CFG["tools"], "--settings", os.path.join(STATE, "settings.json")]


def write_file(name, text):
    path = os.path.join(STATE, name)
    with open(path + ".tmp", "w") as f:
        f.write(text)
    os.replace(path + ".tmp", path)


def remove(name):
    try:
        os.unlink(os.path.join(STATE, name))
    except FileNotFoundError:
        pass


def send(data):
    with out_lock:
        try:
            while data:
                data = data[os.write(1, data):]
        except OSError:
            pass  # C13 is gone; claude still gets drained and its turn closed


def sync(verb):
    """None when it worked, else the one-line reason."""
    done = subprocess.run(["bash", os.path.join(CFG["dir"], "soldier-sync.sh"), verb, CFG["wt"], CFG["copy"]],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, cwd="/")
    if done.returncode == 0:
        return None
    reason = done.stdout.decode("utf-8", "replace").strip() or f"sync {verb} exited {done.returncode}"
    return (f"shipyard sync failed: {reason}. Nothing was lost: move the named files aside or commit them, "
            "then send any message.")


def receipt(record):
    done = subprocess.run(
        ["bash", "-c", '. "$1" && mkdir -p "$2/.charles" && charles_append_receipt "$2" "$2/.charles/dispatches.jsonl"',
         "_", os.path.join(CFG["dir"], "run-common.sh"), CFG["wt"]],
        input=(json.dumps(record) + "\n").encode(), stdout=subprocess.DEVNULL, cwd="/")
    return done.returncode == 0


def save_record(record, rc, result):
    """The turn's whole report, kept once per run; a failure is said on stderr by charles_save_record."""
    try:
        with open(os.path.join(STATE, "said")) as f:
            sent = json.load(f)  # also what a killed session sent
    except (OSError, ValueError):
        sent = []
    text = "\n\n".join(t for t in [*sent, result] if t)
    row = {"kind": "sailor", "run": record["run"], "flow_run_id": record.get("flow_run_id"),
           "commit": record.get("head"), "lane": record["lane"], "engine": record["engine"], "model": model,
           "rc": rc, "text": text.encode("utf-8", "replace").decode(), "findings": None}
    subprocess.run(["bash", "-c", '. "$1" && charles_save_record "$2"', "_",
                    os.path.join(CFG["dir"], "run-common.sh"), CFG["wt"]],
                   input=(json.dumps(row) + "\n").encode(), stdout=subprocess.DEVNULL, cwd="/")


def keep_said(message):
    """The reports in an assistant message, on disk at once: the session may not live to its result."""
    body = message.get("message")
    content = body.get("content") if isinstance(body, dict) else None
    sent = [b["input"]["message"] for b in content if isinstance(b, dict) and b.get("type") == "tool_use"
            and b.get("name") == "mcp__t3-code__j5_send_message" and isinstance(b.get("input"), dict)
            and isinstance(b["input"].get("message"), str)] if isinstance(content, list) else []
    if sent:
        said.extend(sent)
        try:
            write_file("said", json.dumps(said))
        except OSError as e:
            print("warcamp-filter: cannot keep the sailor's report: %s" % e, file=sys.stderr)


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def git(*args):
    done = subprocess.run(["git", "-c", "core.fsmonitor=false", "-C", CFG["wt"], *args],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd="/")
    return done.stdout.decode("utf-8", "replace").strip() if done.returncode == 0 else ""


def start_turn():
    global turn, turns
    close_dead_turn()  # one whose end could not be written
    if os.path.exists(os.path.join(STATE, "turn")):
        return False
    turns += 1
    said.clear()
    remove("said")
    record = {"ts": now(), "event": "start", "lane": "implement", "engine": "claude",
              "run": f"{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}-{turns}-implement",
              "dir": CFG["wt"], "task": "C13 thread", "soldier": CFG["name"],
              "head": git("rev-parse", "--verify", "-q", "HEAD"), "branch": git("symbolic-ref", "-q", "--short", "HEAD"),
              "flow_run_id": f"soldier:{CFG['name']}"}  # the review of its folder says which run
    record = {k: v for k, v in record.items() if v != ""}
    write_file("turn", json.dumps(record))
    if not receipt(record):
        remove("turn")
        return False
    turn = record
    return True


def end_turn(record, rc, result=""):
    save_record(record, rc, result)
    if receipt({**record, "ts": now(), "event": "end", "model": model, "rc": rc}):
        remove("turn")


def close_dead_turn():
    try:
        with open(os.path.join(STATE, "turn")) as f:
            record = json.load(f)
    except (OSError, ValueError):
        return
    end_turn(record, 125)


def failed_result(result, reason):
    result.update(type="result", subtype="error_during_execution", is_error=True, result=reason, errors=[reason])
    return (json.dumps(result) + "\n").encode()


def queued_captain():
    """The captain of the piece `shipyard handout` last started this soldier on, on this branch, or ""."""
    branch = git("symbolic-ref", "-q", "--short", "HEAD")
    captains, piece = {}, None
    try:
        with open(os.path.join(CFG["project"], "queue.jsonl"), errors="replace") as f:
            for line in f:
                try:
                    record = json.loads(line)
                    if record["event"] == "piece":
                        captains[str(record["id"])] = record["captain"]
                    elif record["event"] == "start" and (record["sailor"], record["branch"]) == (CFG["name"], branch):
                        piece = str(record["id"])
                except (ValueError, KeyError, TypeError, RecursionError):
                    pass
    except OSError:
        pass
    captain = captains.get(piece)
    return captain if isinstance(captain, str) and re.fullmatch(r"agent:j5:a2a:[\w.:-]+", captain) else ""


def pin_commander(text):
    """Once per worktree, from its first user message; an empty file means nobody."""
    if os.path.exists(os.path.join(STATE, "commander")):
        return
    block = SPAWN.match(text)
    found = block and re.search(r"^captain_participant_id: (\S+)$", block.group(1), re.M)
    write_file("commander", (found.group(1) if found else "") if block else queued_captain())


def came_up_idle(text):
    """A handed-out piece whose chat has no tools is listed by `shipyard next`; handout.py tells whether this is one."""
    env = dict(os.environ, WARCAMP_HOME=os.path.dirname(CFG["project"]))
    try:
        subprocess.run([sys.executable, "-I", os.path.join(CFG["dir"], "warcamp-handout.py"), "idle",
                        os.path.basename(CFG["project"]), CFG["name"], CFG["why"]],
                       input=text.encode("utf-8", "replace"), stdout=subprocess.DEVNULL, env=env, cwd="/", timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        print("warcamp-filter: cannot record the idle start: %s" % e, file=sys.stderr)


def user_line(message):
    """The message to pass on, or None when it must not reach claude."""
    body = message.get("message")
    content = body.get("content") if isinstance(body, dict) else None
    blocks = [b for b in content if isinstance(b, dict) and isinstance(b.get("text"), str)] \
        if isinstance(content, list) else []
    pin_commander(content if isinstance(content, str) else blocks[0]["text"] if blocks else "")
    if not SOLDIER_MODE:
        came_up_idle("\n".join([content] if isinstance(content, str) else [b["text"] for b in blocks]))
        return message
    # the worktree's path, not a longer one that starts with it
    path = re.compile(re.escape(CFG["wt"]) + r"(?![\w-]|\.\w)")
    if isinstance(content, str):
        body["content"] = path.sub(lambda _: CFG["copy"], content)
    for block in blocks:
        block["text"] = path.sub(lambda _: CFG["copy"], block["text"])
    with turn_lock:
        if turn is None:
            reason = sync("in")
            if not start_turn():
                reason = reason or "shipyard: cannot write the dispatch log, so the message was not passed on."
            elif reason is None:
                write_file("unlanded", "")
            if reason is not None:
                close(125, reason)
                send(failed_result({"duration_ms": 0, "duration_api_ms": 0, "num_turns": 0, "total_cost_usd": 0,
                                    "usage": {}, "modelUsage": {}, "permission_denials": [],
                                    "session_id": session, "uuid": str(uuid.uuid4())}, reason))
                return None
    return message


def close(rc, result=""):
    global turn
    if turn is not None:
        end_turn(turn, rc, result)
        turn = None


def control_request(request):
    kind = request.get("subtype")
    if kind == "initialize":
        kept = {k: request[k] for k in ("subtype", "promptSuggestions", "title") if k in request}
        with open(os.path.join(STATE, "system.md"), errors="replace") as f:
            text = f.read()
        theirs = None if CFG["lean"] else request.get("appendSystemPrompt")  # C13's own text
        kept["appendSystemPrompt"] = f"{theirs}\n\n{text}" if isinstance(theirs, str) and theirs else text
        hooks = request.get("hooks")
        if isinstance(hooks, dict):
            kept["hooks"] = {k: hooks[k] for k in ("Stop", "SubagentStart") if k in hooks}
        return kept
    if kind == "set_permission_mode":
        return {"subtype": kind, "mode": "dontAsk"}
    if kind == "apply_flag_settings":
        settings = request.get("settings")
        settings = settings if isinstance(settings, dict) else {}
        return {"subtype": kind, "settings": {k: settings[k] for k in ("effortLevel",) if k in settings}}
    if kind == "mcp_set_servers":
        servers = request.get("servers")
        server = servers.get("t3-code") if isinstance(servers, dict) else None
        ok = isinstance(server, dict) and server.get("type") == "http" and isinstance(server.get("url"), str) \
            and LOOPBACK.fullmatch(server["url"])
        return {"subtype": kind, "servers": {
            "t3-code": {k: server[k] for k in ("type", "url", "headers", "timeout") if k in server}} if ok else {}}
    if kind in CONTROLS:
        return request
    # claude answers a subtype it does not know with an error
    return {"subtype": f"warcamp_refused_{kind}"}


def filter_line(line):
    try:
        message = json.loads(line.decode("utf-8"))
        kind = message["type"]
        if kind not in LINES:
            return None
        if kind == "control_request":
            message["request"] = control_request(message["request"])
        elif kind == "user":
            message = user_line(message)
        return None if message is None else (json.dumps(message) + "\n").encode()
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
        return None


def pump_in(claude):
    try:
        for line in iter(sys.stdin.buffer.readline, b""):
            data = filter_line(line)
            if data is not None:
                claude.stdin.write(data)
                claude.stdin.flush()
        claude.stdin.close()
    except OSError:
        pass


def pump_out(claude):
    global session
    for line in iter(claude.stdout.readline, b""):
        try:
            message = json.loads(line)
            kind = message.get("type")
        except (ValueError, AttributeError, RecursionError):
            send(line)
            continue
        session = message.get("session_id") or session
        if SOLDIER_MODE and kind == "assistant":
            with turn_lock:
                if turn is None:
                    if start_turn():
                        write_file("unlanded", "")
                    else:
                        claude.terminate()  # work nobody recorded would pass the rank check
                keep_said(message)
        elif SOLDIER_MODE and kind == "result":
            with turn_lock:
                reason = sync("out")
                if reason is None:
                    remove("unlanded")
                errors = message.get("errors")
                result = message.get("result") or ("\n".join(map(str, errors)) if isinstance(errors, list) else "")
                close(0 if reason is None else 125, str(result))
            if reason is not None:
                line = failed_result(message, reason)
        send(line)


def die_with_filter():
    # the filter may be gone before the signal is set: then claude must not start
    if LIBC.prctl(PR_SET_PDEATHSIG, signal.SIGKILL) != 0 or os.getppid() != PID:
        os._exit(1)


def main():
    args = claude_args(sys.argv[2:])
    if SOLDIER_MODE:
        close_dead_turn()
    # claude dies with this process, and holds the worktree's lock (fd 9) itself: a new session never meets the old one
    claude = subprocess.Popen([CFG["claude"], *args], env=CFG["env"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              pass_fds=(9,) if SOLDIER_MODE else (), preexec_fn=die_with_filter)
    for number in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(number, lambda n, _: claude.send_signal(n))
    threading.Thread(target=pump_in, args=(claude,), daemon=True).start()
    pump_out(claude)
    code = claude.wait()
    turn_lock.acquire()  # let a running sync finish
    subprocess.run(["chmod", "-R", "u+rwX", CFG["tmp"]], stderr=subprocess.DEVNULL, cwd="/")
    shutil.rmtree(CFG["tmp"], ignore_errors=True)
    os._exit(code if code >= 0 else 128 - code)


main()
