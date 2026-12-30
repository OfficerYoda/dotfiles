#!/usr/bin/env bash
# Prints the project picker's rows: HOST <tab> DIR <tab> NAME <tab> DISPLAY,
# with HOST empty for this Mac. NAME is the session name for DIR: "home" for
# the home directory, else the folder name cleaned like _sanitize-tmux-name.
# This Mac's folders come first; each host adds its rows when it answers over
# ssh, and hosts that don't answer never appear.
# Needs REXESSIONS_REX, REXESSIONS_SERVER and REXESSIONS_PROJECTS (see
# init.lua) from projects.sh. On another host, projects.sh also sets
# REXESSIONS_MAC_ROWS, this Mac's rows from init.lua, and REXESSIONS_HERE,
# the label of the host the popup runs on, which is listed without ssh.
# REXESSIONS_MAC_ONLY=1, from init.lua, prints only this Mac's rows.
set -uo pipefail

. "$(dirname -- "${BASH_SOURCE[0]}")/hosts.sh"

# quote PATH: the path as a word for sh, with a leading ~ meaning $HOME.
quote() {
    local p=$1 prefix= q="'\\''"
    if [[ $p == "~" || $p == "~/"* ]]; then
        prefix='"$HOME"'
        p=${p#\~}
    fi
    printf "%s'%s'" "$prefix" "${p//\'/$q}"
}

# script HOST: a sh script that prints the home directory, then the folders
# of HOST's paths, or of the default paths when HOST has none of its own.
script() {
    local kind host self min max path found=
    cat <<'EOF'
printf '%s\n' "$HOME"
l() {
    d=$4
    [ -d "$d" ] || return 0
    [ "$1" = 1 ] && printf '%s\n' "$d"
    [ "$3" -gt 0 ] || return 0
    if command -v fd >/dev/null 2>&1; then
        fd -L --min-depth "$2" --max-depth "$3" --type d . "$d"
    elif command -v fdfind >/dev/null 2>&1; then
        fdfind -L --min-depth "$2" --max-depth "$3" --type d . "$d"
    else
        # Like fd, leave out hidden folders.
        (cd "$d" && find -L . -mindepth "$2" -maxdepth "$3" -type d ! -path '*/.*') |
            while IFS= read -r p; do printf '%s\n' "$d${p#.}"; done
    fi | sed 's:/*$::'
}
EOF
    for want in "$1" "*"; do
        while IFS=$'\t' read -r kind host self min max path; do
            [[ $kind == paths && $host == "$want" ]] || continue
            printf 'l %s %s %s %s\n' "$self" "$min" "$max" "$(quote "$path")"
            found=1
        done <<< "$REXESSIONS_PROJECTS"
        [[ -n $found ]] && return
    done
}

# rows HOST SUFFIX: turn the script's output into rows.
rows() {
    awk -v host="$1" -v suffix="$2" '
        NR == 1 { home = $0; next }
        index($0, "\t") || $0 == "" || seen[$0]++ { next }
        {
            dir = $0
            display = dir
            if (dir == home) display = "~"
            else if (index(dir, home "/") == 1) display = "~" substr(dir, length(home) + 1)
            if (dir == home) name = "home"
            else {
                name = dir
                sub(/.*\//, "", name)
                gsub(/[^A-Za-z0-9_-]+/, "-", name)
                gsub(/^-+|-+$/, "", name)
            }
            print host "\t" dir "\t" name "\t" display suffix
        }
    '
}

host_rows() { # HOST
    local target out kind h t
    if [[ $1 == "${REXESSIONS_HERE:-}" ]]; then
        out=$(script "$1" | sh -s 2>/dev/null) || return 0
    else
        target=$(tr '[:upper:]' '[:lower:]' <<< "$1")
        while IFS=$'\t' read -r kind h t; do
            [[ $kind == ssh && $h == "$1" ]] && target=$t
        done <<< "$REXESSIONS_PROJECTS"
        out=$(script "$1" | ssh -o BatchMode=yes -o ConnectTimeout=3 -- "$target" sh -s 2>/dev/null) || return 0
    fi
    out=$(rows "$1" " ($1)" <<< "$out")
    # One write per host, so rows from hosts answering at once don't interleave.
    [[ -n $out ]] && printf '%s\n' "$out"
}

if [[ -n ${REXESSIONS_MAC_ROWS+set} ]]; then
    [[ -z $REXESSIONS_MAC_ROWS ]] || printf '%s\n' "$REXESSIONS_MAC_ROWS"
else
    script "" | sh -s 2>/dev/null | rows "" ""
fi
[[ -z ${REXESSIONS_MAC_ONLY:-} ]] || exit 0
while IFS= read -r host; do
    [[ -n $host ]] && host_rows "$host" &
done < <(host_labels)
wait
