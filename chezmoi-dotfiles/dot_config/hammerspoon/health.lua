-- Single menu-bar health tray. Each check reports its result when its own
-- scheduled run finishes; the tray never triggers checks itself, so it adds no
-- CPU cost. A row shows the most recent scheduled result, with the time it was
-- taken. A dismissed alert does not change it: if the cause is unfixed, the next
-- scheduled run fails again and the row stays red.
--
-- Last results are persisted, so a Hammerspoon reload (frequent while editing
-- config) doesn't blank the tray until every check has run again.

local core = require("health_core")

local M = {}

local SETTINGS_KEY = "health.reports"
local PERSIST_EVERY_SECONDS = 300 -- rewrite unchanged results at most this often

-- name -> { state, summary, details, checked_at }; a stale "running" entry is dropped
local reports = core.persistable(hs.settings.get(SETTINGS_KEY) or {})
local actions = {} -- name -> { {title, fn}... }; functions can't be persisted
local runners = {} -- name -> function that runs the check once
local watchdogs = {} -- name -> timer armed by M.begin (held so it isn't garbage-collected)
local WATCHDOG_SECONDS = 180
local log = hs.logger.new("health", "info")
local order = {}
local menubar = nil
local persisted_fp = {} -- name -> fingerprint last written
local persisted_at = 0

local function report_for(name)
	return reports[name]
end

local function update_title()
	if not menubar then
		return
	end
	local list = {}
	for _, name in ipairs(order) do
		list[#list + 1] = report_for(name) or { state = "pending" }
	end
	local overall, fails = core.overall(list)
	menubar:setTitle(core.title(overall, fails))
end

-- Run one check through its registered runner; the result comes back through
-- M.report as usual.
local function run_one(name)
	local fn = runners[name]
	if not fn then
		return
	end
	local ok, err = pcall(fn)
	if not ok then
		log.e(string.format("re-run of %s failed: %s", name, tostring(err)))
	end
end

local function submenu(name, r)
	local items = {}
	for _, line in ipairs(r.details or {}) do
		items[#items + 1] = { title = line, disabled = true }
	end
	if #items > 0 then
		items[#items + 1] = { title = "-" }
	end
	-- The "last checked" line doubles as the re-run control for every check.
	local when = os.date("%H:%M", r.checked_at or os.time())
	if runners[name] then
		items[#items + 1] = {
			title = "↻ Last checked " .. when .. " — click to re-run",
			fn = function()
				run_one(name)
			end,
		}
	else
		items[#items + 1] = { title = "Last checked " .. when, disabled = true }
	end
	local acts = actions[name] or {}
	if #acts > 0 then
		items[#items + 1] = { title = "-" }
		for _, a in ipairs(acts) do
			items[#items + 1] = { title = a.title, fn = a.fn }
		end
	end
	return items
end

-- Run the checks currently in `state` ("fail" or "pending"). Each runs its own
-- normal check function, so results come back through M.report as usual.
local function run_state(state)
	for _, name in ipairs(core.names_in_state(order, reports, state)) do
		run_one(name)
	end
end

local function build_menu()
	local items = {}
	for _, name in ipairs(order) do
		local r = report_for(name)
		local item = { title = core.row(name, r) }
		if r and r.state ~= "running" then
			item.menu = submenu(name, r)
		else
			item.disabled = true
		end
		items[#items + 1] = item
	end
	items[#items + 1] = { title = "-" }
	local failed = core.names_in_state(order, reports, "fail")
	local pending = core.names_in_state(order, reports, "pending")
	items[#items + 1] = {
		title = string.format("Re-run failed checks (%d)", #failed),
		disabled = #failed == 0,
		fn = function()
			run_state("fail")
		end,
	}
	items[#items + 1] = {
		title = string.format("Run pending checks (%d)", #pending),
		disabled = #pending == 0,
		fn = function()
			run_state("pending")
		end,
	}
	items[#items + 1] = { title = "-" }
	items[#items + 1] = { title = "Open Hammerspoon console", fn = hs.openConsole }
	return items
end

-- Persist only when content changed, or the saved copy is getting old, so
-- frequent no-change reports don't rewrite preferences.
local function persist(name, r)
	local fp = core.fingerprint(r)
	local now = os.time()
	if persisted_fp[name] == fp and (now - persisted_at) < PERSIST_EVERY_SECONDS then
		return
	end
	persisted_fp[name] = fp
	persisted_at = now
	hs.settings.set(SETTINGS_KEY, core.persistable(reports))
end

-- Called as a check starts: clears its previous result so a stale ok/fail is
-- never shown while the check runs, and arms a watchdog. A check that never
-- reports back turns red ("did not complete") instead of staying "checking…".
-- Every code path of a check that calls this must end in M.report.
function M.begin(name)
	reports[name] = { state = "running", summary = "checking…", details = {}, checked_at = os.time() }
	actions[name] = nil
	if watchdogs[name] then
		watchdogs[name]:stop()
	end
	watchdogs[name] = hs.timer.doAfter(WATCHDOG_SECONDS, function()
		watchdogs[name] = nil
		local r = reports[name]
		if r and r.state == "running" then
			log.w(name .. ": no result after " .. WATCHDOG_SECONDS .. "s")
			M.report(name, {
				state = "fail",
				summary = "check did not complete",
				details = { string.format("no result after %d seconds", WATCHDOG_SECONDS) },
			})
		end
	end)
	update_title()
end

-- r = { state = "ok"|"fail"|"na", summary = "...", details = {lines}, actions = {{title, fn}} }
function M.report(name, r)
	if watchdogs[name] then
		watchdogs[name]:stop()
		watchdogs[name] = nil
	end
	reports[name] = {
		state = r.state,
		summary = r.summary,
		details = r.details or {},
		checked_at = os.time(),
	}
	actions[name] = r.actions
	persist(name, reports[name])
	update_title()
end

-- Run a module's start function; if it errors, show that in the tray (red row
-- with the message) instead of the check silently never running.
function M.guard(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		log.e(string.format("%s failed to start: %s", name, tostring(err)))
		M.report(name, { state = "fail", summary = "failed to start", details = { tostring(err) } })
	end
end

-- Register the function that runs a check once; used by the re-run menu items.
function M.set_runner(name, fn)
	runners[name] = fn
end

-- `names` fixes the row order.
function M.start(names)
	order = names
	menubar = hs.menubar.new()
	menubar:setMenu(build_menu)
	update_title()
end

return M
