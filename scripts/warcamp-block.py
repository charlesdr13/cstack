#!/usr/bin/env python3
"""warcamp-block.py                          PreToolUse hook (hooks/captain-block.sh): payload on stdin
   warcamp-block.py block <project> on|off   (run as `shipyard block ...`)
   warcamp-block.py --replay                 judge JSON lines {tool, input, cwd, background} from stdin
   warcamp-block.py --records                exit 0 when C13's chat records can be read

A captain plans, splits, decides and remembers. This stops the habit of doing the rest; it is no security wall.
"""
import json
import os
import re
import sys

SCRIPTS = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.abspath(os.environ.get("WARCAMP_HOME") or os.path.expanduser("~/.warcamp"))
DB = os.environ.get("WARCAMP_C13_DB") or os.path.expanduser("~/.j5code/userdata/statev2.sqlite")

CHECKER = "give it to the Agent tool with cstack:claude-checker"
WAYS = {
    "wait": "run it in the background (run_in_background)",
    "run": CHECKER, "live": CHECKER, "read": CHECKER,
    "write": "use `shipyard queue`, or the Write tool for a plan or a /tmp file",
    "crew": "use `shipyard push` or ship.sh; the block and the vice admiral are Charles's to switch",
    "agent": "a question goes to cstack:claude-checker (or claude-explorer, claude-reviewer) without `model`; what makes "
             "or improves something goes to `shipyard queue`",
}
REFUSED = dict.fromkeys("cargo bun bunx npm npx pnpm yarn node deno tsc vitest pytest go make python python3 perl ruby "
                        "green.sh selftest.sh".split(), "run")
REFUSED.update(dict.fromkeys("ssh scp rsync curl wget psql kubectl flux docker wrangler railway systemctl tmux "
                             "agent-browser".split(), "live"))
# reading program -> its short flags that take a value
READERS = {"cat": "", "head": "nc", "tail": "nc", "sed": "efl", "awk": "Fvf", "less": "", "grep": "efmABCdD",
           "rg": "efgtTmABCMj", "find": "", "diff": "UCxIX", "jq": "fL", "wc": "", "xxd": "lscgo"}
# reading program (and gh) -> its long flags whose value may be a separate word, which is then no path
LONG = {prog: dict.fromkeys(flags.split(), 1) for prog, flags in {
    "head": "--lines --bytes",
    "tail": "--lines --bytes --pid --sleep-interval --max-unchanged-stats",
    "grep": "--regexp --file --after-context --before-context --context --max-count --include --exclude --exclude-dir "
            "--exclude-from --label --binary-files --devices --directories --group-separator",
    "rg": "--regexp --file --after-context --before-context --context --max-count --glob --iglob --type --type-not "
          "--type-add --type-clear --max-depth --maxdepth --max-columns --max-filesize --threads --replace --sort "
          "--sortr --color --colors --encoding --engine --context-separator --field-context-separator "
          "--field-match-separator --path-separator --pre --pre-glob --ignore-file --dfa-size-limit --regex-size-limit",
    "jq": "--indent --from-file",
    "diff": "--label --exclude --exclude-from --starting-file --ignore-matching-lines --show-function-line --width "
            "--tabsize --horizon-lines",
    "sed": "--expression --file --line-length",
    "awk": "--file --assign --field-separator",
    "gh": "--repo",
}.items()}
LONG["jq"].update(dict.fromkeys("--arg --argjson --slurpfile --rawfile --argfile".split(), 2))
COMMANDS = {"shipyard", "warcamp"}  # its names on PATH; warcamp is the old one
GATE = COMMANDS | {"warcamp.sh"}
QUIET = GATE | {"tlog", "j5", "wiki", "gh"}  # their arguments are text, never looked into
CSTACK = {n for n in os.listdir(SCRIPTS) if n.endswith(".sh")} - {"green.sh", "selftest.sh"} | {"codex-run"} | COMMANDS  # its PATH links
AGENTS = {p + a for p in ("", "cstack:") for a in ("claude-checker", "claude-reviewer", "claude-explorer")}
IMAGES = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg")
MEMORY = re.compile(re.escape(os.path.expanduser("~/.claude/projects/")) + r"[^/]+/memory(/|$)")
# programs that run the program after them -> their flags that take a value
WRAPPERS = {"env": ("-u", "-C"), "timeout": ("-k", "-s"), "nice": ("-n",), "time": (), "nohup": (), "command": (),
            "sudo": ("-u", "-g"), "setsid": (), "sccache": (), "heavy-line": (), "systemd-run": ("-p", "-u", "-E"),
            "xargs": ("-n", "-P", "-I", "-L", "-d", "-s", "-a")}
LEAD = {"{", "}", "!", "if", "then", "elif", "else", "do", "while", "until", "done", "fi", "esac"}
ASSIGN = re.compile(r"([A-Za-z_]\w*)\+?=(.*)", re.S)
LIMIT = 10000  # a longer value is taken as unknown, so no command can keep the judge busy
REDIRECT = re.compile(r"&>>|&>|<<<|<<-|<<|>>|>&|<&|>\||<>|>|<")


# ---- the shell ------------------------------------------------------------------------------------
# shlex drops the quotes, so a quoted ">" or '$(x)' would look like the real thing: scanned by hand.

def scan(s, i=0, closer=False):
    """-> (items, end). An item is "(", ")" or a command {words, redirs, subs, piped}."""
    items, heredocs = [], []
    cmd = {"words": [], "redirs": [], "subs": [], "piped": False}
    word = op = None
    depth = 0

    def flush():
        nonlocal word, op
        if word is None:
            return
        if op:
            cmd["redirs"].append((op, word))
            if op in ("<<", "<<-"):
                heredocs.append((word, op == "<<-"))
        else:
            cmd["words"].append(word)
        word = op = None

    def end(piped=False):
        nonlocal cmd
        flush()
        if cmd["words"] or cmd["redirs"] or cmd["subs"]:
            items.append(cmd)
        cmd = {"words": [], "redirs": [], "subs": [], "piped": piped}

    def sub(at):
        found, after = scan(s, at, True)
        cmd["subs"].append(found)
        return after

    def backtick(at):
        close = s.index("`", at + 1)
        cmd["subs"].append(scan(s[at + 1:close])[0])
        return close + 1

    def arithmetic(at):
        """at: after "((". Judges the substitutions in it and -> the index past "))", or None when it is no
        arithmetic but "$(" and a subshell."""
        depth = 0
        for m in re.compile(r"[()]").finditer(s, at):
            depth += 1 if m[0] == "(" else -1
            if depth < 0:
                break
        if depth >= 0 or s[m.start():m.start() + 2] != "))":
            return None
        k = at
        while k < m.start():
            if s.startswith("$(", k):
                k = s.startswith("$((", k) and arithmetic(k + 3) or sub(k + 2)
            elif s[k] == "`":
                k = backtick(k)
            else:
                k += 1
        return m.start() + 2

    while i < len(s):
        c = s[i]
        if c in " \t":
            flush()
            i += 1
        elif c == "\\":
            if s[i + 1:i + 2] != "\n":
                word = (word or "") + s[i + 1:i + 2]
            i += 2
        elif c == "'":
            close = s.index("'", i + 1)
            word = (word or "") + s[i + 1:close]
            i = close + 1
        elif s.startswith("$'", i):
            found = re.compile(r"(?:\\.|[^'\\])*'", re.S).match(s, i + 2)
            if not found:
                raise ValueError("unclosed quote")
            word = (word or "") + found.group()[:-1]
            i = found.end()
        elif c == '"':
            word = word or ""
            i += 1
            while s[i:i + 1] != '"':
                if i >= len(s):
                    raise ValueError("unclosed quote")
                if s[i] == "\\" and s[i + 1:i + 2] in ('"', "\\", "$", "`", "\n"):
                    word += s[i + 1].strip("\n")
                    i += 2
                elif s.startswith("$((", i) and (after := arithmetic(i + 3)):
                    i, word = after, word + "0"
                elif s.startswith("$(", i):
                    i, word = sub(i + 2), word + "$()"
                elif s[i] == "`":
                    i, word = backtick(i), word + "$()"
                else:
                    word += s[i]
                    i += 1
            i += 1
        elif (s.startswith("$((", i) and (after := arithmetic(i + 3))
              or word is None and s.startswith("((", i) and (after := arithmetic(i + 2))):
            i, word = after, (word or "") + "0"
        elif s.startswith("$(", i):
            i, word = sub(i + 2), (word or "") + "$()"
        elif c == "`":
            i, word = backtick(i), (word or "") + "$()"
        elif c == "#" and word is None:
            i = s.find("\n", i) % (len(s) + 1)
        elif c == "\n":
            end()
            i += 1
            for delimiter, tabs in heredocs:  # the body is text for the program that receives it
                while i < len(s):
                    stop = s.find("\n", i) % (len(s) + 1)
                    line, i = s[i:stop], stop + 1
                    if (line.lstrip("\t") if tabs else line) == delimiter:
                        break
            heredocs.clear()
        elif c in "<>" and s[i + 1:i + 2] == "(":
            i, word = sub(i + 2), "$()"
        elif c in "<>" or s.startswith("&>", i):
            if word is not None and word.isdigit():
                word = None  # the descriptor of 2>
            flush()
            op = REDIRECT.match(s, i).group()
            i += len(op)
        elif c in ";&|":
            two = s[i:i + 2]
            end(c == "|" and two != "||")
            i += 2 if two in ("&&", "||", "|&", ";;") else 1
        elif c == "(" and word is not None and word.endswith("="):
            i = scan(s, i + 1, True)[1]  # an array
        elif c == "(":
            end(cmd["piped"])
            items.append("(")
            depth += 1
            i += 1
        elif c == ")":
            end()
            if closer and not depth:
                return items, i + 1
            items.append(")")
            depth -= 1
            i += 1
        else:
            word = (word or "") + c
            i += 1
    if closer:
        raise ValueError("unclosed (")
    end()
    return items, i


# ---- paths ------------------------------------------------------------------------------------------

def resolve(path, cwd):
    """The real path, or None when it cannot be told (an unknown variable, an unknown folder)."""
    if path.startswith("~"):
        path = os.path.expanduser(path)
    if not path or len(path) > LIMIT or path.startswith("$") or (cwd is None and not os.path.isabs(path)):
        return None
    path = os.path.normpath(os.path.join(cwd or "/", path))
    return path if MEMORY.match(path) else os.path.realpath(path)  # a memory folder may be a link


def checkout(path):
    if MEMORY.match(path):  # not part of a repo, even as a link into one
        return None
    while True:
        if os.path.exists(os.path.join(path, ".git")):
            return path
        if path == os.path.dirname(path):
            return None
        path = os.path.dirname(path)


def own(path, root):
    rel = os.path.relpath(path, root)
    return ((rel + "/").startswith(("docs/specs/", ".charles/")) or path.lower().endswith(IMAGES)
            or os.path.basename(rel) in ("CLAUDE.md", "AGENTS.md", "README.md"))


def readable(path):
    root = path and checkout(path)
    return not root or own(path, root)


def writable(path):
    if path is None or path.startswith("/dev/"):
        return True
    root = checkout(path)
    # scratch folders (/tmp, /data/tmp) and the chat's own memory, where handoffs go
    return own(path, root) if root else "tmp" in path.split("/") or bool(MEMORY.match(path))


# ---- judging ------------------------------------------------------------------------------------------

def positional(args, short, prog=""):
    found, skip = [], 0
    for n, a in enumerate(args):
        if skip:
            skip -= 1
        elif a == "--":
            return found + args[n + 1:]
        elif a.startswith("--"):
            if a in ("--args", "--jsonargs"):
                break
            skip = LONG.get(prog, {}).get(a, 0)
        elif len(a) > 1 and a.startswith("-"):
            at = next((k for k in range(1, len(a)) if a[k] in short), None)
            skip = int(at == len(a) - 1)
        else:
            found.append(a)
    return found


def has(args, letters, *long):
    """A short flag among these letters, or one of the long ones."""
    return any(a.split("=")[0] in long or re.match(r"-[A-Za-z]*[%s]" % letters, a) for a in args)


def reads(prog, args, redirs, piped):
    """The paths a reading program looks at."""
    paths = positional(args, READERS[prog], prog)
    if prog == "find":
        paths = []
        for a in args:
            if a.startswith(("-", "(", "!")) and a not in ("-H", "-L", "-P"):
                break
            if not a.startswith("-"):
                paths.append(a)
    elif prog in ("sed", "awk", "jq", "grep", "rg"):
        if not has(args, "f" if prog == "jq" else "ef", "--regexp", "--file", "--from-file", "--files", "--expression"):
            paths = paths[1:]  # the program or pattern
    paths = [p for p in paths if not re.fullmatch(r"-|\+?\d+|[A-Za-z_]\w*=.*", p)]  # "-" is stdin
    stdin = [t for op, t in redirs if op == "<"]
    if not paths and not stdin and (prog == "find" or not piped and not any(op.startswith("<<") for op, _ in redirs)
                                    and (prog == "rg" or prog == "grep" and has(args, "rR", "--recursive"))):
        paths = ["."]
    return paths + stdin


def writes(prog, args):
    """The paths a file-changing program writes."""
    if prog in ("tee", "rm", "mkdir", "touch"):
        return positional(args, {"mkdir": "m", "touch": "dtr"}.get(prog, ""))
    if prog == "mv":
        return positional(args, "t") + [args[n + 1] for n, a in enumerate(args[:-1]) if a == "-t"]
    if prog in ("cp", "ln"):
        paths = positional(args, "t")
        into = [args[n + 1] for n, a in enumerate(args[:-1]) if a == "-t"]
        if prog == "ln" and len(paths) == 1:
            return [os.path.basename(paths[0])]
        return into or paths[1:][-1:]
    if prog == "patch" and "--dry-run" not in args:
        return positional(args, "pidoFBDrz")[:1] or [next((args[n + 1] for n, a in enumerate(args[:-1]) if a == "-d"), ".")]
    if prog == "sed" and has(args, "i", "--in-place"):
        paths = positional(args, "efl", prog)
        return paths if has(args, "ef", "--expression", "--file") else paths[1:]
    return []


def git(args, cwd):
    """-> (rule, or None when fine)."""
    i = 0
    while i < len(args) and args[i].startswith("-"):
        if args[i] == "-C" and i + 1 < len(args):
            cwd = resolve(args[i + 1], cwd)
        i += 2 if args[i] in ("-C", "-c", "--git-dir", "--work-tree") else 1
    sub, rest = (args[i], args[i + 1:]) if i < len(args) else ("", [])
    if sub == "push":
        return "crew"
    if sub in ("grep", "blame"):
        return "read"
    if sub == "log" and any(a in ("-p", "-u", "--patch") or re.match(r"-U\d", a) for a in rest):
        return "read"
    blob = sub == "show" and any(":" in a and not a.startswith("-") for a in rest)  # rev:file prints the file
    if sub == "show" and not blob and {"-s", "--no-patch"} & set(rest):
        return None
    if sub in ("diff", "show") and (blob or not any(a.startswith(
            ("--stat", "--shortstat", "--numstat", "--name-only", "--name-status", "--quiet")) for a in rest)):
        return "read"
    if sub == "apply" and not {"--check", "--stat", "--numstat", "--summary"} & set(rest) and not writable(cwd):
        return "write"
    return None


class Judge:
    def __init__(self, cwd, background, only_block=False):
        self.cwd = cwd if cwd and os.path.isabs(cwd) else None
        self.background, self.only_block = background, only_block
        self.vars = {"HOME": os.path.expanduser("~"), "PWD": self.cwd or "$PWD"}
        self.reason = None
        self.scripts = 0

    def refuse(self, rule, part):
        if not self.reason and (not self.only_block or part.startswith(tuple(GATE))):
            part = " ".join(part.split())
            part = part if len(part) <= 80 else part[:40] + "..." + part[-37:]  # keep the verb and the target
            self.reason = "captain block: `%s` refused: %s" % (part, WAYS[rule])

    def removes(self, args):
        """`shipyard sweep`, also inside `idle pass`, deletes folders: refused only while the block is on."""
        if not self.only_block and (args[:1] == ["sweep"] and "--dry-run" not in args or args[:2] == ["idle", "pass"]):
            self.refuse("crew", "shipyard " + " ".join(args))

    def text(self, script):
        self.scripts += 1
        if self.scripts > 50:  # scripts in variables can call each other for ever
            return
        try:
            self.run(scan(script)[0])
        except (ValueError, IndexError, RecursionError):
            pass  # what cannot be parsed passes

    def run(self, items):
        saved = []
        for item in items:
            if item == "(":
                saved.append((self.cwd, dict(self.vars)))
            elif item == ")":
                if saved:
                    self.cwd, self.vars = saved.pop()
            else:
                self.command(**item)

    def expand(self, word):
        full = re.sub(r"\$\{(\w+)\}|\$(\w+)", lambda m: self.vars.get(m[1] or m[2], m[0]), word)
        return word if len(full) > LIMIT else full  # too long: unknown

    def subshells(self, subs):
        for items in subs:
            kept = self.cwd, dict(self.vars)
            self.run(items)
            self.cwd, self.vars = kept

    def store(self, name, value):
        value = self.expand(value)
        if len(value) > LIMIT or re.search(r"\$\{?%s\b" % re.escape(name), value):
            self.vars.pop(name, None)  # holds itself, or grows without end: unknown
        else:
            self.vars[name] = value

    def assign(self, word):
        found = ASSIGN.match(word)
        if found:
            self.store(found[1], found[2])
        return found

    def command(self, words, redirs, subs, piped):
        words = list(words)
        while words and words[0] in LEAD:
            del words[0]
        if words and words[0] in ("for", "case", "select", "function"):
            if words[2:3] == ["in"] and words[3:]:
                self.store(words[1], words[3])  # the first round stands for all
            return self.subshells(subs)
        if words and words[0] in ("export", "local", "declare", "readonly"):
            del words[0]
        while words and self.assign(words[0]):
            del words[0]
        # wrappers: the program is what they run
        spliced = 0  # variables can name each other in a circle
        while words:
            first = self.expand(words[0])
            if words[0].startswith("$") and " " in first and "$()" not in first and spliced < 10 and len(first) <= LIMIT:
                spliced += 1
                words[:1] = first.split()  # B="timeout 9 bun"; $B test
            name = os.path.basename(self.expand(words[0]))
            if name not in WRAPPERS:
                break
            if name == "command" and words[1:2] and words[1] in ("-v", "-V"):
                words = []
                break
            del words[0]
            appends = name == "xargs"  # xargs adds the paths itself, unless told where they go
            while words and (words[0].startswith("-") or name == "env" and self.assign(words[0])):
                takes = words[0] in WRAPPERS[name]
                if name == "xargs" and (words[0].startswith(("-i", "--replace")) or re.match(r"-[0rtpx]*I", words[0])):
                    appends, takes = False, takes or bool(re.fullmatch(r"-[0rtpx]*I", words[0]))
                del words[:2 if takes else 1]
            if name == "timeout":
                del words[:1]  # the duration
            if appends:
                words.append(".")  # its paths come from the pipe: taken as the current folder
        prog, args, path = "", [], None
        if words:
            path = self.expand(words[0])
            prog, args = os.path.basename(path), [self.expand(a) for a in words[1:]]
        shown = " ".join([prog] + args)
        script = None
        if prog in ("bash", "sh", "zsh"):
            flags = 0
            while flags < len(args) and args[flags].startswith(("-", "+")):
                flags += 2 if re.fullmatch(r"[-+][A-Za-z]*[oO]|--rcfile|--init-file", args[flags]) else 1
            if has(args[:flags], "c") and flags < len(args):
                self.text(args[flags])
            elif flags < len(args):
                script = os.path.basename(args[flags])
                if script in GATE:
                    self.removes(args[flags + 1:])
                if script not in CSTACK:
                    self.refuse("run", shown)
                elif script in GATE and args[flags + 1:flags + 2] in (["block"], ["vice"]):
                    self.refuse("crew", "shipyard " + " ".join(args[flags + 1:]))
            elif has(args, "s") or any(op.startswith("<") for op, _ in redirs):
                self.refuse("run", shown + " (a script on stdin)")
        if prog not in QUIET and prog not in CSTACK and script not in CSTACK:
            self.subshells(subs)

        gh = positional(args, "R", "gh") if prog == "gh" else []
        if not self.background and (prog == "sleep" or any(a.split("=")[0] == "--watch" for a in args)
                                    or gh[:2] == ["run", "watch"]):
            self.refuse("wait", shown)
        elif "/" in (path or "") and prog not in CSTACK and not readable(resolve(path, self.cwd)):
            self.refuse("run", shown)  # a project's own script, run by its path
        if prog in REFUSED:
            self.refuse(REFUSED[prog], shown)
        if prog == "lg" and args[:1] == ["run"]:
            self.refuse("live", shown)
        if prog in GATE and args[:1] in (["block"], ["vice"]):
            self.refuse("crew", "shipyard " + " ".join(args))
        if prog in GATE:
            self.removes(args)
        if gh[:2] in (["pr", "merge"], ["pr", "create"]):
            self.refuse("crew", shown)
        if gh[:2] == ["pr", "diff"]:
            self.refuse("read", shown)
        if prog == "git":
            rule = git(args, self.cwd)
            if rule:
                self.refuse(rule, shown)
        written = writes(prog, args)
        if any(not writable(resolve(p, self.cwd)) for p in written):
            self.refuse("write", shown)
        elif prog in READERS and not written and any(not readable(resolve(p, self.cwd))
                                                     for p in reads(prog, args, redirs, piped)):
            self.refuse("read", shown)
        for op, target in redirs:
            to_file = op in (">", ">>", ">|", "<>", "&>", "&>>") or op == ">&" and not re.fullmatch(r"\d+|-", target)
            if to_file and words[:1] != ["[["] and not writable(resolve(self.expand(target), self.cwd)):
                self.refuse("write", "%s %s" % (op, self.expand(target)))
        if prog == "cd":
            to = positional(args, "")
            self.cwd = resolve(to[0] if to else "~", self.cwd) if to[:1] != ["-"] else None
            self.vars["PWD"] = self.cwd or "$PWD"


def judge(tool, given, cwd, background, only_block=False):
    """-> the one-line reason to refuse, or None."""
    if not isinstance(given, dict):
        given = {"command": given}
    value = lambda key: given[key] if isinstance(given.get(key), str) else ""
    j = Judge(cwd, background or tool == "Monitor" or given.get("run_in_background") is True, only_block)
    if tool in ("Bash", "Monitor"):
        j.text(value("command"))
    elif only_block:
        pass
    elif tool in ("Read", "Grep", "Glob"):
        path = value("file_path") or value("path") or ("." if tool != "Read" else "")
        if tool == "Glob":  # judged by the part of the pattern before its first wildcard
            path = os.path.join(value("path"), re.split(r"[*?\[{]", value("pattern"))[0]) or "."
        images = tool == "Glob" and value("pattern").lower().endswith(IMAGES)
        if not images and not readable(resolve(path, j.cwd)):
            j.refuse("read", "%s %s" % (tool, path))
    elif tool in ("Edit", "Write", "NotebookEdit"):
        path = value("file_path") or value("notebook_path")
        if not writable(resolve(path, j.cwd)):
            j.refuse("write", "%s %s" % (tool, path))
    elif tool in ("Agent", "Task") and (value("subagent_type") not in AGENTS or given.get("model")):
        j.refuse("agent", " ".join(filter(None, (tool, value("subagent_type"), value("model")))))
    return j.reason


# ---- who is asking ---------------------------------------------------------------------------------

def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return ""


def chat(thread):
    """-> (persona, project folder) of a C13 chat, from its records, read only."""
    import sqlite3
    uri = "file:%s?mode=ro" % DB.replace("%", "%25").replace("?", "%3f").replace("#", "%23")
    db = sqlite3.connect(uri, uri=True, timeout=0.2)
    try:
        row = db.execute("select t.payload_json, p.workspace_root from orchestration_v2_projection_threads t "
                         "left join projection_projects p on p.project_id = t.project_id where t.thread_id = ?",
                         (thread,)).fetchone()
    finally:
        db.close()
    if not row:
        return None, None
    return (json.loads(row[0]).get("agentPersonaAssignment") or {}).get("personaId"), row[1]


def switched_on(root, switch="captain-block"):
    """The project folder of this checkout when that switch is on there, else None."""
    for name in os.listdir(HOME) if root and os.path.isdir(HOME) else []:
        path = read(os.path.join(HOME, name, "path"))
        if path and os.path.realpath(path) == os.path.realpath(root):
            folder = os.path.join(HOME, name)
            return folder if read(os.path.join(folder, switch)) == "on" else None
    return None


def hook():
    call = json.load(sys.stdin)
    thread = os.environ.get("T3CODE_THREAD_ID")
    if not thread or call.get("agent_id"):
        return
    persona, root = chat(thread)
    if persona != "commander":
        return
    # off, a captain is still refused the switch itself
    reason = judge(call.get("tool_name"), call.get("tool_input") or {}, call.get("cwd"), False,
                   only_block=not switched_on(root))
    if reason:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                                 "permissionDecisionReason": reason}}))


def switch(project, state, name="captain-block"):
    import importlib.util
    sys.dont_write_bytecode = True  # no __pycache__ in the plugin folder
    spec = importlib.util.spec_from_file_location("roster", os.path.join(SCRIPTS, "warcamp-roster.py"))
    roster = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(roster)
    folder = os.path.join(HOME, project)
    if project.startswith(".") or "/" in project or not read(os.path.join(folder, "path")):
        print("shipyard: unknown project %s" % project, file=sys.stderr)
        return 2
    roster.replace(os.path.join(folder, name), (state + "\n").encode(), 0o644)
    print("%s: %s %s" % (project, name.replace("-", " "), state))
    return 0


def main(argv):
    if not argv:
        try:
            hook()
        except Exception:  # a hook that cannot tell must not stop the chat; doctor.sh says when it cannot
            pass
        return 0
    if argv == ["--records"]:
        try:
            chat("")
            return 0
        except Exception as e:
            print("%s: %s" % (DB, e))
            return 1
    if argv == ["--replay"]:
        for line in sys.stdin:
            call = json.loads(line)
            reason = judge(call.get("tool"), call.get("input"), call.get("cwd"), call.get("background") is True)
            print("refuse\t" + reason if reason else "pass")
        return 0
    if len(argv) == 3 and argv[0] == "block" and argv[2] in ("on", "off"):
        return switch(argv[1], argv[2])
    print("usage: shipyard block <project> on|off", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
