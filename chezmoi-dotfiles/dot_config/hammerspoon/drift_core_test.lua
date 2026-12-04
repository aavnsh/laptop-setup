-- Run: lua drift_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("drift_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

-- Real output shape: source ahead (M) and a script that would run (R)
local s = core.parse_status(" M .config/hammerspoon/hotspot.lua\n R hammerspoon-config.sh\n")
eq(#s.pending, 2, "two pending")
eq(#s.edited, 0, "none edited")
eq(s.pending[1].path, ".config/hammerspoon/hotspot.lua", "path with leading dot")
eq(s.pending[2].code, "R", "script code")
eq(core.count(s), 2, "count")

-- Edited on machine only (X set, Y blank), and both columns on one path
s = core.parse_status("M  .config/homebrew/trust.json\nMM .zshrc\n")
eq(#s.edited, 2, "two edited")
eq(#s.pending, 1, "one pending")
eq(core.count(s), 2, "distinct paths counted once")

-- classify: MM is at risk; M-only edit and plain pending are not
local c = core.classify(core.parse_status("MM .ssh/config\nM  a\n M b\n R run.sh\n"))
eq(#c.at_risk, 1, "one at risk")
eq(c.at_risk[1].path, ".ssh/config", "at-risk path")
eq(#c.edited_ok, 1, "edit matching source is not at risk")
eq(#c.pending_only, 2, "pending excludes at-risk path")
eq(#core.classify(core.parse_status("")).at_risk, 0, "clean has no risk")

-- Clean and junk
eq(core.count(core.parse_status("")), 0, "empty is clean")
eq(core.count(core.parse_status("\n\n")), 0, "blank lines ignored")
eq(core.count(core.parse_status("ab\n")), 0, "short line ignored")

-- Paths with spaces survive
s = core.parse_status(" M Library/Application Support/x y.json\n")
eq(s.pending[1].path, "Library/Application Support/x y.json", "path with spaces")

-- signature: order-independent, empty when clean, changes with the set
local sig_a = core.signature(core.parse_status(" M a\n R b\n"))
local sig_b = core.signature(core.parse_status(" R b\n M a\n"))
eq(sig_a, sig_b, "signature ignores order")
eq(core.signature(core.parse_status("")), "", "clean signature empty")
eq(sig_a ~= core.signature(core.parse_status(" M a\n")), true, "signature changes with set")

-- should_alert: new set, same set within/after ttl, clean
eq(core.should_alert("x", "", nil, 100, 86400), true, "new drift alerts")
eq(core.should_alert("x", "y", 90, 100, 86400), true, "changed set alerts")
eq(core.should_alert("x", "x", 90, 100, 86400), false, "same set within ttl")
eq(core.should_alert("x", "x", 0, 86400, 86400), true, "same set after ttl")
eq(core.should_alert("", "x", 0, 999999, 86400), false, "clean never alerts")

eq(core.label("M"), "modify", "label M")
eq(core.label("Z"), "Z", "unknown label passthrough")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
