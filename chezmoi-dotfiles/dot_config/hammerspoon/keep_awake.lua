-- Keep the Mac awake (via Amphetamine) while either:
--   1. Claude Code / Codex is working: a session transcript file changed since
--      the previous check, or
--   2. any interactive ssh session is open (not git/rsync transport, tunnels
--      or control commands; see keepawake_core.find_interactive_ssh).
-- When neither holds, the session is ended, but only if this module started
-- it: a session you start by hand is never ended here.
--
-- Polling is adaptive: short while idle (so a session starts before the system
-- sleep timer fires), relaxed once a session is holding the Mac awake (a late
-- check then only delays sleep a little). Results go to the health tray.

local core = require("keepawake_core")
local config = require("config")
local health = require("health")
local ssh_procs = require("ssh_procs")

local M = {}

local log = hs.logger.new("keep_awake", "info")
local HOME = os.getenv("HOME")
local STARTED_KEY = "keep_awake.we_started"

local BUSY_TIMEOUT_SECONDS = 120

local timer = nil -- always holds the pending timer: an unreferenced one can be garbage-collected
local busy = false
local busy_since = 0
local current_interval = config.keep_awake_idle_interval_seconds -- the interval that led to this check

local function amphetamine_running()
	return hs.application.get("Amphetamine") ~= nil
end

-- Scripting a not-running app would launch it, so callers check first.
local function amphetamine_active()
	local ok, result = hs.osascript.applescript('tell application "Amphetamine" to session is active')
	if not ok then
		return nil, tostring(result)
	end
	return result == true
end

local function start_session()
	local script = string.format(
		'tell application "Amphetamine" to start new session with options '
			.. "{duration:0, interval:0, displaySleepAllowed:%s}",
		tostring(config.keep_awake_allow_display_sleep)
	)
	local ok, err = hs.osascript.applescript(script)
	return ok, tostring(err)
end

local function end_session()
	local ok, err = hs.osascript.applescript('tell application "Amphetamine" to end session')
	return ok, tostring(err)
end

local function report(summary, details, failed)
	health.report("Keep awake", { state = failed and "fail" or "ok", summary = summary, details = details })
end

-- Decide and reconcile, given the gathered inputs. Returns whether an
-- Amphetamine session is active afterwards (drives the next poll interval).
local function evaluate(agent_files, ssh_line)
	local want, reasons = core.decide(agent_files > 0, ssh_line ~= nil)

	local details = {
		string.format(
			"Claude/Codex transcripts changed in the last %d min: %d",
			core.window_minutes(current_interval),
			agent_files
		),
		ssh_line and ("SSH: " .. ssh_line:sub(1, 70)) or "SSH: none",
	}

	if not amphetamine_running() then
		if want then
			report("Amphetamine not running", details, true)
		else
			report("off — idle", details)
		end
		return false
	end

	local active, err = amphetamine_active()
	if active == nil then
		log.e("session is active failed: " .. err)
		-- Most likely macOS Automation permission for Hammerspoon → Amphetamine.
		table.insert(details, 1, "Cannot query Amphetamine: " .. err)
		report("Amphetamine scripting failed", details, true)
		return false
	end

	local we_started = hs.settings.get(STARTED_KEY) == true
	if not active then
		we_started = false -- the session ended some other way
	end

	local action = core.action(want, active, we_started)
	if action == "start" then
		local ok, serr = start_session()
		if not ok then
			log.e("start session failed: " .. serr)
			table.insert(details, 1, "Cannot start session: " .. serr)
			report("Amphetamine scripting failed", details, true)
			return false
		end
		we_started = true
		active = true
		log.i("started session: " .. table.concat(reasons, " + "))
	elseif action == "end" then
		local ok, eerr = end_session()
		if not ok then
			log.e("end session failed: " .. eerr)
			table.insert(details, 1, "Cannot end session: " .. eerr)
			report("Amphetamine scripting failed", details, true)
			return active
		end
		we_started = false
		active = false
		log.i("ended session: idle")
	end
	hs.settings.set(STARTED_KEY, we_started)

	if want then
		table.insert(details, 1, "Session started by Hammerspoon: " .. (we_started and "yes" or "no (yours)"))
		report("awake — " .. table.concat(reasons, " + "), details)
	elseif active then
		report("off requested — your own session is active", details)
	else
		report("off — idle", details)
	end
	return active
end

local function schedule(seconds)
	if timer then
		timer:stop()
	end
	current_interval = seconds
	timer = hs.timer.doAfter(seconds, M.check)
end

function M.check()
	if busy then
		-- A previous check that never finished must not block every later one.
		if os.time() - busy_since < BUSY_TIMEOUT_SECONDS then
			return
		end
		log.w("previous check did not finish; resetting")
	end
	busy = true
	busy_since = os.time()
	health.begin("Keep awake")
	log.i(string.format("check begin (look-back %d min)", core.window_minutes(current_interval)))
	if timer then
		timer:stop() -- a manual check replaces the pending scheduled one
	end
	local dirs = { HOME .. "/.claude/projects", HOME .. "/.codex/sessions" }
	hs.task
		.new("/usr/bin/find", function(_, found)
			ssh_procs.lines(function(ps_out)
				local active = false
				local ok, err = pcall(function()
					active = evaluate(
						core.count_lines(found or ""),
						core.find_interactive_ssh(ps_out, config.keep_awake_ssh_ignore_hosts)
					)
				end)
				if not ok then
					log.e("check failed: " .. tostring(err))
					report("check failed", { tostring(err) }, true)
				end
				busy = false
				schedule(
					core.next_interval(
						active,
						config.keep_awake_idle_interval_seconds,
						config.keep_awake_active_interval_seconds
					)
				)
			end)
		end, {
			dirs[1],
			dirs[2],
			"-name",
			"*.jsonl",
			"-mmin",
			"-" .. tostring(core.window_minutes(current_interval)),
		})
		:start()
end

function M.start()
	health.set_runner("Keep awake", M.check)
	log.i("started")
	timer = hs.timer.doAfter(15, M.check)
end

return M
