local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local src, out, name = process.args[1], process.args[2], process.args[3]
local m = roblox.Instance.new("ModuleScript")
m.Name = name
m.Source = fs.readFile(src)
fs.writeFile(out, roblox.serializeModel({ m }))
print("wrote " .. out)
