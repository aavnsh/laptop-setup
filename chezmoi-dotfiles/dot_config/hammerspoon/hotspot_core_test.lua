-- Run: lua hotspot_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("hotspot_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

-- parse_netstat: row with and without MAC address column
local with_mac = [[
Name       Mtu   Network       Address            Ipkts Ierrs     Ibytes    Opkts Oerrs     Obytes  Coll
en0        1500  <Link#15>   60:3e:5f:88:1b:60 595145001     0 598572168167 276362510     0 95920407495     0
en0        1500  brahma.loca fe80:f::f:76ba:b8 595145001     - 598572168167 276362510     - 95920407495     -
]]
local rx, tx = core.parse_netstat(with_mac)
eq(rx, 598572168167, "netstat rx")
eq(tx, 95920407495, "netstat tx")
local no_mac = "utun4  1380  <Link#17>  100  0  2000  50  0  3000  0\n"
rx, tx = core.parse_netstat(no_mac)
eq(rx, 2000, "netstat no-mac rx")
eq(tx, 3000, "netstat no-mac tx")
eq(core.parse_netstat("garbage"), nil, "netstat garbage")

-- normalize
eq(core.normalize("Brave Browser H"), "Brave Browser", "normalize truncated helper")
eq(core.normalize("Discord Helper"), "Discord", "normalize helper")
eq(core.normalize("Bitwarden Helpe"), "Bitwarden", "normalize Helpe")
eq(core.normalize("Google Chrome Helper (Renderer)"), "Google Chrome", "normalize renderer")
eq(core.normalize("rapportd"), "rapportd", "normalize plain")

-- parse_nettop + proc_deltas
local csv = ",bytes_in,bytes_out,\napsd.336,10,20,\nBrave Browser H.40226,100,50,\nBrave Browser H.40227,1,1,\n"
local a = core.parse_nettop(csv)
eq(a["apsd.336"].bytes, 30, "nettop apsd bytes")
eq(a["Brave Browser H.40226"].name, "Brave Browser", "nettop name")
eq(next(core.proc_deltas(nil, a)), nil, "baseline has no deltas")
local b = core.parse_nettop(
	",bytes_in,bytes_out,\napsd.336,10,25,\nBrave Browser H.40226,300,150,\nBrave Browser H.40227,1,1,\ncurl.50000,500,0,\nlongrunner.100,9999999,0,\n"
)
local baseline_pid = core.max_pid(a)
eq(baseline_pid, 40227, "max_pid of baseline")
local d = core.proc_deltas(a, b, baseline_pid)
eq(d["apsd"], 5, "delta apsd")
eq(d["Brave Browser"], 300, "delta brave (grouped, one pid unchanged)")
eq(d["curl"], 500, "process started after baseline counts fully")
eq(d["longrunner"], nil, "long-running process first seen mid-session is only baselined")

-- nettop counters can shrink between samples (real Brave data); that must
-- contribute nothing, never the whole new value.
local brave1 = core.parse_nettop(",bytes_in,bytes_out,\nBrave Browser H.40226,2279912902,0,\n")
local brave2 = core.parse_nettop(",bytes_in,bytes_out,\nBrave Browser H.40226,2279667757,0,\n")
eq(next(core.proc_deltas(brave1, brave2, 99999)), nil, "shrinking counter contributes nothing")
local brave3 = core.parse_nettop(",bytes_in,bytes_out,\nBrave Browser H.40226,2279668757,0,\n")
eq(core.proc_deltas(brave2, brave3, 99999)["Brave Browser"], 1000, "growth after a shrink counts only the increase")

-- advance_total incl. reboot
local s = { total = 0 }
core.advance_total(s, 100, 100)
eq(s.total, 0, "first sample is baseline")
core.advance_total(s, 150, 150)
eq(s.total, 100, "delta added")
core.advance_total(s, 10, 10)
eq(s.total, 120, "counter reset counts new value")

-- top
local top = core.top({ a = 5, b = 9, c = 9 }, 2)
eq(#top, 2, "top length")
eq(top[1].name, "b", "top order tie-break by name")
eq(top[2].name, "c", "top second")

-- newly_crossed fires once per threshold
local alerted = {}
local x = core.newly_crossed({ 100, 500 }, alerted, 150 * 1000 * 1000)
eq(#x, 1, "crossed 100")
eq(x[1], 100, "crossed value")
eq(#core.newly_crossed({ 100, 500 }, alerted, 160 * 1000 * 1000), 0, "no repeat alert")
eq(#core.newly_crossed({ 100, 500 }, alerted, 600 * 1000 * 1000), 1, "crossed 500")

-- session grace
eq(core.starts_new_session(nil, "k", 0, 600), true, "no session")
eq(core.starts_new_session({ key = "k", last_seen = 0 }, "k", 300, 600), false, "within grace")
eq(core.starts_new_session({ key = "k", last_seen = 0 }, "k", 700, 600), true, "past grace")
eq(core.starts_new_session({ key = "k", last_seen = 0 }, "other", 10, 600), true, "different hotspot")

-- fmt
eq(core.fmt_bytes(1500000), "2 MB", "fmt MB")
eq(core.fmt_bytes(2500000000), "2.50 GB", "fmt GB")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
