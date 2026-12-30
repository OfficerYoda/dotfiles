#!/usr/bin/env bash
# The project picker: pick a folder on this Mac or a host, and open a new
# session there. Runs in its own Rex terminal; see lib.sh.
set -uo pipefail

client=${1:?client ID required}
origin_session=${2:?session ID required}
origin_block=${3:?source block ID required}
export REXESSIONS_PROJECTS=${4:?project paths required}
# On another host: this Mac's rows from init.lua, and the host's label.
if (($# >= 6)); then
    export REXESSIONS_MAC_ROWS=$5 REXESSIONS_HERE=$6
fi
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

. "$script_dir/lib.sh"

# Process substitution, so a slow host can't delay closing the picker.
selection=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE= SHELL=/bin/bash fzf \
        --delimiter=$'\t' --with-nth=4.. --no-multi \
        --layout=reverse --border=rounded --prompt='Projects > ' \
        --header='Enter new session | Esc cancel' --no-preview \
        < <(/bin/bash "$script_dir/project-rows.sh"))
status=$?
case $status in
    0) ;;
    1|130) exit 0 ;;
    *) fail "fzf exited with status $status" ;;
esac
[[ -n $selection ]] || exit 0

host=${selection%%$'\t'*}
rest=${selection#*$'\t'}
dir=${rest%%$'\t'*}
rest=${rest#*$'\t'}
name=${rest%%$'\t'*}
[[ -z $host ]] || known_host "$host" || fail "the selection is not a host from this list"
if [[ -z $host ]]; then
    target=("${rex[@]}")
else
    target=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$(server_for "$host")")
fi

# A name another session on that machine already has is left to Rex's random names.
sessions=$("${target[@]}" ls --json 2>&1) || fail "$sessions"
if [[ -z $name ]] || jq -e --arg name "$name" 'any(.sessions[]; .label == $name)' <<< "$sessions" >/dev/null; then
    name=()
fi
created=$("${target[@]}" new ${name[@]+"${name[@]}"} -c "$dir" --json 2>&1) || fail "$created"
session=$(jq -er '.session_id' <<< "$created") || fail "could not create a session${host:+ on $host}"
show "$host" "$session"
