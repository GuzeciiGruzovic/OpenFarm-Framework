--[[
	CropRegistry

	Validated, frozen crop definitions. Every crop is planted from a seed
	item and produces a harvest item; both must exist in the ItemRegistry.

	Crop definition fields:
		Id                    string    required, unique
		DisplayName           string    defaults to Id
		SeedItem              string    required, item consumed when planting
		HarvestItem           string    required, item granted on harvest
		GrowthTime            number    required, seconds from planting to ready
		Stages                {string}  defaults to { "Seed", "Sprout", "Growing", "Ready" }
		StageThresholds       {number}  growth fraction at which each stage starts;
		                                defaults to evenly spaced, must start at 0,
		                                end at 1 and strictly increase
		Yield                 {Min, Max} harvest amount range, defaults to 1..1
		BonusSeedChance       number    0..1 chance to also receive seeds, default 0
		BonusSeedAmount       integer   seeds granted when the bonus triggers, default 1
		WaterSpeedMultiplier  number    growth speed while watered (>= 1), default 1
		WaterDuration         number    seconds one watering lasts, default 0
		Regrow                { Stage, MaxHarvests? }  keep the plant after harvest and
		                                reset it to stage `Stage`; clear the plot after
		                                `MaxHarvests` harvests (nil = never)
		Tags                  {string}  optional
		Custom                table     optional game-specific data
]]

local TableUtil = require(script.Parent.TableUtil)
local Validation = require(script.Parent.Validation)

local V = Validation

local DEFAULT_STAGES = { "Seed", "Sprout", "Growing", "Ready" }
local ONE_YEAR = 60 * 60 * 24 * 365

local customTable: Validation.Validator = function(value, path)
	if value ~= nil and type(value) ~= "table" then
		return false, (path or "Custom") .. ": expected table"
	end
	return true
end

local CropSchema = V.object({
	Id = V.identifier(),
	DisplayName = V.optional(V.string({ minLength = 1, maxLength = 100 })),
	SeedItem = V.identifier(),
	HarvestItem = V.identifier(),
	GrowthTime = V.number({ min = 0.001, max = ONE_YEAR }),
	Stages = V.optional(V.array(V.string({ minLength = 1, maxLength = 50 }), { minLength = 2, maxLength = 20 })),
	StageThresholds = V.optional(V.array(V.number({ min = 0, max = 1 }), { minLength = 2, maxLength = 20 })),
	Yield = V.optional(V.object({
		Min = V.integer({ min = 0, max = 100000 }),
		Max = V.integer({ min = 1, max = 100000 }),
	})),
	BonusSeedChance = V.optional(V.number({ min = 0, max = 1 })),
	BonusSeedAmount = V.optional(V.integer({ min = 1, max = 100000 })),
	WaterSpeedMultiplier = V.optional(V.number({ min = 1, max = 100 })),
	WaterDuration = V.optional(V.number({ min = 0, max = ONE_YEAR })),
	Regrow = V.optional(V.object({
		Stage = V.integer({ min = 1, max = 19 }),
		MaxHarvests = V.optional(V.integer({ min = 1, max = 100000 })),
	})),
	Tags = V.optional(V.array(V.identifier(), { maxLength = 50 })),
	Custom = customTable,
})

export type CropDefinition = {
	Id: string,
	DisplayName: string,
	SeedItem: string,
	HarvestItem: string,
	GrowthTime: number,
	Stages: { string },
	StageThresholds: { number },
	Yield: { Min: number, Max: number },
	BonusSeedChance: number,
	BonusSeedAmount: number,
	WaterSpeedMultiplier: number,
	WaterDuration: number,
	Regrow: { Stage: number, MaxHarvests: number? }?,
	Tags: { string },
	Custom: { [any]: any },
}

local CropRegistry = {}
CropRegistry.__index = CropRegistry

local function evenThresholds(count: number): { number }
	local thresholds = {}
	for index = 1, count do
		thresholds[index] = (index - 1) / (count - 1)
	end
	return thresholds
end

--- Validates a raw crop definition. When `items` (an ItemRegistry) is
--- given, also checks that the referenced items exist.
function CropRegistry.validate(definition: any, items: any?): (boolean, string?)
	local ok, err = CropSchema(definition, "crop")
	if not ok then
		return false, err
	end

	local stages = definition.Stages or DEFAULT_STAGES
	if definition.StageThresholds then
		local thresholds = definition.StageThresholds
		if #thresholds ~= #stages then
			return false, "crop.StageThresholds: needs one entry per stage"
		end
		if thresholds[1] ~= 0 then
			return false, "crop.StageThresholds: first threshold must be 0"
		end
		if thresholds[#thresholds] ~= 1 then
			return false, "crop.StageThresholds: last threshold must be 1"
		end
		for index = 2, #thresholds do
			if thresholds[index] <= thresholds[index - 1] then
				return false, "crop.StageThresholds: thresholds must strictly increase"
			end
		end
	end

	if definition.Yield and definition.Yield.Min > definition.Yield.Max then
		return false, "crop.Yield: Min cannot be greater than Max"
	end

	local multiplier = definition.WaterSpeedMultiplier or 1
	if multiplier > 1 and (definition.WaterDuration or 0) <= 0 then
		return false, "crop.WaterDuration: must be > 0 when WaterSpeedMultiplier > 1"
	end

	if definition.Regrow and definition.Regrow.Stage >= #stages then
		return false, "crop.Regrow.Stage: must be lower than the final (ready) stage"
	end

	if items then
		if not items:Has(definition.SeedItem) then
			return false, string.format("crop.SeedItem: unknown item %q", definition.SeedItem)
		end
		if not items:Has(definition.HarvestItem) then
			return false, string.format("crop.HarvestItem: unknown item %q", definition.HarvestItem)
		end
	end
	return true
end

local function normalize(definition): CropDefinition
	local copy = TableUtil.deepCopy(definition)
	local stages = copy.Stages or table.clone(DEFAULT_STAGES)
	return TableUtil.deepFreeze({
		Id = copy.Id,
		DisplayName = copy.DisplayName or copy.Id,
		SeedItem = copy.SeedItem,
		HarvestItem = copy.HarvestItem,
		GrowthTime = copy.GrowthTime,
		Stages = stages,
		StageThresholds = copy.StageThresholds or evenThresholds(#stages),
		Yield = copy.Yield or { Min = 1, Max = 1 },
		BonusSeedChance = copy.BonusSeedChance or 0,
		BonusSeedAmount = copy.BonusSeedAmount or 1,
		WaterSpeedMultiplier = copy.WaterSpeedMultiplier or 1,
		WaterDuration = copy.WaterDuration or 0,
		Regrow = copy.Regrow,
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

--- Creates a registry. `items` is the ItemRegistry the crops refer to.
function CropRegistry.new(definitions: { [any]: any }, items: any)
	assert(type(definitions) == "table", "CropRegistry.new expects a table of crop definitions")
	assert(type(items) == "table" and type(items.Has) == "function", "CropRegistry.new expects an ItemRegistry")

	local self = setmetatable({
		_crops = {},
		_bySeed = {},
		_order = {},
	}, CropRegistry)

	for index, definition in toList(definitions) do
		local ok, err = CropRegistry.validate(definition, items)
		if not ok then
			error(string.format("CropRegistry: invalid crop #%d (%s): %s", index, tostring(definition.Id), err), 2)
		end
		if self._crops[definition.Id] then
			error(string.format("CropRegistry: duplicate crop id %q", definition.Id), 2)
		end
		if self._bySeed[definition.SeedItem] then
			error(
				string.format(
					"CropRegistry: seed %q is used by both %q and %q",
					definition.SeedItem,
					self._bySeed[definition.SeedItem].Id,
					definition.Id
				),
				2
			)
		end
		local crop = normalize(definition)
		self._crops[crop.Id] = crop
		self._bySeed[crop.SeedItem] = crop
		table.insert(self._order, crop)
	end
	return self
end

--- Returns the frozen crop definition for `id`, or nil.
function CropRegistry:Get(id: string): CropDefinition?
	return self._crops[id]
end

--- True if a crop with this id exists.
function CropRegistry:Has(id: any): boolean
	return type(id) == "string" and self._crops[id] ~= nil
end

--- The crop planted by a seed item, or nil if the item is not a seed.
function CropRegistry:GetBySeed(seedItemId: string): CropDefinition?
	return self._bySeed[seedItemId]
end

--- True if the item plants a crop.
function CropRegistry:IsSeed(itemId: any): boolean
	return type(itemId) == "string" and self._bySeed[itemId] ~= nil
end

--- All crops in registration order.
function CropRegistry:All(): { CropDefinition }
	return table.clone(self._order)
end

--- Number of registered crops.
function CropRegistry:Count(): number
	return #self._order
end

return CropRegistry
