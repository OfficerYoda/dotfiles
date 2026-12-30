#!/usr/bin/env bash
# rename.sh HOST SESSION_ID DISPLAY: renames a session from the picker
# (ctrl-r). fzf hands this script the terminal, and a second fzf with no
# list asks for the name, starting from the current one: Enter renames, Esc
# cancels. HOST is empty for this Mac. An empty or unchanged name changes
# nothing.
set -uo pipefail

host=${1:-}
session=${2:-}
current=${3:-}
current=${current% ($host)}
[[ $session == session:* ]] || exit 0
. "$(dirname -- "${BASH_SOURCE[0]}")/hosts.sh"
server=$REXESSIONS_SERVER
[[ -z $host ]] || server=$(server_for "$host")
rex=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$server")

name=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE= fzf \
    --layout=reverse --border=rounded --no-info --prompt='New name > ' \
    --header="Rename \"$current\"${host:+ on $host} | Enter rename | Esc cancel" \
    --query="$current" --bind='enter:print-query' < /dev/null) || exit 0
[[ -n ${name//[[:space:]]/} && $name != "$current" ]] || exit 0
result=$("${rex[@]}" session rename "$session" "$name" 2>&1) || {
    printf '\n%s\nPress any key to go back.\n' "$result"
    IFS= read -r -s -n 1 || :
}
