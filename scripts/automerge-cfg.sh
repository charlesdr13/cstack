#!/usr/bin/env bash
# automerge-cfg.sh — tiny TOML reader shared by ship.sh and doctor.sh. Source it.
# Reads stdin; one-line `key = value` only. `#` starts a comment outside quotes;
# both "double" and 'single' quotes work.

am_val() { # $1 key -> raw value of the first matching line, comment stripped
  awk -v k="$1" -v sq="'" '
    { line = $0; sub(/^[ \t]*/, "", line)
      if (index(line, k) != 1) next
      rest = substr(line, length(k) + 1)
      if (rest !~ /^[ \t]*=/) next
      sub(/^[ \t]*=[ \t]*/, "", rest)
      out = ""; q = ""
      for (i = 1; i <= length(rest); i++) {
        c = substr(rest, i, 1)
        if (q != "") { if (c == q) q = ""; out = out c; continue }
        if (c == "\"" || c == sq) { q = c; out = out c; continue }
        if (c == "#") break
        out = out c
      }
      sub(/[ \t]+$/, "", out); print out; exit }'
}

am_arr() { # $1 key -> one unquoted entry per line
  am_val "$1" | grep -oE "\"[^\"]*\"|'[^']*'" | sed 's/^.//; s/.$//'
}

am_bool() { # $1 key -> true | false | unset | bad (case-insensitive, quotes stripped; a repeated key is bad)
  local t v n; t="$(cat)"
  n="$(grep -cE "^[[:space:]]*$1[[:space:]]*=" <<<"$t")"
  [ "$n" -eq 0 ] && { echo unset; return; }
  [ "$n" -gt 1 ] && { echo bad; return; }
  v="$(am_val "$1" <<<"$t")"; v="${v,,}"; v="${v#[\"\']}"; v="${v%[\"\']}"
  case "$v" in true|false) echo "$v" ;; *) echo bad ;; esac
}

am_arr_ok() { # $1 key; fails when present but not a one-line, fully quoted array, or repeated
  local t n v inner; t="$(cat)"
  n="$(grep -cE "^[[:space:]]*$1[[:space:]]*=" <<<"$t")"
  [ "$n" -eq 0 ] && return 0
  [ "$n" -gt 1 ] && return 1
  v="$(am_val "$1" <<<"$t")"
  [[ "$v" == \[*\] ]] || return 1
  inner="$(sed -E "s/\"[^\"]*\"|'[^']*'//g; s/^\[//; s/\]\$//" <<<"$v")"
  [ -z "${inner//[[:space:],]/}" ]
}

glob_match() { # $1 value, remaining globs on stdin
  local v="${1,,}" p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    p="${p,,}"
    # shellcheck disable=SC2254
    case "$v" in $p) return 0 ;; esac
  done
  return 1
}
