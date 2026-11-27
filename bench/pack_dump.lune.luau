local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local m = roblox.Instance.new("ModuleScript")
m.Name = "SSI_TestDump"
m.Source = "return [==[" .. fs.readFile(process.args[1]) .. "]==]"
fs.writeFile(process.args[2], roblox.serializeModel({ m }))
print("ok")
