#!/usr/bin/env bash
# warcamp-plan.sh <worktree> — write the plan file the reviewer grades, from the queued row of the piece there.
# docs/specs/<date>-<id>.md with goal, aim, one R line per `must` and Sign-off; a plan that is there is kept.
exec python3 -I "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/warcamp-handout.py" plan "$@"
