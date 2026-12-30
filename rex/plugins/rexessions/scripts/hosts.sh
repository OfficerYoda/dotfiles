# hosts.sh: sourced by the scripts that reach a host by its label.
# server_for HOST: print the address to pass to -S for HOST. rex resolves host
# labels from the hosts of the machine it runs on, so a picker on another host
# can't use the Mac's labels. There lib.sh exports REXESSIONS_HOSTS, lines of
# LABEL <tab> ENDPOINT from the Mac's rex hosts, and the label is used only
# when it has no endpoint there.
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
