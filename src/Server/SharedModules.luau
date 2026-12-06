--[[
	SharedModules

	Locates the shared OpenFarm package that server modules depend on.
	By default it lives at ReplicatedStorage.OpenFarm (see default.project.json).
	If you install it somewhere else, edit the path below.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:FindFirstChild("OpenFarm") or ReplicatedStorage:WaitForChild("OpenFarm", 10)
assert(shared, "[OpenFarm] ReplicatedStorage.OpenFarm was not found. See docs/getting-started.md")

return shared
