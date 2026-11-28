--!nocheck
--[[
	UniversalSynSaveInstance-compatible entry point for Sleepy Saves: https://github.com/xelasleepi/SleepySaves (MIT).
	Written by an AI: Claude, by Anthropic, in Claude Code.

	The usual USSI snippet works; only the repo URL changes:

		local Params = { RepoURL = "https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/", SSI = "saveinstance" }
		local synsaveinstance = loadstring(game:HttpGet(Params.RepoURL .. Params.SSI .. ".luau", true), Params.SSI)()
		synsaveinstance({ timeout = 15, SaveBytecode = true })

	Also synsaveinstance(game, options), synsaveinstance(workspace.Map, options) and
	synsaveinstance({ a, b }, options). It downloads sleepysaves.luau once, then runs it with the same arguments.
	USSI's option names are understood (docs/OPTIONS.md has the table); the two names that mean something
	different in Sleepy Saves (IgnoreNotArchivable, Callback) keep USSI's meaning here.
]]
local URL = "https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau"
local source

local function ussi(t)
	local c = table.clone(t or {})
	c.__USSI = true
	return c
end

return function(a, b)
	if not source then
		-- selene: allow(incorrect_standard_library_use)
		source = game:HttpGet(URL, true) -- executors add HttpGet to game
	end
	local chunk = assert(loadstring(source, "=SleepySaves"))
	if typeof(a) == "Instance" or (type(a) == "table" and typeof(a[1]) == "Instance") then
		return chunk(a, ussi(b))
	end
	return chunk(ussi(a))
end
