-- Shared alert-dedupe rule. No hs.* dependencies (see alert_core_test.lua).

local M = {}

-- Alert when there is something to report (sig ~= "") and either it differs
-- from the last alerted set, or the last alert is at least `ttl` seconds old.
-- Nothing to report (sig == "") never alerts.
function M.should_alert(sig, last_sig, last_at, now, ttl)
	if sig == "" then
		return false
	end
	if sig ~= last_sig then
		return true
	end
	return (now - (last_at or 0)) >= ttl
end

return M
