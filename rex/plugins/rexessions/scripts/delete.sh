#!/usr/bin/env bash
# delete.sh HOST SESSION_ID: ends a session from the picker (ctrl-d). HOST is
# empty for this Mac. The "New Session" rows have no session to end.
set -uo pipefail

host=${1:-}
session=${2:-}
[[ $session == session:* ]] || exit 0
. "$(dirname -- "${BASH_SOURCE[0]}")/hosts.sh"
server=$REXESSIONS_SERVER
[[ -z $host ]] || server=$(server_for "$host")
rex=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$server")
"${rex[@]}" kill "$session" >/dev/null 2>&1 || :
