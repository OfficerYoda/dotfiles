#!/usr/bin/env bash
# The session picker. Runs in its own Rex terminal; see lib.sh.
set -uo pipefail

client=${1:?client ID required}
origin_session=${2:?session ID required}
origin_block=${3:?source block ID required}
preview_size=${4:-55}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

. "$script_dir/lib.sh"
[[ $preview_size =~ ^[0-9]+$ ]] && ((preview_size > 0 && preview_size < 100)) ||
    fail "preview size must be between 1 and 99"

sessions=$("${rex[@]}" ls --json 2>&1) || fail "$sessions"
jq -e --arg id "$origin_session" 'any(.sessions[]; .session_id == $id)' <<< "$sessions" >/dev/null ||
    fail "the original session is no longer on this server"

# %q quotes the installed paths, including spaces and apostrophes, for Bash.
printf -v preview_command '%q ' /bin/bash "$script_dir/preview.sh"
printf -v rows_command '%q ' /bin/bash "$script_dir/rows.sh"
printf -v delete_command '%q ' /bin/bash "$script_dir/delete.sh"
printf -v rename_command '%q ' /bin/bash "$script_dir/rename.sh"
# Process substitution, so a slow host can't delay closing the picker.
selection=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE= SHELL=/bin/bash fzf \
        --delimiter=$'\t' --with-nth=3.. --no-multi \
        --layout=reverse --border=rounded --prompt='Sessions > ' \
        --header='Enter switch | ctrl-r rename | ctrl-d delete | Esc cancel | Ctrl-/ preview | Ctrl-u scroll up' \
        --preview="$preview_command {1} {2}" \
        --preview-window="right,$preview_size%,wrap,follow" \
        --bind='ctrl-/:toggle-preview,ctrl-u:preview-half-page-up' \
        --bind="ctrl-d:execute-silent($delete_command {1} {2})+reload($rows_command)" \
        --bind="ctrl-r:execute($rename_command {1} {2} {3})+reload($rows_command)" \
        < <(/bin/bash "$script_dir/rows.sh"))
status=$?
case $status in
    0) ;;
    1|130) exit 0 ;;
    *) fail "fzf exited with status $status" ;;
esac
[[ -n $selection ]] || exit 0

host=${selection%%$'\t'*}
rest=${selection#*$'\t'}
target=${rest%%$'\t'*}

if [[ -z $host ]]; then
    jq -e --arg id "$target" 'any(.sessions[]; .session_id == $id)' <<< "$sessions" >/dev/null ||
        fail "the selection is not a session ID from this list"
    # Recheck after the user has spent time in the picker.
    result=$("${rex[@]}" session inspect "$target" --json 2>&1) || fail "$result"
    show "" "$target"
    exit 0
fi

grep -qxF -- "$host" <<< "$hosts" || fail "the selection is not a host from this list"
[[ $target == new || $target == session:* ]] || fail "the selection is not a session ID from this list"
remote=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$host")

if [[ $target == new ]]; then
    # Without -c, a terminal on another host starts in the home directory.
    created=$("${remote[@]}" new home --json 2>&1) || fail "$created"
    target=$(jq -er '.session_id' <<< "$created") || fail "could not create a session on $host"
fi
show "$host" "$target"
