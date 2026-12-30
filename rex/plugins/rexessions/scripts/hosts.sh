# hosts.sh: sourced by the scripts that reach a host by its label.
# rex resolves host labels, and rex hosts lists them, from the machine it runs
# on, so a picker on another host can't use the Mac's labels. There lib.sh
# exports REXESSIONS_HOSTS, lines of LABEL <tab> ENDPOINT from the Mac's hosts.

# host_labels: print the label of each of the Mac's hosts, one per line.
host_labels() {
    if [[ -n ${REXESSIONS_HOSTS+set} ]]; then
        cut -f1 <<< "$REXESSIONS_HOSTS" | grep -v '^$'
    else
        "$REXESSIONS_REX" --autostart=false --timeout=3s -S "$REXESSIONS_SERVER" hosts --json 2>/dev/null |
            jq -r '.hosts[]?.host.label // empty | select(test("^[^\t\n]+$"))'
    fi
}

# server_for HOST: print the address to pass to -S for HOST: its endpoint in
# REXESSIONS_HOSTS, or the label, which rex resolves on the Mac.
server_for() {
    local label endpoint
    while IFS=$'\t' read -r label endpoint; do
        if [[ $label == "$1" && -n $endpoint ]]; then
            printf '%s\n' "$endpoint"
            return
        fi
    done <<< "${REXESSIONS_HOSTS:-}"
    printf '%s\n' "$1"
}
