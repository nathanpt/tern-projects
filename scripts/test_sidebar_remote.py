#!/usr/bin/env python3
"""Run the sidebar window-half with a remote Tern host (no window or model)."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", default="luau")
    args = parser.parse_args()
    runtime = shutil.which(args.runtime)
    if runtime is None:
        parser.error(f"Luau runtime not found: {args.runtime}")
    root = Path(__file__).resolve().parent.parent
    source = (root / "lib/sidebar.luau").read_text(encoding="utf-8")
    fixture = r'''
local assertions = 0
local function check(value, message)
	if not value then error(message, 2) end
	assertions += 1
end

local kv, toasts, splits, events, focuses = {}, {}, {}, {}, {}
local function fake_timer(_ms, _fn) return { cancel = function() end } end
tern = {
	kv = {
		get = function(key) return kv[key] end,
		set = function(key, value) kv[key] = value end,
	},
	timer = fake_timer,
	on = function() end,
}

local chunk = assert(loadstring(SOURCES["lib/sidebar"], "lib/sidebar"))
local env = setmetatable({ tern = tern }, { __index = getfenv() })
setfenv(chunk, env)
local sidebar = chunk()

local panes = {
	{ pane = 1, kind = "terminal", tab = 7 },
	{ pane = 9, kind = "terminal", tab = 7 },
}
local focused = 1
local cx = {
	pane = 9,
	hosts = { current = function() return { kind = "remote" } end },
	session = {
		panes = function() return panes end,
		focused = function() return focused end,
		tab_of = function(_, pane)
			if pane == 1 or pane == 9 or pane == 77 then return 7 end
			return nil
		end,
		layout = function(_, _tab) return { root = { pane = 1 }, zoomed = false } end,
		event = function(_, pane, ev) table.insert(events, { pane = pane, act = ev.act, value = ev.value }) end,
	},
	layout = {
		split = function(_, target, dir, opts, reveal)
			table.insert(splits, { target = target, dir = dir, opts = opts, reveal = reveal })
			return 77
		end,
		focus = function(_, pane) focused = pane; table.insert(focuses, pane) end,
	},
	toast = function(_, level, text, sub) table.insert(toasts, { level = level, text = text, sub = sub }) end,
}

local pane = sidebar.show(cx, "projects", "/remote/repo")
check(pane == 77, "the sidebar opens a panel block on the remote host")
check(#toasts == 0, "a remote host must not be refused with a toast")
check(#splits == 1, "the panel is opened once by splitting the shown tab")
check(splits[1].target == 1 and splits[1].dir == "left", "the panel splits the first leaf to its left")
check(splits[1].opts.block == "tern-projects.panel", "the split opens the Projects panel block")
check(splits[1].opts.args[1] == "projects" and splits[1].opts.args[2] == "/remote/repo", "mode and cwd reach the block")
check(splits[1].reveal.focus == false, "following opens the panel without focusing it")
check(kv["sidebar:v1"] and kv["sidebar:v1"].open == true, "the sidebar remembers its open state")
check(#events == 2, "the panel receives its mode and followed cwd")
check(events[1].act == "open=projects:/remote/repo", "the panel is told which mode to show")
check(events[2].act == "follow-cwd" and events[2].value == "/remote/repo", "the panel follows the focused folder")
check(#focuses == 1 and focuses[1] == 77, "showing the sidebar focuses the panel")

print("Sidebar remote host: " .. tostring(assertions) .. " assertions passed (no window or model)")
'''
    with tempfile.TemporaryDirectory(prefix="tern-sidebar-remote-") as temp:
        script = Path(temp) / "sidebar_remote.luau"
        prefix = "local SOURCES = {\n\t[\"lib/sidebar\"] = " + json.dumps(source, ensure_ascii=False) + ",\n}\n"
        script.write_text(prefix + fixture, encoding="utf-8")
        return subprocess.run([runtime, str(script)], check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
