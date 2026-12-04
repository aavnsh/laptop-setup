-- Tunables. Machine-specific overrides (e.g. your phone's hotspot SSID) go in
-- ~/.config/hammerspoon/local.lua, which chezmoi does not manage:
--   return { hotspot_ssids = { "My iPhone" } }

local config = {
	-- Hotspot detection: gateway match (iPhone / Android defaults) or SSID.
	hotspot_gateways = { "172.20.10.1", "192.168.43.1" },
	hotspot_ssids = {},

	-- Data warning thresholds, cumulative per hotspot session.
	thresholds_mb = { 100, 500, 1000 },

	sample_seconds = 30,
	-- Off a hotspot longer than this, the next hotspot join starts a new session.
	grace_seconds = 600,
	top_apps = 5,

	-- Dotfiles drift: how often to run `chezmoi status`. Set chezmoi_path in
	-- local.lua if chezmoi is installed somewhere unusual.
	drift_interval_seconds = 600,
	-- Repeat the dialog for unchanged, unresolved drift after this long.
	drift_realert_seconds = 86400,

	-- Tailscale magicsock auto-fix: attempts per episode, and the minimum gap
	-- between fixes (a restart drops tailnet connections briefly).
	tailscale_interval_seconds = 600, -- also checked after every network change
	tailscale_fix_attempts = 2,
	-- Peer shown as an informational line on the Tailscale row (matches the
	-- doctor's default peer).
	tailscale_peer = "erp-mini",
	-- Extra names for that peer in ssh commands (e.g. an /etc/hosts alias). While
	-- the peer is online and an interactive ssh session to it (by name, Tailscale
	-- IP or alias) is open, a stuck MagicSock is not auto-fixed: the relay still
	-- carries the session and a restart would drop it.
	tailscale_ssh_aliases = { "macmini" },
	tailscale_fix_min_interval_seconds = 600,

	-- Keep awake (Amphetamine): on while Claude/Codex is working (a session
	-- transcript changed since the last check) or any interactive ssh session is
	-- open. Poll every 5 minutes while idle (you're at the keyboard for the
	-- first minutes of any session, which keeps the Mac awake on its own), and
	-- every 10 once a session is holding the Mac awake.
	keep_awake_idle_interval_seconds = 300,
	keep_awake_active_interval_seconds = 600,
	keep_awake_ssh_ignore_hosts = {}, -- e.g. { "github.com" }
	keep_awake_allow_display_sleep = true,

	-- Apps that should always be running (alert only). Names must match the
	-- app's display name or bundle file name, case-insensitive.
	required_apps = {
		"Dropbox",
		"Google Drive",
		"Zoolz",
		"Raycast",
		"Stats",
		"Syncthing",
		"AltTab",
		"Rectangle",
		"Itsycal",
		"Bartender 4",
		"Amphetamine",
	},
	-- First check this long after Hammerspoon starts, so login items can launch.
	required_apps_startup_delay_seconds = 120,
	required_apps_interval_seconds = 14400, -- every 4 hours
	required_apps_realert_seconds = 86400, -- repeat an unchanged alert after 1 day
}

local ok, overrides = pcall(require, "local")
if ok and type(overrides) == "table" then
	for k, v in pairs(overrides) do
		config[k] = v
	end
end

return config
