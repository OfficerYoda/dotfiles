local M = {}
local source = debug.getinfo(1, "S").source:gsub("^@", "")
local directory = source:match("^(.*)/[^/]+$") or "."
local terminal = "com.superlogical.terminal.shell"

local function fail(message)
  error("rexessions: " .. tostring(message), 0)
end

-- The folders the project picker lists, as in _tmux-project-opener.fish.
-- self lists the folder itself; depth = N lists the folders up to N levels below it.
local default_paths = {
  { path = "~/.config", self = true, depth = 1 },
  { path = "~/dev", depth = 2 },
  { path = "~", depth = 1 },
  { path = "~/Documents", depth = 2 },
}

-- Encode the projects option as tab-separated lines for project-rows.sh:
--   paths HOST SELF MIN MAX PATH   (HOST "*" is the default, also this Mac)
--   ssh HOST TARGET
local function project_spec(projects)
  if type(projects) ~= "table" then fail("projects must be a table or false") end
  for name in pairs(projects) do
    if name ~= "key" and name ~= "paths" and name ~= "hosts" then fail("unknown projects option: " .. name) end
  end
  if projects.key ~= nil and projects.key ~= false and (type(projects.key) ~= "string" or projects.key == "") then
    fail("projects.key must be a nonempty string or false")
  end
  local lines = {}
  local function text(value, what)
    if type(value) ~= "string" or value == "" or value:find("[\t\n]") then
      fail(what .. " must be a nonempty string without tabs or newlines")
    end
    return value
  end
  local function add_paths(host, paths)
    if type(paths) ~= "table" then fail("projects paths must be a list") end
    for _, entry in ipairs(paths) do
      if type(entry) ~= "table" then fail("each projects path must be a table") end
      local min, max = 0, 0
      if entry.depth ~= nil then
        if type(entry.depth) ~= "number" or entry.depth < 1 or entry.depth % 1 ~= 0 then
          fail("depth must be a whole number of at least 1")
        end
        min, max = 1, entry.depth
      elseif not entry.self then
        fail("a projects path needs self = true, depth, or both")
      end
      lines[#lines + 1] = table.concat({ "paths", host, entry.self and "1" or "0",
        tostring(min), tostring(max), text(entry.path, "path") }, "\t")
    end
  end
  add_paths("*", projects.paths or default_paths)
  for host, opts in pairs(projects.hosts or {}) do
    text(host, "host name")
    if type(opts) ~= "table" then fail("projects.hosts." .. host .. " must be a table") end
    if opts.paths then add_paths(host, opts.paths) end
    if opts.ssh then lines[#lines + 1] = table.concat({ "ssh", host, text(opts.ssh, "ssh") }, "\t") end
  end
  return table.concat(lines, "\n")
end

function M.setup(opts)
  opts = opts or {}
  local defaults = { key = "ctrl+;>g", width = 0.8, height = 0.75, preview = 0.55, projects = false, hide = {} }
  for name in pairs(opts) do
    if defaults[name] == nil then fail("unknown option: " .. name) end
  end
  local config = {}
  for name, default in pairs(defaults) do
    config[name] = opts[name]
    if config[name] == nil then config[name] = default end
  end
  for _, name in ipairs({ "width", "height", "preview" }) do
    local n = config[name]
    if type(n) ~= "number" or not (n > 0 and n <= 1) or (name == "preview" and n == 1) then
      fail(name .. " must be a fraction between 0 and 1")
    end
  end
  if config.key ~= false and (type(config.key) ~= "string" or config.key == "") then
    fail("key must be a nonempty string or false")
  end
  if type(config.hide) ~= "table" then fail("hide must be a list of session names") end
  local hidden = {}
  for _, name in ipairs(config.hide) do
    if type(name) ~= "string" or name == "" or name:find("[\t\n]") then
      fail("hide must be a list of session names")
    end
    hidden[name] = true
  end
  if directory:sub(1, 1) ~= "/" then
    fail("load init.lua using an absolute path")
  end

  local popups = {}
  local scripts = { "lib.sh", "hosts.sh", "picker.sh", "rows.sh", "preview.sh", "delete.sh", "rename.sh",
    "projects.sh", "project-rows.sh" }
  -- On another host, the popup's terminal runs there and has none of these
  -- files. This writes the scripts it is given to the host's cache, then runs
  -- one with REXESSIONS_HOME_SERVER set to the Mac's address. The temporary
  -- file and mv keep a running picker's script from changing under it.
  local bootstrap = [[
dir=${XDG_CACHE_HOME:-$HOME/.cache}/rexessions
fail() { printf 'rexessions: %s\n\nPress any key to close.\n' "$1" >&2; IFS= read -r -s -n 1; exit 1; }
mkdir -p "$dir" && chmod 700 "$dir" || fail "could not create $dir"
export REXESSIONS_HOME_SERVER=$1
shift
while [ "$1" != -- ]; do
    printf '%s' "$2" > "$dir/.$1.$$" && mv -f "$dir/.$1.$$" "$dir/$1" || fail "could not write $dir/$1"
    shift 2
done
shift
script=$1
shift
exec /bin/bash "$dir/$script" "$@"
]]

  -- Call METHOD on this Mac's server. rex.call goes to the server that owns
  -- the action's session, which may be another host, so this runs the rex CLI
  -- on this Mac, where the action's commands run.
  local function mac_call(method, call_args)
    local bins = { "rex" }
    local app = os.getenv("REX_APP")
    if app then table.insert(bins, 1, app .. "/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex") end
    local argv_tail = { "--autostart=false", "--timeout=3s", "api", "call", method }
    if call_args then argv_tail[#argv_tail + 1] = rex.json.encode(call_args) end
    local problem
    for _, bin in ipairs(bins) do
      local argv = { bin }
      for _, value in ipairs(argv_tail) do argv[#argv + 1] = value end
      local r, err = rex.exec(argv, { timeout = 5 })
      if r and r.ok then
        local result = rex.json.decode(r.stdout)
        if type(result) == "table" then return result end
      end
      problem = err or (r and r.stderr)
    end
    return nil, method .. " on this Mac failed: " .. tostring(problem)
  end

  -- This Mac's Rex server address over Tailscale, which other hosts can reach.
  local home_server
  local function home_endpoint(host)
    if home_server then return home_server end
    local status, problem = mac_call("server.status")
    if not status then fail(problem) end
    local tailscale = type(status.tailscale) == "table" and status.tailscale or {}
    local https = type(tailscale.https) == "table" and tailscale.https or {}
    local url = https.url or (tailscale.dns_name and "https://" .. tailscale.dns_name)
    if type(url) ~= "string" or url == "" then
      fail("turn on Tailscale in Rex Settings > Server, so " .. host .. " can reach this Mac")
    end
    home_server = url
    return url
  end

  -- Open SCRIPT in a floating terminal labeled LABEL, or focus the one this
  -- client already has open in the window.
  local function popup(ctx, args, label, script, extra)
    local client_id = (args and args.client_id) or ctx.client_id
    if not ctx.session_id or not client_id then
      fail("open from a Rex session; CLI calls also need client_id=CLIENT and -s SESSION")
    end
    -- On another host the app has another ID, so its ID here is checked on this Mac.
    -- A CLI action receives the CLI connection ID, even when rex was given -C.
    local host = type(ctx.server) == "string" and ctx.server ~= "" and ctx.server or nil
    local client, client_err
    if host then
      client, client_err = mac_call("client.inspect", { client_id = client_id })
    else
      client, client_err = rex.call("client.inspect", { client_id = client_id })
    end
    if not client then fail(client_err) end
    if not client.client.info or client.client.info.kind ~= "app" then
      fail("CLI launches need client_id=CLIENT with the Rex app ID from rex client ls")
    end
    local tail = extra(host)
    local view, err = rex.session.view{ session_id = ctx.session_id }
    if not view then fail(err) end

    local window
    for _, w in ipairs(view.windows or {}) do
      if not ctx.block_id and w.window_id == view.active_window_id then window = w end
      for _, layer in ipairs(w.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
          if block.block_id == ctx.block_id then window = w end
        end
      end
    end
    if not window then fail("the source pane is no longer in a window") end
    local origin = ctx.block_id or window.focused_block_id
    if not origin then fail("no focused pane") end

    local key = label .. "/" .. client_id .. "/" .. window.window_id
    local previous = popups[key]
    if previous then
      for _, layer in ipairs(window.layers or {}) do
        for _, block in ipairs(layer.blocks or {}) do
          if block.block_id == previous.block_ids[1] then
            local focused, focus_err = rex.session.focus_block{
              session_id = ctx.session_id, block_id = block.block_id,
            }
            if not focused then fail(focus_err) end
            return previous
          end
        end
      end
      popups[key] = nil
    end

    local command
    if not host then
      command = { "/bin/bash", directory .. "/scripts/" .. script, client_id, ctx.session_id, origin }
    else
      command = { "/bin/bash", "-c", bootstrap, "rexessions", home_endpoint(host) }
      for _, name in ipairs(scripts) do
        local file, open_err = io.open(directory .. "/scripts/" .. name, "rb")
        if not file then fail(open_err) end
        command[#command + 1] = name
        command[#command + 1] = file:read("*a")
        file:close()
      end
      for _, value in ipairs({ "--", script, client_id, ctx.session_id, origin }) do command[#command + 1] = value end
    end
    for _, value in ipairs(tail) do command[#command + 1] = value end
    local layer, layer_err = rex.session.new_layer{
      session_id = ctx.session_id,
      window_id = window.window_id,
      bounds = { (1 - config.width) / 2, (1 - config.height) / 2, config.width, config.height },
      focus = true,
      layout = rex.layout.block{
        flavor = terminal,
        label = label,
        options = { command = command, exit = { on_completion = true } },
      },
    }
    if not layer then fail(layer_err) end
    popups[key] = layer
    return layer
  end

  -- This Mac's rows for picker.sh, so fzf can show them before asking Rex
  -- for anything; nil if the list fails, and rows.sh lists them instead.
  local function local_rows()
    local list = rex.call("session.list", {})
    if type(list) ~= "table" or type(list.sessions) ~= "table" then return nil end
    local sessions = {}
    for _, session in ipairs(list.sessions) do
      if type(session.session_id) == "string" then
        local name = session.label or session.session_id
        if not hidden[name] then
          sessions[#sessions + 1] = { id = session.session_id, name = name, key = name:lower() }
        end
      end
    end
    table.sort(sessions, function(a, b)
      if a.key ~= b.key then return a.key < b.key end
      return a.id < b.id
    end)
    local rows = {}
    for _, session in ipairs(sessions) do
      rows[#rows + 1] = "\t" .. session.id .. "\t" .. session.name:gsub("[%c\127]", " ")
    end
    return table.concat(rows, "\n")
  end

  rex.action{
    name = "rexessions",
    title = "Rexessions: Switch Session",
    description = "Fuzzy-find a session on this Mac or a reachable host, with a terminal preview.",
    keywords = "session switch fuzzy fzf preview",
    args = { client_id = "string?" },
    run = function(ctx, args)
      return popup(ctx, args, "rexessions", "picker.sh", function(host)
        -- On another host, session.list would list that host's sessions, so
        -- rows.sh asks the Mac instead.
        return { tostring(math.max(1, math.min(99, math.floor(config.preview * 100)))),
          not host and local_rows() or "", table.concat(config.hide, "\n") }
      end)
    end,
  }

  local projects = config.projects
  if projects then
    local spec = project_spec(projects)
    rex.action{
      name = "rexessions_projects",
      title = "Rexessions: New Session in Project",
      description = "Fuzzy-find a folder on this Mac or a reachable host and open a new session there.",
      keywords = "session new project folder directory fuzzy fzf",
      args = { client_id = "string?" },
      run = function(ctx, args)
        return popup(ctx, args, "rexessions-projects", "projects.sh", function(host)
          if not host then return { spec } end
          -- The popup runs on the host, so this Mac's folders are listed here.
          local r, err = rex.exec({ "/bin/bash", directory .. "/scripts/project-rows.sh" }, {
            env = { REXESSIONS_PROJECTS = spec, REXESSIONS_MAC_ONLY = "1",
              PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" },
            timeout = 10,
          })
          if not r or not r.ok then
            fail("could not list this Mac's folders: " .. tostring(err or (r and r.stderr)))
          end
          return { spec, (r.stdout:gsub("\n$", "")), host }
        end)
      end,
    }
    if projects.key then rex.bind(projects.key, "rexessions_projects") end
  end
  if config.key then rex.bind(config.key, "rexessions") end
end

return M
