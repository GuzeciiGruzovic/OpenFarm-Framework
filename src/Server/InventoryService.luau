--[[
	InventoryService

	Owns one Inventory per loaded player, backed by the player's saved
	data (profile.Data.Inventory). All other services and your game code
	should change inventories through this service so that changes are
	validated, saved and replicated.

		server.Inventory:Give(player, "wheat_seed", 5, "QuestReward")
		server.Inventory:Take(player, "wheat", 3)
		server.Inventory:Transact(player, { wheat = -10, bread = 1 }, "Crafting")
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local Inventory = require(Shared.Inventory)
local Signal = require(Shared.Signal)
local TableUtil = require(Shared.TableUtil)

local InventoryService = {}
InventoryService.__index = InventoryService

function InventoryService.new(options)
	assert(options.Data and options.Items and options.Config, "InventoryService needs Data, Items and Config")
	return setmetatable({
		_data = options.Data,
		_items = options.Items,
		_config = options.Config,
		_bus = options.Bus,
		_inventories = {},
		Changed = Signal.new(), -- (player, deltas, reason)
	}, InventoryService)
end

--- The inventory section of a new player's data, including starting items.
function InventoryService:BuildTemplate()
	local data = Inventory.createData(self._config.Capacity)
	local inventory = Inventory.new(self._items, data)
	for _, itemId in TableUtil.keys(self._config.StartingItems) do
		local ok, err = inventory:Add(itemId, self._config.StartingItems[itemId])
		if not ok then
			error(string.format("OpenFarm config: Inventory.StartingItems.%s: %s", itemId, tostring(err)))
		end
	end
	inventory:Destroy()
	return data
end

function InventoryService:_attach(player, profile)
	local data = profile.Data.Inventory
	local issues = Inventory.sanitize(self._items, data, {
		DropUnknownItems = self._config.DropUnknownItems,
		Capacity = self._config.Capacity,
	})
	if #issues > 0 then
		warn(string.format("[OpenFarm] repaired inventory of %s: %s", tostring(player.Name), table.concat(issues, "; ")))
	end
	-- Raising Inventory.Capacity in config also applies to existing players.
	if data.Capacity < self._config.Capacity then
		data.Capacity = self._config.Capacity
	end

	local inventory = Inventory.new(self._items, data)
	inventory.Changed:Connect(function(deltas, reason)
		self._data:MarkDirty(player, "Inventory")
		self.Changed:Fire(player, deltas, reason)
		if self._bus then
			self._bus:Emit("Inventory.Changed", player, deltas, reason)
		end
	end)
	self._inventories[player] = inventory
end

function InventoryService:_detach(player)
	local inventory = self._inventories[player]
	if inventory then
		inventory:Destroy()
		self._inventories[player] = nil
	end
end

--- The player's Inventory object, or nil if their data isn't loaded.
function InventoryService:Get(player)
	return self._inventories[player]
end

function InventoryService:Give(player, itemId: string, count: number, reason: string?): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:Add(itemId, count, reason)
end

function InventoryService:Take(player, itemId: string, count: number, reason: string?): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:Remove(itemId, count, reason)
end

function InventoryService:Transact(player, changes: { [string]: number }, reason: string?): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:Transact(changes, reason)
end

function InventoryService:CanTransact(player, changes: { [string]: number }): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:CanTransact(changes)
end

function InventoryService:CanAdd(player, itemId: string, count: number): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:CanAdd(itemId, count)
end

function InventoryService:Move(player, from: number, to: number): (boolean, string?)
	local inventory = self._inventories[player]
	if not inventory then
		return false, Errors.NotLoaded
	end
	return inventory:Move(from, to)
end

function InventoryService:Count(player, itemId: string): number
	local inventory = self._inventories[player]
	return if inventory then inventory:Count(itemId) else 0
end

function InventoryService:Has(player, itemId: string, count: number?): boolean
	local inventory = self._inventories[player]
	return inventory ~= nil and inventory:Has(itemId, count)
end

--- A copy of the player's inventory data ({ Capacity, Slots }), or nil.
function InventoryService:Snapshot(player)
	local inventory = self._inventories[player]
	return inventory and inventory:Snapshot()
end

return InventoryService
