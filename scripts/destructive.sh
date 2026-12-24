#!/usr/bin/env bash
# destructive.sh — does SQL, or a commit range, destroy or rewrite existing data?
#
#   destructive.sh sql <file>... | diff <repo> <base> <head>
#
# Prints `<file>:<line>: <what>` per finding. Exit 0 none, 1 found, 2 cannot tell. Needs python3.
command -v python3 >/dev/null 2>&1 || { echo "destructive.sh: cannot tell: python3 is required" >&2; exit 2; }
exec python3 -I "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/destructive.py" "$@"
