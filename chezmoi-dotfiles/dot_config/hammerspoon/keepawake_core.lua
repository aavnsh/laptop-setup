-- Pure logic for the keep-awake check. No hs.* dependencies (see
-- keepawake_core_test.lua).

local M = {}

-- ssh options that take an argument (the next token, or the rest of the token).
local ARG_FLAGS = {}
for c in ("BbcDEeFIiJLlmOopQRSWw"):gmatch(".") do
	ARG_FLAGS[c] = true
end

-- Parse one `ps` command line. Returns nil unless it is an ssh client;
-- otherwise { host, interactive }. Interactive means a login session: not a
-- tunnel (-N, -W), control command (-O), backgrounded (-f), subsystem (-s) or
-- no-pty (-T) invocation, and either a pty was requested (-t/-tt) or there is
-- no remote command. That excludes transport uses such as `git` and `rsync`
-- over ssh, which pass a remote command and no -t.
local function parse_ssh(line)
	local tokens = {}
	for w in line:gmatch("%S+") do
		tokens[#tokens + 1] = w
	end
	local exe = tokens[1]
	if not exe or not (exe == "ssh" or exe:match("/ssh$")) then
		return nil
	end
	local ttys, no_session, commands, host = 0, false, 0, nil
	local i = 2
	while i <= #tokens do
		local tok = tokens[i]
		if not host and tok:sub(1, 1) == "-" and #tok > 1 then
			for j = 2, #tok do
				local c = tok:sub(j, j)
				if ARG_FLAGS[c] then
					if c == "W" or c == "O" then
						no_session = true
					end
					if j == #tok then
						i = i + 1 -- the argument is the next token
					end
					break
				end
				if c == "t" then
					ttys = ttys + 1
				elseif c == "T" or c == "N" or c == "f" or c == "s" then
					no_session = true
				end
			end
		elseif not host then
			host = tok:match("@(.+)$") or tok
		else
			commands = commands + 1
		end
		i = i + 1
	end
	if not host then
		return nil
	end
	return { host = host, interactive = (not no_session) and (ttys > 0 or commands == 0) }
end

M.parse_ssh = parse_ssh

-- First `ps` command line that is an interactive ssh session, ignoring any
-- host in `ignore_hosts`; nil when there is none.
function M.find_interactive_ssh(ps_output, ignore_hosts)
	local ignore = {}
	for _, h in ipairs(ignore_hosts or {}) do
		ignore[h] = true
	end
	for line in ps_output:gmatch("[^\n]+") do
		local info = parse_ssh(line)
		if info and info.interactive and not ignore[info.host] then
			return line
		end
	end
	return nil
end

-- First `ps` command line that is an interactive ssh session to one of `hosts`
-- (exact host, or the host part of user@host); nil when there is none.
function M.find_interactive_ssh_to(ps_output, hosts)
	local want = {}
	for _, h in ipairs(hosts or {}) do
		want[h] = true
	end
	for line in ps_output:gmatch("[^\n]+") do
		local info = parse_ssh(line)
		if info and info.interactive and want[info.host] then
			return line
		end
	end
	return nil
end

-- Number of non-empty lines (recently modified transcript files from `find`).
function M.count_lines(text)
	local n = 0
	for line in text:gmatch("[^\n]+") do
		if line:match("%S") then
			n = n + 1
		end
	end
	return n
end

-- Should the machine be kept awake, and why.
function M.decide(agent_active, ssh_open)
	local reasons = {}
	if agent_active then
		reasons[#reasons + 1] = "Claude/Codex working"
	end
	if ssh_open then
		reasons[#reasons + 1] = "SSH session"
	end
	return #reasons > 0, reasons
end

-- What to do with the Amphetamine session. Only a session we started is ever
-- ended; a session started by hand is left alone.
function M.action(want, active, we_started)
	if want and not active then
		return "start"
	end
	if not want and active and we_started then
		return "end"
	end
	return "none"
end

-- Seconds until the next check: relaxed once a session is already holding the
-- Mac awake (the only cost of a late check then is a slightly later sleep).
function M.next_interval(session_active, idle_seconds, active_seconds)
	return session_active and active_seconds or idle_seconds
end

-- How far back (minutes) to look for agent transcript changes: everything since
-- the previous check, never less than 2 minutes.
function M.window_minutes(interval_seconds)
	return math.max(2, math.ceil(interval_seconds / 60))
end

return M
