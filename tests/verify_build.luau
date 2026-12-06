--[[
	Verifies the files produced by Rojo.

	Usage (from the repository root):
		rojo build default.project.json -o build/OpenFarmDemo.rbxl
		rojo build package.project.json -o build/OpenFarm.rbxm
		lune run tests/verify_build

	Checks that every script ended up in the right service with the right
	class, and that script sources match the files on disk.
]]

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local ROOT = string.gsub(string.gsub(process.cwd, "\\", "/"), "/$", "")
local failures = 0

local function check(condition: boolean, message: string)
	if condition then
		print("  PASS  " .. message)
	else
		failures += 1
		print("  FAIL  " .. message)
	end
end

local function find(root, path: string)
	local node = root
	for name in string.gmatch(path, "[^%.]+") do
		node = node and node:FindFirstChild(name)
	end
	return node
end

local function expectInstance(root, path: string, className: string)
	local instance = find(root, path)
	check(instance ~= nil and instance.ClassName == className, string.format("%s is a %s", path, className))
	return instance
end

local function expectSource(instance, file: string)
	if not instance then
		return
	end
	local source = fs.readFile(ROOT .. "/" .. file)
	check(instance.Source == source, string.format("%s source matches %s", instance.Name, file))
end

local placePath = ROOT .. "/build/OpenFarmDemo.rbxl"
local modelPath = ROOT .. "/build/OpenFarm.rbxm"
if not (fs.isFile(placePath) and fs.isFile(modelPath)) then
	print("Build files are missing. Run the rojo build commands listed at the top of this file first.")
	process.exit(2)
end

print("build/OpenFarmDemo.rbxl")
local game = roblox.deserializePlace(fs.readFile(placePath))

local shared = expectInstance(game, "ReplicatedStorage.OpenFarm", "ModuleScript")
expectSource(shared, "src/Shared/init.luau")
for _, name in { "Signal", "EventBus", "Validation", "Inventory", "CropRegistry", "GrowthModel", "Client", "RobloxTransport" } do
	expectSource(expectInstance(game, "ReplicatedStorage.OpenFarm." .. name, "ModuleScript"), "src/Shared/" .. name .. ".luau")
end
expectInstance(game, "ReplicatedStorage.OpenFarmDemoContent", "ModuleScript")

local server = expectInstance(game, "ServerScriptService.OpenFarmServer", "ModuleScript")
expectSource(server, "src/Server/init.luau")
for _, name in { "DataService", "FarmService", "NetworkService", "NpcService", "EconomyService", "SharedModules" } do
	expectInstance(game, "ServerScriptService.OpenFarmServer." .. name, "ModuleScript")
end
expectInstance(game, "ServerScriptService.OpenFarmServer.Stores", "Folder")
expectInstance(game, "ServerScriptService.OpenFarmServer.Stores.MemoryStore", "ModuleScript")

expectSource(expectInstance(game, "ServerScriptService.OpenFarmDemo.Demo", "Script"), "examples/demo/server/Demo.server.luau")
expectInstance(game, "ServerScriptService.OpenFarmDemo.DemoWorld", "ModuleScript")
expectSource(
	expectInstance(game, "StarterPlayer.StarterPlayerScripts.OpenFarmDemoClient.DemoClient", "LocalScript"),
	"examples/demo/client/DemoClient.client.luau"
)
expectInstance(game, "StarterPlayer.StarterPlayerScripts.OpenFarmDemoClient.DemoUI", "ModuleScript")

local baseplate = expectInstance(game, "Workspace.Baseplate", "Part")
check(baseplate ~= nil and baseplate.Anchored == true, "Baseplate is anchored")
expectInstance(game, "Workspace.SpawnLocation", "SpawnLocation")

-- Server code must never be replicated to clients.
local leaked = false
for _, descendant in game:GetService("ReplicatedStorage"):GetDescendants() do
	if descendant.Name == "DataService" or descendant.Name == "NetworkService" then
		leaked = true
	end
end
check(not leaked, "no server modules inside ReplicatedStorage")

print("build/OpenFarm.rbxm")
local roots = roblox.deserializeModel(fs.readFile(modelPath))
local folder = roots[1]
check(#roots == 1 and folder.ClassName == "Folder", "package root is a single Folder")
check(folder:FindFirstChild("OpenFarm") ~= nil, "package contains OpenFarm (shared)")
check(folder:FindFirstChild("OpenFarmServer") ~= nil, "package contains OpenFarmServer")
check(find(folder, "OpenFarm.Signal") ~= nil, "package OpenFarm includes Signal")
check(find(folder, "OpenFarmServer.Stores.RobloxStore") ~= nil, "package OpenFarmServer includes RobloxStore")

print("")
if failures > 0 then
	print(string.format("%d build check(s) failed", failures))
	process.exit(1)
end
print("All build checks passed")
