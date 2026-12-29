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

# Rows are HOST <tab> SESSION_ID <tab> DISPLAY; HOST is empty for this Mac.
# A host with no sessions gets one row with the ID "new".
session_rows() { # HOST SUFFIX
    jq -r --arg host "$1" --arg suffix "$2" '
        .sessions | sort_by((.label // .session_id) | ascii_downcase) | .[] |
        $host + "\t" + .session_id + "\t" +
        ((.label // .session_id) | gsub("[\u0000-\u001f\u007f]"; " ")) + $suffix
    '
}

host_rows() { # HOST
    local list rows
    list=$("$REXESSIONS_REX" --autostart=false --timeout=3s -S "$1" ls --json 2>/dev/null) || return 0
    if jq -e '(.sessions // []) | length == 0' <<< "$list" >/dev/null 2>&1; then
        rows="$1"$'\tnew\t'"New Session ($1)"
    else
        rows=$(session_rows "$1" " ($1)" <<< "$list") || return 0
    fi
    # One write per host, so rows from hosts answering at once don't interleave.
    printf '%s\n' "$rows"
}

# Local sessions appear at once; each host adds its rows when it answers, and
# hosts that don't answer never appear. fzf shows rows as they arrive.
all_rows() {
    session_rows "" "" <<< "$sessions"
    local host
    while IFS= read -r host; do
        [[ -n $host ]] && host_rows "$host" &
    done <<< "$hosts"
    wait
}

# %q quotes the installed path, including spaces and apostrophes, for Bash.
printf -v preview_command '%q ' /bin/bash "$script_dir/preview.sh"
# Process substitution, so a slow host can't delay closing the picker.
selection=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE= SHELL=/bin/bash fzf \
        --delimiter=$'\t' --with-nth=3.. --no-multi \
        --layout=reverse --border=rounded --prompt='Sessions > ' \
        --header='Enter switch | Esc cancel | Ctrl-/ preview | Ctrl-u/d scroll' \
        --preview="$preview_command {1} {2}" \
        --preview-window="right,$preview_size%,wrap,follow" \
        --bind='ctrl-/:toggle-preview,ctrl-u:preview-half-page-up,ctrl-d:preview-half-page-down' \
        < <(all_rows))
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
