#!/usr/bin/env python3
"""Exercise the sidebar in-every-tab setting with a window-only fixture."""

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

local kv, events, moves, moved_tabs = {}, {}, {}, {}
tern = {
	kv = {
		get = function(key) return kv[key] end,
		set = function(key, value) kv[key] = value end,
	},
	timer = function() return { cancel = function() end } end,
	on = function() end,
}
local chunk = assert(loadstring(SOURCES["lib/sidebar"], "lib/sidebar"))
setfenv(chunk, setmetatable({ tern = tern }, { __index = getfenv() }))
local sidebar = chunk()

local panes = {
	{ pane = 99, kind = "plugin", block = "tern-projects.panel", tab = 7, cwd = "/sidebar" },
	{ pane = 2, kind = "terminal", tab = 7, cwd = "/sidebar" },
	{ pane = 1, kind = "terminal", tab = 8, cwd = "/shown" },
}
local tabs = {
	{ id = 7, session = 1 },
	{ id = 8, session = 1 },
}
local sessions = {
	{ id = 1, host = "dev2" },
	{ id = 2, host = "NPC1" },
}
local focused = 1
local split_calls = {}
local cx = {
	pane = 1,
	sessions = { list = function() return sessions end },
	session = {
		panes = function() return panes end,
		tabs = function() return tabs end,
		focused = function() return focused end,
		tab_of = function(_, pane)
			for _, p in panes do if p.pane == pane then return p.tab end end
			return nil
		end,
		layout = function(_, tab) return { root = { pane = 1 }, zoomed = false } end,
		event = function(_, pane, ev) table.insert(events, { pane = pane, act = ev.act }) end,
	},
	layout = {
		move_to_tab = function(_, pane, tab) table.insert(moved_tabs, { pane = pane, tab = tab }); return true end,
		move = function(_, pane, target, dir) table.insert(moves, { pane = pane, target = target, dir = dir }); return true end,
		unpark = function() return true end,
		split = function(_, target, dir, launch) table.insert(split_calls, { target = target, dir = dir, launch = launch }); return 70 end,
		close = function() end,
		focus = function() end,
		resize = function() return false end,
	},
	toast = function() end,
}

-- Off: the panel stays in its own tab; showing another tab never moves it.
sidebar.set_follow(false)
sidebar.refresh(cx)
check(#moves == 0 and #moved_tabs == 0, "follow off must leave the panel in its tab")

-- On: follow brings the panel into the shown tab.
sidebar.set_follow(true)
sidebar.refresh(cx)
check(#moved_tabs == 1 and moved_tabs[1].pane == 99 and moved_tabs[1].tab == 8, "follow on moves the panel to the shown tab")
check(#moves == 1 and moves[1].pane == 99 and moves[1].target == 1, "follow on pins the panel left of the shown tab's first pane")
check(kv["sidebar-follow:v1"] == true, "follow state is kept in plugin KV")

-- Another host: a panel of another host is never moved into this host's tab.
tabs[2].session = 2 -- the shown tab now belongs to host NPC1
sidebar.refresh(cx)
check(#moved_tabs == 1 and #moves == 1, "follow must not move a panel into another host's tab")

-- Show on another host opens that host's own panel instead of moving the old one.
local opened = sidebar.show(cx, "projects", "/local")
check(opened == 70 and #split_calls == 1 and split_calls[1].target == 1, "show on another host splits a new panel on that host's tab")
check(split_calls[1].launch.block == "tern-projects.panel", "the new host's panel is a Projects block on that host")
check(#moved_tabs == 1 and #moves == 1, "show on another host never touches the other host's panel")

-- The block reports its real width; the window stores it and can size to it.
check(sidebar.report_cols(cx, 99, 64) == true, "report_cols stores the reported width in window KV")
check(kv["sidebar-cols:v1:99"] == 64, "reported width lives in window KV for remote hosts")
check(sidebar.report_cols(cx, 99, 64) == false, "an unchanged width is not reported again")

print("Sidebar follow toggle: " .. tostring(assertions) .. " assertions passed (no window or model)")
'''
    with tempfile.TemporaryDirectory(prefix="tern-sidebar-follow-") as temp:
        script = Path(temp) / "sidebar_follow.luau"
        prefix = "local SOURCES = {\n\t[\"lib/sidebar\"] = " + json.dumps(source, ensure_ascii=False) + ",\n}\n"
        script.write_text(prefix + fixture, encoding="utf-8")
        return subprocess.run([runtime, str(script)], check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
