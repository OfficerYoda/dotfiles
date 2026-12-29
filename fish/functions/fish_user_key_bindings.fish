# Somehow this only works when put in this file
# Thanks to pkulak: https://github.com/fish-shell/fish-shell/issues/3011#issuecomment-586615171
bind -M insert \t smart-tab

if functions -q fzf-cd-widget
    bind ctrl-e fzf-cd-widget
    bind -M insert ctrl-e fzf-cd-widget
end
