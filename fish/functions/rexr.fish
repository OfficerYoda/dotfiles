function rexr --description "Rename the current Rex session to the current folder name"
    set -l name (basename $PWD)
    test "$PWD" = "$HOME"; and set name home
    set -l current (rex whoami --json | jq -r .session_id)
    if rex ls --json | jq -e --arg name $name --arg id $current 'any(.sessions[]; .label == $name and .session_id != $id)' >/dev/null
        echo "rexr: another session is already called '$name'" >&2
        return 1
    end
    rex session rename $name
end
