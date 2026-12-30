#!/usr/bin/env bash
# Prints the picker's rows: HOST <tab> SESSION_ID <tab> DISPLAY, with HOST
# empty for this Mac. A host with no sessions gets one row with the ID "new".
# Local sessions come first; each host adds its rows when it answers, and
# hosts that don't answer never appear. fzf shows rows as they arrive.
# Needs REXESSIONS_REX and REXESSIONS_SERVER from picker.sh.
set -uo pipefail

rex=("$REXESSIONS_REX" --autostart=false --timeout=3s)
. "$(dirname -- "${BASH_SOURCE[0]}")/hosts.sh"

session_rows() { # HOST SUFFIX
    jq -r --arg host "$1" --arg suffix "$2" --arg hide "${REXESSIONS_HIDE:-}" '
        ($hide | split("\n")) as $hidden |
        .sessions | map(select((.label // .session_id) as $name | $hidden | index($name) | not)) |
        sort_by((.label // .session_id) | ascii_downcase) | .[] |
        $host + "\t" + .session_id + "\t" +
        ((.label // .session_id) | gsub("[\u0000-\u001f\u007f]"; " ")) + $suffix
    '
}

host_rows() { # HOST
    local list rows
    list=$("${rex[@]}" -S "$(server_for "$1")" ls --json 2>/dev/null) || return 0
    if jq -e '(.sessions // []) | length == 0' <<< "$list" >/dev/null 2>&1; then
        rows="$1"$'\tnew\t'"New Session ($1)"
    else
        rows=$(session_rows "$1" " ($1)" <<< "$list") || return 0
    fi
    # One write per host, so rows from hosts answering at once don't interleave.
    printf '%s\n' "$rows"
}

# REXESSIONS_REMOTE_ONLY: picker.sh already printed this Mac's rows.
[[ -n ${REXESSIONS_REMOTE_ONLY:-} ]] ||
    "${rex[@]}" -S "$REXESSIONS_SERVER" ls --json 2>/dev/null | session_rows "" ""
while IFS= read -r host; do
    [[ -n $host ]] && host_rows "$host" &
done < <("${rex[@]}" -S "$REXESSIONS_SERVER" hosts --json 2>/dev/null |
    jq -r '.hosts[]?.host.label // empty | select(test("^[^\t\n]+$"))')
wait
