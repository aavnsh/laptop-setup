-- Pure logic for the required-apps check. No hs.* dependencies (see
-- required_core_test.lua).

local M = {}

-- Required app names that are not among `running_names` (case-insensitive,
-- exact match). Preserves the order of `required`.
function M.missing(required, running_names)
	local running = {}
	for _, n in ipairs(running_names) do
		running[n:lower()] = true
	end
	local out = {}
	for _, name in ipairs(required) do
		if not running[name:lower()] then
			out[#out + 1] = name
		end
	end
	return out
end

-- Order-independent fingerprint of the missing set; "" when none.
function M.signature(missing)
	local copy = {}
	for i, n in ipairs(missing) do
		copy[i] = n
	end
	table.sort(copy)
	return table.concat(copy, "\n")
end

return M
