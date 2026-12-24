#!/usr/bin/env python3
"""Does SQL, or a commit range, destroy or rewrite existing data? Run through destructive.sh.

Exit 0 none found, 1 found, 2 cannot tell. When in doubt it is 2, never 0.
On 1 and 2, stderr ends with `key: <12 hex>`: it names the repo and the exact content of the files at fault,
and of the functions they may call that destroy data, for an approval.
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


# what may stand before a bracket in a statement that runs: words of the language, types, and Postgres's own
# functions that keep data. Any other call is "cannot tell", unless a file of the repo shows what it does.
SAFE = set("""ALL AND ANY ARRAY AS BETWEEN BY CASE CHECK CONFLICT CUBE DEFAULT DISTINCT ELSE ELSIF END EXCEPT EXISTS
EXPLAIN FILTER FOR FOREACH FROM GROUPING HAVING IF ILIKE IN INTERSECT IS JOIN KEY LATERAL LIKE LIMIT LOOP MATERIALIZED
NOT OFFSET ON OR OVER PARTITION PERFORM RETURN RETURNING ROLLUP ROW SELECT SETS SIMILAR SOME THEN UNION UNIQUE USING
VALUES WHEN WHERE WHILE WITHIN SLICE RAISE NOTICE EXCEPTION WARNING OPTIONS
BIT CHAR CHARACTER DECIMAL FLOAT INTERVAL NUMERIC TIME TIMESTAMP TIMESTAMPTZ VARBIT VARCHAR VARYING VECTOR HALFVEC
ABS AGE ARRAY_AGG ARRAY_APPEND ARRAY_CAT ARRAY_LENGTH ARRAY_LOWER ARRAY_POSITION ARRAY_PREPEND ARRAY_REMOVE
ARRAY_REPLACE ARRAY_TO_JSON ARRAY_TO_STRING ARRAY_UPPER ASCII AVG BIT_LENGTH BOOL_AND BOOL_OR BTRIM CARDINALITY CAST
CEIL CEILING CHAR_LENGTH CHR CLOCK_TIMESTAMP COALESCE COL_DESCRIPTION CONCAT CONCAT_WS CONVERT_FROM CONVERT_TO COUNT
CRYPT CUME_DIST CURRENT_DATABASE CURRENT_SCHEMA CURRENT_SCHEMAS CURRENT_SETTING CURRVAL DATE DATE_BIN DATE_PART
DATE_TRUNC DECODE DENSE_RANK DIGEST DIV ENCODE EVERY EXP EXTRACT FIRST_VALUE FLOOR FORMAT FORMAT_TYPE GCD
GEN_RANDOM_BYTES GEN_RANDOM_UUID GEN_SALT GENERATE_SERIES GENERATE_SUBSCRIPTS GREATEST HAS_ANY_COLUMN_PRIVILEGE
HAS_COLUMN_PRIVILEGE HAS_DATABASE_PRIVILEGE HAS_FUNCTION_PRIVILEGE HAS_SCHEMA_PRIVILEGE HAS_SEQUENCE_PRIVILEGE
HAS_TABLE_PRIVILEGE HASHTEXT HASHTEXTEXTENDED HMAC HOST INITCAP ISFINITE JSON_AGG JSON_ARRAY_ELEMENTS
JSON_ARRAY_ELEMENTS_TEXT JSON_ARRAY_LENGTH JSON_BUILD_ARRAY JSON_BUILD_OBJECT JSON_EACH JSON_EACH_TEXT
JSON_EXTRACT_PATH JSON_EXTRACT_PATH_TEXT JSON_OBJECT JSON_OBJECT_AGG JSON_OBJECT_KEYS JSON_POPULATE_RECORD
JSON_POPULATE_RECORDSET JSON_STRIP_NULLS JSON_TO_RECORD JSON_TO_RECORDSET JSON_TYPEOF JSONB_AGG JSONB_ARRAY_ELEMENTS
JSONB_ARRAY_ELEMENTS_TEXT JSONB_ARRAY_LENGTH JSONB_BUILD_ARRAY JSONB_BUILD_OBJECT JSONB_EACH JSONB_EACH_TEXT
JSONB_EXTRACT_PATH JSONB_EXTRACT_PATH_TEXT JSONB_INSERT JSONB_OBJECT JSONB_OBJECT_AGG JSONB_OBJECT_KEYS
JSONB_PATH_EXISTS JSONB_PATH_QUERY JSONB_PATH_QUERY_ARRAY JSONB_POPULATE_RECORD JSONB_POPULATE_RECORDSET JSONB_PRETTY
JSONB_SET JSONB_STRIP_NULLS JSONB_TO_RECORD JSONB_TO_RECORDSET JSONB_TYPEOF JUSTIFY_INTERVAL LAG LAST_VALUE LEAD LEAST
LEFT LENGTH LN LOG LOWER LPAD LTRIM MAKE_DATE MAKE_INTERVAL MAKE_TIMESTAMPTZ MAX MD5 MIN MOD MODE NEXTVAL NOW NTH_VALUE
NTILE NULLIF NUM_NONNULLS NUM_NULLS OBJ_DESCRIPTION OCTET_LENGTH OVERLAY PERCENT_RANK PERCENTILE_CONT PERCENTILE_DISC
PG_ADVISORY_LOCK PG_ADVISORY_UNLOCK PG_ADVISORY_XACT_LOCK PG_GET_CONSTRAINTDEF PG_GET_EXPR PG_GET_FUNCTIONDEF
PG_GET_FUNCTION_IDENTITY_ARGUMENTS PG_GET_INDEXDEF PG_GET_SERIAL_SEQUENCE PG_GET_USERBYID PG_GET_VIEWDEF PG_HAS_ROLE
PG_NOTIFY PG_RELATION_SIZE PG_SLEEP PG_TOTAL_RELATION_SIZE PG_TRY_ADVISORY_LOCK PG_TRY_ADVISORY_XACT_LOCK PG_TYPEOF
POSITION POWER QUOTE_IDENT QUOTE_LITERAL QUOTE_NULLABLE RANDOM RANK REGEXP_COUNT REGEXP_LIKE REGEXP_MATCH REGEXP_MATCHES
REGEXP_REPLACE REGEXP_SPLIT_TO_ARRAY REGEXP_SPLIT_TO_TABLE REGEXP_SUBSTR REPEAT REPLACE REVERSE RIGHT ROUND
ROW_NUMBER ROW_TO_JSON RPAD RTRIM SET_CONFIG SETSEED SETVAL SETWEIGHT SHA224 SHA256 SHA384 SHA512 SHOBJ_DESCRIPTION SIGN
SIMILARITY SPLIT_PART SQRT STARTS_WITH STATEMENT_TIMESTAMP STDDEV STRING_AGG STRING_TO_ARRAY STRING_TO_TABLE STRPOS
SUBSTR SUBSTRING SUM TIMEOFDAY TIMEZONE TO_CHAR TO_DATE TO_HEX TO_JSON TO_JSONB TO_NUMBER TO_REGCLASS TO_REGNAMESPACE
TO_REGPROC TO_REGPROCEDURE TO_REGROLE TO_REGTYPE TO_TIMESTAMP TO_TSQUERY TO_TSVECTOR TRANSACTION_TIMESTAMP TRANSLATE
TREAT TRIM TRUNC TS_RANK TXID_CURRENT UNACCENT UNNEST UPPER UUID_GENERATE_V4 UUIDV7 VARIANCE WIDTH_BUCKET XMLAGG""".split())
SQL = (".sql", ".psql", ".pgsql", ".ddl")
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


def digest(*parts):
    return hashlib.sha256(b"\0".join(hashlib.sha256(p if isinstance(p, bytes) else p.encode("utf-8", "surrogateescape"))
                                     .digest() for p in parts)).hexdigest()


class Functions:
    """What the SQL files at hand say about the functions they create."""
    def __init__(self):
        self.names = set()  # created in some file
        self.wipes = set()  # of those, the ones whose body destroys data, or may
        self.bodies = set()  # digests of what the wipes do, for the approval key
        self.complete = False  # every file was read once: a name not in `names` is created in none

    def harmful(self, text, line):
        try:
            return any(scan(text, line, True, self))
        except Unsure:
            return True

    def learn(self, files):
        """Read these files until nothing changes, so that it finds a call through another function, in any order."""
        size = -1
        while size != len(self.wipes):
            size = len(self.wipes) if self.complete else -1
            for data in files:
                try:
                    scan(decode(data), fns=self)
                except Unsure:  # any function it names may do anything
                    for fn in re.findall(rb'(?i)(?:FUNCTION|PROCEDURE)\s+(?:[\w"$]+\s*\.\s*)?([\w"$]+)\s*\(', data):
                        fn = fn.decode("utf-8", "replace").strip('"').upper()
                        self.names.add(fn)
                        self.wipes.add(fn)
                    self.bodies.add(digest(data))
            self.complete = True


def runs_at(st, j):
    """Is the bracket after the name st[j] a call that runs with this statement? Then the word before the name's schema."""
    k = j
    while k > 1 and st[k - 1][1] == ".":
        k -= 2
    prev = st[k - 1][1] if k else ""
    # named, not run: a function in DDL, a table with its columns, an alias
    if prev in ("FUNCTION", "PROCEDURE", "ROUTINE", "AGGREGATE", "INTO", "TABLE", "AS", "WITH", "RECURSIVE", ")"):
        return None, False
    verb = depth = case = 0
    for i in range(k):
        depth += {"(": 1, ")": -1}.get(st[i][1], 0) if st[i][0] == "p" else 0
        case = case or st[i][1] == "CASE"  # what follows its THEN or ELSE is a value
        if st[i][0] == "w" and not depth and not case and st[i][1] in ("BEGIN", "THEN", "ELSE", "LOOP"):
            verb = i + 1
    word = st[verb][1]
    if word in ("GRANT", "REVOKE", "DROP", "COMMENT"):
        return None, False
    now = word not in ("CREATE", "ALTER", "SECURITY") or word == "ALTER" and prev == "DEFAULT"
    if word == "CREATE" and {"TABLE", "MATERIALIZED"} & {x for _, x, _ in st[verb:verb + 4]}:
        now = any(st[i][1] == "AS" and {"SELECT", "WITH", "VALUES"} & {x for _, x, _ in st[i + 1:i + 3]}
                  for i in range(verb, k))
    schema = st[k][1].strip('"').upper() if k < j else ""
    return schema, now


def names_query(st, j):
    """Is st[j] a common table expression with its columns: name (a, b) AS (SELECT ...?"""
    depth = 0
    for i in range(j + 1, len(st)):
        depth += {"(": 1, ")": -1}.get(st[i][1], 0) if st[i][0] == "p" else 0
        if not depth:
            after = [x for _, x, _ in st[i + 1:i + 4]]
            return st[j - 1][1] == "," and after[:2] == ["AS", "("] and after[2:] and after[2] in (
                "SELECT", "INSERT", "UPDATE", "DELETE", "MERGE", "VALUES", "WITH")
    return False


def literals(st, j):
    """Are the arguments of the call at st[j] only strings and other constants?"""
    depth = 0
    for i in range(j + 1, len(st)):
        kind, val, _ = st[i]
        if kind == "p":
            depth += {"(": 1, ")": -1}.get(val, 0)
            if not depth:
                return True
            if val not in "(,:=>" and not val[0].isdigit():
                return False
        elif kind != "s" and val not in ("NULL", "TRUE", "FALSE", "TEXT") and [x for _, x, _ in st[i + 1:i + 3]] != ["=", ">"]:
            return False
    return False


def scan(text, line=1, in_do=False, fns=None):
    """[(line, what)] for one SQL text, one entry per statement; the second value is why it is unsure.
    The functions this text creates are added to fns."""
    found, unsure, st = [], [], []
    fns = fns or Functions()

    def call(j):
        name = st[j][1].strip('"').upper()
        schema, now = runs_at(st, j)
        if schema is None:
            return None
        if name in fns.wipes:
            return "calls %s, whose body may destroy data" % st[j][1]
        if name in RUNS_TEXT and (now or schema):
            if not literals(st, j) or any(fns.harmful(x, ln) for k, x, ln in st if k == "s"):
                return "%s of SQL that may destroy data" % st[j][1]
        elif now and fns.complete and name not in fns.names \
                and not (name in SAFE and schema in ("", "PG_CATALOG", "PUBLIC", "EXTENSIONS")) \
                and (schema, name) not in (("AUTH", "UID"), ("AUTH", "ROLE"), ("AUTH", "JWT")):
            if not names_query(st, j):
                return "calls %s, which no file here explains" % st[j][1]
        return None

    def statement():
        alter, hit = "", None
        for fn, lang, bodies in created(st):
            fns.names.add(fn)
            if lang not in ("", "SQL", "PLPGSQL") or any([fns.harmful(b, ln) for b, ln in bodies]):
                fns.wipes.add(fn)
                fns.bodies.add(digest(fn, lang, *[b for b, _ in bodies]))
        if st and st[0][1] == "COPY" and any(x[:2] == ("w", "PROGRAM") for x in st):
            unsure.append("COPY runs a program")
        for j in range(len(st) - 1):
            if st[j + 1][:2] == ("p", "(") and st[j][0] in "wq":
                why = call(j)
                if why:
                    unsure.append(why)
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
                f, u = scan(body[1], body[2], True, fns)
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


def git(repo, *args):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE")}
    return subprocess.run(["git", "--no-replace-objects", "-c", "core.hooksPath=/dev/null", "-C", repo, *args],
                          env=env, check=True, capture_output=True).stdout


def sql_of(repo, commit):
    """The content of every SQL file in the commit: a file may call a function that an older one created."""
    tree = [e.split(b"\t", 1) for e in git(repo, "ls-tree", "-r", "-z", "--full-tree", commit).split(b"\0") if e]
    return [git(repo, "cat-file", "blob", meta.split()[2].decode()) for meta, path in tree
            if path.lower().endswith(tuple(x.encode() for x in SQL)) and meta.split()[1] == b"blob"]


def origin(repo):
    try:
        return git(repo, "config", "--get", "remote.origin.url").decode()
    except subprocess.CalledProcessError:
        return ""


def main(argv):
    found, doubts, fns = [], [], Functions()
    blame = []  # what a yes to this answer would cover
    sql = []  # (label, content)

    def doubt(label, why, data):
        doubts.append("%s: %s" % (label, why))
        blame.append(None if data is None else digest(label, data))

    if len(argv) >= 2 and argv[0] == "sql":
        known, repo = {}, ""
        for path in argv[1:]:
            real, label = os.path.realpath(path), path
            try:
                top = git(os.path.dirname(real), "rev-parse", "--show-toplevel").decode().rstrip("\n")
                if top not in known:
                    known[top] = sql_of(top, "HEAD")
                repo, label = origin(top), os.path.relpath(real, os.path.realpath(top))
            except (OSError, subprocess.CalledProcessError):
                pass  # not in a repo, or one without a commit
            try:
                with open(path, "rb") as fh:
                    sql.append((label, fh.read()))
            except OSError:
                doubt(label, "cannot read", None)
        fns.learn([data for _, data in sql] + [data for files in known.values() for data in files])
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
                             r"|(^|/)versions/[^_/][^/]*_[^/]*\.py$", low)
            script = name.endswith(SQL)
            if not (env or code or script):
                continue
            data = git(repo, "cat-file", "blob", sha) if mode != "160000" else None
            if env:
                found.append(shown + ":1: real .env file")
                blame.append(digest(shown, data or b""))
            if code:
                doubt(shown, "a migration written in code", data)
            if script and mode not in ("100644", "100755"):
                doubt(shown, "not a regular file", data)
            elif script:
                sql.append((shown, data))
        fns.learn(sql_of(repo, rev[1]) if sql else [])
        repo = origin(repo)
    else:
        print("usage: destructive.sh sql <file>... | diff <repo> <base> <head>", file=sys.stderr)
        return 2
    for label, data in sql:
        try:
            hits, unsure = scan(decode(data), fns=fns)
        except Unsure as e:
            hits, unsure = [], [str(e)]
        found.extend("%s:%d: %s" % (label, ln, what) for ln, what in hits)
        if hits:
            blame.append(digest(label, data))
        for why in dict.fromkeys(unsure):
            doubt(label, why, data)
    for line in found:
        print(line, flush=True)  # before the key, also when both streams go to one place
    for why in doubts:
        print("cannot tell: " + why, file=sys.stderr)
    if blame and None not in blame:
        print("key: " + digest(repo, *sorted(set(blame) | (fns.bodies if doubts else set())))[:12], file=sys.stderr)
    return 1 if found else 2 if doubts else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as e:  # python's own crash code is 1, which would read as "found"
        print("cannot tell: %s" % type(e).__name__, file=sys.stderr)
        sys.exit(2)
