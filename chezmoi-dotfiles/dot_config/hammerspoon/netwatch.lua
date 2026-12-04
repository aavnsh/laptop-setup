-- Single SystemConfiguration watcher shared by all network-aware modules.
-- Subscribers get (changed_keys) on every IPv4 / AirPort change.

local M = {}

local KEY_IPV4 = "State:/Network/Global/IPv4"
local subscribers = {}
local store = nil

function M.subscribe(fn)
	subscribers[#subscribers + 1] = fn
	if store then
		return
	end
	store = hs.network.configuration.open()
	store:monitorKeys({ KEY_IPV4, "State:/Network/Interface/.*/AirPort" }, true)
	store:setCallback(function(_, changed_keys)
		for _, f in ipairs(subscribers) do
			f(changed_keys)
		end
	end)
	store:start()
end

-- Current primary interface name and router (gateway) address, or nil.
function M.primary()
	local s = store or hs.network.configuration.open()
	local r = s:contents(KEY_IPV4)
	r = r and (r[KEY_IPV4] or r) or nil
	if not r then
		return nil
	end
	return r.PrimaryInterface, r.Router
end

return M
