#!/usr/bin/env bash
# warcamp-claude — the program path of a soldier's account in C13 Code. It locks claude in the lane's box and
# stays between C13 and claude (warcamp-filter.py). Called through a link: ~/.warcamp/<project>/<name>/claude.
# Started at the top of a linked worktree of <project>, or in a folder without .git that holds it as <project>,
# claude works in a copy, <worktree>.soldier, that soldier-sync.sh keeps in step. Anywhere else it has no tools
# and can only message its commander.
set -uo pipefail

[ "$#" -ne 1 ] || [ "$1" != --version ] || exec claude --version

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
. "$SCRIPT_DIR/run-common.sh"
. "$SCRIPT_DIR/soldier-box.sh"

die() { echo "warcamp-claude: REFUSING — $*" >&2; exit 2; }
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY
# a relative PATH entry would find programs in the folder the soldier writes
p=""; IFS=: read -ra parts <<<"$PATH"; for d in "${parts[@]}"; do [[ "$d" != /* ]] || p="$p${p:+:}$d"; done; PATH="$p"
g() { git -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"; }

SOLDIER="$(cd -- "$(dirname -- "$0")" && pwd -P)" || die "cannot find the soldier folder of $0"
NAME="$(basename -- "$SOLDIER")"; PROJECT_DIR="$(dirname -- "$SOLDIER")"
PROJECT="$(basename -- "$PROJECT_DIR")"; WH="$(dirname -- "$PROJECT_DIR")"

[ -z "${CLAUDE_CONFIG_DIR:-}" ] || die "this account has its own CLAUDE_CONFIG_DIR; a soldier uses the default one"
fin=""; fout=""; prev=""
for a in "$@"; do
  case "$a" in --input-format=*) fin="${a#*=}" ;; --output-format=*) fout="${a#*=}" ;; esac
  case "$prev" in --input-format) fin="$a" ;; --output-format) fout="$a" ;; esac   # claude takes the last one
  prev="$a"
done
[ "$fin" = stream-json ] && [ "$fout" = stream-json ] || die "only stream-json in and out (titles and commit text need another account)"

[[ "$NAME" =~ ^[a-z][a-z0-9-]*$ ]] || die "bad soldier name '$NAME' (lowercase letters, digits, dashes)"
[ -f "$SOLDIER/agent.md" ] || die "no $SOLDIER/agent.md"
for t in socat bwrap python3; do command -v "$t" >/dev/null 2>&1 || die "$t is not on PATH"; done
HOSTS="$(box_hosts "$WH")"; box_check_hosts "$WH" "$HOSTS"
CLAUDE="$(command -v claude)" || die "claude is not on PATH"

CWD="$(pwd -P)"; START="$CWD"
# an app project over several repos starts the chat in a folder without .git that holds one worktree per repo
[ -e "$CWD/.git" ] || [ -L "$CWD/.git" ] || [ ! -f "$CWD/$PROJECT/.git" ] || CWD="$CWD/$PROJECT"
# soldier mode: the top of a linked worktree of PROJECT, without submodules
MODE=idle; GITDIR=""; COMMON=""; WHY="no linked worktree of $PROJECT at $CWD"
if [ -f "$CWD/.git" ] && [ "$(g -C "$CWD" rev-parse --show-toplevel 2>/dev/null)" = "$CWD" ]; then
  GITDIR="$(g -C "$CWD" rev-parse --absolute-git-dir)"; COMMON="$(g -C "$CWD" rev-parse --path-format=absolute --git-common-dir)"
  # the git dir points back at this folder, so a copy of a worktree does not count
  if [ "$GITDIR" != "$COMMON" ] && [ -f "$GITDIR/gitdir" ] \
    && [ "$(cd "$GITDIR" && realpath -m -- "$(cat gitdir)")" = "$CWD/.git" ] \
    && [ "$(basename -- "$(charles_run_root "$CWD")")" = "$PROJECT" ]; then
    if [ ! -e "$CWD/.gitmodules" ] && ! g -C "$CWD" ls-tree -r HEAD 2>/dev/null | awk '$1 == "160000" { n++ } END { exit !n }'; then
      MODE=soldier
    else WHY="submodules in $CWD"
    fi
  fi
fi
[ "$MODE" = soldier ] || CWD="$START"

# state: out of the sandbox's and the file tools' reach, one folder per worktree
THREADS="$WH/.threads"
[ "$MODE" = soldier ] && key="$CWD" || key="$NAME:$CWD"
STATE="$THREADS/$(printf %s "$key" | sha256sum | cut -c1-24)"
mkdir -p "$STATE" || die "cannot make $STATE"

# folders of worktrees that are gone: only what the state lists, and never work that did not land
for s in "$THREADS"/*/; do
  [ -f "$s/worktree" ] || continue
  w="$(cat "$s/worktree")"
  # `shipyard sweep` may have set it aside, or put it back between the first two looks
  [ -n "$w" ] && [ ! -e "$w/.git" ] && [ ! -e "$w.sweeping" ] && [ ! -e "$w/.git" ] || continue
  h="$w"; [ ! -f "$s/start" ] || h="$(cat "$s/start")"   # the folder its history is linked from
  if [ -e "$s/unlanded" ]; then echo "warcamp-claude: kept $w.soldier: its worktree is gone and its work never landed" >&2; continue; fi
  chmod -R u+rwX "$w.soldier" 2>/dev/null; rm -rf -- "$w.soldier" "$s"
  l="$HOME/.claude/projects/${h//[^a-zA-Z0-9]/-}"; [ ! -L "$l" ] || rm -f -- "$l"
done

COPY=""; ROOT=""
if [ "$MODE" = soldier ]; then
  ROOT="$(charles_run_root "$CWD")"; COPY="$CWD.soldier"
  exec 9>"$STATE/lock" || die "cannot open $STATE/lock"
  flock -w 30 9 || die "another live session holds $CWD"

  # the soldier can read the repo's git config, and git runs what it names on the copy's files
  while IFS= read -r -d '' scope && IFS= read -r -d '' kv; do
    case "$scope" in local|worktree) ;; *) continue ;; esac
    k="${kv%%$'\n'*}"; v="${kv#*$'\n'}"; lk="${k,,}"
    [[ ! "$kv" =~ [Hh][Tt][Tt][Pp][Ss]?://[^/[:space:]]*@ ]] || die "git config $k holds a login in a URL"
    case "$lk" in
      include.*|includeif.*|credential.*|*.extraheader) die "git config $k is not allowed here (logins, includes)" ;;
      merge.*.driver) die "git config $k names a program git would run on the copy" ;;
      filter.lfs.required) ;;
      filter.lfs.*) [[ "$v" =~ ^git-lfs\ (clean|smudge|filter-process)(\ --skip)?(\ --\ %f)?$ ]] || die "git config $k names a program other than git-lfs" ;;
      filter.*) die "git config $k names a program git would run on the copy" ;;
    esac
  done < <(g -C "$CWD" config --show-scope --list -z)

  built="$GITDIR/warcamp-built"   # in the worktree's git dir, so it goes with the worktree
  if [ ! -f "$built" ] || [ ! -f "$COPY/.git" ]; then
    if [ -e "$COPY" ] || [ -L "$COPY" ]; then
      [ -f "$STATE/worktree" ] || die "$COPY exists and is not a soldier's copy: move it away"
      [ ! -e "$STATE/unlanded" ] || die "$COPY holds work that never landed: move it away"
      chmod -R u+rwX "$COPY" 2>/dev/null; rm -rf -- "$COPY" || die "cannot remove the half-built $COPY"
    fi
    [ -f "$built" ] || rm -f -- "$STATE/commander"   # a new worktree here has its own commander
    rm -f -- "$built"
  fi
  printf '%s\n' "$CWD" > "$STATE/worktree"
  [ "$START" = "$CWD" ] || printf '%s\n' "$START" > "$STATE/start" || die "cannot write $STATE/start"
  why="$(bash "$SCRIPT_DIR/soldier-sync.sh" recover "$CWD" "$COPY" < /dev/null)" || die "${why:-sync recover failed}"
  if [ ! -f "$built" ]; then
    mkdir -p "$COPY" \
      && g -C "$CWD" ls-files -z --cached --others --exclude-standard -- . ':(exclude).charles' \
        | (cd "$CWD" && while IFS= read -r -d '' f; do { [ ! -e "$f" ] && [ ! -L "$f" ]; } || printf '%s\0' "$f"; done) \
        | tar -C "$CWD" --null --no-recursion -T - -cf - | tar -C "$COPY" -xf - \
      && cp -- "$CWD/.git" "$COPY/.git" && : > "$built" || die "cannot make the copy $COPY"
  fi

  # the refs that keep a sync's objects from git's cleanup outlive their worktree
  g -C "$CWD" for-each-ref --format='%(refname)' refs/warcamp | while IFS= read -r r; do
    id="${r#refs/warcamp/}"; [ -d "$COMMON/worktrees/${id%/*}" ] || g -C "$CWD" update-ref -d "$r"
  done

  # C13 looks a thread's history up by the folder it started the chat in; claude files it under the copy's
  # shortcut: claude shortens folder names past 200 characters, and C13 finds no history there
  proj="$HOME/.claude/projects"; from="$proj/${START//[^a-zA-Z0-9]/-}"; to="$proj/${COPY//[^a-zA-Z0-9]/-}"
  [ -L "$from" ] || [ ! -e "$from" ] || die "$from is a real folder, not ours: move it away"
  mkdir -p "$to" && ln -sfn "$to" "$from" || die "cannot link $from"
fi

# claude keeps its proxy sockets in TMPDIR: /tmp is hidden, and a socket path must stay under 108 bytes
# A session holds a lock on its own folder: fd 8 survives the exec into the filter, which hands it to no
# child, so it is free as soon as the filter is gone, however it died. The lock is on the folder itself,
# as the sandbox can write files inside it. A folder younger than a minute may not be locked yet.
for d in "$HOME"/.cache/wt.*; do
  [ -d "$d" ] && [ ! -L "$d" ] && [ -n "$(find "$d" -maxdepth 0 -mmin +1 2>/dev/null)" ] || continue
  { flock -n 8 && { chmod -R u+rwX "$d"; rm -rf -- "$d"; }; } 2>/dev/null 8<"$d"
done
mkdir -p "$HOME/.cache" && CTMP="$(mktemp -d "$HOME/.cache/wt.XXXXXX")" || die "cannot make a temp folder"
trap 'rm -rf "$CTMP"' EXIT
exec 8<"$CTMP" && flock -n 8 || die "cannot lock $CTMP"
CACHE="$CTMP/c"; mkdir "$CACHE" || die "cannot make $CACHE"

hook="$(printf '%q %q %q' "$BASH" "$SCRIPT_DIR/warcamp-to-commander.sh" "$STATE/commander")"
hooks="$(jq -nc --arg c "$hook" '{PreToolUse: [{matcher: "mcp__t3-code__j5_send_message", hooks: [{type: "command", command: $c}]}]}')"
TOOLS=""; LEAN=false
# a sailor's chat starts small: C13's tool descriptions load on demand and its own text is left out
[ "$MODE" != soldier ] || [ "${WARCAMP_LEAN:-}" = off ] || LEAN=true
if [ "$MODE" = soldier ]; then
  TOOLS=Bash,Read,Edit,Write,Grep,Glob
  [ "$LEAN" = false ] || TOOLS+=,ToolSearch
  box_settings "$WH" "$HOSTS" "$COPY" "$CACHE" "$CWD" "$ROOT" "$CTMP" "$COMMON" \
    | jq --argjson hooks "$hooks" --arg c "$COPY" --arg git "$COMMON" --arg state "$THREADS" '
        ([".git", ".claude", ".mcp.json", ".charles"] | map("\($c)/\(.)")) as $shut
        | .hooks = $hooks
        | .permissions.deny = [($shut[], $git) | "Edit(/\(.))", "Edit(/\(.)/**)"]
        | .sandbox.filesystem.denyWrite += $shut + [$git]
        | .sandbox.filesystem.denyRead += [$state]'
  folder="Your folder is $COPY, a copy of the worktree. What you change there reaches the worktree when your turn ends. It has no installed packages: install them here with the repo's own tool; ignored files are not copied back."
else
  jq -n --argjson hooks "$hooks" '{hooks: $hooks}'
  folder="You have no file tools here: this folder is not a sailor's worktree of $PROJECT. Tell your captain."
fi > "$STATE/settings.$$" && mv -f "$STATE/settings.$$" "$STATE/settings.json" || die "cannot write the settings"

{ box_implementer "$SCRIPT_DIR"
  printf '\n%s\n' "$folder"
  if [ "$LEAN" = true ]; then
    printf '%s\n' "Of the C13 tools, you have only mcp__t3-code__j5_send_message, and only to your captain. Load it with ToolSearch before you call it, query \"select:mcp__t3-code__j5_send_message\". delegate_task, t3_thread_launch and the rest are refused."
  else
    printf '%s\n' "Of the C13 tools your instructions name, you have only j5_send_message, and only to your captain. delegate_task, t3_thread_launch and the rest are refused."
  fi
  printf '\n'; cat "$SOLDIER/agent.md"
  if [ -f "$SOLDIER/lessons.md" ]; then printf '\n'; cat "$SOLDIER/lessons.md"; fi
} > "$STATE/system.$$" && mv -f "$STATE/system.$$" "$STATE/system.md" || die "cannot write the soldier's text"

box_env "$CTMP" "$CACHE"
BOX_ENV+=(CLAUDE_CODE_DISABLE_BACKGROUND_TASKS=1)
[ "$LEAN" = false ] || BOX_ENV+=(ENABLE_TOOL_SEARCH=true)
for v in CLAUDE_CODE_ENTRYPOINT CLAUDE_AGENT_SDK_VERSION MCP_CONNECTION_NONBLOCKING CLAUDE_CODE_RESUME_INTERRUPTED_TURN CLAUDE_CODE_RESUME_REASON; do
  [ -z "${!v:-}" ] || BOX_ENV+=("$v=${!v}")
done

CFG="$(jq -nc --arg claude "$CLAUDE" --arg mode "$MODE" --arg wt "$CWD" --arg copy "$COPY" --arg root "$ROOT" --arg state "$STATE" --arg project "$PROJECT_DIR" \
  --arg tools "$TOOLS" --argjson lean "$LEAN" --arg name "$NAME" --arg why "$WHY" --arg tmp "$CTMP" --arg dir "$SCRIPT_DIR" \
  '{claude: $claude, mode: $mode, wt: $wt, copy: $copy, root: $root, state: $state, tools: $tools, lean: $lean, name: $name, why: $why, tmp: $tmp, dir: $dir, project: $project,
    env: ([$ARGS.positional[] | capture("^(?<key>[^=]+)=(?<value>.*)$"; "m")] | from_entries)}' --args -- "${BOX_ENV[@]}")" \
  || die "cannot build the configuration"
[ "$MODE" != soldier ] || cd "$COPY" || die "cannot enter $COPY"
trap - EXIT   # the filter removes CTMP
exec python3 -I "$SCRIPT_DIR/warcamp-filter.py" "$CFG" "$@"
