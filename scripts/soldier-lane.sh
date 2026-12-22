#!/usr/bin/env bash
# soldier-lane.sh — run one soldier slice in a sandboxed clone, then copy the result back.
#
#   soldier-lane.sh check --dir D --name N
#   soldier-lane.sh run   --dir D --name N --id DISPATCH_ID --timeout SECS --prompt-file F
#
# `check` is codex-run's refusal pass: one reason line on stderr, exit 2.
# `run` never touches D while claude runs. On claude rc 0 the clone's difference from D's HEAD is
# applied to D's working tree (uncommitted) and the clone is deleted. On any failure the clone is kept
# and its path is the last line printed. rc 0: D has the work. rc 1-124: D is unchanged. rc 125 and up
# (a failed apply, a signal): D may have it, so warcamp.sh counts it as work.
#
# Soldier folder: ${WARCAMP_HOME:-~/.warcamp}/<project>/<name>/ with agent.md (required),
# lessons.md and rank. WARCAMP_HOME also holds the machine lists `read-paths` and `hosts`.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"

MODE="${1:-}"; shift || true
DIR=""; NAME=""; ID=""; TIMEOUT=2700; PROMPT_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="$2"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    --id) ID="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    --prompt-file) PROMPT_FILE="$2"; shift 2 ;;
    *) echo "soldier-lane.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
case "$MODE" in check|run) ;; *) echo "usage: soldier-lane.sh check|run --dir D --name N ..." >&2; exit 2 ;; esac
[ -d "$DIR" ] || { echo "soldier-lane.sh: no such directory: $DIR" >&2; exit 2; }
DIR="$(cd "$DIR" && pwd -P)"

die() { echo "soldier-lane.sh: REFUSING — $*" >&2; exit 2; }
# hooks off and no ambient git environment, for every command that reads a repo; IDX=<file> g ... uses a scratch index
g() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE ${IDX:+GIT_INDEX_FILE="$IDX"} git -c core.hooksPath=/dev/null "$@"; }
lines() { local f="$1"; shift; if [ -f "$f" ]; then grep -v '^[[:space:]]*$' "$f" || true; else printf '%s\n' "$@"; fi; }
arr() { jq -Rn '[inputs | select(length > 0)] | unique'; }
gitlinks() { g -C "$1" ls-tree -r "$2" | awk '$1 == "160000"'; }   # nested repos, which git stores as a bare commit id

ROOT="$(charles_run_root "$DIR")"
WH="${WARCAMP_HOME:-$HOME/.warcamp}"
SOLDIER="$(charles_soldier_dir "$ROOT" "$NAME")"
HOSTS="$(lines "$WH/hosts" registry.npmjs.org index.crates.io static.crates.io pypi.org files.pythonhosted.org)"

[[ "$NAME" =~ ^[a-z][a-z0-9-]*$ ]] || die "bad soldier name '$NAME' (lowercase letters, digits, dashes)"
[ -f "$SOLDIER/agent.md" ] || die "no $SOLDIER/agent.md"
command -v socat >/dev/null 2>&1 || die "socat is not on PATH (the sandbox needs it)"
command -v bwrap >/dev/null 2>&1 || die "bwrap is not on PATH (the sandbox needs it)"
[ ! -e "$DIR/.gitmodules" ] && [ -z "$(gitlinks "$DIR" HEAD)" ] || die "repos with submodules are not supported"
while IFS= read -r h; do
  h="${h,,}"; h="${h%.}"
  [[ -z "$h" || "$h" =~ ^[a-z0-9*.-]+$ ]] || die "host '$h' in $WH/hosts is not a plain host name"
  case "$h" in *'*'*|github.com|*.github.com|githubusercontent.com|*.githubusercontent.com)
    die "host '$h' in $WH/hosts would reach GitHub" ;; esac
done <<<"$HOSTS"
[ -z "$(g -C "$DIR" status --porcelain --untracked-files=all -- . ':(exclude).charles')" ] \
  || die "$DIR has uncommitted or untracked files: commit first"
[ "$MODE" = run ] || exit 0

[ -r "$PROMPT_FILE" ] && [ -n "$ID" ] || { echo "soldier-lane.sh: run needs --id and --prompt-file" >&2; exit 2; }
CLONE="$DIR.soldier-$ID"
TMP="$(mktemp -d)"; CTMP=""; CACHE=""; trap 'chmod -R u+rwX ${CTMP:+"$CTMP"} ${CACHE:+"$CACHE"} 2>/dev/null; rm -rf "$TMP" ${CTMP:+"$CTMP"} ${CACHE:+"$CACHE"}' EXIT
# claude keeps its proxy sockets in TMPDIR: /tmp is hidden, and a socket path must stay under 108 bytes
mkdir -p "$HOME/.cache" && CTMP="$(mktemp -d "$HOME/.cache/wc.XXXXXX")" || exit 1
HEAD0="$(g -C "$DIR" rev-parse HEAD)" || exit 1

# the clone shares the object store only; its remote is gone, so a push from it has nowhere to go
g clone -q --shared --template= "$DIR" "$CLONE" \
  && g -C "$CLONE" remote remove origin \
  && g -C "$CLONE" config user.name "soldier-$NAME" \
  && g -C "$CLONE" config user.email "$NAME@soldier.invalid" || { echo "soldier-lane.sh: cannot make the clone $CLONE" >&2; exit 1; }

# package tools keep their cache under the hidden home; give them one beside the clone.
# Never XDG_CACHE_HOME: claude writes there itself, outside the sandbox, and a soldier could plant a link in it.
# bun has a second cache, always under the home; it spins forever when that is a link to a hidden folder, so it is off
mkdir "$CLONE.cache" && CACHE="$CLONE.cache" || exit 1

top() { echo "/$(cut -d/ -f2 <<<"$1")"; }
OBJS="$(g -C "$ROOT" rev-parse --path-format=absolute --git-common-dir)/objects"
# /run and /tmp whole: tmux, X11, ssh-agent, Docker, the system bus and others all listen there, and each runs things outside
{ echo "$HOME"; top "$DIR"; top "$ROOT"; echo /run; echo /tmp; } > "$TMP/deny"
{ echo "$CLONE"; echo "$OBJS"; echo "$CTMP"; echo "$CACHE"
  while IFS= read -r p; do [ -e "$HOME/$p" ] && echo "$HOME/$p"; done < <(lines "$WH/read-paths" .cargo/bin .cargo/registry .cargo/git .rustup .bun .local/bin .local/share/uv/python)
  # node and npm are often links into a versioned install under the home; show that install only, never a shared folder like ~/.local.
  # Every node on PATH: the first can be a launcher (vite-plus) that hides the real one
  while IFS= read -r p; do p="$(readlink -f "$p")"
    [[ "$p" =~ ^"$HOME"/(.*/)?(node-v[0-9][^/]*|v[0-9.]+)/bin/node$ ]] && echo "${p%/bin/node}"
  done < <(type -aP node)
} > "$TMP/allow"

# allowAllUnixSockets: the sandbox cannot install its socket filter on some Ubuntu versions; the read denials hide the sockets instead.
# Rule paths need a double slash for an absolute path, and Edit covers the Write tool too.
jq -n --arg c "$CLONE" --arg cache "$CACHE" --arg wh "$WH" --argjson hosts "$(arr <<<"$HOSTS")" \
  --argjson deny "$(arr < "$TMP/deny")" --argjson allow "$(arr < "$TMP/allow")" '{
  permissions: {allow: ["Bash", "Read(/\($c)/**)", "Edit(/\($c)/**)"]},
  sandbox: {enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true,
    network: {allowedDomains: $hosts, strictAllowlist: true, allowAllUnixSockets: true},
    filesystem: {allowWrite: [$cache], denyWrite: [$wh], denyRead: $deny, allowRead: $allow}}}' > "$TMP/settings.json" || exit 1

# claude-implementer's body, then the soldier's own words
{ awk 'f >= 2 { print } /^---$/ { f++ }' "$SCRIPT_DIR/../agents/claude-implementer.md"
  printf '\n%s\n' "Your folder is a fresh clone with no installed packages. Before running anything that needs them, install them here with the repo's own tool; ignored files are not copied back."
  printf '\n'; cat "$SOLDIER/agent.md"
  if [ -f "$SOLDIER/lessons.md" ]; then printf '\n'; cat "$SOLDIER/lessons.md"; fi
} > "$TMP/system.md"

prompt="$(<"$PROMPT_FILE")"; prompt="${prompt//"$DIR"/"$CLONE"}"   # the plan and charles-dir point into the clone
rc=0
(cd "$CLONE" && env -i HOME="$HOME" USER="${USER:-$(id -un)}" LANG="${LANG:-C.UTF-8}" TERM="${TERM:-dumb}" PATH="$PATH" TMPDIR="$CTMP" UV_CACHE_DIR="$CACHE/uv" BUN_INSTALL_CACHE_DIR="$CACHE/bun" BUN_RUNTIME_TRANSPILER_CACHE_PATH=0 npm_config_cache="$CACHE/npm" \
  timeout -k 30s "$TIMEOUT" claude -p --model sonnet --setting-sources "" --strict-mcp-config \
    --permission-mode dontAsk --tools Bash,Read,Edit,Write,Grep,Glob \
    --settings "$TMP/settings.json" --append-system-prompt-file "$TMP/system.md" "$prompt" < /dev/null) || rc=$?

keep() { echo "soldier-lane.sh: $1. Read its files, but run no git in it: its .git is the soldier's" >&2; echo "soldier-lane.sh: clone kept at $CLONE" >&2; exit "${2:-1}"; }
[ "$rc" -eq 0 ] || keep "claude exited $rc; $DIR is unchanged" "$rc"
[ "$(g -C "$DIR" rev-parse HEAD)" = "$HEAD0" ] || keep "HEAD of $DIR moved during the run; $DIR is unchanged"

# the clone's files against D's HEAD, using D's git data and a scratch index: the clone's own .git is never read
tree="$(IDX="$TMP/index" g -C "$DIR" --work-tree="$CLONE" read-tree HEAD \
  && IDX="$TMP/index" g -C "$DIR" --work-tree="$CLONE" add -A -- . ':(exclude).charles' \
  && IDX="$TMP/index" g -C "$DIR" write-tree)" || keep "cannot read the clone's files; $DIR is unchanged"
# git would carry a nested repo over as an empty folder, and the clone holds the only copy
[ -z "$(gitlinks "$DIR" "$tree")" ] || keep "the clone has a git repo inside it; $DIR is unchanged"
g -C "$DIR" diff-tree -r -p -U3 --binary --no-ext-diff --no-textconv --no-renames --src-prefix=a/ --dst-prefix=b/ HEAD "$tree" > "$TMP/patch" \
  || keep "cannot compute the difference; $DIR is unchanged"
# git apply rejects empty input; it checks every hunk before writing any
[ ! -s "$TMP/patch" ] || g -C "$DIR" apply --whitespace=nowarn "$TMP/patch" || keep "applying the difference failed; check git status in $DIR" 125
# the work is in D now, so a clone that will not go must not turn this into a failure
chmod -R u+rwX "$CLONE" 2>/dev/null; rm -rf "$CLONE" || echo "soldier-lane.sh: delete $CLONE by hand" >&2
exit 0
