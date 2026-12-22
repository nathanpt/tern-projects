--!strict
-- `sources` is supplied by test_chat_launch.py; load production modules unchanged.
local function fixture()
	local f: any = {now = 100, pending = {}, claims = {}, links = {}, tabs = 0, splits = {}, files = {}, agents = {}, focused = 42}
	local updates = {tern_executable = function() return "tern" end}
	local fake: any = {
		ui = {}, runtime = {os = "macos"},
		json = {null = {}, decode = function(value) return value end},
		pane = {list = function() return {{pane = 42}} end},
		kv = {get = function(key) return f.claims[key] end, set = function(key, value) f.claims[key] = value end},
		now = function() return f.now * 1000 end,
		timer = function() return {cancel = function() end} end,
		on = function() end, command = function() end,
		fs = {exists = function(path) return f.files[path] ~= nil end, read = function(path) return f.files[path] end},
		log = {error = function(message) error(message) end},
		process = {run = function(argv, opts, cb) table.insert(f.pending, {argv = argv, opts = opts, cb = cb}) end},
		route = {link = function(handler) f.route = handler end},
	}
	local cache = {}
	local function load(name)
		if cache[name] then return cache[name] end
		local source = sources[name]
		local chunk = assert(loadstring(source, name))
		local environment = setmetatable({tern = fake, os = {time = function() return f.now end}, require = function(path)
			if path == "./lib/resume" or path == "./resume" then return load("lib/resume") end
			if path == "../lib/chat-launch" then return load("lib/chat-launch") end
			if path == "../lib/workspaces" then return load("lib/workspaces") end
			if path == "./lib/workspace-agents" then return load("lib/workspace-agents") end
			if path == "../lib/updates" or path == "./lib/updates" or path == "./updates" then return updates end
			if path == "./lib/fmt" or path == "../lib/fmt" then return {pct = function(v) return v end, unpct = function(v) return v end} end
			-- The followed terminal folder and window sidebar stay inert here.
			if path == "./lib/follow-cwd" then return {start = function() end, track = function() end} end
			if path == "./lib/live-agents" then return {start = function() end} end
			if path == "./lib/sidebar" then return {start = function() end, toggle = function() end, show = function() end, hide = function() end} end
			return {}
		end}, {__index = getfenv()})
		setfenv(chunk, environment)
		cache[name] = chunk()
		return cache[name]
	end
	local cx: any = {
		pane = 42, render = function() end, toast = function() end,
		open = function(_, url) table.insert(f.links, url) end,
		session = {
			panes = function() return f.panes or {{pane = 42, block = "tern-projects.panel", tab = 1}} end,
			focused = function() return f.focused end,
		},
		hosts = {current = function() return {kind = "local"} end},
		settings = {get = function() return f.agents end, keybinds = function() return {} end, bind = function() end},
		layout = {
			new_tab = function(_, opts) f.tabs += 1; f.tab_opts = opts; return 70 end,
			split = function(_, target, dir, opts)
				table.insert(f.splits, {target = target, dir = dir, opts = opts})
				return 80
			end,
		},
	}
	local panel = load("blocks/panel")
	load("window")
	f.state = {cx = cx, alive = true, workspaces = {available = false}}
	f.start = function()
		f.state.confirm = {kind = "launch", buttons = {}}
		f.state.pending_plan = {cwd = "/project", command = "codex"}
		panel.event(f.state, {ev = "action", act = "confirm", value = "launch-accept"}, cx)
	end
	f.start_terminal = function()
		f.state.confirm = {kind = "launch", buttons = {}}
		f.state.pending_plan = {cwd = "/project", command = ""}
		panel.event(f.state, {ev = "action", act = "confirm", value = "launch-accept"}, cx)
	end
	f.choose = function(placement) fake.kv.set("resume-placement:v1", placement) end
	f.choose_new = function(placement) fake.kv.set("new-chat-placement:v1", placement) end
	f.resume = function()
		f.state.rows = {chat = {kind = "session", ref = {
			cwd = "/work", resume = {kind = "tab", command = 'codex resume "my session"'},
		}}}
		panel.event(f.state, {ev = "activate", id = "main.rows", item = "chat"}, cx)
	end
	f.argv = function() return assert(f.pending[1], "Expected pending CLI request").argv end
	f.reply = function(status, value)
		local request = table.remove(f.pending, 1)
		assert(request, "Expected a pending CLI request")
		request.cb({status = status, stdout = value, stderr = "", timed_out = status == -1})
	end
	f.receive = function()
		assert(#f.links == 1, "Expected one fallback link")
		f.route({url = f.links[1], pane = 42}, cx)
	end
	return f
end

local delayed = fixture()
delayed.start()
assert(next(delayed.claims) == nil, "Do not start fallback authorization while the CLI is still running")
delayed.now = 110
delayed.reply(-1, "")
local _, claim = next(delayed.claims)
assert(claim and claim.created == 110, "Fallback authorization must start after the full CLI timeout")
delayed.now = 119
delayed.receive()
assert(delayed.tabs == 1, "The fallback must still create a tab nine seconds after CLI failure")
delayed.receive()
assert(delayed.tabs == 1, "Consumed fallback authorization must reject replay")

local expired = fixture()
expired.start()
expired.now = 110
expired.reply(-1, "")
expired.now = 120
expired.receive()
assert(expired.tabs == 0, "Fallback authorization must expire ten seconds after CLI failure")

local successful = fixture()
successful.choose("split")
successful.start()
successful.reply(0, {sessions = {{id = 7, tabs = {{blocks = {{id = 42}}}}}}})
assert(successful.argv()[2] == "new" and successful.argv()[3] == "tab", "New chat ignores the Resume preference")
successful.reply(0, {block = 70})
assert(#successful.links == 0, "Successful CLI launches must not send a fallback link")

local terminal = fixture()
terminal.start_terminal()
terminal.reply(0, {sessions = {{id = 7, tabs = {{blocks = {{id = 42}}}}}}})
local terminal_argv = terminal.argv()
assert(terminal_argv[2] == "new" and terminal_argv[3] == "tab" and not table.find(terminal_argv, "--"), "Terminal launch opens a tab without an explicit command")
terminal.reply(1, "")
terminal.receive()
assert(terminal.tabs == 1 and terminal.tab_opts.cwd == "/project" and terminal.tab_opts.command == nil, "Terminal fallback opens a default shell tab in the requested directory")

for _, stale in {"right", "down", "window"} do
	local fresh = fixture()
	fresh.choose_new(stale)
	fresh.start()
	fresh.reply(0, {sessions = {{id = 7, tabs = {
		{blocks = {{id = 99, program = "shell"}}},
		{blocks = {{id = 42, program = "tern-projects.panel"}, {id = 9, program = "shell"}}},
	}}}})
	local argv = fresh.argv()
	assert(argv[2] == "new" and argv[3] == "tab" and argv[4] == "7" and argv[8] == "/project" and argv[11] == "codex", "New chat always opens a new tab and ignores a stale new-chat placement")
	fresh.reply(0, {block = 70})
	assert(#fresh.links == 0, "A new chat launch never falls back to the desktop window")
end

local named = fixture()
named.state.launch_target = {label = "finlab", cwd = "/project", folders = 1}
named.start()
named.reply(0, {sessions = {
	{id = 7, name = "admin", shown = true, tabs = {{blocks = {{id = 42, program = "tern-projects.panel"}}}}},
	{id = 8, name = "finlab", shown = false, tabs = {{blocks = {{id = 99, program = "shell"}}}}},
}})
local named_argv = named.argv()
assert(named_argv[2] == "new" and named_argv[3] == "tab" and named_argv[4] == "8", "New chat opens the tab in an existing session named after the project")
named.reply(0, {block = 70})
assert(named.argv()[2] == "focus" and named.argv()[3] == "8/70", "A named-session launch focuses its new tab")

local current_named = fixture()
current_named.state.launch_target = {label = "finlab", cwd = "/project", folders = 1}
current_named.start()
current_named.reply(0, {sessions = {
	{id = 7, name = "finlab", shown = true, tabs = {{blocks = {{id = 42, program = "tern-projects.panel"}}}}},
	{id = 8, name = "finlab", shown = false, tabs = {{blocks = {{id = 99, program = "shell"}}}}},
}})
assert(current_named.argv()[4] == "7", "New chat prefers the current session when its name matches the project")

local new_session = fixture()
new_session.state.launch_target = {label = "finlab", cwd = "/project", folders = 1}
new_session.start()
new_session.reply(0, {sessions = {{id = 7, name = "admin", shown = true, tabs = {{blocks = {{id = 42, program = "tern-projects.panel"}}}}}}})
local session_argv = new_session.argv()
assert(session_argv[2] == "new" and session_argv[3] == "session" and session_argv[4] == "finlab", "New chat creates a session named after the project when none exists")
assert(session_argv[6] == "" and session_argv[8] == "/project" and session_argv[11] == "codex", "The new session starts with the chat in the project folder")
new_session.reply(0, {block = 71})
assert(new_session.argv()[2] == "focus" and new_session.argv()[3] == "71", "A new named session focuses its first chat")

local function resolve_resume(f)
	f.resume()
	f.reply(0, {sessions = {{id = 7, tabs = {
		{blocks = {{id = 99, program = "shell"}}},
		{blocks = {{id = 42, program = "tern-projects.panel"}, {id = 9, program = "shell"}}},
	}}}})
	f.files["/config/settings.json"] = {agents = {auto_acp = true}}
	f.reply(0, "/config/plugins\n")
	return f.argv()
end

local default = fixture()
local tab = resolve_resume(default)
assert(tab[2] == "new" and tab[3] == "tab" and tab[4] == "7", "Resume defaults to a new tab in the origin session")
assert(tab[11] == 'tern acp codex --resume "my session"', "Tabbed Resume still resolves ACP")
default.reply(1, "")
default.receive()
assert(default.tabs == 1 and #default.splits == 0 and default.tab_opts.cwd == "/work", "Default Resume fallback still opens a tab in the requested directory")

local resumed = fixture()
resumed.choose("split")
resumed.choose_new("window")
local split = resolve_resume(resumed)
assert(split[2] == "split" and split[3] == "7/9" and split[4] == "right", "The previous 'split' Resume preference still opens a right split in the origin tab")
assert(split[8] == "/work" and split[11] == 'tern acp codex --resume "my session"', "Split Resume keeps cwd and quoted ACP command")
resumed.reply(0, {block = 80})
assert(#resumed.links == 0 and resumed.argv()[2] == "focus" and resumed.argv()[3] == "7/80", "Successful Resume focuses only the new split")

local down = fixture()
down.choose("down")
down.choose_new("tab")
local below = resolve_resume(down)
assert(below[2] == "split" and below[3] == "7/9" and below[4] == "down", "Resume can split down independently of New chat")
down.reply(1, "")
down.receive()
assert(#down.splits == 1 and down.splits[1].dir == "down", "The Resume fallback keeps Split down")

local resume_window = fixture()
resume_window.choose("window")
resume_window.agents = {auto_acp = true}
resume_window.resume()
assert(#resume_window.pending == 0, "Resume to a new window does not use the daemon")
resume_window.receive()
local desktop = resume_window.pending[1]
assert(#resume_window.pending == 1 and desktop.argv[2] == "-e" and desktop.argv[3] == 'tern acp codex --resume "my session"' and desktop.opts.cwd == "/work", "Resume to a new window preserves cwd and the current ACP preference")
resume_window.receive()
assert(#resume_window.pending == 1 and resume_window.tabs == 0 and #resume_window.splits == 0, "Resume to a window creates no extra panes and does not allow replay")

for _, sibling in {false, true} do
	local fallback = fixture()
	fallback.choose("split")
	fallback.agents = {auto_acp = true}
	if sibling then
		fallback.panes = {{pane = 99, tab = 2}, {pane = 42, block = "tern-projects.panel", tab = 1}, {pane = 9, tab = 1}}
	end
	fallback.resume()
	fallback.choose("tab")
	fallback.reply(1, "")
	fallback.receive()
	local placed = fallback.splits[1]
	assert(fallback.tabs == 0 and #fallback.splits == 1, "Resume fallback keeps the placement chosen when the action ran")
	assert(placed.dir == "right" and placed.target == (if sibling then 9 else 42), "Resume fallback never splits another tab")
	assert(placed.opts.cwd == "/work" and placed.opts.command == 'tern acp codex --resume "my session"', "Resume fallback keeps cwd and resolves the window ACP preference")
end

print("Chat launch regressions passed: fallback authorization, Resume placements, and project-named New chat tabs")
