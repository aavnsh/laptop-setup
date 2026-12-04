-- Watch for network changes (Wi-Fi join, DHCP/gateway change, dock hot-plug)
-- and check Tailscale afterwards, reporting to the health tray (see health.lua).
--
-- When magicsock is stuck it fixes itself: runs `dot-tailscale-doctor --fix
-- --headless` (quit/relaunch only; headless never escalates to sudo), verifies
-- with `tailscale status`, and tries up to config.tailscale_fix_attempts times. If it
-- still isn't healthy it gives up, shows an alert, and does not try again until
-- Tailscale has been seen healthy. Restarts drop tailnet connections briefly, so
-- consecutive fixes are spaced by config.tailscale_fix_min_interval_seconds.

local health = require("health")
local config = require("config")
local tscore = require("tailscale_core")
local kacore = require("keepawake_core")
local ssh_procs = require("ssh_procs")

local M = {}

local log = hs.logger.new("tailscale_watch", "info")

local SETTLE_SECONDS = 10 -- let the extension rebind before checking
local STUCK_PATTERN = "MagicSock function .* not running"
local DOCTOR = os.getenv("HOME") .. "/.local/bin/dot-tailscale-doctor"
local DOCTOR_TIMEOUT_SECONDS = 240
local GAVE_UP_KEY = "tailscale.gave_up"
-- The wrapper the app installs comes first: the app binary started directly
-- from Hammerspoon takes the GUI path and prints an error with exit code 0.
local CLI_CANDIDATES = {
	"/usr/local/bin/tailscale",
	"/opt/homebrew/bin/tailscale",
	"/Applications/Tailscale.app/Contents/MacOS/Tailscale",
}

local settle_timer = nil
local timer = nil -- periodic check; kept so it isn't garbage-collected
local fixing = false
local last_fix_at = 0

local check -- forward declaration

local function find_cli()
	for _, p in ipairs(CLI_CANDIDATES) do
		if hs.fs.attributes(p, "mode") then
			return p
		end
	end
end

-- cb(exit_code, output); exit_code is nil when the CLI cannot be found.
local function run_status(cb)
	local cli = find_cli()
	if not cli then
		cb(nil, "")
		return
	end
	hs.task
		.new(cli, function(code, stdout, stderr)
			cb(code, (stdout or "") .. (stderr or ""))
		end, { "status" })
		:start()
end

-- Run the doctor's fix headless; cb(exit_code). Its exit code also reflects
-- unrelated findings, so callers verify with `tailscale status` instead.
local function run_doctor(cb)
	local task
	local watchdog = hs.timer.doAfter(DOCTOR_TIMEOUT_SECONDS, function()
		if task and task:isRunning() then
			log.w("doctor timed out; terminating")
			task:terminate()
		end
	end)
	task = hs.task.new(DOCTOR, function(code)
		watchdog:stop()
		cb(code)
	end, { "--fix", "--headless" })
	task:start()
end

local function report_ok(summary, details)
	health.report("Tailscale", { state = "ok", summary = summary, details = details })
end

-- Does traffic to the peer actually enter the tunnel? `tailscale status` and
-- `tailscale ping` go through the daemon and stay healthy even when the OS
-- routes 100.64.0.0/10 out the physical interface (a stray static route), while
-- ssh/vnc to the peer time out. cb(problem, summary): problem is nil when fine,
-- summary is the detail line shown in the tray.
local function check_route(status_output, cb)
	local ip = tscore.peer_ip(status_output, config.tailscale_peer)
	if not ip then
		cb(nil, "Route: not checked (peer not listed)")
		return
	end
	hs.task
		.new("/sbin/route", function(_, stdout)
			stdout = stdout or ""
			cb(tscore.route_problem(stdout, ip), tscore.route_summary(stdout, ip))
		end, { "-n", "get", ip })
		:start()
end

-- Informational peer line (e.g. "erp-mini: online, direct"); never affects state.
local function peer_line(status_output)
	return tscore.peer_summary(status_output, config.tailscale_peer)
end

local function report_fail(summary, details)
	health.report("Tailscale", { state = "fail", summary = summary, details = details })
end

local function show_gave_up(attempts)
	local ok, err = pcall(function()
		local f = hs.screen.mainScreen():frame()
		hs.focus()
		-- hs.dialog.alert(x, y, callback, message, informativeText, button1, button2)
		hs.dialog.alert(
			f.x + (f.w - 420) / 2,
			f.y + f.h / 4,
			function() end,
			"Tailscale: unable to fix",
			string.format(
				"MagicSock is still stuck after %d automatic restart(s).\n"
					.. "A reboot may be needed (a stale network extension can cause this).",
				attempts
			),
			"OK"
		)
	end)
	if not ok then
		log.e("alert failed: " .. tostring(err))
	end
end

-- `status_out` is the latest `tailscale status` output, for the peer line.
local function attempt_fix(n, max, status_out)
	fixing = true
	last_fix_at = os.time()
	log.i(string.format("auto-fix attempt %d/%d", n, max))
	report_fail(
		string.format("magicsock stuck — restarting (attempt %d/%d)", n, max),
		{ "Restarting Tailscale; tailnet connections drop briefly", peer_line(status_out) }
	)
	run_doctor(function(code)
		log.i("doctor exit " .. tostring(code))
		run_status(function(scode, out)
			local healthy = scode == 0 and not tscore.cli_error(out) and not out:match(STUCK_PATTERN)
			if healthy then
				fixing = false
				hs.settings.set(GAVE_UP_KEY, false)
				report_ok(string.format("healthy (fixed automatically, attempt %d)", n), { peer_line(out) })
			elseif n < max then
				attempt_fix(n + 1, max, out)
			else
				fixing = false
				hs.settings.set(GAVE_UP_KEY, true)
				report_fail("auto-fix failed", {
					string.format("still stuck after %d attempt(s)", max),
					"not retrying until Tailscale is healthy again",
					"a reboot may be needed",
					peer_line(out),
				})
				show_gave_up(max)
			end
		end)
	end)
end

-- Start the auto-fix unless the minimum gap since the last one hasn't passed.
local function fix_or_wait(out, stuck)
	if os.time() - last_fix_at < config.tailscale_fix_min_interval_seconds then
		report_fail("magicsock stuck — waiting before next auto-fix", { stuck, peer_line(out) })
		return
	end
	attempt_fix(1, config.tailscale_fix_attempts, out)
end

check = function()
	if fixing then
		return
	end
	health.begin("Tailscale")
	run_status(function(code, out)
		if code == nil then
			log.w("tailscale CLI not found; skipping check")
			health.report("Tailscale", { state = "na", summary = "CLI not found" })
			return
		end
		if code ~= 0 then
			-- e.g. "Tailscale is stopped." or the daemon is not running. Not a
			-- magicsock problem, so no auto-fix.
			local first = out:match("[^\n]+") or "no output"
			log.w("tailscale status exit " .. tostring(code) .. ": " .. first)
			report_fail("stopped or unreachable", { first })
			return
		end
		local cli_err = tscore.cli_error(out)
		if cli_err then
			-- Exit 0 but not a real status: report it, never "healthy".
			log.w("tailscale CLI unusable: " .. cli_err)
			report_fail("CLI could not run", { cli_err })
			return
		end
		local stuck = out:match(STUCK_PATTERN)
		if not stuck then
			hs.settings.set(GAVE_UP_KEY, false)
			check_route(out, function(problem, route_line)
				if problem then
					log.w("tailscale route problem: " .. problem)
					health.report("Tailscale", {
						state = "fail",
						summary = "traffic bypasses the tunnel",
						details = {
							problem,
							"ssh/vnc to tailnet peers will time out; tailscale ping still works",
							"fix: dot-tailscale-doctor --fix (needs sudo)",
							peer_line(out),
						},
						actions = {
							{
								title = "Copy fix command",
								fn = function()
									hs.pasteboard.setContents("dot-tailscale-doctor --fix")
								end,
							},
						},
					})
					return
				end
				log.i("tailscale healthy")
				report_ok("healthy", { peer_line(out), route_line })
			end)
			return
		end
		log.i("magicsock stuck")
		if fixing then
			return
		end
		if hs.settings.get(GAVE_UP_KEY) then
			report_fail("auto-fix failed", { stuck, "not retrying until Tailscale is healthy again", peer_line(out) })
			return
		end
		-- A stuck MagicSock only degrades traffic to the relay; an established
		-- ssh session to an online peer keeps working. Restarting Tailscale would
		-- drop it for little gain, so defer the fix while one is open. If the peer
		-- is offline or no session is open, nothing is lost by fixing now.
		if tscore.peer_online(out, config.tailscale_peer) then
			ssh_procs.lines(function(ps_out)
				if fixing then
					return
				end
				local hosts = { config.tailscale_peer }
				local ip = tscore.peer_ip(out, config.tailscale_peer)
				if ip then
					hosts[#hosts + 1] = ip
				end
				for _, alias in ipairs(config.tailscale_ssh_aliases) do
					hosts[#hosts + 1] = alias
				end
				local session = kacore.find_interactive_ssh_to(ps_out, hosts)
				if session then
					log.i("magicsock stuck; fix deferred, ssh session open")
					report_fail("magicsock stuck — deferred (ssh session active)", {
						stuck,
						peer_line(out),
						"SSH: " .. session:sub(1, 70),
						"will fix once the session closes or the peer is unreachable",
					})
					return
				end
				fix_or_wait(out, stuck)
			end)
			return
		end
		fix_or_wait(out, stuck)
	end)
end

local function on_network_change(changed_keys)
	log.i("network change: " .. table.concat(changed_keys, ", "))
	if settle_timer then
		settle_timer:stop()
	end
	settle_timer = hs.timer.doAfter(SETTLE_SECONDS, check)
end

function M.start()
	health.set_runner("Tailscale", check)
	-- Besides network changes, check on an interval: magicsock can get stuck
	-- without a network event, and the row must not show a stale "healthy".
	timer = hs.timer.doEvery(config.tailscale_interval_seconds, check)
	require("netwatch").subscribe(on_network_change)
end

return M
