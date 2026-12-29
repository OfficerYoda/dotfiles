function copypath --description 'Copy absolute path(s) of files or directories to the clipboard'
    set -l targets $argv
    if test (count $targets) -eq 0
        set targets .
    end

    set -l abs_paths
    for target in $targets
        if test -e "$target"; or test -L "$target"
            set -a abs_paths (realpath -- "$target")
        else
            echo "Error: '$target' not found." >&2
            return 1
        end
    end

    printf '%s' (string join \n -- $abs_paths | string collect) | fish_clipboard_copy
    or return $status

    echo "Copied path to clipboard:"
    printf '  %s\n' $abs_paths
end
