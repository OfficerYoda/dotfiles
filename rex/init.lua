-- Prefix: ctrl+;
rex.bind("ctrl+;>c", "client.tab.new")
rex.bind("ctrl+;>ctrl+c", "client.tab.new")
rex.bind("ctrl+;>ctrl+r", "client.tab.rename")
rex.bind("ctrl+;>z", "pane.zoom")
rex.bind("ctrl+;>v", "pane.split.right")
rex.bind("ctrl+;>s", "pane.split.down")
rex.bind("ctrl+;>p", "pane.new_floating")
rex.bind("ctrl+;>[", "pane.copy_mode.enter")
rex.bind("ctrl+;>shift+j", "session.next")
rex.bind("ctrl+;>shift+k", "session.previous")
rex.bind("ctrl+;>shift+s", "session.switch")
rex.bind("ctrl+;>r", "session.rename")
rex.bind("ctrl+;>shift+r", "client.config.reload")

rex.bind("ctrl+;>,", "pane.resize", { amount = 20, direction = "left" })
rex.bind("ctrl+;>.", "pane.resize", { amount = 20, direction = "right" })
rex.bind("ctrl+;>-", "pane.resize", { amount = 7, direction = "down" })
rex.bind("ctrl+;>=", "pane.resize", { amount = 7, direction = "up" })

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

-- tmux-style focus: moving back the way you came returns to the pane you left.
local came_from = {}
local opposite = { left = "right", right = "left", up = "down", down = "up" }
rex.action({
	name = "focus_back",
	title = "Focus Pane (remember origin)",
	args = { direction = "string" },
	run = function(ctx, args)
		local from = ctx.block_id or tmux_window(ctx).focused_block_id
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
	rex.bind("ctrl+" .. key, "focus_back", { direction = dir })
end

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
local function tmux_popup(ctx, window, label, command)
	return assert(rex.session.new_layer({
		session_id = ctx.session_id,
		window_id = window.window_id,
		bounds = { 0.1, 0.1, 0.8, 0.8 },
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
# Ignore global fzf customizations so this picker stays self-contained.
if selected=$(printf '%s\n' "$2" | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null \
  fzf --no-multi --delimiter=$'\t' --with-nth=2.. --layout=reverse \
    --prompt='Restore pane > ' --header='Enter: restore | Esc: cancel'); then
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

rex.action({
	name = "btop_popup",
	title = "btop",
	run = function(ctx)
		return tmux_popup(ctx, tmux_window(ctx), "btop", { "btop" })
	end,
})
rex.bind("ctrl+;>b", "btop_popup")

-- URLs from the focused pane’s scrollback, in a floating fuzzy picker.
require("plugins.rex-fzf-url").setup({ key = "ctrl+;>u" })

-- Rexessions: sessions on this Mac and on reachable hosts, with previews.
dofile(os.getenv("HOME") .. "/.config/rex/plugins/rexessions/init.lua").setup({ key = "ctrl+;>g" })
