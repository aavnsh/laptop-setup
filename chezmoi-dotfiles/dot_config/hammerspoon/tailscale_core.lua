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

-- Interface and gateway from `route -n get <ip>` output; nil for a missing
-- field (e.g. "not in table" prints neither).
function M.route_info(output)
	return output:match("interface:%s*(%S+)"), output:match("gateway:%s*(%S+)")
end

-- Does traffic to `ip` (a peer's Tailscale address) leave through the tunnel?
-- Returns nil when it does (any utun interface), else a one-line problem.
--
-- `tailscale ping` goes through the daemon, so it keeps working when the OS
-- routes 100.64.0.0/10 elsewhere (e.g. a stray static route out en0): only
-- ssh/vnc/anything that opens a socket times out. Status output alone looks
-- healthy then, so this has to ask the routing table.
function M.route_problem(output, ip)
	local iface, gateway = M.route_info(output)
	if not iface then
		return string.format("no route to %s", ip)
	end
	if iface:match("^utun%d+$") then
		return nil
	end
	local via = gateway and (" via " .. gateway) or ""
	return string.format("%s routes out %s%s, not the Tailscale tunnel", ip, iface, via)
end

-- One-line detail for a passing route check, e.g. "Route: 100.64.0.5 via utun20".
-- Only meaningful when route_problem returned nil.
function M.route_summary(output, ip)
	local iface = M.route_info(output)
	return string.format("Route: %s via %s", ip, iface or "?")
end

return M
