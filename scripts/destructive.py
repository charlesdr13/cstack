#!/usr/bin/env python3
"""Does SQL, or a commit range, destroy or rewrite existing data? Run through destructive.sh.

Exit 0 none found, 1 found, 2 cannot tell. When in doubt it is 2, never 0.
"""
import os
import re
import subprocess
import sys

TOKEN = re.compile(r"""
    (?P<nl>\n) | (?P<space>[^\S\n]+) | (?P<line>--[^\r\n]*) | (?P<block>/\*)
  | (?P<estr>[eE]'(?:[^'\\]|\\.|'')*') | (?P<str>'(?:[^']|'')*')
  | (?P<quoted>"(?:[^"]|"")*"|`[^`]*`)
  | (?P<tag>\$(?:[^\W\d]\w*)?\$)
  | (?P<word>[^\W\d][\w$]*) | (?P<num>\d[\w.]*) | (?P<punct>.)
""", re.X | re.S)


class Unsure(Exception):
    pass


def tokens(text, line=1):
    """[(kind, value, line)]: kind is w (word, upper-cased), q (quoted name), s (string body), p."""
    out, i = [], 0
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
        elif kind == "str":
            body = val[1:-1]
            # MySQL reads \' as a quote, Postgres does not: the two would split the file differently
            if (len(body) - len(body.rstrip("\\"))) % 2:
                raise Unsure("backslash before a closing quote")
            out.append(("s", body.replace("''", "'"), line))
        elif kind == "estr":
            out.append(("s", val[2:-1].replace("''", "'"), line))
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
    if w == "DROP":
        # CASCADE takes along what depends on it, a column of a dropped type for one
        if not alter and nxt not in ("INDEX", "POLICY", "TRIGGER", "RULE", "VIEW") and later("CASCADE"):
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
        if prev not in ("ON", "OR", "BEFORE", "AFTER", "OF", "FOR", ",", "GRANT", "REVOKE") and later("FROM"):
            return "DELETE"
    elif w == "UPDATE":
        if prev == "KEY" and v(i - 2) == "NO":
            return None
        if prev not in ("ON", "OR", "BEFORE", "AFTER", "OF", "FOR", ",", "GRANT", "REVOKE") and later("SET"):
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
    # %I is always one quoted name and %L one quoted value; %s can be any SQL
    text = re.sub(r"%(?:\d+\$)?([IL])|%%", lambda m: {"I": '"x"', "L": "'x'", None: "\0"}[m.group(1)], st[i + 3][1])
    return None if "%" in text else ("s", text.replace("\0", "%"), st[i + 3][2])


def scan(text, line=1, in_do=False, wipes=None):
    """[(line, what)] for one SQL text, one entry per statement; the second value is why it is unsure.
    wipes: names of the functions seen so far whose body destroys data, or may."""
    found, unsure, st = [], [], []
    wipes = set() if wipes is None else wipes

    def name(j):
        return st[j][1].strip('"').upper()

    def statement():
        alter, hit = "", None
        words = [w for _, w, _ in st[:5]]
        if words[:1] == ["CREATE"] and ("FUNCTION" in words or "PROCEDURE" in words):
            bodies = [scan(b, ln, True) for k, b, ln in st if k == "s"]
            if any(f or u for f, u in bodies):
                wipes.add(next((name(j) for j in range(len(st) - 1) if st[j + 1][1] == "("), ""))
        elif words and words[0] not in ("CREATE", "DROP", "ALTER", "GRANT", "REVOKE", "COMMENT"):
            for j in range(len(st) - 1):
                if st[j + 1][1] == "(" and st[j][0] in "wq" and name(j) in wipes:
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
            elif w == "EXECUTE" and in_do and nxt[1] not in ("FUNCTION", "PROCEDURE", "ON"):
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


def check(label, data, out):
    """Append this file's findings to out; return why it is unsure, or None."""
    try:
        if b"\0" in data:
            raise Unsure("not a text file")
        found, unsure = scan(data.decode("utf-8", "surrogateescape").lstrip("\ufeff"))
    except Unsure as e:
        return "%s: %s" % (label, e)
    out.extend("%s:%d: %s" % (label, ln, what) for ln, what in found)
    return "%s: %s" % (label, unsure[0]) if unsure else None


def git(repo, *args):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    return subprocess.run(["git", "--no-replace-objects", "-c", "core.hooksPath=/dev/null", "-C", repo, *args],
                          env=env, check=True, capture_output=True).stdout


def main(argv):
    out, doubts = [], []
    if len(argv) >= 2 and argv[0] == "sql":
        for path in argv[1:]:
            try:
                with open(path, "rb") as fh:
                    doubts.append(check(path, fh.read(), out))
            except OSError:
                doubts.append(path + ": cannot read")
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
            base_name = path.rsplit("/", 1)[-1].lower()
            if (base_name.endswith(".env") or base_name.startswith(".env.")) \
                    and base_name not in (".env.example", ".env.sample", ".env.template"):
                out.append(shown + ":1: real .env file")
            if re.search(r"(^|/)migrations?/.*\.(py|rb|php|go|rs|[cm]?[jt]s)$", path.lower()):
                doubts.append(shown + ": a migration written in code")
            if base_name.endswith(".sql"):
                if mode not in ("100644", "100755"):
                    doubts.append(shown + ": not a regular file")
                else:
                    doubts.append(check(shown, git(repo, "cat-file", "blob", sha), out))
    else:
        print("usage: destructive.sh sql <file>... | diff <repo> <base> <head>", file=sys.stderr)
        return 2
    for line in out:
        print(line)
    for why in filter(None, doubts):
        print("cannot tell: " + why, file=sys.stderr)
    return 1 if out else 2 if any(doubts) else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # python's own crash code is 1, which would read as "found"
        print("cannot tell: %s" % type(e).__name__, file=sys.stderr)
        sys.exit(2)
