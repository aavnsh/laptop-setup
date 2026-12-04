-- Run: lua alert_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("alert_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

eq(core.should_alert("x", "", nil, 100, 86400), true, "new set alerts")
eq(core.should_alert("x", "y", 90, 100, 86400), true, "changed set alerts")
eq(core.should_alert("x", "x", 90, 100, 86400), false, "same set within ttl")
eq(core.should_alert("x", "x", 0, 86400, 86400), true, "same set at ttl")
eq(core.should_alert("", "x", 0, 999999, 86400), false, "nothing to report never alerts")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
