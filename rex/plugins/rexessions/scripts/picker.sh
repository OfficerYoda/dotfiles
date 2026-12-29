#!/usr/bin/env bash
# Runs in its own Rex terminal; never sends commands to the source pane.
set -uo pipefail

client=${1:?client ID required}
origin_session=${2:?session ID required}
origin_block=${3:?source block ID required}
preview_size=${4:-55}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

export REXESSIONS_REX="${REX_BIN_DIR:+$REX_BIN_DIR/}rex"
export REXESSIONS_ORIGIN_SESSION="$origin_session"
export REXESSIONS_ORIGIN_BLOCK="$origin_block"
export REXESSIONS_POPUP_BLOCK="${REX_BLOCK:-}"
# Start from the local server, not a shell's inherited remote default.
unset REX_SERVER REX_CLIENT
rex=("$REXESSIONS_REX" --autostart=false --timeout=3s)

cleanup() {
    # Server-side focus only: do not switch the app back after accepting.
    "${rex[@]}" focus -s "$origin_session" "$origin_block" >/dev/null 2>&1 || :
}
trap cleanup EXIT
trap 'exit 0' HUP INT TERM

fail() {
    printf 'rexessions: %s\n' "$*" >&2
    if [[ -t 0 ]]; then
        printf '\nPress any key to close.\n' >&2
        IFS= read -r -s -n 1 || :
    fi
    exit 1
}

command -v "$REXESSIONS_REX" >/dev/null 2>&1 || fail "rex not found"
command -v fzf >/dev/null 2>&1 || fail "fzf not found in the login shell PATH"
command -v jq >/dev/null 2>&1 || fail "jq not found in the login shell PATH"
[[ $preview_size =~ ^[0-9]+$ ]] && ((preview_size > 0 && preview_size < 100)) ||
    fail "preview size must be between 1 and 99"

identity=$("${rex[@]}" whoami --json 2>&1) || fail "$identity"
REXESSIONS_SERVER=$(jq -er '.endpoint | select(startswith("unix://"))' <<< "$identity") ||
    fail "could not resolve the local Rex socket"
export REXESSIONS_SERVER
rex+=(-S "$REXESSIONS_SERVER")

sessions=$("${rex[@]}" ls --json 2>&1) || fail "$sessions"
jq -e --arg id "$origin_session" 'any(.sessions[]; .session_id == $id)' <<< "$sessions" >/dev/null ||
    fail "the original session is no longer on this server"
hosts=$("${rex[@]}" hosts --json 2>/dev/null | jq -r '.hosts[]?.host.label // empty | select(test("^[^\t\n]+$"))')

# %q quotes the installed paths, including spaces and apostrophes, for Bash.
printf -v preview_command '%q ' /bin/bash "$script_dir/preview.sh"
printf -v rows_command '%q ' /bin/bash "$script_dir/rows.sh"
printf -v delete_command '%q ' /bin/bash "$script_dir/delete.sh"
# Process substitution, so a slow host can't delay closing the picker.
selection=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE= SHELL=/bin/bash fzf \
        --delimiter=$'\t' --with-nth=3.. --no-multi \
        --layout=reverse --border=rounded --prompt='Sessions > ' \
        --header='Enter switch | ctrl-d delete | Esc cancel | Ctrl-/ preview | Ctrl-u scroll up' \
        --preview="$preview_command {1} {2}" \
        --preview-window="right,$preview_size%,wrap,follow" \
        --bind='ctrl-/:toggle-preview,ctrl-u:preview-half-page-up' \
        --bind="ctrl-d:execute-silent($delete_command {1} {2})+reload($rows_command)" \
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
    result=$("${rex[@]}" -C "$client" do session.select "session_id=$target" 2>&1) ||
        fail "$result"
    exit 0
fi

grep -qxF -- "$host" <<< "$hosts" || fail "the selection is not a host from this list"
[[ $target == new || $target == session:* ]] || fail "the selection is not a session ID from this list"
remote=("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$host")

# The app connects to each host separately, with another client ID there.
# Find it by the label the app has on this Mac.
clients=$("${rex[@]}" client ls --json 2>&1) || fail "$clients"
app_label=$(jq -er --arg id "$client" '.clients[] | select(.client_id == $id) | .info.label' <<< "$clients") ||
    fail "could not find this Rex app"
clients=$("${remote[@]}" client ls --json 2>&1) || fail "$clients"
remote_client=$(jq -er --arg label "$app_label" '
    [.clients[] | select(.info.kind == "app" and .info.label == $label and
        (.connection_state // "connected") == "connected")][0].client_id
' <<< "$clients") || fail "this Rex app isn't connected to $host"

if [[ $target == new ]]; then
    # Without -c, a terminal on another host starts in the home directory.
    created=$("${remote[@]}" new home --json 2>&1) || fail "$created"
    target=$(jq -er '.session_id' <<< "$created") || fail "could not create a session on $host"
fi
result=$("${remote[@]}" -C "$remote_client" do session.select "session_id=$target" 2>&1) ||
    fail "$result"
