-- Pure logic for the health tray. No hs.* dependencies (see
-- health_core_test.lua).
--
-- A check's report is { state, summary, details, checked_at } where state is
-- "ok", "fail", "na" (not applicable right now, never counts as a failure),
-- "pending" (never reported) or "running" (a check is in progress and its
-- previous result has been cleared).

local M = {}

local ICONS = { ok = "🟢", fail = "🔴", na = "⚪", pending = "⚪", running = "⏳" }

function M.icon(state)
	return ICONS[state] or ICONS.pending
end

-- Overall state over a list of reports: "fail" when any failed, else "pending"
-- when any has no result yet, else "ok". Also returns the failure count.
function M.overall(reports)
	local fails, pending = 0, false
	for _, r in ipairs(reports) do
		if r.state == "fail" then
			fails = fails + 1
		elseif r.state == "pending" or r.state == "running" then
			-- A check that is running has no valid result yet: unknown, not green.
			pending = true
		end
	end
	if fails > 0 then
		return "fail", fails
	end
	if pending then
		return "pending", 0
	end
	return "ok", 0
end

-- Menu-bar title icons: a heart whose colour is the overall state. Rows inside
-- the menu keep the dots above.
local TITLE_ICONS = { ok = "💚", fail = "❤️", pending = "🤍" }

-- Menu-bar title: the heart, plus a count when several checks fail.
function M.title(overall, fails)
	if overall == "fail" and fails > 1 then
		return TITLE_ICONS.fail .. " " .. fails
	end
	return TITLE_ICONS[overall] or TITLE_ICONS.pending
end

-- Names (in `order`) whose current state is `state`. A check with no report
-- yet counts as "pending".
function M.names_in_state(order, reports, state)
	local out = {}
	for _, name in ipairs(order) do
		local r = reports[name]
		if (r and r.state or "pending") == state then
			out[#out + 1] = name
		end
	end
	return out
end

-- One tray row: "🟢 Name — summary".
function M.row(name, report)
	local state = report and report.state or "pending"
	local summary = report and report.summary or "waiting for first check"
	return string.format("%s %s — %s", M.icon(state), name, summary)
end

-- Copy of `reports` without in-progress entries, for persisting: a "running"
-- row must never be saved, or a reload would show "checking…" forever.
function M.persistable(reports)
	local out = {}
	for name, r in pairs(reports) do
		if r.state ~= "running" then
			out[name] = r
		end
	end
	return out
end

-- Content fingerprint (ignores checked_at), used to avoid rewriting the saved
-- reports when nothing changed.
function M.fingerprint(report)
	return table.concat({ report.state or "", report.summary or "", table.concat(report.details or {}, "\n") }, "|")
end

return M
