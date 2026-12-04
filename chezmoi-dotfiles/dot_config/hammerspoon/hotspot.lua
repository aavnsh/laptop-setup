-- Hotspot data meter: while on a hotspot, count bytes per session, warn when a
-- threshold is crossed, and show which apps used the data.
--
-- Session = continuous time on the same hotspot. Brief drops keep the same
-- session; being off a hotspot longer than config.grace_seconds, or joining a
-- different one, starts a new session at 0. State survives Hammerspoon reloads.

local core = require("hotspot_core")
local config = require("config")
local netwatch = require("netwatch")
local health = require("health")

local M = {}

local log = hs.logger.new("hotspot", "info")
local SETTINGS_KEY = "hotspot.session"

local session = hs.settings.get(SETTINGS_KEY) -- { key, last_seen, started_at, total, last, apps, alerted }
local timer = nil
local busy = false
local prev_procs = nil -- in-memory only; a reload re-baselines
local baseline_pid = 0

-- Bump when the saved session's meaning changes.
--   v2: per-app bytes were inflated by lifetime counters, and alerts could be
--       marked as sent while never displayed, so apps and alerts were cleared.
--   v3: shrinking nettop counters were counted in full, inflating per-app
--       bytes again, so apps are cleared (alerts that were shown stay marked).
local SESSION_VERSION = 3
if session and session.v ~= SESSION_VERSION then
	session.apps = {}
	if (session.v or 0) < 2 then
		session.alerted = {}
	end
	session.v = SESSION_VERSION
end

local function set_of(list)
	local s = {}
	for _, v in ipairs(list) do
		s[v] = true
	end
	return s
end

-- Returns a stable key identifying the current hotspot, or nil when the
-- current network is not a hotspot.
local function hotspot_key()
	local iface, router = netwatch.primary()
	if not iface then
		return nil
	end
	local ssid = hs.wifi.currentNetwork()
	if router and set_of(config.hotspot_gateways)[router] then
		return (ssid or "hotspot") .. "@" .. router, iface
	end
	if ssid and set_of(config.hotspot_ssids)[ssid] then
		return ssid .. "@" .. (router or "?"), iface
	end
	return nil
end

local function new_session(key, now)
	session = { v = SESSION_VERSION, key = key, started_at = now, last_seen = now, total = 0, apps = {}, alerted = {} }
	prev_procs = nil
	log.i("new hotspot session: " .. key)
end

local function save()
	hs.settings.set(SETTINGS_KEY, session)
end

local function top_text(n)
	local lines = {}
	for _, e in ipairs(core.top(session.apps, n)) do
		lines[#lines + 1] = string.format("%s  %s", e.name, core.fmt_bytes(e.bytes))
	end
	return lines
end

local chooser = nil -- module-level so it isn't garbage-collected while shown

-- on_close (optional) runs when the list is dismissed.
local function show_breakdown(on_close)
	local choices = {}
	for _, e in ipairs(core.top(session.apps, 50)) do
		choices[#choices + 1] = { text = e.name, subText = core.fmt_bytes(e.bytes) }
	end
	if #choices == 0 then
		choices[1] = { text = "No per-app data yet", subText = "Sampled every " .. config.sample_seconds .. "s" }
	end
	chooser = hs.chooser.new(function() end):choices(choices):placeholderText("Hotspot data by app")
	if on_close then
		chooser:hideCallback(on_close)
	end
	chooser:show()
end

local function warn(mb)
	local lines = top_text(config.top_apps)
	local body = #lines > 0 and table.concat(lines, "\n") or "No per-app data yet"
	-- Non-blocking dialog: stays until dismissed, without freezing Hammerspoon.
	-- hs.dialog.alert(x, y, callback, message, informativeText, button1, button2)
	local f = hs.screen.mainScreen():frame()
	hs.focus()
	hs.dialog.alert(f.x + (f.w - 420) / 2, f.y + f.h / 4, function(button)
		if button == "Details" then
			-- The dialog closes on any button; bring it back (with fresh
			-- numbers) once the list is dismissed.
			show_breakdown(function()
				warn(mb)
			end)
		end
	end, string.format("Hotspot: %s used (over %d MB)", core.fmt_bytes(session.total), mb), body, "OK", "Details")
end

-- Highest alert threshold (MB) already crossed this session, or nil.
local function highest_crossed()
	local max = nil
	for k in pairs(session.alerted or {}) do
		local mb = tonumber(k)
		if mb and (not max or mb > max) then
			max = mb
		end
	end
	return max
end

local function report_off()
	-- Not being on a hotspot is the healthy state, not "not applicable".
	health.report("Hotspot", { state = "ok", summary = "not on a hotspot" })
end

local report_on
report_on = function()
	local crossed = highest_crossed()
	local details = { "Since " .. os.date("%H:%M", session.started_at) }
	for _, line in ipairs(top_text(config.top_apps)) do
		details[#details + 1] = line
	end
	local summary = core.fmt_bytes(session.total) .. " this session"
	if crossed then
		summary = summary .. string.format(" (over %d MB)", crossed)
	end
	health.report("Hotspot", {
		state = crossed and "fail" or "ok",
		summary = summary,
		details = details,
		actions = {
			{ title = "All apps…", fn = show_breakdown },
			{
				title = "Reset counter",
				fn = function()
					new_session(session.key, os.time())
					save()
					report_on()
				end,
			},
		},
	})
end

local function finish_sample()
	for _, mb in ipairs(core.newly_crossed(config.thresholds_mb, session.alerted, session.total)) do
		local ok, err = pcall(warn, mb)
		if not ok then
			-- Don't lose the alert, and don't leave `busy` stuck on an error.
			log.e("alert failed: " .. tostring(err))
			session.alerted[tostring(mb)] = nil
		end
	end
	save()
	report_on()
	busy = false
end

local function sample(iface)
	hs.task
		.new("/usr/sbin/netstat", function(_, out)
			local rx, tx = core.parse_netstat(out or "")
			if rx then
				core.advance_total(session, rx, tx)
			end
			hs.task
				.new("/usr/bin/nettop", function(_, csv)
					local cur = core.parse_nettop(csv or "")
					if not prev_procs then
						baseline_pid = core.max_pid(cur)
					end
					for name, d in pairs(core.proc_deltas(prev_procs, cur, baseline_pid)) do
						session.apps[name] = (session.apps[name] or 0) + d
					end
					prev_procs = cur
					finish_sample()
				end, { "-P", "-L", "1", "-J", "bytes_in,bytes_out", "-t", "external" })
				:start()
		end, { "-ib", "-I", iface })
		:start()
end

local function tick()
	local key, iface = hotspot_key()
	if not key then
		report_off()
		return
	end
	if busy then
		return
	end
	local now = os.time()
	if core.starts_new_session(session, key, now, config.grace_seconds) then
		new_session(key, now)
	end
	-- After a gap (or an interface change) the byte counters kept running on
	-- other networks; drop the baselines so that traffic isn't counted.
	if (now - session.last_seen) > config.sample_seconds * 3 or session.iface ~= iface then
		session.last = nil
		prev_procs = nil
	end
	session.iface = iface
	session.last_seen = now
	busy = true
	sample(iface)
end

function M.start()
	health.set_runner("Hotspot", tick)
	netwatch.subscribe(function()
		hs.timer.doAfter(2, tick)
	end)
	timer = hs.timer.doEvery(config.sample_seconds, tick)
	tick()
end

return M
