-- Pure parsing for `chezmoi status`. No hs.* dependencies (see
-- drift_core_test.lua).
--
-- Each line is "XY path". X compares the last state chezmoi wrote with the
-- actual file (non-blank: edited on this machine since). Y compares the actual
-- file with the target state (non-blank: `chezmoi apply` would change it; "R"
-- means a run_ script would run).

local M = {}

-- Returns { pending = { {code, path}... }, edited = { {code, path}... } }.
function M.parse_status(text)
	local state = { pending = {}, edited = {} }
	for line in text:gmatch("[^\n]+") do
		if #line >= 4 then
			local x, y, path = line:sub(1, 1), line:sub(2, 2), line:sub(4)
			if y ~= " " then
				state.pending[#state.pending + 1] = { code = y, path = path }
			end
			if x ~= " " then
				state.edited[#state.edited + 1] = { code = x, path = path }
			end
		end
	end
	return state
end

-- Splits drift by how dangerous it is:
--   at_risk      edited on this machine AND `chezmoi apply` would change it
--                (X and Y both set): an apply silently discards the local edit.
--   edited_ok    edited on this machine but already equal to the target.
--   pending_only source ahead of the destination; a plain `chezmoi apply`.
function M.classify(state)
	local pending_paths, risk_paths = {}, {}
	for _, e in ipairs(state.pending) do
		pending_paths[e.path] = true
	end
	local out = { at_risk = {}, edited_ok = {}, pending_only = {} }
	for _, e in ipairs(state.edited) do
		if pending_paths[e.path] then
			risk_paths[e.path] = true
			out.at_risk[#out.at_risk + 1] = e
		else
			out.edited_ok[#out.edited_ok + 1] = e
		end
	end
	for _, e in ipairs(state.pending) do
		if not risk_paths[e.path] then
			out.pending_only[#out.pending_only + 1] = e
		end
	end
	return out
end

-- Number of distinct paths with any drift.
function M.count(state)
	local seen, n = {}, 0
	for _, list in ipairs({ state.pending, state.edited }) do
		for _, e in ipairs(list) do
			if not seen[e.path] then
				seen[e.path] = true
				n = n + 1
			end
		end
	end
	return n
end

-- Stable fingerprint of the drift set; "" when clean. Used to alert only when
-- the set of drifted files changes.
function M.signature(state)
	local keys = {}
	for _, e in ipairs(state.pending) do
		keys[#keys + 1] = "P" .. e.code .. " " .. e.path
	end
	for _, e in ipairs(state.edited) do
		keys[#keys + 1] = "E" .. e.code .. " " .. e.path
	end
	table.sort(keys)
	return table.concat(keys, "\n")
end

-- Alert when there is drift and either the set changed since the last alert
-- or the last alert is older than `ttl` seconds. Clean state never alerts.
M.should_alert = require("alert_core").should_alert

local LABELS = { A = "add", D = "delete", M = "modify", R = "run script" }

function M.label(code)
	return LABELS[code] or code
end

return M
