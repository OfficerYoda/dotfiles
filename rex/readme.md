# Rex configuration

Source of truth: [`init.lua`](init.lua). Based on
[omerxx/dotfiles/rex](https://github.com/omerxx/dotfiles/tree/master/rex),
trimmed down. Rex's built-in shortcuts stay unless overridden here.

Check and reload with `rex config check` and `rex config reload` (or
`Ctrl+;` then `Shift+R`). `rex keymap` lists the loaded bindings.

## Prefix: Ctrl+;

| After `Ctrl+;` | Action |
| --- | --- |
| `c` / `Ctrl+c` / `t` | New tab |
| `n` | New session in the focused pane's folder, named after it (`home` for `~`); a name that's taken gets Rex's random name. `Cmd+N` does the same. |
| `Ctrl+r` | Rename tab |
| `1`–`9` | Go to that tab in the current session |
| `v` / `s` | Split right / down |
| `e` | Split where there's most room (`Cmd+Enter` is unbound) |
| `z` | Toggle zoom |
| `x` | Close pane; closes the tab if it's the last pane |
| `,` / `.` | Resize left / right by 20 |
| `-` / `=` | Resize down / up by 7 |
| `p` | New floating pane |
| `b` | btop in a floating pane (85% × 85%); `q` closes it |
| `d` | lazydocker in a floating pane (85% × 85%); `q` closes it |
| `a` | HAI budget: today's and this month's spend as two bars, refreshed every 30 s; any key closes it. Code in `plugins/hai-budget-popup` |
| `q` | Quick scripts from `~/.local/bin/quick-scripts` in a floating pane: Tab selects several, Enter runs them there one after another, any key closes it afterwards |
| `m` | Minimize the focused floating pane, or restore one (fzf picker if several; `Ctrl+D` in the picker closes the highlighted pane) |
| `[` | Copy mode (vim motions, `v` select, `y` copy, `q` quit) |
| `u` | URL picker for the focused pane's scrollback ([rex-fzf-url](https://github.com/devert/rex-fzf-url)) |
| `g` | Session picker with previews, including sessions on reachable hosts as `name (Host)`; in the picker `Ctrl+R` renames and `Ctrl+D` ends the highlighted session (`plugins/rexessions`, forked from [rexessions](https://github.com/omerxx/rexessions)) |
| `f` | Project picker: folders on this Mac and, over ssh, on reachable hosts; Enter opens a new session there, named after the folder. Paths per host are set in `init.lua` |
| `Shift+J` / `Shift+K` | Next / previous session |
| `Shift+S` | Built-in session switcher |
| `r` | Rename session |
| `Shift+R` | Reload configuration |

## Without prefix

| Key | Action |
| --- | --- |
| `Ctrl+h/j/k/l` | Focus pane left / down / up / right; going back returns to the pane you came from. In the restore and session pickers the key goes to fzf instead (`Ctrl+j/k` move through the list) |
| `Ctrl+'` | Clear screen and scrollback |

`Ctrl+h/j/k/l` are taken from the terminal (backspace, newline, kill line,
clear screen).

## Dependencies

`fzf` and `jq`. The session picker (`o`) needs **Remote Control** enabled in
Rex Settings → Rex Server.

`plugins/rex-fzf-url` has a local patch: the "No URLs found" popup is larger
and centered so Rex's floating-pane toolbar doesn't cover it.
