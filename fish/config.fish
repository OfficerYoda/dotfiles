# Enable vi key bindings in the command line
set -g fish_key_bindings fish_vi_key_bindings

# Disable the greeting message
set -g fish_greeting

# --- 1. ENVIRONMENT VARIABLES ---

# In Fish, 'set -x' is used for exported environment variables.
# You need to manually manage the EDITOR variable for SUDO_EDITOR.
if test -z "$EDITOR"
    set -x EDITOR nvim
end
set -x SUDO_EDITOR "$EDITOR"
set -x BAT_THEME ansi
set -x OMARCHY_PATH /usr/share/omarchy

# --- 2. INITIALIZATION ---

# Use 'status is-interactive' to check if the shell is interactive.
if status is-interactive
    set -l _fish_cache "$HOME/.cache/fish"
    if set -q XDG_CACHE_HOME
        set _fish_cache "$XDG_CACHE_HOME/fish"
    end

    # Enables fzf keybindings:
    # CTRL+R: fzf on history : Fuzzy searches the command history and pastes the selected command.
    # CTRL+T: fzf on files : Pastes the selected file/directory path onto the command line.
    # ALT+C : fzf on directories : Fuzzy searches directories and executes cd to the selection.
    if set -l _bin (command -v fzf)
        set -l _cache "$_fish_cache/fzf.fish"
        if not test -f "$_cache"; or test "$_bin" -nt "$_cache"
            mkdir -p "$_fish_cache"
            $_bin --fish >"$_cache"
        end
        source "$_cache"
        set -x FZF_DEFAULT_OPTS "--preview 'bat --style=numbers --color=always {}'"
    end

    # Mise (formerly asdf) initialization (skip if already activated via vendor conf.d)
    if not functions -q mise; and command -v mise >/dev/null
        mise activate fish | source
    end

    # Starship initialization
    if set -l _bin (command -v starship)
        set -l _cache "$_fish_cache/starship.fish"
        if not test -f "$_cache"; or test "$_bin" -nt "$_cache"
            mkdir -p "$_fish_cache"
            $_bin init fish --print-full-init >"$_cache"
        end
        source "$_cache"
        # starship.toml doesn't define right_format; skip spawning `starship prompt --right`
        function fish_right_prompt
        end
    end

    # Zoxide initialization
    if set -l _bin (command -v zoxide)
        set -l _cache "$_fish_cache/zoxide.fish"
        if not test -f "$_cache"; or test "$_bin" -nt "$_cache"
            mkdir -p "$_fish_cache"
            $_bin init fish >"$_cache"
        end
        source "$_cache"
    end

    # Start tmux for local shells only, if not already inside tmux
    # if command -v tmux >/dev/null && not set -q TMUX && not set -q SSH_CONNECTION && not set -q SSH_CLIENT
    #     if tmux has-session -t home 2>/dev/null
    #         tmux attach -t home
    #     else
    #         cd ~
    #         tmux new-session -s home
    #     end
    # end

    # --- 3. SHELL SETTINGS (from shell) ---

    # History control: HISTSIZE and HISTFILESIZE are automatically managed by fish.
    set -g fish_history_ignore_space

    # Time in ms to wait for a KEY CODE sequence (like Escape codes) to complete
    # Setting this low fixes the "Laggy Esc" which leads to "Accidental Alt" issue
    set -g fish_escape_delay_ms 10
end

if test (uname) = Darwin # Darwin = macOS
    set -x OLLAMA_CONTEXT_LENGTH 32768
end

# --- 4. KEYBINDINGS ---

abbr .. "cd .."
abbr ... "cd ../.."
abbr .... "cd ../../.."
abbr - "cd -"

abbr d docker
abbr doco "docker compose"
abbr docu "docker compose up -d"
abbr docd "docker compose down"
abbr docp "docker compose pull"

abbr g git
abbr gcm "git commit -m"
abbr gcam "git commit -a -m"
abbr gcad "git commit -a --amend"

abbr lg lazygit
abbr ld lazydocker

abbr tmls "tmux ls"

abbr home "cd ~ && clear"
abbr down "cd ~/Downloads"

if test (uname) = Darwin # Darwin = macOS
    abbr ff "open -a \"Zen\""
    abbr airdrop "shortcuts run \"AirDrop File\" -i"

    # pnpm
    set -gx PNPM_HOME "/Users/I767799/.local/share/pnpm"
    if not string match -q -- "$PNPM_HOME/bin" $PATH
        set -gx PATH "$PNPM_HOME/bin" $PATH
    end
    # pnpm end

    abbr ocq --set-cursor='%' 'opencode run --model hai-anthropic/claude-haiku-5-5 %'
else # Linux
    abbr ff zen-browser
    abbr ocq --set-cursor='%' 'opencode run --model openrouter/deepseek/deepseek-v4.1-flash %'
end

abbr oc opencode
abbr occ "opencode --continue"
abbr ocm "opencode mini"
abbr cc claude

abbr cbc fish_clipboard_copy
abbr cbp fish_clipboard_paste

alias bat "bat -pP"
alias cat bat
alias pyright basedpyright
alias pip "uv pip"

alias decompress "tar -xzf"
alias cdi zi

# bind \cf _tmux-project-opener
# bind \cg _tmux-session-switcher

# Created by `pipx` on 2025-12-25 03:06:32
# Modified ym `OfficerYoda` on 2026-01-06 00:57:53
set PATH $PATH $HOME/.local/bin

# bun
set --export BUN_INSTALL "$HOME/.bun"
set --export PATH $BUN_INSTALL/bin $PATH

# opencode
if test -d "$HOME/.opencode/bin"
    fish_add_path "$HOME/.opencode/bin"
end
