-- Run: lua health_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("health_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

-- overall
local o, n = core.overall({ { state = "ok" }, { state = "na" } })
eq(o, "ok", "ok and na is ok")
eq(n, 0, "no failures")
o, n = core.overall({ { state = "ok" }, { state = "fail" }, { state = "fail" } })
eq(o, "fail", "any fail is fail")
eq(n, 2, "failure count")
o = core.overall({ { state = "ok" }, { state = "pending" } })
eq(o, "pending", "pending when no result yet")
o = core.overall({ { state = "fail" }, { state = "pending" } })
eq(o, "fail", "fail wins over pending")
eq(core.overall({}), "ok", "no checks is ok")

-- running: previous result is cleared, so the overall state is unknown, not ok
o = core.overall({ { state = "ok" }, { state = "running" } })
eq(o, "pending", "a running check makes the overall state pending")
o, n = core.overall({ { state = "fail" }, { state = "running" } })
eq(o, "fail", "fail still wins over running")
eq(core.icon("running"), "⏳", "running icon")
eq(
	core.row("Tailscale", { state = "running", summary = "checking…" }),
	"⏳ Tailscale — checking…",
	"row running"
)

-- persistable drops running rows only
local saved = core.persistable({ A = { state = "ok" }, B = { state = "running" }, C = { state = "fail" } })
eq(saved.A ~= nil and saved.C ~= nil, true, "finished rows persisted")
eq(saved.B, nil, "running row not persisted")

-- na never makes the tray red
eq(core.overall({ { state = "na" }, { state = "na" } }), "ok", "all na is ok")

-- title
eq(core.title("ok", 0), "💚", "title ok")
eq(core.title("fail", 1), "❤️", "title single failure has no count")
eq(core.title("fail", 3), "❤️ 3", "title shows count for several")
eq(core.title("pending", 0), "🤍", "title pending")

-- names_in_state: order preserved, missing report counts as pending
local order = { "A", "B", "C", "D" }
local reports = { A = { state = "fail" }, B = { state = "ok" }, D = { state = "fail" } }
local failed = core.names_in_state(order, reports, "fail")
eq(#failed, 2, "two failed")
eq(failed[1], "A", "failed order")
eq(failed[2], "D", "failed second")
local pend = core.names_in_state(order, reports, "pending")
eq(#pend, 1, "one pending (no report)")
eq(pend[1], "C", "pending is the unreported check")
eq(#core.names_in_state(order, reports, "na"), 0, "none na")

-- row
eq(core.row("Tailscale", { state = "ok", summary = "healthy" }), "🟢 Tailscale — healthy", "row ok")
eq(core.row("Drift", { state = "fail", summary = "3 file(s) differ" }), "🔴 Drift — 3 file(s) differ", "row fail")
eq(core.row("Hotspot", { state = "na", summary = "not on a hotspot" }), "⚪ Hotspot — not on a hotspot", "row na")
eq(core.row("Apps", nil), "⚪ Apps — waiting for first check", "row pending")

-- fingerprint ignores checked_at but not content
local a = { state = "fail", summary = "x", details = { "a", "b" }, checked_at = 1 }
local b = { state = "fail", summary = "x", details = { "a", "b" }, checked_at = 999 }
local c = { state = "fail", summary = "x", details = { "a" }, checked_at = 1 }
eq(core.fingerprint(a), core.fingerprint(b), "fingerprint ignores checked_at")
eq(core.fingerprint(a) ~= core.fingerprint(c), true, "fingerprint sees detail changes")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
