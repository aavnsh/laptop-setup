-- Run: lua required_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("required_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

local required = { "Dropbox", "Google Drive", "Bartender 4", "Rectangle" }

local m = core.missing(required, { "Dropbox", "Finder", "google drive" })
eq(#m, 2, "two missing")
eq(m[1], "Bartender 4", "order preserved, case-insensitive match")
eq(m[2], "Rectangle", "second missing")

eq(#core.missing(required, { "Dropbox", "Google Drive", "Bartender 4", "Rectangle" }), 0, "none missing")
eq(#core.missing({}, { "Finder" }), 0, "empty required list")
eq(#core.missing(required, {}), 4, "nothing running")
-- Partial names must not match ("Bartender" is not "Bartender 4")
eq(#core.missing({ "Bartender 4" }, { "Bartender" }), 1, "exact match only")

eq(core.signature({ "b", "a" }), core.signature({ "a", "b" }), "signature ignores order")
eq(core.signature({}), "", "empty signature")
eq(core.signature({ "a" }) ~= core.signature({ "a", "b" }), true, "signature changes with set")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
