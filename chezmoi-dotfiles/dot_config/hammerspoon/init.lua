-- Hammerspoon entry point (chezmoi-managed; macOS only).
-- Loaded via `defaults write org.hammerspoon.Hammerspoon MJConfigFile`, see
-- run_onchange_after_hammerspoon-config.sh.tmpl.
--
-- Event handlers live in modules next to this file; keep this file thin.

local config_dir = os.getenv("HOME") .. "/.config/hammerspoon"

-- Reload automatically when any config file changes.
ConfigWatcher = hs.pathwatcher
	.new(config_dir, function(files)
		for _, f in ipairs(files) do
			if f:match("%.lua$") then
				hs.reload()
				return
			end
		end
	end)
	:start()

-- Health tray first: modules report into it. The list fixes the row order.
local health = require("health")
health.start({ "Tailscale", "Required apps", "Keep awake", "Dotfiles drift", "Hotspot" })

-- Each module is started under a guard: a load or start error turns that row
-- red with the message, and the rest of the config still loads.
for _, m in ipairs({
	{ "Tailscale", "tailscale_watch" },
	{ "Hotspot", "hotspot" },
	{ "Dotfiles drift", "chezmoi_drift" },
	{ "Required apps", "required_apps" },
	{ "Keep awake", "keep_awake" },
}) do
	health.guard(m[1], function()
		require(m[2]).start()
	end)
end

-- Start Hammerspoon itself at login (the required-apps check depends on it).
hs.autoLaunch(true)

hs.alert.show("Hammerspoon loaded", 1)
