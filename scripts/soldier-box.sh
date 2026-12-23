#!/usr/bin/env bash
# soldier-box.sh — sourced by soldier-lane.sh and warcamp-claude.sh: the box a soldier's claude runs in,
# its settings file and its environment. The caller defines die().

box_lines() { local f="$1"; shift; if [ -f "$f" ]; then grep -v '^[[:space:]]*$' "$f" || true; else printf '%s\n' "$@"; fi; }
box_arr() { jq -Rn '[inputs | select(length > 0)] | unique'; }

box_hosts() { # box_hosts WH -> the hosts the box may reach, one per line
  box_lines "$1/hosts" registry.npmjs.org index.crates.io static.crates.io pypi.org files.pythonhosted.org
}
box_check_hosts() { # box_check_hosts WH HOSTS
  local h
  while IFS= read -r h; do
    h="${h,,}"; h="${h%.}"
    [[ -z "$h" || "$h" =~ ^[a-z0-9*.-]+$ ]] || die "host '$h' in $1/hosts is not a plain host name"
    case "$h" in *'*'*|github.com|*.github.com|githubusercontent.com|*.githubusercontent.com)
      die "host '$h' in $1/hosts would reach GitHub" ;; esac
  done <<<"$2"
}

# claude-implementer's body, without its front matter. Plugins do not load in the lock, so the newest installed
# ponytail skill goes in as text where the body asks for it by name (at the end, should that line be reworded)
box_implementer() {
  local impl="$1/../agents/claude-implementer.md" body='f >= 2 { print } /^---$/ { f++ }' skill pony=""
  skill="$(printf '%s\n' "$HOME"/.claude/plugins/cache/ponytail/ponytail/*/skills/ponytail/SKILL.md | sort -V | tail -n 1)"
  [ ! -r "$skill" ] || pony="$(awk "$body" "$skill")"
  if [ -z "$pony" ]; then awk "$body" "$impl"; return; fi
  awk "$body" "$impl" | PONY="$pony" awk '
    /^If a skill named `ponytail` is available/ { print ENVIRON["PONY"]; done = skip = 1 }
    skip && $0 != "" { next }
    { skip = 0; print }
    END { if (!done) print "\n" ENVIRON["PONY"] }'
}

# box_settings WH HOSTS COPY CACHE DIR ROOT TMP GITDATA -> the settings file on stdout.
# COPY is what the soldier may write; TMP and GITDATA are readable; every top folder that is not the system's is hidden.
box_settings() {
  local wh="$1" hosts="$2" copy="$3" cache="$4" dir="$5" root="$6" tmp="$7" gitdata="$8" deny allow
  # /run and /tmp whole: tmux, X11, ssh-agent, Docker, the system bus and others all listen there, and each runs things outside
  # every other disk too, and /var (its tmp and crash dumps are the user's): any top folder that is not on this list. DIR's and ROOT's go in by name, in case one sits in a system folder
  deny="$({ local d; for d in /*/ /.[!.]*/; do d="${d%/}"; [ -d "$d" ] || continue
      case "$d" in /bin|/boot|/dev|/etc|/lib|/lib32|/lib64|/libx32|/lib*.usr-is-merged|/opt|/proc|/root|/sbin|/snap|/sys|/usr) ;; *) echo "$d" ;; esac; done
    echo "$HOME"; echo "/$(cut -d/ -f2 <<<"$dir")"; echo "/$(cut -d/ -f2 <<<"$root")"; echo /run; echo /tmp; } | box_arr)"
  allow="$({ echo "$copy"; echo "$gitdata"; echo "$tmp"; echo "$cache"
    # the browsers only: Playwright MCP keeps profiles with saved logins (mcp-*) beside them
    local p; for p in "$HOME"/.cache/ms-playwright/{chromium,chromium_headless_shell,firefox,webkit,ffmpeg}-[0-9]*/; do [ ! -d "$p" ] || readlink -f "$p"; done
    while IFS= read -r p; do [ -e "$HOME/$p" ] && echo "$HOME/$p"; done < <(box_lines "$wh/read-paths" .cargo/bin .rustup .bun .local/bin .local/share/uv/python)
    # node and npm are often links into a versioned install under the home; show that install only, never a shared folder like ~/.local.
    # Every node on PATH: the first can be a launcher (vite-plus) that hides the real one
    local home; home="$(readlink -f "$HOME")"
    while IFS= read -r p; do p="$(readlink -f "$p")"
      [[ "$p" =~ ^"$home"/(.*/)?(node-v[0-9][^/]*|v[0-9.]+)/bin/node$ ]] && echo "${p%/bin/node}"
    done < <(type -aP node)
  } | box_arr)"
  # allowAllUnixSockets: the sandbox cannot install its socket filter on some Ubuntu versions; the read denials hide the sockets instead.
  # Rule paths need a double slash for an absolute path, and Edit covers the Write tool too.
  jq -n --arg c "$copy" --arg cache "$cache" --arg wh "$wh" --argjson hosts "$(box_arr <<<"$hosts")" \
    --argjson deny "$deny" --argjson allow "$allow" '{
    permissions: {allow: ["Bash", "Read(/\($c)/**)", "Edit(/\($c)/**)"]},
    sandbox: {enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true,
      network: {allowedDomains: $hosts, strictAllowlist: true, allowAllUnixSockets: true},
      filesystem: {allowWrite: [$cache], denyWrite: [$wh], denyRead: $deny, allowRead: $allow}}}'
}

# box_env TMP CACHE -> BOX_ENV, everything a soldier's claude gets (use with env -i)
box_env() {
  # package tools keep their cache under the hidden home; give them one of their own.
  # Never XDG_CACHE_HOME: claude writes there itself, outside the sandbox, and a soldier could plant a link in it.
  # bun has a second cache, always under the home; it spins forever when that is a link to a hidden folder, so it is off
  BOX_ENV=(HOME="$HOME" USER="${USER:-$(id -un)}" LANG="${LANG:-C.UTF-8}" TERM="${TERM:-dumb}" PATH="$PATH" TMPDIR="$1"
    UV_CACHE_DIR="$2/uv" BUN_INSTALL_CACHE_DIR="$2/bun" BUN_RUNTIME_TRANSPILER_CACHE_PATH=0 npm_config_cache="$2/npm"
    # cargo's own folder is gone after every command, so it would download each crate again; BUN_CAPPED: a bun wrapper that wants the user bus steps aside
    CARGO_HOME="$2/cargo" BUN_CAPPED=1
    # an @path in a message, and the memory folder claude offers, both reach the hidden home
    CLAUDE_CODE_DISABLE_ATTACHMENTS=1 CLAUDE_CODE_DISABLE_AUTO_MEMORY=1)
  [ ! -d "$HOME/.cache/ms-playwright" ] || BOX_ENV+=(PLAYWRIGHT_BROWSERS_PATH="$(readlink -f "$HOME/.cache/ms-playwright")")
}
