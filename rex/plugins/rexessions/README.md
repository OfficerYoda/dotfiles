# Rexessions

A small SessionX-style session picker for [Rex](https://www.superlogical.com/rex),
forked from [omerxx/rexessions](https://github.com/omerxx/rexessions).
A Lua action opens a native floating terminal containing fzf: sessions on the
left, a terminal snapshot on the right. No tmux or background service.

Sessions on this Mac are listed by name. Sessions on the hosts in `rex hosts`
are listed as `name (Host)`, and a host with no sessions shows
`New Session (Host)`, which creates a session named `home` in that host's home
directory. Local sessions appear at once; each host's rows appear when it
answers, and hosts that don't answer within 3 seconds are left out, so a slow
or offline host never delays the picker.

## Requirements

- Rex for macOS with `session.new_layer` and the `session.select` client action.
- `fzf` and `jq` available in your login shell's PATH.
- **Remote Control** enabled in Rex Settings under Rex Server. This permits
  CLI-driven app actions, not only this plugin's session switching.
- For remote hosts, the Rex app must be connected to that host.
- To open the picker from a session on another host, **Tailscale** turned on
  in this Mac's Rex Settings under Rex Server, and `bash`, `fzf`, `jq` and
  `rex` on that host. See [Sessions on other hosts](#sessions-on-other-hosts).

Rex's beta API changes; the installed server's `rex api describe` and the app's
`rex -C CLIENT actions` are the source of truth.

## Install

Keep this directory on the machine running the Rex server. Add to
`~/.config/rex/init.lua`, using its actual absolute path:

```lua
dofile(os.getenv("HOME") .. "/.config/rex/plugins/rexessions/init.lua").setup({
  key = "ctrl+;>g",
})
```

Then, from a Rex terminal:

```sh
rex config check
rex config reload
```

Press **Ctrl+;, then g**, or find **Rexessions: Switch Session** in the command
palette. To launch from a shell, explicitly target the app and source session:

```sh
rex client ls
rex do rexessions -s SESSION -b SOURCE_BLOCK client_id=CLIENT
```

Use the full app ID from `rex client ls`, not a CLI connection ID. For a custom
action, `-C` alone does not replace the caller in `ctx.client_id`; the explicit
`client_id` argument handles this. Keybinding and palette launches need no argument.

## Keys

| Key | Action |
| --- | --- |
| Type | Fuzzy-search session names |
| Up / Down, Ctrl+p / Ctrl+n | Move selection |
| Enter | Switch the originating Rex app to the selection |
| Escape / Ctrl+c | Cancel |
| Ctrl+/ | Toggle preview |
| Ctrl+u | Scroll the preview up |
| Ctrl+r | Rename the highlighted session, on its machine. Asks for the new name, starting from the current one: Enter renames, Esc cancels. |
| Ctrl+d | End the highlighted session, on its machine, and refresh the list. No confirmation; ending the current session also closes the picker. |

Sessions are sorted by name within each machine. Duplicate names
are safe: selection uses the hidden session ID. With no matches, Enter does not
create anything. Reopen the picker to refresh the list.

## Options

```lua
dofile("/absolute/path/to/rexessions/init.lua").setup({
  key = "ctrl+;>g", -- false: command palette / CLI only
  width = 0.8,     -- fraction of the Rex window
  height = 0.75,
  preview = 0.55,  -- fraction of the popup used by the preview
  hide = { "quick-terminal" }, -- session names left out, on every machine
})
```

The action returns immediately; fzf runs in its own terminal rather than keeping
a Lua action waiting. Closing that terminal ends the picker. On normal exit,
the source pane regains server-side focus without switching the app back.

## Sessions on other hosts

The picker also opens from a session on another host, such as one in
`rex hosts`, and stays in that session. Its popup is a terminal in the
session, so it runs on that host:

- init.lua passes the scripts in the popup's command, and they are written to
  `~/.cache/rexessions` on the host (`$XDG_CACHE_HOME/rexessions` when set)
  each time it opens. Nothing is installed there by hand, and the copy always
  matches this Mac's.
- The scripts reach this Mac's Rex server at its Tailscale address, from
  Rex's server status, and the other hosts at their endpoints in this Mac's
  `rex hosts`. The host's own `rex hosts` and configuration are not used.
- The list is the same as on this Mac: this Mac's sessions without a suffix,
  and every host's, including the one the popup is on, as `name (Host)`.
- If this Mac doesn't answer, the popup says so and nothing is listed.

The project picker works the same way. init.lua lists this Mac's folders
before the popup opens, the host the popup runs on lists its own folders
without ssh, and other hosts are listed over ssh from that host, so they need
ssh access from there.

## Project picker

With the `projects` option, a second action, **Rexessions: New Session in
Project**, lists folders on this Mac and on the hosts in `rex hosts`, like a
tmux project opener. Enter creates a session in the folder, on its machine,
and switches the app to it. The session is named after the folder, cleaned to
letters, digits, `_` and `-` (`home` for the home directory); if that machine
already has a session with the name, Rex picks a random one.

```lua
projects = {
  key = "ctrl+;>f",      -- false: command palette only
  paths = {              -- this Mac, and hosts without their own paths
    { path = "~/.config", self = true, depth = 1 },
    { path = "~/dev", depth = 2 },
  },
  hosts = {
    Chimaera = {
      ssh = "chimaera",  -- default: the host's label in lowercase
      paths = { { path = "~", self = true }, { path = "/opt/services", self = true, depth = 1 } },
    },
  },
},
```

`self = true` lists the folder itself; `depth = N` lists the folders up to
N levels below it, as fd's `--max-depth`: 1 is only the direct subfolders. A leading `~` is the home
directory of the machine the folder is on. Folders come from `fd -L --type d`,
or `fdfind`, or `find` without hidden folders. Other hosts are listed over
`ssh -o BatchMode=yes -o ConnectTimeout=3`, so they need key-based ssh access;
hosts that don't answer are left out, and this Mac's folders never wait for
them.

## Scope and limitations

- No rename. Creating a session in a folder needs the project picker.
- Preview is plain text, refreshed when selection changes, not a live terminal.
  It shows the newest 200 lines from the active window's focused terminal,
  falling back to another terminal in that window. The current session previews
  the original pane instead of the picker.
- Rex capture reads the whole scrollback before the last 200 lines are displayed.
  Very large histories can therefore make previews slower.
- Floating layers belong to the session window and are visible to other clients
  viewing it. A picker retains the client that launched it.
- Repeated launches reuse this client's open popup until the configuration is
  reloaded. Close an existing picker before reloading configuration.
- The picker isolates itself from `FZF_DEFAULT_OPTS` and `FZF_DEFAULT_OPTS_FILE`
  so shell-specific tmux, selection, and output settings cannot break it.
- Error messages remain visible until a key is pressed. If switching is refused,
  enable Remote Control yourself; the plugin never changes that setting.

Rex supplies `REX_BIN_DIR` in its terminals. The scripts use that binary rather
than an unrelated `rex` on PATH, and pin local CLI calls to the local Unix socket.
The source terminal's running program receives no injected commands.

## Tests

Python is only needed for tests; LuaJIT checks compatibility with Rex's Lua 5.1.

```sh
luajit tests/init.lua "$PWD"
python3 -m unittest discover -s tests -p 'test_*.py' -v
bash -n scripts/*.sh
```

The automated tests mock Rex and fzf; they do not alter running sessions.

## References

- [Rex Lua API](https://www.superlogical.com/rex/docs/reference/lua)
- [Floating layers](https://www.superlogical.com/rex/docs/reference/api#sessionnew_layer)
- [Client actions and Remote Control](https://www.superlogical.com/rex/docs/customize/actions#calling-other-actions)
- [fzf previews](https://github.com/junegunn/fzf#preview-window)
- [SessionX](https://github.com/omerxx/tmux-sessionx), the interaction model
- [rex-fzf-url](https://github.com/devert/rex-fzf-url), a working example of fzf in Rex
