-- chezmoi drift check, reported to the health tray (see health.lua). Check
-- only: it runs `chezmoi status` and reports. It never applies, diffs or
-- changes anything; investigating and fixing drift is done by hand.

local core = require("drift_core")
local config = require("config")
local health = require("health")

local M = {}

local log = hs.logger.new("chezmoi_drift", "info")
local HOME = os.getenv("HOME")
local MAX_LISTED = 15
local MAX_ALERT_LINES = 8
local ALERTED_KEY = "chezmoi_drift.alerted"

local timer = nil
local startup_timer = nil
local wake_watcher = nil
local busy = false
local state = { pending = {}, edited = {} }

-- Newest chezmoi under mise's versioned install dir (survives upgrades).
local function mise_install()
	local base = HOME .. "/.local/share/mise/installs/aqua-twpayne-chezmoi"
	local ok, iter, dir = pcall(hs.fs.dir, base)
	if not ok then
		return nil
	end
	local versions = {}
	for name in iter, dir do
		if name:match("^%d") then
			versions[#versions + 1] = name
		end
	end
	table.sort(versions)
	if #versions > 0 then
		return base .. "/" .. versions[#versions] .. "/chezmoi"
	end
end

local function find_chezmoi()
	if config.chezmoi_path then
		return config.chezmoi_path
	end
	local candidates = {
		mise_install(),
		HOME .. "/.local/bin/chezmoi",
		"/opt/homebrew/bin/chezmoi",
		"/usr/local/bin/chezmoi",
	}
	for _, p in ipairs(candidates) do
		if p and hs.fs.attributes(p, "mode") then
			return p
		end
	end
end

local refresh

local function add_section(lines, title, list, hint)
	if #list == 0 then
		return
	end
	lines[#lines + 1] = title .. " (" .. #list .. ")" .. (hint and (" — " .. hint) or "")
	for i, e in ipairs(list) do
		if i > MAX_LISTED then
			lines[#lines + 1] = string.format("… and %d more", #list - MAX_LISTED)
			break
		end
		lines[#lines + 1] = string.format("%s  %s", core.label(e.code), e.path)
	end
end

-- Dismiss-to-continue dialog, shown only when the drift set changes.
local function alert_if_new()
	local sig = core.signature(state)
	local last = hs.settings.get(ALERTED_KEY) or {}
	local now = os.time()
	if sig == "" then
		-- Clean: forget the last alert so future drift alerts immediately.
		if last.sig and last.sig ~= "" then
			hs.settings.set(ALERTED_KEY, { sig = "", at = now })
		end
		return
	end
	if not core.should_alert(sig, last.sig or "", last.at, now, config.drift_realert_seconds) then
		return
	end
	hs.settings.set(ALERTED_KEY, { sig = sig, at = now })
	local ok, err = pcall(function()
		local lines = {}
		local split = core.classify(state)
		-- Local edits an apply would discard come first and are marked.
		for _, e in ipairs(split.at_risk) do
			if #lines < MAX_ALERT_LINES then
				lines[#lines + 1] = string.format("⚠ EDITED HERE, apply overwrites  %s", e.path)
			end
		end
		for _, list in ipairs({ split.edited_ok, split.pending_only }) do
			for _, e in ipairs(list) do
				if #lines < MAX_ALERT_LINES then
					lines[#lines + 1] = string.format("%s  %s", core.label(e.code), e.path)
				end
			end
		end
		local n = core.count(state)
		local risk = #split.at_risk
		local title = string.format("Dotfiles drift: %d file(s)", n)
		if risk > 0 then
			title = string.format("⚠ Dotfiles: %d local edit(s) would be OVERWRITTEN by apply", risk)
			lines[#lines + 1] = ""
			lines[#lines + 1] = "Keep: chezmoi re-add <path>   Discard: chezmoi apply <path>"
		end
		if n > #lines then
			lines[#lines + 1] = string.format("… and %d more", n - #lines)
		end
		local f = hs.screen.mainScreen():frame()
		hs.focus()
		-- hs.dialog.alert(x, y, callback, message, informativeText, button1, button2)
		hs.dialog.alert(f.x + (f.w - 420) / 2, f.y + f.h / 4, function() end, title, table.concat(lines, "\n"), "OK")
	end)
	if not ok then
		-- Don't record an alert that was never shown.
		log.e("alert failed: " .. tostring(err))
		hs.settings.set(ALERTED_KEY, last)
	end
end

local function render()
	local n = core.count(state)
	alert_if_new()

	if n == 0 then
		health.report("Dotfiles drift", { state = "ok", summary = "in sync" })
		return
	end
	local split = core.classify(state)
	local details = {}
	add_section(
		details,
		"⚠ OVERWRITE RISK: edited here, apply would discard",
		split.at_risk,
		"chezmoi re-add <path> to keep, chezmoi apply <path> to discard"
	)
	add_section(details, "Edited on this machine (already matches source)", split.edited_ok)
	add_section(details, "To apply", split.pending_only)
	local summary = string.format("%d file(s) differ", n)
	if #split.at_risk > 0 then
		summary = string.format("⚠ %d local edit(s) would be overwritten by apply (%d total)", #split.at_risk, n)
	end
	health.report("Dotfiles drift", {
		state = "fail",
		summary = summary,
		details = details,
	})
end

refresh = function()
	if busy then
		return
	end
	local bin = find_chezmoi()
	if not bin then
		log.w("chezmoi not found; set chezmoi_path in local.lua")
		health.report("Dotfiles drift", {
			state = "fail",
			summary = "chezmoi not found",
			details = { "set chezmoi_path in local.lua" },
		})
		return
	end
	busy = true
	health.begin("Dotfiles drift")
	local task
	local watchdog = hs.timer.doAfter(30, function()
		if task and task:isRunning() then
			task:terminate()
		end
	end)
	task = hs.task.new(bin, function(code, out, err)
		watchdog:stop()
		busy = false
		if code ~= 0 then
			-- Typically the state lock is held by an interactive chezmoi, or the
			-- 30s watchdog ended the task. The previous result was cleared when
			-- the check began, so report the failure; the next cycle retries.
			local first = ((err or ""):gsub("\n.*", ""))
			log.w(string.format("chezmoi status exit %s: %s", tostring(code), first))
			health.report("Dotfiles drift", {
				state = "fail",
				summary = "chezmoi status failed",
				details = {
					string.format("exit %s: %s", tostring(code), first),
					"usually another chezmoi holds the lock",
				},
			})
			return
		end
		state = core.parse_status(out or "")
		log.i("drift: " .. core.count(state))
		render()
	end, { "status" })
	-- A GUI app's PATH is minimal; chezmoi needs `age` for encrypted files.
	task:setEnvironment({
		HOME = HOME,
		USER = os.getenv("USER") or "",
		PATH = table.concat({
			HOME .. "/.local/share/mise/shims",
			HOME .. "/.local/bin",
			"/opt/homebrew/bin",
			"/usr/local/bin",
			"/usr/bin",
			"/bin",
		}, ":"),
	})
	task:start()
end

function M.start()
	health.set_runner("Dotfiles drift", refresh)
	timer = hs.timer.doEvery(config.drift_interval_seconds, refresh)
	wake_watcher = hs.caffeinate.watcher
		.new(function(event)
			if event == hs.caffeinate.watcher.systemDidWake then
				hs.timer.doAfter(10, refresh)
			end
		end)
		:start()
	startup_timer = hs.timer.doAfter(5, refresh) -- kept: an unreferenced timer can be garbage-collected
end

return M
