local root = assert(arg[1], "pass the absolute project directory")
local plugin = dofile(root .. "/init.lua")
local action, binding, created, focused, view, execs, status, remote
local checks = 0
local function check(value, message)
  assert(value, message)
  checks = checks + 1
end
local function rejects(fn, message)
  local ok, err = pcall(fn)
  check(not ok and tostring(err):find(message, 1, true), tostring(err))
end
local function reset()
  created, focused, binding, execs, remote = {}, {}, nil, {}, false
  status = { tailscale = { https = { url = "https://mac-rex.example.ts.net" } } }
  view = {
    active_window_id = "window:one",
    windows = {{
      window_id = "window:one", focused_block_id = "block:source",
      layers = {{ kind = "tiled", blocks = {{ block_id = "block:source" }} }},
    }},
  }
  rex = {
    action = function(a) action = a end,
    bind = function(key, name) binding = { key, name } end,
    layout = { block = function(b) return { block = b } end },
    call = function(method, args)
      if method == "session.list" then
        check(not remote, "remote popups must not list the host's sessions as the Mac's")
        return { sessions = {
          { session_id = "session:b", label = "beta" }, { session_id = "session:a", label = "Alpha\tx" },
          { session_id = "session:c" },
        } }
      end
      check(method == "client.inspect" and not remote, "inspect the client locally only for a Mac session")
      return { client = { info = { kind = args.client_id == "client:cli" and "cli" or "app" } } }
    end,
    -- Rex 1.0 has no rex.client.inspect, only queue.
    client = { queue = function() end },
    exec = function(argv, opts)
      execs[#execs + 1] = argv
      if argv[1] == "/bin/bash" then
        check(argv[2]:sub(-24) == "/scripts/project-rows.sh" and opts.env.REXESSIONS_MAC_ONLY == "1", "Mac folders only")
        return { ok = true, stdout = "\t/mac/dev\tdev\t~/dev\n" }
      end
      local method, encoded = argv[6], argv[7]
      if method == "client.inspect" then
        return { ok = true, stdout = { client = { info = {
          kind = encoded.client_id == "client:cli" and "cli" or "app" } } } }
      end
      return { ok = true, stdout = status }
    end,
    json = { decode = function(text) return text end, encode = function(value) return value end },
    session = {
      view = function(args)
        check(args.session_id == "session:source", "must scope the source session")
        return view
      end,
      new_layer = function(args)
        created[#created + 1] = args
        local id = "block:popup" .. #created
        view.windows[1].layers[#view.windows[1].layers + 1] = {
          kind = "floating", blocks = {{ block_id = id }},
        }
        return { layer_id = "layer:popup", block_ids = { id } }
      end,
      focus_block = function(args)
        focused[#focused + 1] = args.block_id
        return { revision = 1 }
      end,
    },
  }
end
local ctx = { session_id = "session:source", client_id = "client:one", block_id = "block:source" }

reset()
plugin.setup()
check(#created == 0, "setup must not open anything")
check(binding[1] == "ctrl+;>g" and binding[2] == "rexessions", "default binding")
check(action.name == "rexessions", "action name")
local layer = action.run(ctx)
local request = created[1]
check(request.session_id == ctx.session_id and request.window_id == "window:one", "explicit target")
check(request.focus == true and request.layout.block.options.exit.on_completion, "focus and cleanup")
check(math.abs(request.bounds[1] - 0.1) < 0.0001 and request.bounds[3] == 0.8, "centered width")
local cmd = request.layout.block.options.command
check(cmd[1] == "/bin/bash" and cmd[2] == root .. "/scripts/picker.sh", "argv, not a shell string")
check(cmd[3] == ctx.client_id and cmd[4] == ctx.session_id and cmd[5] == ctx.block_id, "preserve origin")
check(cmd[6] == "55", "preview ratio")
check(cmd[7] == "\tsession:a\tAlpha x\n\tsession:b\tbeta\n\tsession:c\tsession:c", "local rows, sorted and cleaned")
check(layer.block_ids[1] == "block:popup1", "return created IDs")

ctx.block_id = "block:popup1"
action.run(ctx)
check(#created == 1 and focused[1] == "block:popup1", "repeated launch must reuse the popup")
view.windows[1].layers[2] = nil
ctx.block_id = "block:source"
action.run(ctx)
check(#created == 2, "closed popup must not prevent reopening")

reset()
plugin.setup({ key = false, width = 0.6, height = 0.5, preview = 0.4 })
check(binding == nil, "key=false must bind nothing")
action.run({ session_id = ctx.session_id, client_id = ctx.client_id })
check(created[1].layout.block.options.command[5] == "block:source", "CLI falls back to focused block")
check(created[1].bounds[4] == 0.5, "custom height")
rejects(function()
  action.run({ session_id = ctx.session_id, client_id = "client:cli" })
end, "CLI launches need client_id=CLIENT")
reset()
plugin.setup({ key = false })
action.run({ session_id = ctx.session_id, client_id = "client:cli" }, { client_id = "client:app" })
check(created[1].layout.block.options.command[3] == "client:app", "explicit CLI client reaches the picker")
rejects(function() action.run({ session_id = ctx.session_id }) end, "CLI calls also need")
rejects(function() action.run({ session_id = ctx.session_id, client_id = ctx.client_id, block_id = "gone" }) end, "no longer")
rex.session.new_layer = function() return nil, "server refused" end
view.windows[1].layers[2] = nil
rejects(function() action.run(ctx) end, "server refused")

for _, opts in ipairs({
  { width = 0 }, { height = 2 }, { preview = 1 }, { preview = -1 }, { width = 0/0 },
  { key = "" }, { key = 2 }, { unknown = true },
}) do
  rejects(function() plugin.setup(opts) end, "rexessions:")
end
reset()
plugin.setup({ hide = { "beta", "other" } })
action.run(ctx)
local hcmd = created[1].layout.block.options.command
check(hcmd[7] == "\tsession:a\tAlpha x\n\tsession:c\tsession:c", "hidden sessions left out")
check(hcmd[8] == "beta\nother", "hidden names passed on")
for _, hide in ipairs({ "x", { "" }, { 1 }, { "a\tb" } }) do
  rejects(function() plugin.setup({ hide = hide }) end, "hide must be")
end

reset()
local actions, binds = {}, {}
rex.action = function(a) actions[a.name] = a end
rex.bind = function(key, name) binds[name] = key end
plugin.setup({ projects = { key = "ctrl+;>f", hosts = {
  Chimaera = { ssh = "chim", paths = { { path = "/opt/services", self = true, depth = 1 } } },
} } })
check(binds.rexessions == "ctrl+;>g" and binds.rexessions_projects == "ctrl+;>f", "project binding")
actions.rexessions_projects.run(ctx)
local pcmd = created[1].layout.block.options.command
check(pcmd[2] == root .. "/scripts/projects.sh" and pcmd[5] == ctx.block_id, "project picker argv")
check(created[1].layout.block.label == "rexessions-projects", "project picker label")
local spec = pcmd[6]
check(spec:find("paths\t*\t1\t1\t1\t~/.config", 1, true) and spec:find("paths\t*\t0\t1\t2\t~/dev", 1, true),
  "default paths")
check(spec:find("paths\tChimaera\t1\t1\t1\t/opt/services", 1, true), "host paths")
check(spec:find("ssh\tChimaera\tchim", 1, true), "ssh target")
actions.rexessions.run(ctx)
check(#created == 2, "each picker has its own popup")
plugin.setup({ key = false, projects = { key = false } })
for _, projects in ipairs({
  { paths = { { path = "~" } } }, { paths = { { path = "~", depth = 0 } } }, { paths = { { path = "~", depth = { 1, 2 } } } },
  { paths = { { path = "", self = true } } }, { other = 1 }, { key = "" }, "yes",
}) do
  rejects(function() plugin.setup({ projects = projects }) end, "rexessions:")
end

-- A session on another host: the popup runs there, so it gets the scripts.
local function shell_quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("*a")
  file:close()
  return text
end
reset()
remote = true
actions = {}
rex.action = function(a) actions[a.name] = a end
plugin.setup({ hide = { "beta" }, projects = {} })
local remote_ctx = { session_id = ctx.session_id, client_id = ctx.client_id, block_id = ctx.block_id, server = "Chimaera" }
actions.rexessions.run(remote_ctx)
local rcmd = created[1].layout.block.options.command
check(rcmd[1] == "/bin/bash" and rcmd[2] == "-c" and rcmd[4] == "rexessions", "remote popup runs the bootstrap")
check(rcmd[5] == "https://mac-rex.example.ts.net", "remote popup gets the Mac's address")
check(execs[1][6] == "client.inspect" and execs[1][7].client_id == ctx.client_id, "app checked on the Mac")
check(execs[2][6] == "server.status", "address from the Mac's server status")
local sep
for i = 6, #rcmd do if rcmd[i] == "--" then sep = i break end end
check(sep and (sep - 6) % 2 == 0, "scripts come in name and content pairs")
local shipped = {}
for i = 6, sep - 1, 2 do shipped[rcmd[i]] = rcmd[i + 1] end
for _, name in ipairs({ "lib.sh", "hosts.sh", "picker.sh", "rows.sh", "preview.sh", "delete.sh", "rename.sh",
  "projects.sh", "project-rows.sh" }) do
  check(shipped[name] == read(root .. "/scripts/" .. name), "ships " .. name)
end
check(rcmd[sep + 1] == "picker.sh" and rcmd[sep + 2] == ctx.client_id and rcmd[sep + 3] == ctx.session_id, "remote argv")
check(rcmd[sep + 4] == ctx.block_id and rcmd[sep + 5] == "55" and rcmd[sep + 6] == "" and rcmd[sep + 7] == "beta",
  "remote picker gets no local rows")
view.windows[1].layers[2] = nil
actions.rexessions.run(remote_ctx)
check(#created == 2 and #execs == 3, "the Mac's address is asked for once")
actions.rexessions_projects.run(remote_ctx)
local pr = created[3].layout.block.options.command
check(pr[#pr - 6] == "projects.sh" and pr[#pr - 3] == ctx.block_id, "remote project picker runs projects.sh")
check(pr[#pr - 1] == "\t/mac/dev\tdev\t~/dev" and pr[#pr] == "Chimaera", "Mac folders and the host's label")
local real_exec = rex.exec
rex.exec = function(argv, opts)
  if argv[1] == "/bin/bash" then return { ok = false, stderr = "no fd" } end
  return real_exec(argv, opts)
end
view.windows[1].layers[3] = nil
rejects(function() actions.rexessions_projects.run(remote_ctx) end, "could not list this Mac's folders")
rejects(function()
  actions.rexessions.run({ session_id = ctx.session_id, client_id = "client:cli", server = "Chimaera" })
end, "CLI launches need client_id=CLIENT")

-- Run the bootstrap for real, with a script that prints what it was given.
local cache = os.tmpname()
os.remove(cache)
local argv = {}
for i = 1, sep - 1 do argv[i] = rcmd[i] end
argv[#argv + 1] = "hosts.sh"
argv[#argv + 1] = 'echo "$REXESSIONS_HOME_SERVER" "$@"'
argv[#argv + 1] = "--"
argv[#argv + 1] = "hosts.sh"
argv[#argv + 1] = "one arg"
for i = 1, #argv do argv[i] = shell_quote(argv[i]) end
local out = assert(io.popen("XDG_CACHE_HOME=" .. shell_quote(cache) .. " " .. table.concat(argv, " ")))
local printed = out:read("*a")
out:close()
check(printed == "https://mac-rex.example.ts.net one arg\n", "bootstrap runs the script with its arguments: " .. printed)
check(read(cache .. "/rexessions/picker.sh") == read(root .. "/scripts/picker.sh"), "bootstrap writes the scripts")
os.execute("rm -rf " .. shell_quote(cache))

reset()
remote = true
status = {}
plugin.setup({ key = false })
rejects(function() action.run(remote_ctx) end, "turn on Tailscale")
reset()
remote = true
status = { tailscale = { dns_name = "mac.example.ts.net" } }
plugin.setup({ key = false })
action.run(remote_ctx)
check(created[1].layout.block.options.command[5] == "https://mac.example.ts.net", "address from the DNS name")
reset()
remote = true
rex.exec = function() return { ok = false, stderr = "boom" } end
plugin.setup({ key = false })
rejects(function() action.run(remote_ctx) end, "client.inspect on this Mac failed: boom")

print("Lua: " .. checks .. " checks passed")
