--[[
	Config

	Default server configuration plus a resolver that merges your overrides
	and validates them. Unknown sections or keys raise an error, so a typo
	like `Farm = { StartingPlot = 4 }` fails loudly at startup instead of
	being silently ignored.

	Dictionary-valued settings (Economy.Currencies, Inventory.StartingItems,
	Security.Weights, Security.ActionRateLimits) are replaced as a whole
	when you override them; every other key is merged individually.
]]

local Shared = require(script.Parent.SharedModules)
local TableUtil = require(Shared.TableUtil)
local Validation = require(Shared.Validation)

local V = Validation

local Config = {}

Config.Defaults = {
	DataStore = {
		Name = "OpenFarm_PlayerData", -- DataStore name; change it to start fresh
		KeyPrefix = "player_", -- key = KeyPrefix .. UserId
		AutosaveInterval = 120, -- seconds between autosaves
		SessionLockTimeout = 600, -- seconds before a lock from a crashed server is considered stale
		LoadRetries = 5, -- attempts to load (and wait for a session lock) before kicking
		SaveRetries = 3, -- attempts per save
		RetryDelay = 2, -- seconds; multiplied by the attempt number (linear backoff)
		UseMemoryStore = "auto", -- true | false | "auto" (memory store in Studio when API access is off)
		KickOnSessionLost = true, -- kick a player whose data was taken over by another server
	},
	Inventory = {
		Capacity = 24, -- slots per player
		StartingItems = {}, -- { [itemId] = count } granted to new players
		DropUnknownItems = false, -- delete saved items that no longer exist in config
	},
	Economy = {
		Currencies = {
			Coins = { Starting = 50, Max = 1000000000 },
		},
		DefaultCurrency = "Coins",
		MaxTradeQuantity = 999, -- max units per buy/sell request
	},
	Farm = {
		StartingPlots = 6,
		MaxPlots = 12,
		PlotUnlockCost = 100, -- price of the first purchasable plot
		PlotUnlockCostGrowth = 1.5, -- each further plot costs this many times more
		PlotUnlockCurrency = "", -- "" = Economy.DefaultCurrency
		OfflineGrowth = true, -- crops keep growing while the owner is offline
		TickInterval = 1, -- seconds between stage-change checks
		InteractionDistance = 24, -- studs; 0 disables (only enforced with GetPlotPosition)
		WaterItem = "", -- item required (not consumed) to water; "" = none
	},
	Npc = {
		DefaultInteractionDistance = 12, -- studs
		SessionTimeout = 300, -- seconds of inactivity before a dialogue expires
		RequirePosition = false, -- refuse to talk to NPCs that have no adornee/position
	},
	Security = {
		KickEnabled = true,
		KickThreshold = 100, -- violation score that triggers a kick
		DecayPerSecond = 1, -- score forgiven per second
		DefaultWeight = 5,
		Weights = {
			InvalidPayload = 10,
			UnknownAction = 10,
			RateLimited = 2,
		},
		LogViolations = true,
		KickMessage = "You were disconnected for sending too many invalid requests.",
		GlobalRateLimit = { Capacity = 30, RefillPerSecond = 15 }, -- all actions combined, per player
		DefaultActionRateLimit = { Capacity = 8, RefillPerSecond = 4 }, -- per action, per player
		ActionRateLimits = {}, -- { [actionName] = { Capacity, RefillPerSecond } }
	},
}

local rateLimit = V.object({
	Capacity = V.number({ min = 1, max = 10000 }),
	RefillPerSecond = V.number({ min = 0, max = 10000 }),
})

local positiveInteger = V.integer({ min = 1, max = 1000000000 })
local nonNegativeNumber = V.number({ min = 0, max = 1000000000 })
local optionalIdentifier = V.oneOf(V.literal(""), V.identifier())

local currency = V.object({
	Starting = V.integer({ min = 0, max = 1e15 }),
	Max = V.integer({ min = 1, max = 1e15 }),
})

Config.Schema = {
	DataStore = {
		Name = V.string({ minLength = 1, maxLength = 50 }),
		KeyPrefix = V.string({ maxLength = 50 }),
		AutosaveInterval = V.number({ min = 10, max = 3600 }),
		SessionLockTimeout = V.number({ min = 30, max = 86400 }),
		LoadRetries = V.integer({ min = 1, max = 20 }),
		SaveRetries = V.integer({ min = 1, max = 20 }),
		RetryDelay = V.number({ min = 0, max = 60 }),
		UseMemoryStore = V.oneOf(V.boolean(), V.literal("auto")),
		KickOnSessionLost = V.boolean(),
	},
	Inventory = {
		Capacity = V.integer({ min = 1, max = 1000 }),
		StartingItems = V.map(V.identifier(), positiveInteger),
		DropUnknownItems = V.boolean(),
	},
	Economy = {
		Currencies = V.map(V.identifier(), currency, 50),
		DefaultCurrency = V.identifier(),
		MaxTradeQuantity = V.integer({ min = 1, max = 1000000 }),
	},
	Farm = {
		StartingPlots = V.integer({ min = 0, max = 1000 }),
		MaxPlots = V.integer({ min = 1, max = 1000 }),
		PlotUnlockCost = V.integer({ min = 0, max = 1e15 }),
		PlotUnlockCostGrowth = V.number({ min = 1, max = 100 }),
		PlotUnlockCurrency = optionalIdentifier,
		OfflineGrowth = V.boolean(),
		TickInterval = V.number({ min = 0.05, max = 60 }),
		InteractionDistance = nonNegativeNumber,
		WaterItem = optionalIdentifier,
	},
	Npc = {
		DefaultInteractionDistance = nonNegativeNumber,
		SessionTimeout = V.number({ min = 1, max = 86400 }),
		RequirePosition = V.boolean(),
	},
	Security = {
		KickEnabled = V.boolean(),
		KickThreshold = V.number({ min = 1, max = 1e9 }),
		DecayPerSecond = nonNegativeNumber,
		DefaultWeight = nonNegativeNumber,
		Weights = V.map(V.identifier(), nonNegativeNumber),
		LogViolations = V.boolean(),
		KickMessage = V.string({ maxLength = 300 }),
		GlobalRateLimit = rateLimit,
		DefaultActionRateLimit = rateLimit,
		ActionRateLimits = V.map(V.string({ minLength = 1, maxLength = 64 }), rateLimit),
	},
}

--- Merges `overrides` into the defaults, validates the result and returns
--- a frozen configuration table. Raises a descriptive error on mistakes.
function Config.resolve(overrides: { [string]: any }?)
	local resolved = TableUtil.deepCopy(Config.Defaults)

	if overrides ~= nil then
		assert(type(overrides) == "table", "OpenFarm config must be a table")
		for sectionName, section in overrides do
			local schema = Config.Schema[sectionName]
			if not schema then
				error(string.format("OpenFarm config: unknown section %q", tostring(sectionName)), 2)
			end
			if type(section) ~= "table" then
				error(string.format("OpenFarm config: section %q must be a table", sectionName), 2)
			end
			for key, value in section do
				local validator = schema[key]
				if not validator then
					error(string.format("OpenFarm config: unknown key %s.%s", sectionName, tostring(key)), 2)
				end
				local ok, err = validator(value, sectionName .. "." .. key)
				if not ok then
					error("OpenFarm config: " .. tostring(err), 2)
				end
				resolved[sectionName][key] = TableUtil.deepCopy(value)
			end
		end
	end

	-- Cross-field checks.
	local economy = resolved.Economy
	if economy.Currencies[economy.DefaultCurrency] == nil then
		error(string.format("OpenFarm config: Economy.DefaultCurrency %q is not in Economy.Currencies", economy.DefaultCurrency), 2)
	end
	for name, definition in economy.Currencies do
		if definition.Starting > definition.Max then
			error(string.format("OpenFarm config: Economy.Currencies.%s.Starting exceeds Max", name), 2)
		end
	end
	local farm = resolved.Farm
	if farm.StartingPlots > farm.MaxPlots then
		error("OpenFarm config: Farm.StartingPlots cannot exceed Farm.MaxPlots", 2)
	end
	if farm.PlotUnlockCurrency ~= "" and economy.Currencies[farm.PlotUnlockCurrency] == nil then
		error(string.format("OpenFarm config: Farm.PlotUnlockCurrency %q is not a currency", farm.PlotUnlockCurrency), 2)
	end

	return TableUtil.deepFreeze(resolved)
end

return Config
