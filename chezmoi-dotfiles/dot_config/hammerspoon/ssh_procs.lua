-- ssh client lines from the process list, for checks that care about open
-- sessions (keep-awake, Tailscale fix deferral).
--
-- Only ssh lines come back. hs.task collects output until the command exits, so
-- a command whose output exceeds the ~64 KB pipe buffer blocks and never exits:
-- the full `ps -axo command` here is ~780 KB. Filter at the source.

local M = {}

local COMMAND = "/bin/ps -axo command | /usr/bin/grep -E '^([^ ]*/)?ssh( |$)' || true"

-- cb(output): the ssh process command lines, newline-separated (may be empty).
function M.lines(cb)
	hs.task
		.new("/bin/sh", function(_, out)
			cb(out or "")
		end, { "-c", COMMAND })
		:start()
end

return M
