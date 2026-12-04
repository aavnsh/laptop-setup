-- Pure logic for hotspot data tracking. No hs.* dependencies, so it can be
-- unit-tested with a plain Lua interpreter (see hotspot_core_test.lua).

local M = {}

-- Parse `netstat -ib -I <iface>` output; return rx_bytes, tx_bytes from the
-- <Link#N> row, or nil when the row is missing.
function M.parse_netstat(text)
	for line in text:gmatch("[^\n]+") do
		if line:find("<Link#", 1, true) then
			local f = {}
			for w in line:gmatch("%S+") do
				f[#f + 1] = w
			end
			-- Rows without a MAC address column shift every field left by one.
			local o = (f[4] and f[4]:find(":", 1, true)) and 0 or -1
			local rx, tx = tonumber(f[7 + o]), tonumber(f[10 + o])
			if rx and tx then
				return rx, tx
			end
		end
	end
end

-- Group helper processes under their app: "Brave Browser H" -> "Brave Browser".
function M.normalize(name)
	name = name:gsub("%s+Helper.*$", ""):gsub("%s+Helpe$", ""):gsub("%s+H$", "")
	return name
end

-- Parse `nettop -P -L 1 -J bytes_in,bytes_out` CSV into
-- { ["name.pid"] = { name = <app>, bytes = in + out } }.
function M.parse_nettop(csv)
	local procs = {}
	for line in csv:gmatch("[^\n]+") do
		local key, bin, bout = line:match("^(.-),(%d+),(%d+),")
		if key and key ~= "" then
			local name = key:match("^(.*)%.%d+$") or key
			procs[key] = {
				name = M.normalize(name),
				pid = tonumber(key:match("%.(%d+)$")),
				bytes = tonumber(bin) + tonumber(bout),
			}
		end
	end
	return procs
end

-- Highest pid in a nettop sample (the session baseline).
function M.max_pid(procs)
	local max = 0
	for _, p in pairs(procs) do
		if p.pid and p.pid > max then
			max = p.pid
		end
	end
	return max
end

-- Per-app byte deltas between two nettop samples. `prev` nil means baseline
-- (no deltas). nettop reports lifetime bytes, and a long-running process can
-- first show up mid-session, so a key unseen in `prev` counts fully only when
-- its pid is above `baseline_pid` (it started after the baseline); otherwise
-- it just becomes a baseline. nettop's per-process counters can go DOWN
-- between samples (observed on Brave: 2279912902 -> 2279667757), so a
-- shrinking counter contributes nothing; only increases count.
function M.proc_deltas(prev, cur, baseline_pid)
	local deltas = {}
	if not prev then
		return deltas
	end
	for key, p in pairs(cur) do
		local before = prev[key]
		local d = 0
		if before then
			d = p.bytes >= before.bytes and (p.bytes - before.bytes) or 0
		elseif p.pid and baseline_pid and p.pid > baseline_pid then
			d = p.bytes
		end
		if d > 0 then
			deltas[p.name] = (deltas[p.name] or 0) + d
		end
	end
	return deltas
end

-- Add a counter sample to a running total. A counter that went backwards
-- (reboot, interface reset) contributes its whole new value.
function M.advance_total(state, rx, tx)
	local now = rx + tx
	if state.last then
		local d = now - state.last
		if d < 0 then
			d = now
		end
		state.total = state.total + d
	end
	state.last = now
	return state
end

-- Top `n` apps by bytes as an array of { name, bytes }.
function M.top(apps, n)
	local list = {}
	for name, bytes in pairs(apps) do
		list[#list + 1] = { name = name, bytes = bytes }
	end
	table.sort(list, function(a, b)
		if a.bytes ~= b.bytes then
			return a.bytes > b.bytes
		end
		return a.name < b.name
	end)
	local out = {}
	for i = 1, math.min(n, #list) do
		out[i] = list[i]
	end
	return out
end

-- Thresholds (MB) newly crossed by `total` bytes; marks them in `alerted`.
function M.newly_crossed(thresholds_mb, alerted, total)
	local crossed = {}
	for _, mb in ipairs(thresholds_mb) do
		-- String keys: the table is persisted via hs.settings (plist).
		local k = tostring(mb)
		if total >= mb * 1000 * 1000 and not alerted[k] then
			alerted[k] = true
			crossed[#crossed + 1] = mb
		end
	end
	return crossed
end

-- Decide whether the current hotspot continues the stored session.
-- session: { key, last_seen } or nil. Returns true when a new session starts.
function M.starts_new_session(session, key, now, grace_seconds)
	if not session then
		return true
	end
	if session.key ~= key then
		return true
	end
	return (now - session.last_seen) > grace_seconds
end

function M.fmt_bytes(b)
	if b >= 1000 * 1000 * 1000 then
		return string.format("%.2f GB", b / 1e9)
	elseif b >= 1000 * 1000 then
		return string.format("%.0f MB", b / 1e6)
	end
	return string.format("%.0f KB", b / 1e3)
end

return M
