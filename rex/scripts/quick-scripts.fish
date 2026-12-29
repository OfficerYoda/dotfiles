#!/usr/bin/env fish
# Runs in the ctrl+;>q popup: pick quick scripts (tab selects several), run
# them one after another here, then wait for a key so the output stays readable.
set -l scripts_dir ~/.local/bin/quick-scripts

set -l all_scripts (fd . $scripts_dir --max-depth 1 --type f --type l --extension fish --exec basename | sort)
set -l selected (printf "%s\n" $all_scripts |
    fzf --reverse --no-preview --multi --header "Select script(s) to run | Tab select | Esc cancel")
or exit 0

clear
for script in $selected
    echo "Running script $script"
    echo
    fish $scripts_dir/$script
    echo
end
read -n 1 -P "Press any key to close..."
