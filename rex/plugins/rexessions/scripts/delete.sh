#!/usr/bin/env bash
# delete.sh HOST SESSION_ID: ends a session from the picker (ctrl-d). HOST is
# empty for this Mac. The "New Session" rows have no session to end.
set -uo pipefail

host=${1:-}
session=${2:-}
[[ $session == session:* ]] || exit 0
rex=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "${host:-$REXESSIONS_SERVER}")
"${rex[@]}" kill "$session" >/dev/null 2>&1 || :
