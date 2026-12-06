--[[
	Inventory

	A slot-based, stacking inventory model. It operates directly on a plain
	data table so the same table can live inside saved player data:

		{ Capacity = 24, Slots = { { Id = "wheat_seed", Count = 12 }, ... } }

	* Slots form a dense array (no holes), so the table is DataStore-safe.
	* Every mutation is all-or-nothing: Add/Remove/Transact either fully
	  succeed or change nothing and return an error code.
	* `Changed` fires (deltas, reason) after each successful mutation,
	  where deltas is { [itemId] = amountAddedOrRemoved }.

	The model does not know about players or networking; InventoryService
	wraps one Inventory per player on the server.
]]

local Errors = require(script.Parent.Errors)
local Signal = require(script.Parent.Signal)
local TableUtil = require(script.Parent.TableUtil)
local Validation = require(script.Parent.Validation)

local DEFAULT_CAPACITY = 24
local MAX_QUANTITY = 1000000000

export type Slot = { Id: string, Count: number }
export type InventoryData = { Capacity: number, Slots: { Slot } }

local Inventory = {}
Inventory.__index = Inventory

-- Pure helpers operating on data tables ---------------------------------

local function maxStackFor(registry, itemId: string): number
	-- Unknown items (e.g. removed from config after being saved) never merge.
	return registry:GetMaxStack(itemId) or 1
end

local function countIn(data: InventoryData, itemId: string): number
	local total = 0
	for _, slot in data.Slots do
		if slot.Id == itemId then
			total += slot.Count
		end
	end
	return total
end

local function spaceFor(data: InventoryData, registry, itemId: string): number
	local maxStack = maxStackFor(registry, itemId)
	local space = 0
	for _, slot in data.Slots do
		if slot.Id == itemId and slot.Count < maxStack then
			space += maxStack - slot.Count
		end
	end
	local freeSlots = math.max(0, data.Capacity - #data.Slots)
	return space + freeSlots * maxStack
end

local function isQuantity(value: any): boolean
	return Validation.isInteger(value) and value > 0 and value <= MAX_QUANTITY
end

local function addTo(data: InventoryData, registry, itemId: string, count: number): (boolean, string?)
	if not registry:Has(itemId) then
		return false, Errors.UnknownItem
	end
	if not isQuantity(count) then
		return false, Errors.InvalidQuantity
	end
	if spaceFor(data, registry, itemId) < count then
		return false, Errors.InventoryFull
	end
	local maxStack = maxStackFor(registry, itemId)
	local remaining = count
	for _, slot in data.Slots do
		if remaining == 0 then
			break
		end
		if slot.Id == itemId and slot.Count < maxStack then
			local moved = math.min(maxStack - slot.Count, remaining)
			slot.Count += moved
			remaining -= moved
		end
	end
	while remaining > 0 do
		local moved = math.min(maxStack, remaining)
		table.insert(data.Slots, { Id = itemId, Count = moved })
		remaining -= moved
	end
	return true
end

local function removeFrom(data: InventoryData, itemId: string, count: number): (boolean, string?)
	if type(itemId) ~= "string" then
		return false, Errors.UnknownItem
	end
	if not isQuantity(count) then
		return false, Errors.InvalidQuantity
	end
	if countIn(data, itemId) < count then
		return false, Errors.MissingItem
	end
	local remaining = count
	for index = #data.Slots, 1, -1 do
		local slot = data.Slots[index]
		if slot.Id == itemId then
			local taken = math.min(slot.Count, remaining)
			slot.Count -= taken
			remaining -= taken
			if slot.Count == 0 then
				table.remove(data.Slots, index)
			end
			if remaining == 0 then
				break
			end
		end
	end
	return true
end

local function sortedChanges(changes: { [string]: number }): { { Id: string, Delta: number } }
	local list = {}
	for itemId, delta in changes do
		table.insert(list, { Id = itemId, Delta = delta })
	end
	table.sort(list, function(a, b)
		return tostring(a.Id) < tostring(b.Id)
	end)
	return list
end

local function applyChanges(data: InventoryData, registry, changes: { [string]: number }): (boolean, string?)
	local list = sortedChanges(changes)
	-- Removals first so freed space can be used by additions.
	for _, change in list do
		if type(change.Id) ~= "string" or not Validation.isInteger(change.Delta) then
			return false, Errors.InvalidQuantity
		end
		if change.Delta < 0 then
			local ok, err = removeFrom(data, change.Id, -change.Delta)
			if not ok then
				return false, err
			end
		end
	end
	for _, change in list do
		if change.Delta > 0 then
			local ok, err = addTo(data, registry, change.Id, change.Delta)
			if not ok then
				return false, err
			end
		end
	end
	return true
end

-- Static API --------------------------------------------------------------

--- Creates an empty data table.
function Inventory.createData(capacity: number?): InventoryData
	return { Capacity = capacity or DEFAULT_CAPACITY, Slots = {} }
end

--- Repairs a data table loaded from storage in place and returns a list
--- of human readable issues that were fixed. Invalid slots are removed,
--- over-full stacks are split. Unknown item ids are kept unless
--- options.DropUnknownItems is true (so removing an item from config
--- doesn't silently delete player data).
function Inventory.sanitize(registry, data: any, options: { DropUnknownItems: boolean?, Capacity: number? }?): { string }
	local issues = {}
	if type(data) ~= "table" then
		return { "inventory data was not a table" }
	end
	if not (Validation.isInteger(data.Capacity) and data.Capacity >= 0) then
		table.insert(issues, "invalid capacity replaced")
		data.Capacity = options and options.Capacity or DEFAULT_CAPACITY
	end
	if type(data.Slots) ~= "table" then
		table.insert(issues, "slots were not a table")
		data.Slots = {}
		return issues
	end

	local cleaned = {}
	for _, slot in data.Slots do
		if type(slot) ~= "table" or type(slot.Id) ~= "string" or not isQuantity(slot.Count) then
			table.insert(issues, "removed an invalid slot")
		elseif not registry:Has(slot.Id) and options and options.DropUnknownItems then
			table.insert(issues, "dropped unknown item " .. slot.Id)
		else
			local maxStack = registry:GetMaxStack(slot.Id)
			if maxStack and slot.Count > maxStack then
				table.insert(issues, "split an over-full stack of " .. slot.Id)
				local remaining = slot.Count
				while remaining > 0 do
					local amount = math.min(maxStack, remaining)
					table.insert(cleaned, { Id = slot.Id, Count = amount })
					remaining -= amount
				end
			else
				table.insert(cleaned, { Id = slot.Id, Count = slot.Count })
			end
		end
	end
	table.clear(data.Slots)
	for index, slot in cleaned do
		data.Slots[index] = slot
	end
	return issues
end

--- Wraps a data table (created if omitted). `registry` is an ItemRegistry.
function Inventory.new(registry, data: InventoryData?, options: { Capacity: number? }?)
	assert(
		type(registry) == "table" and type(registry.GetMaxStack) == "function",
		"Inventory.new expects an ItemRegistry"
	)
	local inventoryData = data or Inventory.createData(options and options.Capacity)
	assert(type(inventoryData) == "table", "Inventory data must be a table")
	inventoryData.Capacity = inventoryData.Capacity or (options and options.Capacity) or DEFAULT_CAPACITY
	inventoryData.Slots = inventoryData.Slots or {}

	return setmetatable({
		_registry = registry,
		_data = inventoryData,
		Changed = Signal.new(),
	}, Inventory)
end

-- Queries -----------------------------------------------------------------

--- Total amount of an item across all stacks.
function Inventory:Count(itemId: string): number
	return countIn(self._data, itemId)
end

--- True if the inventory holds at least `count` (default 1) of an item.
function Inventory:Has(itemId: string, count: number?): boolean
	return countIn(self._data, itemId) >= (count or 1)
end

--- { [itemId] = total } for every item held.
function Inventory:Contents(): { [string]: number }
	local totals = {}
	for _, slot in self._data.Slots do
		totals[slot.Id] = (totals[slot.Id] or 0) + slot.Count
	end
	return totals
end

--- How many more units of `itemId` would fit.
function Inventory:SpaceFor(itemId: string): number
	if not self._registry:Has(itemId) then
		return 0
	end
	return spaceFor(self._data, self._registry, itemId)
end

--- True if `count` units of `itemId` would fit. Returns ok, errorCode.
function Inventory:CanAdd(itemId: string, count: number): (boolean, string?)
	if not self._registry:Has(itemId) then
		return false, Errors.UnknownItem
	end
	if not isQuantity(count) then
		return false, Errors.InvalidQuantity
	end
	if spaceFor(self._data, self._registry, itemId) < count then
		return false, Errors.InventoryFull
	end
	return true
end

--- True if a multi-item change set could be applied. See :Transact.
function Inventory:CanTransact(changes: { [string]: number }): (boolean, string?)
	local simulation = TableUtil.deepCopy(self._data)
	return applyChanges(simulation, self._registry, changes)
end

function Inventory:GetCapacity(): number
	return self._data.Capacity
end

function Inventory:UsedSlots(): number
	return #self._data.Slots
end

function Inventory:FreeSlots(): number
	return math.max(0, self._data.Capacity - #self._data.Slots)
end

--- A copy of one slot, or nil.
function Inventory:GetSlot(index: number): Slot?
	local slot = self._data.Slots[index]
	return slot and { Id = slot.Id, Count = slot.Count }
end

--- A deep copy of all slots.
function Inventory:GetSlots(): { Slot }
	return TableUtil.deepCopy(self._data.Slots)
end

--- A deep copy of the whole data table (for replication).
function Inventory:Snapshot(): InventoryData
	return TableUtil.deepCopy(self._data)
end

--- The live data table. Mutating it directly bypasses validation and
--- the Changed signal; prefer the methods.
function Inventory:GetData(): InventoryData
	return self._data
end

-- Mutations ---------------------------------------------------------------

function Inventory:_changed(deltas: { [string]: number }, reason: string)
	self.Changed:Fire(deltas, reason)
end

--- Adds `count` units of an item. All-or-nothing.
function Inventory:Add(itemId: string, count: number, reason: string?): (boolean, string?)
	local ok, err = addTo(self._data, self._registry, itemId, count)
	if not ok then
		return false, err
	end
	self:_changed({ [itemId] = count }, reason or "Add")
	return true
end

--- Removes `count` units of an item (newest stacks first). All-or-nothing.
function Inventory:Remove(itemId: string, count: number, reason: string?): (boolean, string?)
	local ok, err = removeFrom(self._data, itemId, count)
	if not ok then
		return false, err
	end
	self:_changed({ [itemId] = -count }, reason or "Remove")
	return true
end

--- Applies several changes atomically. `changes` maps item ids to signed
--- amounts: { carrot = -5, coin_pouch = 1 }. Removals are applied before
--- additions, so space freed by a removal can be reused.
function Inventory:Transact(changes: { [string]: number }, reason: string?): (boolean, string?)
	if type(changes) ~= "table" then
		return false, Errors.InvalidQuantity
	end
	local simulation = TableUtil.deepCopy(self._data)
	local ok, err = applyChanges(simulation, self._registry, changes)
	if not ok then
		return false, err
	end
	table.clear(self._data.Slots)
	for index, slot in simulation.Slots do
		self._data.Slots[index] = slot
	end
	local deltas = {}
	for itemId, delta in changes do
		if delta ~= 0 then
			deltas[itemId] = delta
		end
	end
	self:_changed(deltas, reason or "Transact")
	return true
end

--- Moves the stack in slot `from` onto slot `to`. Matching stacks merge
--- (up to MaxStack); different items swap places.
function Inventory:Move(from: number, to: number): (boolean, string?)
	local slots = self._data.Slots
	if not (Validation.isInteger(from) and Validation.isInteger(to)) then
		return false, Errors.InvalidSlot
	end
	local source, target = slots[from], slots[to]
	if not source or not target then
		return false, Errors.InvalidSlot
	end
	if from == to then
		return true
	end
	local maxStack = self._registry:GetMaxStack(source.Id)
	if source.Id == target.Id and maxStack and target.Count < maxStack then
		local moved = math.min(maxStack - target.Count, source.Count)
		target.Count += moved
		source.Count -= moved
		if source.Count == 0 then
			table.remove(slots, from)
		end
	else
		slots[from], slots[to] = target, source
	end
	self:_changed({}, "Move")
	return true
end

--- Changes the number of slots. Fails if items would no longer fit.
function Inventory:SetCapacity(capacity: number): (boolean, string?)
	if not (Validation.isInteger(capacity) and capacity >= 0) then
		return false, Errors.InvalidQuantity
	end
	if capacity < #self._data.Slots then
		return false, Errors.InventoryFull
	end
	self._data.Capacity = capacity
	self:_changed({}, "Capacity")
	return true
end

--- Removes everything.
function Inventory:Clear(reason: string?)
	local deltas = {}
	for itemId, total in self:Contents() do
		deltas[itemId] = -total
	end
	table.clear(self._data.Slots)
	self:_changed(deltas, reason or "Clear")
end

function Inventory:Destroy()
	self.Changed:Destroy()
end

return Inventory
