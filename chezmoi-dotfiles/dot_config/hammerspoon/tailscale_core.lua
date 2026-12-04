-- Pure parsing of `tailscale status` output. No hs.* dependencies (see
-- tailscale_core_test.lua).
--
-- Peer lines look like:
--   100.64.0.5  erp-mini  user@  macOS  active; direct 192.168.0.5:41641, tx 1 rx 2
--   100.64.0.5  erp-mini  user@  macOS  idle; relay "sfo"
--   100.64.0.9  other     user@  linux  -
--   100.64.0.7  laptop    user@  macOS  offline, last seen 1d ago

local M = {}

-- The app binary started directly from a non-interactive parent takes the GUI
-- path: it prints this message and still exits 0. That must never be read as
-- a healthy status. Returns the message line, or nil when the output is real.
function M.cli_error(output)
	return output:match("[^\n]*GUI failed to start[^\n]*")
end

-- Find peer `name`: returns its status line and IP (nil, nil when absent), and
-- the number of device lines (this machine plus peers) in the output.
local function scan(status, name)
	local devices, found_line, ip = 0, nil, nil
	for line in status:gmatch("[^\n]+") do
		local fields = {}
		for w in line:gmatch("%S+") do
			fields[#fields + 1] = w
		end
		if fields[1] and fields[1]:match("^%d+%.%d+%.%d+%.%d+$") then
			devices = devices + 1
		end
		if fields[2] == name and not found_line then
			found_line, ip = line, fields[1]
		end
	end
	return found_line, ip, devices
end

-- One-line summary of peer `name` from status output. Reads only data the
-- daemon already holds (no network traffic), so "idle" means no recent path,
-- not "proven reachable".
function M.peer_summary(status, name)
	local line, _, devices = scan(status, name)
	if line then
		local offline = line:match("offline[^\n]*")
		if offline then
			return string.format("%s: %s", name, offline)
		end
		local relay = line:match('relay "([^"]+)"')
		if relay then
			return string.format("%s: online, relayed via %s", name, relay)
		end
		if line:find("direct ", 1, true) then
			return string.format("%s: online, direct", name)
		end
		return string.format("%s: online, idle", name)
	end
	if devices <= 1 then
		-- Right after a network change the daemon can list no peers yet.
		return string.format("%s: no peers listed yet (still connecting?)", name)
	end
	return string.format("%s: not in tailnet status", name)
end

-- Is the peer listed and not offline? (Direct, relayed or idle all count.)
function M.peer_online(status, name)
	local line = scan(status, name)
	return line ~= nil and not line:find("offline", 1, true)
end

-- The peer's Tailscale IP, or nil when it isn't listed.
function M.peer_ip(status, name)
	local _, ip = scan(status, name)
	return ip
end

return M
