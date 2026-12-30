-- Prefix: ctrl+;
rex.bind("ctrl+;>c", "client.tab.new")
rex.bind("ctrl+;>ctrl+c", "client.tab.new")
rex.bind("ctrl+;>t", "client.tab.new")
rex.bind("ctrl+;>ctrl+r", "client.tab.rename")
rex.bind("ctrl+;>z", "pane.zoom")
rex.bind("ctrl+;>v", "pane.split.right")
rex.bind("ctrl+;>s", "pane.split.down")
rex.bind("ctrl+;>e", "pane.split.auto")
rex.unbind("cmd+enter")
rex.bind("ctrl+;>p", "pane.new_floating")
rex.bind("ctrl+;>[", "pane.copy_mode.enter")
rex.bind("ctrl+;>j", "session.next")
rex.bind("ctrl+;>k", "session.previous")
rex.bind("ctrl+;>shift+k", "session.close")
rex.bind("ctrl+;>shift+s", "session.switch")
rex.bind("ctrl+;>r", "session.rename")
rex.bind("ctrl+;>shift+r", "client.config.reload")

rex.bind("ctrl+;>,", "pane.resize", { amount = 20, direction = "left" })
rex.bind("ctrl+;>.", "pane.resize", { amount = 20, direction = "right" })
rex.bind("ctrl+;>-", "pane.resize", { amount = 15, direction = "down" })
rex.bind("ctrl+;>=", "pane.resize", { amount = 15, direction = "up" })

rex.bind("ctrl+'", "com.superlogical.terminal.clear")

local function tmux_window(ctx)
	local view = assert(rex.session.view({ session_id = ctx.session_id }))
	for _, window in ipairs(view.windows or {}) do
		if not ctx.block_id and window.window_id == view.active_window_id then
			return window
		end
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.block_id == ctx.block_id then
					return window
				end
			end
		end
	end
	error("The source pane is no longer in a tab")
end

-- client.tab.goto counts tabs across every session; count only this session's.
rex.action({
	name = "session_tab_goto",
	title = "Go to Tab in Session",
	args = { index = "number" },
	run = function(ctx, args)
		local view = assert(rex.session.view({ session_id = ctx.session_id }))
		local window = (view.windows or {})[args.index]
		if window then
			rex.client.queue("session.select", { session_id = ctx.session_id, window_id = window.window_id })
		end
	end,
})
for index = 1, 9 do
	rex.bind("ctrl+;>" .. index, "session_tab_goto", { index = index })
end

-- Whether Neovim runs in the pane, so ctrl+h/j/k/l go to it and
-- rex-navigator.nvim moves between its windows, handing off to Rex at an edge.
-- Detection follows rex-navigator.nvim's own Rex companion.
local function is_nvim(session_id, block_id)
	local process = rex.block.call(
		"com.superlogical.terminal",
		"process",
		{ session_id = session_id, block_id = block_id }
	)
	if not process then
		return false
	end
	if process.foreground and process.foreground.name == "nvim" then
		return true
	end
	for _, ancestor in ipairs(process.ancestors or {}) do
		if ancestor.name == "nvim" then
			return true
		end
	end
	-- Neovim started by a wrapper: look for it in the foreground process group.
	-- Shell prompts keep signals on, so only raw-mode panes need the ps scan.
	local mode = rex.block.call(
		"com.superlogical.terminal",
		"input_mode",
		{ session_id = session_id, block_id = block_id }
	)
	local pid = process.foreground and process.foreground.pid
	if not pid or (mode and mode.signals == true) then
		return false
	end
	local ps = rex.exec({ "ps", "-A", "-o", "pid=", "-o", "pgid=", "-o", "state=", "-o", "comm=" }, { timeout = 0.5 })
	if not ps or not ps.ok or ps.timed_out then
		return false
	end
	local groups, editors = {}, {}
	for line in ps.stdout:gmatch("[^\r\n]+") do
		local p, group, state, command = line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(.+)$")
		if p then
			groups[tonumber(p)] = group
			if not state:match("^[TXZtxz]") and command:gsub("%s+$", ""):match("([^/]+)$") == "nvim" then
				editors[group] = true
			end
		end
	end
	return editors[groups[pid]] == true
end

-- tmux-style focus: moving back the way you came returns to the pane you left.
-- In these fzf pickers the key goes to fzf instead, to move through the list.
local pickers = { ["Restore minimized pane"] = true, rexessions = true, ["rexessions-projects"] = true }
local came_from = {}
local opposite = { left = "right", right = "left", up = "down", down = "up" }
rex.action({
	name = "focus_back",
	title = "Focus Pane (remember origin)",
	args = { direction = "string", key = "string" },
	run = function(ctx, args)
		local window = tmux_window(ctx)
		local from = ctx.block_id or window.focused_block_id
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				if block.block_id == from and pickers[block.label] then
					return rex.client.queue("pane.send_key", { key = args.key })
				end
			end
		end
		if from and is_nvim(ctx.session_id, from) then
			return rex.client.queue("pane.send_key", { key = args.key })
		end
		local target = came_from[from] and came_from[from][args.direction]
		if not (target and rex.call("session.focus_block", { session_id = ctx.session_id, block_id = target })) then
			assert(rex.call("session.focus_direction", { session_id = ctx.session_id, direction = args.direction }))
		end
		local to = tmux_window({ session_id = ctx.session_id, block_id = from }).focused_block_id
		if to and to ~= from then
			came_from[to] = came_from[to] or {}
			came_from[to][opposite[args.direction]] = from
		end
	end,
})
for key, dir in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
	rex.bind("ctrl+" .. key, "focus_back", { direction = dir, key = "ctrl+" .. key })
end

-- New session in the focused pane's folder, named after it ("home" for ~).
-- A name another session already has is left to Rex's random names.
rex.action({
	name = "new_session_here",
	title = "New Session in This Folder",
	run = function(ctx)
		local home = os.getenv("HOME")
		local dir = home
		local block = ctx.block_id or (ctx.session_id and tmux_window(ctx).focused_block_id)
		local r = block and rex.block.call("com.superlogical.terminal", "pwd", { block_id = block })
		if r and r.pwd then
			local path = r.pwd:gsub("^file://[^/]*", ""):gsub("%%(%x%x)", function(h)
				return string.char(tonumber(h, 16))
			end)
			if path ~= "" then
				dir = path:gsub("(.)/$", "%1")
			end
		end
		local name = dir == home and "home" or dir:match("([^/]+)$") or ""
		-- Same cleanup as fish's _sanitize-tmux-name.
		name = name:gsub("[^%w_-]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
		if name == "" then
			name = nil
		end
		for _, session in ipairs((rex.call("session.list", {}) or {}).sessions or {}) do
			if session.label == name then
				name = nil
				break
			end
		end
		local created = assert(rex.call("session.create", {
			label = name,
			initial_windows = {
				{ layout = rex.layout.block({ flavor = "com.superlogical.terminal.shell", options = { cwd = dir } }) },
			},
		}))
		rex.client.queue("session.select", { session_id = created.session_id })
	end,
})
rex.bind("ctrl+;>n", "new_session_here")
rex.bind("cmd+n", "new_session_here")

-- pane.close does nothing on a tab's last pane, so close the tab instead.
rex.action({
	name = "close_pane_or_tab",
	title = "Close Pane or Tab",
	run = function(ctx)
		local panes = 0
		for _, layer in ipairs(tmux_window(ctx).layers or {}) do
			panes = panes + #(layer.blocks or {})
		end
		rex.client.queue(panes > 1 and "pane.close" or "client.tab.close")
	end,
})
rex.bind("ctrl+;>x", "close_pane_or_tab")

-- Floating minimize/restore.
local function tmux_popup(ctx, window, label, command, size, height)
	size = size or 0.8
	height = height or size
	return assert(rex.session.new_layer({
		session_id = ctx.session_id,
		window_id = window.window_id,
		bounds = { (1 - size) / 2, (1 - height) / 2, size, height },
		focus = true,
		layout = rex.layout.block({
			flavor = "com.superlogical.terminal.shell",
			label = label,
			options = { command = command, exit = { on_completion = true } },
		}),
	}))
end

rex.action({
	name = "tmux_restore_float",
	title = "Restore Floating Pane",
	args = { layer_id = "string" },
	run = function(ctx, args)
		return assert(rex.call("session.set_layer_state", {
			session_id = ctx.session_id,
			layer_id = args.layer_id,
			state = "normal",
			focus = true,
		}))
	end,
})

rex.action({
	name = "tmux_close_float",
	title = "Close Floating Pane",
	args = { layer_id = "string" },
	run = function(ctx, args)
		return assert(rex.call("session.close_layer", {
			session_id = ctx.session_id,
			layer_id = args.layer_id,
		}))
	end,
})

rex.action({
	name = "tmux_minimize_restore",
	title = "Minimize or Restore Floating Pane",
	run = function(ctx)
		local window = tmux_window(ctx)
		local focused = ctx.block_id or window.focused_block_id
		local hidden = {}
		for _, layer in ipairs(window.layers or {}) do
			if layer.kind == "floating" then
				if layer.state == "minimized" then
					hidden[#hidden + 1] = layer
				else
					for _, block in ipairs(layer.blocks or {}) do
						if block.block_id == focused then
							return assert(rex.call("session.set_layer_state", {
								session_id = ctx.session_id,
								layer_id = layer.layer_id,
								state = "minimized",
							}))
						end
					end
				end
			end
		end
		if #hidden == 0 then
			return
		end
		if #hidden == 1 then
			return assert(rex.invoke("tmux_restore_float", { layer_id = hidden[1].layer_id }))
		end
		local rows = {}
		for index, layer in ipairs(hidden) do
			local labels = {}
			for _, block in ipairs(layer.blocks or {}) do
				labels[#labels + 1] = (block.label or block.block_id):gsub("[%c]", " ")
			end
			rows[#rows + 1] = layer.layer_id .. "\t" .. index .. ": " .. table.concat(labels, " | ")
		end
		return tmux_popup(ctx, window, "Restore minimized pane", {
			"/bin/bash",
			"-c",
			[=[
set -e
# ctrl-d closes the highlighted pane and drops its row from this file;
# the picker closes once no rows are left.
export REX_RESTORE_SESSION=$1 REX_RESTORE_ROWS=$(mktemp)
trap 'rm -f "$REX_RESTORE_ROWS" "$REX_RESTORE_ROWS.new"' EXIT
printf '%s\n' "$2" > "$REX_RESTORE_ROWS"
# Ignore global fzf customizations so this picker stays self-contained.
if selected=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null SHELL=/bin/bash \
  fzf --no-multi --delimiter=$'\t' --with-nth=2.. --layout=reverse \
    --prompt='Restore pane > ' --header='Enter: restore | ctrl-d: close | Esc: cancel' \
    --bind 'ctrl-d:execute-silent(rex do -s "$REX_RESTORE_SESSION" tmux_close_float layer_id={1} >/dev/null; grep -vF -- {1} "$REX_RESTORE_ROWS" > "$REX_RESTORE_ROWS.new"; mv "$REX_RESTORE_ROWS.new" "$REX_RESTORE_ROWS")+reload(cat "$REX_RESTORE_ROWS")' \
    --bind 'load:transform([ -s "$REX_RESTORE_ROWS" ] || echo abort)' \
    < "$REX_RESTORE_ROWS"); then
  rex do -s "$1" tmux_restore_float layer_id="${selected%%$'\t'*}"
else
  status=$?
  if [ "$status" -ne 1 ] && [ "$status" -ne 130 ]; then exit "$status"; fi
fi
]=],
			"rex-restore",
			ctx.session_id,
			table.concat(rows, "\n"),
		})
	end,
})
rex.bind("ctrl+;>m", "tmux_minimize_restore")

for key, program in pairs({ b = "btop", d = "lazydocker" }) do
	rex.action({
		name = program .. "_popup",
		title = program,
		run = function(ctx)
			return tmux_popup(ctx, tmux_window(ctx), program, { program }, 0.85)
		end,
	})
	rex.bind("ctrl+;>" .. key, program .. "_popup")
end

-- Quick scripts from ~/.local/bin/quick-scripts, picked and run in a popup.
rex.action({
	name = "quick_scripts_popup",
	title = "Quick Scripts",
	run = function(ctx)
		return tmux_popup(ctx, tmux_window(ctx), "quick-scripts", {
			"fish",
			os.getenv("HOME") .. "/.config/rex/scripts/quick-scripts.fish",
		}, 0.55, 0.6)
	end,
})
rex.bind("ctrl+;>q", "quick_scripts_popup")

-- HAI budget: today's and this month's spend as two bars, in a popup sized to
-- fit them (84×22 cells). Bounds are fractions of the window, so the window's
-- size in cells is worked out from a tiled pane's size and its share of it.
local function window_cells(window)
	for _, layer in ipairs(window.layers or {}) do
		if layer.kind == "tiled" then
			local nodes = { layer.layout }
			while #nodes > 0 do
				local node = table.remove(nodes)
				if node.block_id then
					local ok, size =
						pcall(rex.block.call, "com.superlogical.terminal", "size", { block_id = node.block_id })
					if ok and size.columns and node.rect[3] > 0 and node.rect[4] > 0 then
						return size.columns / (node.rect[3] * layer.bounds[3]),
							size.rows / (node.rect[4] * layer.bounds[4])
					end
				elseif node.split then
					nodes[#nodes + 1] = node.split.before
					nodes[#nodes + 1] = node.split.after
				end
			end
		end
	end
end

rex.action({
	name = "hai_budget_popup",
	title = "HAI Budget",
	run = function(ctx)
		local window = tmux_window(ctx)
		local width, height = 0.6, 0.6
		local columns, rows = window_cells(window)
		if columns then
			width, height = math.min(1, 84 / columns), math.min(1, 20 / rows)
		end
		return tmux_popup(ctx, window, "hai-budget", {
			"/bin/bash",
			os.getenv("HOME") .. "/.config/rex/plugins/hai-budget-popup/run.sh",
		}, width, height)
	end,
})
rex.bind("ctrl+;>a", "hai_budget_popup")

-- URLs from the focused pane’s scrollback, in a floating fuzzy picker.
require("plugins.rex-fzf-url").setup({ key = "ctrl+;>u" })

-- Rexessions: sessions on this Mac and on reachable hosts, with previews (g),
-- and new sessions in project folders, listed over ssh on other hosts (f).
-- Hosts without their own paths use the default ones.
dofile(os.getenv("HOME") .. "/.config/rex/plugins/rexessions/init.lua").setup({
	key = "ctrl+;>g",
	hide = { "quick-terminal" },
	projects = {
		key = "ctrl+;>f",
		-- self = true lists the folder itself.
		-- depth = N lists the folders up to N levels below it (fd's --max-depth):
		-- 1 = only direct subfolders, 2 = direct subfolders and their subfolders.
		paths = {
			{ path = "~/.config", self = true, depth = 1 },
			{ path = "~/dev", depth = 2 },
			{ path = "~", depth = 1 },
			{ path = "~/Documents", self = true, depth = 2 },
			{ path = "~/.local/bin/quick-scripts", self = true, depth = 1 },
		},
		hosts = {
			Chimaera = {
				paths = {
					{ path = "~", self = true },
					{ path = "/opt/services", self = true, depth = 1 },
					{ path = "/mnt/media", self = true, depth = 4 },
				},
			},
		},
	},
})
