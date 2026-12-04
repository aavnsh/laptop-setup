-- Run: lua tailscale_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("tailscale_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

local status = table.concat({
	"100.64.0.1   brahma       user@   macOS   -",
	"100.64.0.5   erp-mini     user@   macOS   active; direct 192.168.0.5:41641, tx 1234 rx 5678",
	'100.64.0.6   relayed-box  user@   linux   idle; relay "sfo"',
	"100.64.0.7   macbook-pro  user@   macOS   offline, last seen 1d ago",
	"100.64.0.9   quiet        user@   linux   -",
}, "\n")

eq(core.peer_summary(status, "erp-mini"), "erp-mini: online, direct", "direct")
eq(core.peer_summary(status, "relayed-box"), "relayed-box: online, relayed via sfo", "relay")
eq(core.peer_summary(status, "macbook-pro"), "macbook-pro: offline, last seen 1d ago", "offline keeps last seen")
eq(core.peer_summary(status, "quiet"), "quiet: online, idle", "idle")
eq(core.peer_summary(status, "missing"), "missing: not in tailnet status", "missing peer")
eq(core.peer_summary("", "erp-mini"), "erp-mini: no peers listed yet (still connecting?)", "empty status")
-- only this machine listed (peers not loaded yet): connecting, not "missing"
eq(
	core.peer_summary("100.75.172.127   brahma   nash4b@   macOS   -\n", "erp-mini"),
	"erp-mini: no peers listed yet (still connecting?)",
	"self only"
)
-- exact name only: a longer name containing the peer must not match
eq(
	core.peer_summary("100.64.0.1 me user@ macOS -\n100.64.0.5 erp-mini-2 user@ macOS -", "erp-mini"),
	"erp-mini: not in tailnet status",
	"exact match"
)

-- peer_online: direct, relayed and idle count; offline and absent do not
eq(core.peer_online(status, "erp-mini"), true, "direct is online")
eq(core.peer_online(status, "relayed-box"), true, "relay is online")
eq(core.peer_online(status, "quiet"), true, "idle is online")
eq(core.peer_online(status, "macbook-pro"), false, "offline is not online")
eq(core.peer_online(status, "missing"), false, "absent is not online")
eq(core.peer_online("", "erp-mini"), false, "empty status")

-- peer_ip
eq(core.peer_ip(status, "erp-mini"), "100.64.0.5", "peer ip")
eq(core.peer_ip(status, "missing"), nil, "no ip for an absent peer")

-- cli_error: the GUI-start failure exits 0 and must be recognised
local gui_fail =
	"The Tailscale GUI failed to start: The operation couldn't be completed. (Tailscale.CLIError error 3.)\n"
eq(core.cli_error(gui_fail) ~= nil, true, "GUI failure detected")
eq(core.cli_error(status), nil, "real status is not an error")
eq(core.cli_error(""), nil, "empty output is not this error")

-- route_info / route_problem: parse `route -n get <ip>`
local route_tunnel =
	"   route to: 100.104.250.110\ndestination: 100.64.0.0\n       mask: 255.192.0.0\n  interface: utun20\n      flags: <UP,DONE,CLONING,STATIC>\n"
local route_stray =
	"   route to: 100.104.250.110\ndestination: 100.64.0.0\n       mask: 255.192.0.0\n    gateway: 192.168.8.1\n  interface: en0\n"
local iface, gw = core.route_info(route_stray)
eq(iface, "en0", "route_info interface")
eq(gw, "192.168.8.1", "route_info gateway")
eq(select(2, core.route_info(route_tunnel)), nil, "tunnel route has no gateway")
eq(core.route_problem(route_tunnel, "100.104.250.110"), nil, "utun route is fine")
eq(
	core.route_problem(route_stray, "100.104.250.110"),
	"100.104.250.110 routes out en0 via 192.168.8.1, not the Tailscale tunnel",
	"stray en0 route flagged"
)
eq(
	core.route_problem("  interface: en0\n", "100.64.0.5"),
	"100.64.0.5 routes out en0, not the Tailscale tunnel",
	"no gateway line"
)
eq(
	core.route_problem("route: writing to routing socket: not in table\n", "100.64.0.5"),
	"no route to 100.64.0.5",
	"no route"
)
eq(core.route_problem("  interface: utun9x\n", "100.64.0.5") ~= nil, true, "utun-lookalike is not a tunnel")

eq(core.route_summary(route_tunnel, "100.104.250.110"), "Route: 100.104.250.110 via utun20", "route summary")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
