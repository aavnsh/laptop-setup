-- Alert when apps that should always be running are not. Alert only (no
-- relaunch) for now. First check runs shortly after Hammerspoon starts (login),
-- then every config.required_apps_interval_seconds. A dismissed alert for the
-- same missing set is not repeated until config.required_apps_realert_seconds
-- have passed; a different missing set alerts at once.

local core = require("required_core")
local alert_core = require("alert_core")
local config = require("config")
local health = require("health")

local M = {}

local log = hs.logger.new("required_apps", "info")
local ALERTED_KEY = "required_apps.alerted"

local timer = nil
local startup_timer = nil

-- Names an app may be matched by: its display name and its bundle file name.
local function running_names()
	local names = {}
	for _, app in ipairs(hs.application.runningApplications()) do
		names[#names + 1] = app:name() or ""
		local path = app:path()
		if path then
			names[#names + 1] = path:match("([^/]+)%.app$") or ""
		end
	end
	return names
end

local function show_dialog(missing)
	local f = hs.screen.mainScreen():frame()
	hs.focus()
	-- hs.dialog.alert(x, y, callback, message, informativeText, button1, button2)
	hs.dialog.alert(
		f.x + (f.w - 420) / 2,
		f.y + f.h / 4,
		function() end,
		string.format("%d required app(s) not running", #missing),
		table.concat(missing, "\n"),
		"OK"
	)
end

local function check()
	health.begin("Required apps")
	local missing = core.missing(config.required_apps, running_names())
	local sig = core.signature(missing)
	local last = hs.settings.get(ALERTED_KEY) or {}
	local now = os.time()
	log.i("missing: " .. (#missing == 0 and "none" or table.concat(missing, ", ")))

	-- Report the result first: the tray shows this regardless of whether the
	-- alert below is shown, suppressed or dismissed.
	if #missing == 0 then
		health.report("Required apps", {
			state = "ok",
			summary = string.format("all %d running", #config.required_apps),
		})
	else
		health.report("Required apps", {
			state = "fail",
			summary = string.format("%d not running", #missing),
			details = missing,
		})
	end

	if sig == "" then
		-- All running: forget the last alert so a future outage alerts at once.
		if last.sig and last.sig ~= "" then
			hs.settings.set(ALERTED_KEY, { sig = "", at = now })
		end
		return
	end
	if not alert_core.should_alert(sig, last.sig or "", last.at, now, config.required_apps_realert_seconds) then
		return
	end
	hs.settings.set(ALERTED_KEY, { sig = sig, at = now })
	local ok, err = pcall(show_dialog, missing)
	if not ok then
		-- Don't record an alert that was never shown.
		log.e("alert failed: " .. tostring(err))
		hs.settings.set(ALERTED_KEY, last)
	end
end

function M.start()
	health.set_runner("Required apps", check)
	timer = hs.timer.doEvery(config.required_apps_interval_seconds, check)
	-- Let login items finish launching before the first check. Kept in a
	-- variable: an unreferenced timer can be garbage-collected before it fires.
	startup_timer = hs.timer.doAfter(config.required_apps_startup_delay_seconds, check)
end

return M
