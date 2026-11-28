--!nocheck
-- Sleepy Saves was called SSI before 1.4.0, and this was its file. Old snippets that load ssi.luau keep working:
-- this downloads sleepysaves.luau and runs it with the same arguments.
-- selene: allow(incorrect_standard_library_use)
local src = game:HttpGet("https://raw.githubusercontent.com/xelasleepi/SleepySaves/main/sleepysaves.luau", true)
return assert(loadstring(src, "=SleepySaves"))(...)
