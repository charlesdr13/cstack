#!/usr/bin/env python3
"""Does SQL, or a commit range, destroy or rewrite existing data? Run through destructive.sh.

Exit 0 none found, 1 found, 2 cannot tell. When in doubt it is 2, never 0.
On 1 and 2, stderr ends with `key: <12 hex>`: it names the exact content of the files at fault, for an approval.
"""
import hashlib
import os
import re
import subprocess
import sys

TOKEN = re.compile(r"""
    (?P<nl>\n) | (?P<space>[^\S\n]+) | (?P<line>--[^\r\n]*) | (?P<block>/\*)
  | (?P<uni>[uU]&['"]) | (?P<estr>[eE]'(?:[^'\\]|\\.|'')*') | (?P<str>'(?:[^']|'')*')
  | (?P<quoted>"(?:[^"]|"")*"|`[^`]*`)
  | (?P<tag>\$(?:[^\W\d]\w*)?\$)
  | (?P<word>[^\W\d][\w$]*) | (?P<num>\d[\w.]*) | (?P<punct>.)
""", re.X | re.S)


# functions that run SQL held in a string
RUNS_TEXT = ("SCHEDULE", "SCHEDULE_IN_DATABASE", "ALTER_JOB", "DBLINK", "DBLINK_EXEC", "QUERY_TO_XML")
# the words after which %I can only be a name; elsewhere quote_ident('drop') is the bare keyword
NAME_NEXT = re.compile(r"(?:\b(?:TABLE|ONLY|EXISTS|COLUMN|CONSTRAINT|SCHEMA|FUNCTION|PROCEDURE|ROUTINE|SEQUENCE|VIEW|TYPE"
                       r"|DOMAIN|ROLE|USER|GROUP|DATABASE|INDEX|CONCURRENTLY|POLICY|TRIGGER|PUBLICATION|SUBSCRIPTION"
                       r"|EXTENSION|SERVER|ON|FROM|TO|INTO|JOIN|REFERENCES|BY|SELECT)\s+|\.)$", re.I)


class Unsure(Exception):
    pass


def tokens(text, line=1):
    """[(kind, value, line)]: kind is w (word, upper-cased), q (quoted name), s (string body), p."""
    out, i, joins = [], 0, None  # joins: line of a string that the next one, on a later line, continues
    while i < len(text):
        m = TOKEN.match(text, i)
        kind, val, end = m.lastgroup, m.group(), m.end()
        if kind == "block":  # comments nest in Postgres
            if text.startswith("/*!", i):
                raise Unsure("executable comment")
            depth = 1
            while depth:
                n = re.compile(r"/\*|\*/").search(text, end)
                if not n:
                    raise Unsure("unclosed comment")
                depth += 1 if n.group() == "/*" else -1
                end = n.end()
        elif kind == "tag":
            close = text.find(val, end)
            if close < 0:
                raise Unsure("unclosed dollar quote")
            out.append(("s", text[end:close], line))
            end = close + len(val)
        elif kind == "uni":
            raise Unsure("unicode escapes")
        elif kind in ("str", "estr"):
            # with standard_conforming_strings off, and in MySQL, \' is a quote: the two would split the file differently
            if kind == "str" and re.search(r"(?<!\\)(?:\\\\)*\\'", val[1:]):
                raise Unsure("backslash before a quote")
            body = val[1 if kind == "str" else 2:-1].replace("''", "'")
            if joins is not None and joins < line:
                out[-1] = ("s", out[-1][1] + body, out[-1][2])
            else:
                out.append(("s", body, line))
        elif kind == "quoted":
            out.append(("q", val, line))
        elif kind == "word":
            out.append(("w", val.upper(), line))
        elif kind == "num":
            out.append(("p", val, line))
        elif kind == "punct":
            if val in "'\"`":
                raise Unsure("unclosed quote")
            if val == "\\":
                raise Unsure("psql command")
            out.append(("p", val, line))
        line += text.count("\n", i, end)
        if kind not in ("nl", "space", "line", "block"):
            joins = line if kind in ("str", "estr") else None
        i = end
    return out


def match(st, alter, i):
    """What the word at st[i] destroys, or None. alter: 'TABLE' or 'TYPE' inside that ALTER."""
    def v(j):  # a keyword or punctuation; a quoted name or a string is never one
        return st[j][1] if 0 <= j < len(st) and st[j][0] in "wp" else ""

    def name(j):
        return 0 <= j < len(st) and st[j][0] in "wq"

    def later(word):
        return any(k == "w" and x == word for k, x, _ in st[i + 1:])

    w, prev, nxt = v(i), v(i - 1), v(i + 1)
    before = {x for k, x, _ in st[:i] if k == "w"}
    # an event, a privilege, a policy or a row lock, not a statement; a cursor opened FOR it does run it
    clause = prev in ("ON", "OR", "BEFORE", "AFTER", "OF", ",", "GRANT", "REVOKE") or prev == "FOR" and (
        "POLICY" in before or w == "UPDATE" and not before & {"OPEN", "CURSOR"})
    if w == "DROP":
        # CASCADE takes along what depends on it, a column of a dropped type for one
        if not alter and nxt not in ("INDEX", "POLICY", "TRIGGER", "RULE") and later("CASCADE"):
            return "DROP %s CASCADE" % nxt
        if nxt == "EXTENSION":
            return "DROP EXTENSION"
        if nxt in ("TABLE", "SCHEMA", "DATABASE", "TYPE", "SEQUENCE", "OWNED", "COLUMN", "ATTRIBUTE"):
            return "DROP " + nxt
        if nxt in ("MATERIALIZED", "FOREIGN", "TEMPORARY", "TEMP") and v(i + 2) in ("VIEW", "TABLE"):
            return "DROP %s %s" % (nxt, v(i + 2))
        if alter == "TABLE":
            # ALTER [COLUMN] c DROP ... removes a default or a rule, not the column
            if v(i - 2) == "ALTER" or (v(i - 2) == "COLUMN" and v(i - 3) == "ALTER"):
                return None
            if nxt in ("CONSTRAINT", "PRIMARY", "FOREIGN", "CHECK", "UNIQUE"):
                return None
            if nxt in ("KEY", "INDEX") and name(i + 2) and v(i + 2) not in ("CASCADE", "RESTRICT"):
                return None
            return "DROP COLUMN"
    elif w == "TRUNCATE":
        if prev not in ("ON", "OR", "BEFORE", "AFTER", ",", "GRANT", "REVOKE") and nxt not in ("ON", "OR", ",", "("):
            return "TRUNCATE"
    elif w == "DELETE":
        if not clause and later("FROM"):
            return "DELETE"
    elif w == "UPDATE":
        if prev == "KEY" and v(i - 2) == "NO":
            return None
        if not clause and later("SET"):
            return "ON CONFLICT DO UPDATE" if prev == "DO" else "UPDATE"
    elif w == "MERGE" and nxt == "INTO":
        return "MERGE INTO"
    elif w == "REPLACE" and (nxt == "INTO" or prev == "OR" and v(i - 2) == "INSERT"):
        return "REPLACE INTO"
    elif w == "RENAME":
        if alter == "TABLE" and nxt != "CONSTRAINT" or nxt == "TABLE":
            return "RENAME"
    elif w == "TYPE" and alter:
        action = "ATTRIBUTE" if alter == "TYPE" else "COLUMN"
        if prev == "DATA" or v(i - 2) == "ALTER" or (v(i - 2) == action and v(i - 3) == "ALTER"):
            return "ALTER %s TYPE" % action
    elif w in ("MODIFY", "CHANGE") and alter == "TABLE" and (prev == "," or name(i - 1)) and name(i + 1):
        return "ALTER COLUMN TYPE"
    return None


def template(st, i):
    """The SQL that EXECUTE format('...', ...) at st[i] runs, with its names and values filled in, or None."""
    if i + 4 >= len(st) or st[i + 1][1] != "FORMAT" or st[i + 2][1] != "(" or st[i + 3][0] != "s" \
            or st[i + 4][1] not in (",", ")"):
        return None
    depth = 1
    for j in range(i + 4, len(st)):
        if st[j][0] == "p":
            depth += {"(": 1, ")": -1}.get(st[j][1], 0)
        if not depth:
            break
    if depth or (st[j + 1][1] if j + 1 < len(st) else "") not in ("", "INTO", "USING"):
        return None
    text = st[i + 3][1]
    # a value that is itself run as SQL
    if re.search(r"(?i)\b(?:DO|EXECUTE|AS)\s+%%(?:\d+\$)?L|\b(?:%s)\b" % "|".join(RUNS_TEXT), text):
        return None
    lists = not re.search(r"(?i)\b(?:ALTER|WITH)\b", text)  # there a keyword can follow a comma or a bracket

    def fill(m):
        if m.group(1) == "I":
            left = text[:m.start()]
            return '"x"' if NAME_NEXT.search(left) or lists and left.rstrip()[-1:] in ("(", ",") else m.group()
        return "'x'" if m.group(1) else "\0"

    # %L is always one quoted value; %s can be any SQL
    text = re.sub(r"%(?:\d+\$)?([IL])|%%", fill, text)
    return None if "%" in text else ("s", text.replace("\0", "%"), st[i + 3][2])


def created(st):
    """(name, language, strings) of each function the statement creates."""
    for i, (kind, w, _) in enumerate(st):
        if kind == "w" and w in ("FUNCTION", "PROCEDURE") and "CREATE" in (st[i - 1][1], st[max(i - 3, 0)][1]):
            rest = st[i + 1:]
            name = next((a[1] for a, b in zip(rest, rest[1:]) if b[1] == "("), "")
            lang = next((b[1] for a, b in zip(rest, rest[1:]) if a[:2] == ("w", "LANGUAGE")), "")
            yield name.strip('"').upper(), lang.strip('"').upper(), [(x, ln) for k, x, ln in rest if k == "s"]


def harmful(text, line, wipes):
    try:
        return any(scan(text, line, True, wipes))
    except Unsure:
        return True


def scan(text, line=1, in_do=False, wipes=None):
    """[(line, what)] for one SQL text, one entry per statement; the second value is why it is unsure.
    wipes: names of the functions whose body destroys data, or may; those this text creates are added."""
    found, unsure, st = [], [], []
    wipes = {"LO_UNLINK"} if wipes is None else wipes

    def name(j):
        return st[j][1].strip('"').upper()

    def statement():
        alter, hit = "", None
        for fn, lang, bodies in created(st):
            if lang not in ("", "SQL", "PLPGSQL") or any(harmful(b, ln, wipes) for b, ln in bodies):
                wipes.add(fn)
        for j in range(len(st) - 1):
            if st[0][1] in ("GRANT", "REVOKE", "DROP", "COMMENT"):
                break
            if st[j + 1][1] != "(" or st[j][0] not in "wq":
                continue
            if name(j) in RUNS_TEXT and any(harmful(x, ln, wipes) for k, x, ln in st if k == "s"):
                unsure.append("%s of SQL that may destroy data" % st[j][1])
            if name(j) in wipes:
                k = j
                while k > 1 and st[k - 1][1] == ".":
                    k -= 2
                if st[k - 1][1] not in ("FUNCTION", "PROCEDURE", "ROUTINE"):  # named there, not run
                    unsure.append("calls %s, whose body may destroy data" % st[j][1])
        for i, (kind, w, ln) in enumerate(st):
            if kind != "w":
                continue
            nxt = st[i + 1] if i + 1 < len(st) else ("p", "", ln)
            if w == "ALTER" and nxt[1] in ("TABLE", "TYPE"):
                alter = nxt[1]
            elif w == "ALTER" and nxt[1] == "FOREIGN":
                alter = "TABLE"
            body = None
            if w == "DO":
                if nxt[0] == "w" and nxt[1] == "LANGUAGE":
                    rest = st[i + 2:i + 4]
                    if len(rest) < 2 or rest[0][1].strip("'").upper() != "PLPGSQL" or rest[1][0] != "s":
                        unsure.append("DO block that is not plpgsql")
                    else:
                        body = rest[1]
                elif nxt[0] == "s":
                    body = nxt
                    tail = st[i + 2:i + 4]
                    if tail and (len(tail) < 2 or tail[1][1].strip("'").upper() != "PLPGSQL"):
                        unsure.append("DO block that is not plpgsql")
                elif nxt[1] not in ("UPDATE", "NOTHING", "ALSO", "INSTEAD", "SELECT", "INSERT", "DELETE", "NOTIFY", "("):
                    unsure.append("DO without a body it can read")
            elif w == "EXECUTE" and in_do and not (
                    nxt[1] in ("FUNCTION", "PROCEDURE") and any(x == "TRIGGER" for _, x, _ in st[:i])
                    or nxt[1] == "ON" and any(x in ("GRANT", "REVOKE") for _, x, _ in st[:i])):
                after = st[i + 2][1] if i + 2 < len(st) else ""
                if nxt[0] == "s" and after in ("", "INTO", "USING"):
                    body = nxt
                else:
                    body = template(st, i)
                if not body:
                    unsure.append("EXECUTE of built SQL")
            if body:
                f, u = scan(body[1], body[2], True, wipes)
                found.extend(f)
                unsure.extend(u)
            hit = hit or (match(st, alter, i) and (ln, match(st, alter, i)))
        if hit:
            found.append(hit)

    for tok in tokens(text, line):
        if tok[:2] == ("p", ";"):
            statement()
            st.clear()
        else:
            st.append(tok)
    statement()
    return found, unsure


def decode(data):
    if b"\0" in data:
        raise Unsure("not a text file")
    return data.decode("utf-8", "surrogateescape").lstrip("\ufeff")


def learn(files, wipes):
    """Add every function in these files that destroys data, also through another one, in any order."""
    size = -1
    while size != len(wipes):
        size = len(wipes)
        for data in files:
            try:
                scan(decode(data), wipes=wipes)
            except Unsure:
                pass


def git(repo, *args):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    return subprocess.run(["git", "--no-replace-objects", "-c", "core.hooksPath=/dev/null", "-C", repo, *args],
                          env=env, check=True, capture_output=True).stdout


def main(argv):
    found, doubts, blame, wipes = [], [], [], {"LO_UNLINK"}
    sql = []  # (label, content)

    def doubt(label, why, data):
        doubts.append("%s: %s" % (label, why))
        blame.append(data)

    if len(argv) >= 2 and argv[0] == "sql":
        for path in argv[1:]:
            try:
                with open(path, "rb") as fh:
                    sql.append((path, fh.read()))
            except OSError:
                doubt(path, "cannot read", None)
        learn([data for _, data in sql], wipes)
    elif len(argv) == 4 and argv[0] == "diff":
        repo, base, head = argv[1:]
        rev = [git(repo, "rev-parse", "--verify", "--end-of-options", c + "^{commit}").decode().strip()
               for c in (base, head)]
        mb = git(repo, "merge-base", *rev).decode().strip()
        raw = git(repo, "diff-tree", "-r", "-z", "--no-renames", "--no-ext-diff", mb, rev[1]).split(b"\0")
        for meta, rawpath in zip(raw[0::2], raw[1::2]):
            _, mode, _, sha, status = meta.decode().split()
            if status == "D":
                continue
            path = rawpath.decode("utf-8", "replace")
            shown = "".join(c if c.isprintable() else "?" for c in path)
            low = path.lower()
            name = low.rsplit("/", 1)[-1]
            env = (name.endswith(".env") or name.startswith(".env.")) \
                and name not in (".env.example", ".env.sample", ".env.template")
            code = re.search(r"(^|/)(migrat(e|ions?)|alembic)/.*\.(py|rb|php|go|rs|exs?|java|kt|cs|sh|[cm]?[jt]s)$"
                             r"|(^|/)versions/[^/]*\.py$", low)
            script = name.endswith((".sql", ".psql", ".pgsql", ".ddl"))
            if not (env or code or script):
                continue
            data = git(repo, "cat-file", "blob", sha) if mode != "160000" else None
            if env:
                found.append(shown + ":1: real .env file")
                blame.append(data)
            if code:
                doubt(shown, "a migration written in code", data)
            if script and mode not in ("100644", "100755"):
                doubt(shown, "not a regular file", data)
            elif script:
                sql.append((shown, data))
        if sql:  # a change may call a function an older file created
            tree = [e.split(b"\t", 1) for e in git(repo, "ls-tree", "-r", "-z", rev[1]).split(b"\0") if e]
            learn([git(repo, "cat-file", "blob", meta.split()[2].decode()) for meta, path in tree
                   if path.lower().endswith(b".sql") and meta.split()[1] == b"blob"], wipes)
    else:
        print("usage: destructive.sh sql <file>... | diff <repo> <base> <head>", file=sys.stderr)
        return 2
    for label, data in sql:
        try:
            hits, unsure = scan(decode(data), wipes=wipes)
        except Unsure as e:
            hits, unsure = [], [str(e)]
        found.extend("%s:%d: %s" % (label, ln, what) for ln, what in hits)
        if hits:
            blame.append(data)
        if unsure:
            doubt(label, unsure[0], data)
    for line in found:
        print(line, flush=True)  # before the key, also when both streams go to one place
    for why in doubts:
        print("cannot tell: " + why, file=sys.stderr)
    if blame and None not in blame:
        each = sorted({hashlib.sha256(data).hexdigest() for data in blame})
        print("key: " + hashlib.sha256("".join(each).encode()).hexdigest()[:12], file=sys.stderr)
    return 1 if found else 2 if doubts else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # python's own crash code is 1, which would read as "found"
        print("cannot tell: %s" % type(e).__name__, file=sys.stderr)
        sys.exit(2)
