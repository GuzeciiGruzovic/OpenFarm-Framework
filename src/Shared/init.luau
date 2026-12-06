--[[
	OpenFarm (shared)

	Modules that run on both the server and the client. Server-only
	services live in ServerScriptService.OpenFarmServer.

		local OpenFarm = require(game:GetService("ReplicatedStorage").OpenFarm)
		local items = OpenFarm.ItemRegistry.new(myItems)
]]

return table.freeze({
	Version = "0.1.0",

	Signal = require(script.Signal),
	EventBus = require(script.EventBus),
	TableUtil = require(script.TableUtil),
	Validation = require(script.Validation),
	RateLimiter = require(script.RateLimiter),
	Errors = require(script.Errors),
	Protocol = require(script.Protocol),
	ItemRegistry = require(script.ItemRegistry),
	CropRegistry = require(script.CropRegistry),
	GrowthModel = require(script.GrowthModel),
	Inventory = require(script.Inventory),
	RobloxTransport = require(script.RobloxTransport),
	Client = require(script.Client),
})
