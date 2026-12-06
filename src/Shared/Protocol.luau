--[[
	Protocol

	Names shared by the server and client networking layers: the remote
	instances, request actions (client -> server) and push channels
	(server -> client). Keeping them in one module prevents string typos
	from silently breaking replication.
]]

local Protocol = {
	Version = 1,

	FolderName = "OpenFarmNet",
	RequestName = "Request",
	PushName = "Push",

	Actions = table.freeze({
		Sync = "Sync",
		Plant = "Farm.Plant",
		Water = "Farm.Water",
		Harvest = "Farm.Harvest",
		ClearPlot = "Farm.Clear",
		UnlockPlot = "Farm.UnlockPlot",
		MoveSlot = "Inventory.Move",
		GetShop = "Shop.Get",
		Buy = "Shop.Buy",
		Sell = "Shop.Sell",
		Interact = "Npc.Interact",
		Choose = "Npc.Choose",
		CloseDialogue = "Npc.Close",
	}),

	Channels = table.freeze({
		Snapshot = "Snapshot", -- (snapshot) full private state of the receiving player
		Inventory = "Inventory", -- ({ Capacity, Slots })
		Currencies = "Currencies", -- ({ [currency]: number })
		Flags = "Flags", -- ({ [flag]: true })
		Stats = "Stats", -- (stats table)
		Farm = "Farm", -- (userId, { Unlocked, Plots }) a whole farm, sent to everyone
		FarmPlot = "FarmPlot", -- (userId, plotId, plotView | false) one plot, sent to everyone
		FarmRemoved = "FarmRemoved", -- (userId) farm owner left
		Notice = "Notice", -- (code, message) informational message
	}),
}

return table.freeze(Protocol)
