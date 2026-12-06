--[[
	ItemRegistry

	Holds every item definition in the game. Definitions are validated
	when the registry is created (unknown keys are rejected to catch
	typos such as "MaxStak"), copied, and frozen so they can't be changed
	at runtime by accident.

	Item definition fields:
		Id           string   required, unique identifier ("wheat_seed")
		DisplayName  string   defaults to Id
		Category     string   defaults to "Misc" (e.g. "Seed", "Crop", "Tool")
		MaxStack     integer  defaults to 99, how many fit in one inventory slot
		Description  string   defaults to ""
		Icon         string   optional image asset id for your UI
		Tags         {string} optional free-form tags
		Custom       table    optional game-specific data, never inspected

	You may pass an array of definitions, or a dictionary keyed by Id.
]]

local TableUtil = require(script.Parent.TableUtil)
local Validation = require(script.Parent.Validation)

local V = Validation

local customTable: Validation.Validator = function(value, path)
	if value ~= nil and type(value) ~= "table" then
		return false, (path or "Custom") .. ": expected table"
	end
	return true
end

local ItemSchema = V.object({
	Id = V.identifier(),
	DisplayName = V.optional(V.string({ minLength = 1, maxLength = 100 })),
	Category = V.optional(V.identifier()),
	MaxStack = V.optional(V.integer({ min = 1, max = 1000000 })),
	Description = V.optional(V.string({ maxLength = 2000 })),
	Icon = V.optional(V.string({ maxLength = 200 })),
	Tags = V.optional(V.array(V.identifier(), { maxLength = 50 })),
	Custom = customTable,
})

export type ItemDefinition = {
	Id: string,
	DisplayName: string,
	Category: string,
	MaxStack: number,
	Description: string,
	Icon: string?,
	Tags: { string },
	Custom: { [any]: any },
}

local ItemRegistry = {}
ItemRegistry.__index = ItemRegistry

--- Validates a raw definition. Returns ok, err.
function ItemRegistry.validate(definition: any): (boolean, string?)
	return ItemSchema(definition, "item")
end

local function normalize(definition): ItemDefinition
	local copy = TableUtil.deepCopy(definition)
	return TableUtil.deepFreeze({
		Id = copy.Id,
		DisplayName = copy.DisplayName or copy.Id,
		Category = copy.Category or "Misc",
		MaxStack = copy.MaxStack or 99,
		Description = copy.Description or "",
		Icon = copy.Icon,
		Tags = copy.Tags or {},
		Custom = copy.Custom or {},
	})
end

local function toList(definitions: { [any]: any }): { any }
	if definitions[1] ~= nil or next(definitions) == nil then
		return definitions
	end
	local list = {}
	for _, key in TableUtil.keys(definitions) do
		local definition = definitions[key]
		if type(key) ~= "string" or type(definition) ~= "table" then
			error(string.format("definition dictionary has an invalid entry at key %s", tostring(key)), 3)
		end
		if definition.Id == nil then
			definition = TableUtil.merge(definition, { Id = key })
		elseif definition.Id ~= key then
			error(string.format("definition key %q does not match its Id %q", key, tostring(definition.Id)), 3)
		end
		table.insert(list, definition)
	end
	return list
end

--- Creates a registry from an array (or Id-keyed dictionary) of definitions.
function ItemRegistry.new(definitions: { [any]: any })
	assert(type(definitions) == "table", "ItemRegistry.new expects a table of item definitions")
	local self = setmetatable({
		_items = {},
		_order = {},
	}, ItemRegistry)

	for index, definition in toList(definitions) do
		local ok, err = ItemRegistry.validate(definition)
		if not ok then
			error(string.format("ItemRegistry: invalid item #%d (%s): %s", index, tostring(definition.Id), err), 2)
		end
		if self._items[definition.Id] then
			error(string.format("ItemRegistry: duplicate item id %q", definition.Id), 2)
		end
		local item = normalize(definition)
		self._items[item.Id] = item
		table.insert(self._order, item)
	end
	return self
end

--- Returns the frozen definition for `id`, or nil.
function ItemRegistry:Get(id: string): ItemDefinition?
	return self._items[id]
end

--- True if an item with this id exists.
function ItemRegistry:Has(id: any): boolean
	return type(id) == "string" and self._items[id] ~= nil
end

--- Max stack size of an item, or nil for unknown ids.
function ItemRegistry:GetMaxStack(id: string): number?
	local item = self._items[id]
	return item and item.MaxStack
end

--- Display name of an item, falling back to the id itself.
function ItemRegistry:GetDisplayName(id: string): string
	local item = self._items[id]
	return if item then item.DisplayName else tostring(id)
end

--- All definitions in registration order.
function ItemRegistry:All(): { ItemDefinition }
	return table.clone(self._order)
end

--- Definitions whose Category equals `category`.
function ItemRegistry:ByCategory(category: string): { ItemDefinition }
	local result = {}
	for _, item in self._order do
		if item.Category == category then
			table.insert(result, item)
		end
	end
	return result
end

--- Definitions that carry `tag`.
function ItemRegistry:ByTag(tag: string): { ItemDefinition }
	local result = {}
	for _, item in self._order do
		if table.find(item.Tags, tag) then
			table.insert(result, item)
		end
	end
	return result
end

--- Number of registered items.
function ItemRegistry:Count(): number
	return #self._order
end

return ItemRegistry
