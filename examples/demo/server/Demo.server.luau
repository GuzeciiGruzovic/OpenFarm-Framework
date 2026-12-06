--[[
	OpenFarm demo: server bootstrap

	1. Creates the OpenFarm server with the demo content.
	2. Builds the demo world (farm plots, NPCs) and connects it.
	3. Starts the server and logs a few framework events.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local OpenFarmServer = require(ServerScriptService:WaitForChild("OpenFarmServer"))
local Content = require(ReplicatedStorage:WaitForChild("OpenFarmDemoContent"))
local DemoWorld = require(script.Parent:WaitForChild("DemoWorld"))

local world = DemoWorld.new(Content, Content.Config.Farm.MaxPlots)

local server = OpenFarmServer.new({
	Items = Content.Items,
	Crops = Content.Crops,
	Shops = Content.Shops,
	Npcs = Content.Npcs,
	Config = Content.Config,
	GetPlotPosition = function(player, plotId)
		return world:GetPlotPosition(player, plotId)
	end,
})

world:Attach(server)
server:Start()

-- Framework events are a convenient hook for analytics, quests or effects.
server.Events:On("Farm.Harvested", function(player, result)
	print(string.format("[OpenFarmDemo] %s harvested %d x %s", player.Name, result.Amount, result.ItemId))
end)
server.Events:On("Economy.Purchased", function(player, receipt)
	print(string.format("[OpenFarmDemo] %s bought %d x %s for %d", player.Name, receipt.Quantity, receipt.ItemId, receipt.Cost))
end)
server.Events:On("Security.Violation", function(player, kind)
	print(string.format("[OpenFarmDemo] security violation by %s: %s", player.Name, kind))
end)
