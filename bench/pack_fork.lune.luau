-- Packs USSI (or a fork of it) as a ModuleScript with its HttpGet calls pointed at a local stub (no network, no
-- remote code). lune run pack_fork.lune.luau saveinstance.luau out.rbxm [ModuleName, default USSI_Fork]
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local src = fs.readFile(process.args[1])
local n1, n2
src, n1 = string.gsub(src, "game:HttpGet%(", "__HTTPGET(")
src, n2 = string.gsub(src, "game%.HttpGet,", "__HTTPGET_M,")
-- the file ends with `return synsaveinstance`; wrap so the module returns a loader taking an env
local m = roblox.Instance.new("ModuleScript")
m.Name = process.args[3] or "USSI_Fork"
assert(not string.find(src, "]==========]", 1, true), "the source contains the long-string terminator")
m.Source = "return [==========[" .. src .. "]==========]"
fs.writeFile(process.args[2], roblox.serializeModel({ m }))
print("patched HttpGet calls:", n1, n2, "bytes", #src)
