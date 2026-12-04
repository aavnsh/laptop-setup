-- Run: lua keepawake_core_test.lua  (from this directory)
package.path = "./?.lua;" .. package.path
local core = require("keepawake_core")

local failures = 0
local function eq(got, want, msg)
	if got ~= want then
		failures = failures + 1
		print(string.format("FAIL %s: got %s, want %s", msg, tostring(got), tostring(want)))
	end
end

local function interactive(line, ignore)
	return core.find_interactive_ssh(line .. "\n", ignore) ~= nil
end

-- Interactive sessions
eq(interactive("ssh -tt macmini WORKTREE_ALIAS=main zsh -ic 'x'"), true, "rmain: -tt with a command")
eq(interactive("ssh macmini"), true, "plain ssh host")
eq(interactive("/usr/bin/ssh user@macmini"), true, "full path and user@host")
eq(interactive("ssh -p 2222 macmini"), true, "option argument is not the host")
eq(interactive("ssh -i /Users/a/.ssh/id_ed25519 -o StrictHostKeyChecking=no host"), true, "-i and -o arguments")
eq(interactive("ssh -J jump host"), true, "jump host option")
eq(interactive("ssh -vvt host htop"), true, "combined flags requesting a pty")

-- Not interactive: transport, tunnels, control, no-pty
eq(interactive("ssh -o SendEnv=GIT_PROTOCOL git@github.com git-upload-pack 'a/b.git'"), false, "git over ssh")
eq(interactive("ssh host rsync --server -logDtpr . /dst"), false, "rsync over ssh")
eq(interactive("ssh -N -L 8080:localhost:80 host"), false, "tunnel -N")
eq(interactive("ssh -W host:22 jump"), false, "-W proxy")
eq(interactive("ssh -O check host"), false, "control command")
eq(interactive("ssh -T host cmd"), false, "-T no pty")
eq(interactive("ssh -f host cmd"), false, "backgrounded")
eq(interactive("ssh -s host sftp"), false, "subsystem")

-- Not ssh clients at all
eq(interactive("ssh-agent -l"), false, "ssh-agent")
eq(interactive("/usr/sbin/sshd -D"), false, "sshd")
eq(interactive("just rmain"), false, "just rmain")
eq(interactive("zellij attach macmini"), false, "non-ssh command naming a host")
eq(interactive("ssh"), false, "ssh with no host")

-- ignore list and first match among many lines
eq(interactive("ssh github.com", { "github.com" }), false, "ignored host")
eq(interactive("ssh other", { "github.com" }), true, "other host not ignored")
local many = table.concat({
	"/usr/bin/login -pf a",
	"ssh -o SendEnv=X git@github.com git-upload-pack 'r'",
	"ssh -tt macmini zsh",
}, "\n")
local hit = core.find_interactive_ssh(many, {})
eq(hit ~= nil and hit:sub(1, 11), "ssh -tt mac", "skips transport ssh, finds the session")
eq(core.find_interactive_ssh("", {}), nil, "empty ps")

-- find_interactive_ssh_to: only sessions to the listed hosts
local rmain = "ssh -tt macmini WORKTREE_ALIAS=main zsh -ic 'x'\n"
eq(core.find_interactive_ssh_to(rmain, { "macmini" }) ~= nil, true, "session to a listed host")
eq(core.find_interactive_ssh_to(rmain, { "erp-mini", "100.104.250.110" }), nil, "other hosts do not match")
eq(core.find_interactive_ssh_to("ssh 100.104.250.110\n", { "100.104.250.110" }) ~= nil, true, "session by tailnet ip")
eq(core.find_interactive_ssh_to("ssh user@macmini\n", { "macmini" }) ~= nil, true, "user@host")
eq(core.find_interactive_ssh_to("ssh -N macmini\n", { "macmini" }), nil, "tunnel to a listed host is not a session")
eq(core.find_interactive_ssh_to("ssh git@github.com git-upload-pack x\n", { "macmini" }), nil, "unrelated transport")
eq(core.find_interactive_ssh_to(rmain, {}), nil, "no hosts means no match")

-- count_lines
eq(core.count_lines(""), 0, "no files")
eq(core.count_lines("/a.jsonl\n/b.jsonl\n"), 2, "two files")
eq(core.count_lines("\n  \n"), 0, "blank lines ignored")

-- decide
local want, why = core.decide(true, false)
eq(want, true, "agent working wants awake")
eq(why[1], "Claude/Codex working", "reason working")
want, why = core.decide(false, true)
eq(why[1], "SSH session", "reason ssh")
want, why = core.decide(true, true)
eq(#why, 2, "both reasons listed")
eq(core.decide(false, false), false, "neither")

-- action: only end what we started
eq(core.action(true, false, false), "start", "want and inactive starts")
eq(core.action(true, true, false), "none", "want and already active")
eq(core.action(false, true, true), "end", "ends a session we started")
eq(core.action(false, true, false), "none", "leaves a manual session alone")
eq(core.action(false, false, false), "none", "idle and inactive")

-- adaptive interval and look-back window
eq(core.next_interval(true, 60, 600), 600, "relaxed while a session is active")
eq(core.next_interval(false, 60, 600), 60, "short while idle")
eq(core.window_minutes(60), 2, "window floor is 2 minutes")
eq(core.window_minutes(600), 10, "window covers the whole relaxed interval")
eq(core.window_minutes(90), 2, "window rounds up")
eq(core.window_minutes(150), 3, "window rounds up past the floor")

if failures > 0 then
	print(failures .. " failure(s)")
	os.exit(1)
end
print("all tests passed")
