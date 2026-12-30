# lib.sh: sourced by picker.sh and projects.sh, which set client,
# origin_session and origin_block first. Runs in the popup's own Rex terminal;
# never sends commands to the source pane.

export REXESSIONS_REX="${REX_BIN_DIR:+$REX_BIN_DIR/}rex"
export REXESSIONS_ORIGIN_SESSION="$origin_session"
export REXESSIONS_ORIGIN_BLOCK="$origin_block"
export REXESSIONS_POPUP_BLOCK="${REX_BLOCK:-}"
# Rex starts the popup with REX_SERVER set to the socket of the server that
# owns its session: this Mac's, or another host's when REXESSIONS_HOME_SERVER
# (from init.lua) gives the Mac's address. Anything else is asked for, rather
# than a shell's inherited remote default.
inherited_server=${REX_SERVER:-}
unset REX_SERVER REX_CLIENT
rex=("$REXESSIONS_REX" --autostart=false --timeout=3s)
origin_rex=("${rex[@]}")
. "$script_dir/hosts.sh"

cleanup() {
    # Server-side focus only: do not switch the app back after accepting.
    "${origin_rex[@]}" focus -s "$origin_session" "$origin_block" >/dev/null 2>&1 || :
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

if [[ -n ${REXESSIONS_HOME_SERVER:-} ]]; then
    REXESSIONS_SERVER=$REXESSIONS_HOME_SERVER
elif [[ $inherited_server == unix://* ]]; then
    REXESSIONS_SERVER=$inherited_server
else
    identity=$("${rex[@]}" whoami --json 2>&1) || fail "$identity"
    REXESSIONS_SERVER=$(jq -er '.endpoint | select(startswith("unix://"))' <<< "$identity") ||
        fail "could not resolve the local Rex socket"
fi
export REXESSIONS_SERVER
origin_rex=("${rex[@]}" -S "$REXESSIONS_SERVER")
rex+=(-S "$REXESSIONS_SERVER")

if [[ -n ${REXESSIONS_HOME_SERVER:-} ]]; then
    # The popup's session is on this host, so focus goes back through its socket.
    origin_rex=("$REXESSIONS_REX" --autostart=false --timeout=3s ${inherited_server:+-S "$inherited_server"})
    hosts=$("${rex[@]}" hosts --json 2>&1) || fail "could not reach the Mac at $REXESSIONS_SERVER: $hosts"
    REXESSIONS_HOSTS=$(jq -r '
        .hosts[]?.host | select((.label // "") | test("^[^\t\n]+$")) |
        .label + "\t" + ((.endpoints // [])[0] // "")
    ' <<< "$hosts") || fail "could not read the Mac's hosts"
    export REXESSIONS_HOSTS
fi

# known_host HOST: whether HOST is in rex hosts. Asked only after a pick, so
# the list never waits for it.
known_host() {
    "${rex[@]}" hosts --json 2>/dev/null |
        jq -r '.hosts[]?.host.label // empty | select(test("^[^\t\n]+$"))' | grep -qxF -- "$1"
}

# remote_client HOST: print this Rex app's client ID on HOST. The app
# connects to each host separately, with another client ID there, so find it
# by the label the app has on this Mac.
remote_client() {
    local clients label
    clients=$("${rex[@]}" client ls --json 2>&1) || fail "$clients"
    label=$(jq -er --arg id "$client" '.clients[] | select(.client_id == $id) | .info.label' <<< "$clients") ||
        fail "could not find this Rex app"
    clients=$("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$(server_for "$1")" client ls --json 2>&1) ||
        fail "$clients"
    jq -er --arg label "$label" '
        [.clients[] | select(.info.kind == "app" and .info.label == $label and
            (.connection_state // "connected") == "connected")][0].client_id
    ' <<< "$clients" || fail "this Rex app isn't connected to $1"
}

# show HOST SESSION_ID: switch the app to a session on HOST, or on this Mac
# when HOST is empty.
show() {
    local result
    if [[ -z $1 ]]; then
        result=$("${rex[@]}" -C "$client" do session.select "session_id=$2" 2>&1) || fail "$result"
    else
        local id
        id=$(remote_client "$1") || exit 1
        result=$("$REXESSIONS_REX" --autostart=false --timeout=5s -S "$(server_for "$1")" -C "$id" \
            do session.select "session_id=$2" 2>&1) || fail "$result"
    fi
}
