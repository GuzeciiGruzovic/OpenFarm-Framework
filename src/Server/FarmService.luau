--[[
	FarmService

	Planting, watering, growth and harvesting on per-player plots.

	Each player owns plots numbered 1..Unlocked (up to Farm.MaxPlots).
	Plot records are stored in profile.Data.Farm.Plots under string keys
	("1", "2", ...) so the table stays DataStore-safe.

	* Growth is computed lazily with GrowthModel (no per-second writes).
	* A periodic Step() detects stage changes and announces them so that
	  visuals and clients can update.
	* Optional proximity checks: pass GetPlotPosition(player, plotId) to
	  OpenFarmServer and players must stand within Farm.InteractionDistance.
	* Every operation validates ownership, plot state, items and space
	  before mutating anything.
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local GrowthModel = require(Shared.GrowthModel)
local Signal = require(Shared.Signal)
local Validation = require(Shared.Validation)

local FarmService = {}
FarmService.__index = FarmService

function FarmService.new(options)
	assert(
		options.Data and options.Inventory and options.Economy and options.Crops and options.Config,
		"FarmService: missing dependencies"
	)
	assert(type(options.Now) == "function", "FarmService needs a Now function")
	assert(options.Random, "FarmService needs a Random object")
	return setmetatable({
		_data = options.Data,
		_inventory = options.Inventory,
		_economy = options.Economy,
		_crops = options.Crops,
		_config = options.Config,
		_economyConfig = options.EconomyConfig,
		_bus = options.Bus,
		_now = options.Now,
		_random = options.Random,
		_getPlotPosition = options.GetPlotPosition,
		_getCharacterPosition = options.GetCharacterPosition,
		_cache = {}, -- [player] = { [plotKey] = signature }

		PlotChanged = Signal.new(), -- (player, plotId, view | nil)
		FarmChanged = Signal.new(), -- (player) unlocked plot count changed
	}, FarmService)
end

function FarmService:_emit(name: string, ...)
	if self._bus then
		self._bus:Emit(name, ...)
	end
end

--- The farm section of a new player's data.
function FarmService:BuildTemplate()
	return { Unlocked = self._config.StartingPlots, Plots = {} }
end

local function signature(view): string
	return string.format("%d:%s", view.Stage, if view.Watered then "w" else "")
end

function FarmService:_attach(player, profile)
	local farm = profile.Data.Farm
	if type(farm) ~= "table" then
		farm = self:BuildTemplate()
		profile.Data.Farm = farm
	end
	if type(farm.Plots) ~= "table" then
		farm.Plots = {}
	end
	if not Validation.isInteger(farm.Unlocked) then
		farm.Unlocked = self._config.StartingPlots
	end
	farm.Unlocked = math.clamp(farm.Unlocked, self._config.StartingPlots, self._config.MaxPlots)

	local now = self._now()
	local cache = {}
	for key, plot in farm.Plots do
		local crop = type(plot) == "table" and self._crops:Get(plot.CropId)
		if crop then
			if not self._config.OfflineGrowth then
				-- Shift the timeline so time spent offline doesn't count.
				local gap = now - (plot.LastTick or now)
				if gap > 0 then
					if (plot.WateredUntil or 0) > plot.LastTick then
						plot.WateredUntil += gap
					end
					plot.LastTick = now
				end
			end
			cache[key] = signature(GrowthModel.view(crop, plot, now))
		end
	end
	self._cache[player] = cache
end

function FarmService:_detach(player)
	self:_advanceAll(player)
	self._cache[player] = nil
end

--- Brings every plot's stored progress up to date (called before saves so
--- OfflineGrowth = false measures offline time from the last save).
function FarmService:_advanceAll(player)
	local profile = self._data:GetProfile(player)
	if not profile or type(profile.Data.Farm) ~= "table" then
		return
	end
	local now = self._now()
	for _, plot in profile.Data.Farm.Plots do
		local crop = type(plot) == "table" and self._crops:Get(plot.CropId)
		if crop then
			GrowthModel.advance(crop, plot, now)
		end
	end
end

function FarmService:_farm(player)
	local profile = self._data:GetProfile(player)
	if not profile or not self._cache[player] then
		return nil, Errors.NotLoaded
	end
	return profile.Data.Farm, profile
end

function FarmService:_resolvePlot(player, plotId: number)
	local farm, profileOrError = self:_farm(player)
	if not farm then
		return nil, profileOrError
	end
	if not Validation.isInteger(plotId) or plotId < 1 or plotId > self._config.MaxPlots then
		return nil, Errors.InvalidPlot
	end
	if plotId > farm.Unlocked then
		return nil, Errors.PlotLocked
	end
	return farm, tostring(plotId), profileOrError
end

function FarmService:_checkReach(player, plotId: number): (boolean, string?)
	local limit = self._config.InteractionDistance
	if limit <= 0 or not self._getPlotPosition then
		return true
	end
	local plotPosition = self._getPlotPosition(player, plotId)
	if plotPosition == nil then
		return true
	end
	local characterPosition = self._getCharacterPosition and self._getCharacterPosition(player)
	if characterPosition == nil then
		return false, Errors.NoCharacter
	end
	if (characterPosition - plotPosition).Magnitude > limit then
		return false, Errors.TooFar
	end
	return true
end

function FarmService:_view(plotKey: string, plot, now: number)
	local crop = self._crops:Get(plot.CropId)
	if not crop then
		return { PlotId = tonumber(plotKey), CropId = plot.CropId, Unknown = true }
	end
	local view = GrowthModel.view(crop, plot, now)
	view.PlotId = tonumber(plotKey)
	return view
end

function FarmService:_changed(player, plotId: number, plot, now: number)
	local key = tostring(plotId)
	local view = plot and self:_view(key, plot, now) or nil
	local cache = self._cache[player]
	if cache then
		cache[key] = if view and not view.Unknown then signature(view) else nil
	end
	self._data:MarkDirty(player, "Farm")
	self.PlotChanged:Fire(player, plotId, view)
	return view
end

-- Queries -------------------------------------------------------------------

function FarmService:GetUnlockedCount(player): number?
	local farm = self:_farm(player)
	return farm and farm.Unlocked
end

--- Price of the next plot, or nil when the player owns every plot.
function FarmService:GetUnlockCost(player): number?
	local farm = self:_farm(player)
	if not farm or farm.Unlocked >= self._config.MaxPlots then
		return nil
	end
	local purchased = math.max(0, farm.Unlocked - self._config.StartingPlots)
	return math.floor(self._config.PlotUnlockCost * self._config.PlotUnlockCostGrowth ^ purchased + 0.5)
end

function FarmService:_unlockCurrency(): string?
	local currency = self._config.PlotUnlockCurrency
	if currency ~= "" then
		return currency
	end
	return nil -- EconomyService falls back to its default currency
end

--- A view of one plot ({ CropId, Stage, StageName, Ready, ... }), or nil if empty.
function FarmService:GetPlot(player, plotId: number)
	local farm = self:_farm(player)
	local plot = farm and farm.Plots[tostring(plotId)]
	return plot and self:_view(tostring(plotId), plot, self._now())
end

--- Views of every planted plot keyed by plot id string.
function FarmService:GetPlots(player)
	local farm = self:_farm(player)
	if not farm then
		return nil
	end
	local now = self._now()
	local views = {}
	for key, plot in farm.Plots do
		if type(plot) == "table" then
			views[key] = self:_view(key, plot, now)
		end
	end
	return views
end

--- The whole farm as sent to clients: { Unlocked, MaxPlots, UnlockCost, Plots }.
function FarmService:GetFarmSnapshot(player)
	local farm = self:_farm(player)
	if not farm then
		return nil
	end
	return {
		Unlocked = farm.Unlocked,
		MaxPlots = self._config.MaxPlots,
		UnlockCost = self:GetUnlockCost(player) or 0,
		Plots = self:GetPlots(player),
	}
end

-- Actions -------------------------------------------------------------------

--- Plants a seed from the player's inventory. Returns ok, errorCode | view.
function FarmService:Plant(player, plotId: number, seedItemId: string)
	local farm, key, profile = self:_resolvePlot(player, plotId)
	if not farm then
		return false, key
	end
	if farm.Plots[key] ~= nil then
		return false, Errors.PlotOccupied
	end
	local crop = self._crops:GetBySeed(seedItemId)
	if not crop then
		return false, Errors.NotASeed
	end
	local okReach, reachError = self:_checkReach(player, plotId)
	if not okReach then
		return false, reachError
	end
	local okTake, takeError = self._inventory:Take(player, seedItemId, 1, "Plant")
	if not okTake then
		return false, takeError
	end

	local now = self._now()
	local plot = GrowthModel.newPlot(crop, now)
	farm.Plots[key] = plot
	local stats = profile.Data.Stats
	if type(stats) == "table" then
		stats.Planted = (stats.Planted or 0) + 1
		self._data:MarkDirty(player, "Stats")
	end

	local view = self:_changed(player, plotId, plot, now)
	self:_emit("Farm.Planted", player, plotId, crop.Id)
	return true, view
end

--- Waters a growing crop (if its definition benefits from water).
function FarmService:Water(player, plotId: number)
	local farm, key = self:_resolvePlot(player, plotId)
	if not farm then
		return false, key
	end
	local plot = farm.Plots[key]
	if plot == nil then
		return false, Errors.PlotEmpty
	end
	local crop = self._crops:Get(plot.CropId)
	if not crop then
		return false, Errors.CannotWater
	end
	local okReach, reachError = self:_checkReach(player, plotId)
	if not okReach then
		return false, reachError
	end
	local waterItem = self._config.WaterItem
	if waterItem ~= "" and not self._inventory:Has(player, waterItem, 1) then
		return false, Errors.MissingItem
	end
	local now = self._now()
	local okWater, waterError = GrowthModel.canWater(crop, plot, now)
	if not okWater then
		return false, waterError
	end

	GrowthModel.water(crop, plot, now)
	local view = self:_changed(player, plotId, plot, now)
	self:_emit("Farm.Watered", player, plotId, crop.Id)
	return true, view
end

--- Harvests a ready crop into the player's inventory.
--- Returns ok, errorCode | { PlotId, CropId, ItemId, Amount, BonusSeeds, Regrowing }.
function FarmService:Harvest(player, plotId: number)
	local farm, key, profile = self:_resolvePlot(player, plotId)
	if not farm then
		return false, key
	end
	local plot = farm.Plots[key]
	if plot == nil then
		return false, Errors.PlotEmpty
	end
	local crop = self._crops:Get(plot.CropId)
	if not crop then
		return false, Errors.NotReady
	end
	local okReach, reachError = self:_checkReach(player, plotId)
	if not okReach then
		return false, reachError
	end
	local now = self._now()
	if not GrowthModel.isReady(crop, GrowthModel.computeProgress(crop, plot, now)) then
		return false, Errors.NotReady
	end

	local amount = self._random:NextInteger(crop.Yield.Min, crop.Yield.Max)
	local bonus = 0
	if crop.BonusSeedChance > 0 and self._random:NextNumber() < crop.BonusSeedChance then
		bonus = crop.BonusSeedAmount
	end
	local changes = {}
	if amount > 0 then
		changes[crop.HarvestItem] = amount
	end
	if bonus > 0 then
		changes[crop.SeedItem] = (changes[crop.SeedItem] or 0) + bonus
	end
	if next(changes) ~= nil then
		local okGive, giveError = self._inventory:Transact(player, changes, "Harvest")
		if not okGive then
			return false, giveError
		end
	end

	GrowthModel.advance(crop, plot, now)
	local regrowing = GrowthModel.regrow(crop, plot, now)
	if not regrowing then
		farm.Plots[key] = nil
	end

	local stats = profile.Data.Stats
	if type(stats) == "table" then
		stats.Harvests = (stats.Harvests or 0) + 1
		stats.Harvested = stats.Harvested or {}
		stats.Harvested[crop.Id] = (stats.Harvested[crop.Id] or 0) + amount
		self._data:MarkDirty(player, "Stats")
	end

	self:_changed(player, plotId, if regrowing then plot else nil, now)
	local result = {
		PlotId = plotId,
		CropId = crop.Id,
		ItemId = crop.HarvestItem,
		Amount = amount,
		BonusSeeds = bonus,
		Regrowing = regrowing,
	}
	self:_emit("Farm.Harvested", player, result)
	return true, result
end

--- Removes whatever grows on a plot without any yield.
function FarmService:Clear(player, plotId: number)
	local farm, key = self:_resolvePlot(player, plotId)
	if not farm then
		return false, key
	end
	local plot = farm.Plots[key]
	if plot == nil then
		return false, Errors.PlotEmpty
	end
	local okReach, reachError = self:_checkReach(player, plotId)
	if not okReach then
		return false, reachError
	end
	farm.Plots[key] = nil
	self:_changed(player, plotId, nil, self._now())
	self:_emit("Farm.Cleared", player, plotId, plot.CropId)
	return true
end

--- Buys the next plot. Returns ok, errorCode | { PlotId, Cost, Currency }.
function FarmService:UnlockPlot(player)
	local farm = self:_farm(player)
	if not farm then
		return false, Errors.NotLoaded
	end
	if farm.Unlocked >= self._config.MaxPlots then
		return false, Errors.MaxPlotsReached
	end
	local cost = self:GetUnlockCost(player) :: number
	local currency = self:_unlockCurrency()
	if cost > 0 then
		local okSpend, spendError = self._economy:Spend(player, cost, currency, "PlotUnlock")
		if not okSpend then
			return false, spendError
		end
	end
	farm.Unlocked += 1
	self._data:MarkDirty(player, "Farm")
	self.FarmChanged:Fire(player)
	self:_emit("Farm.PlotUnlocked", player, farm.Unlocked, cost)
	return true, { PlotId = farm.Unlocked, Cost = cost, Currency = currency }
end

--- Checks every loaded farm for stage or watering changes and announces
--- them. Called every Farm.TickInterval seconds by OpenFarmServer.
function FarmService:Step(now: number?)
	local time = now or self._now()
	for player, cache in self._cache do
		local profile = self._data:GetProfile(player)
		if profile then
			for key, plot in profile.Data.Farm.Plots do
				local crop = type(plot) == "table" and self._crops:Get(plot.CropId)
				if crop then
					local view = GrowthModel.view(crop, plot, time)
					local current = signature(view)
					local previous = cache[key]
					if previous ~= current then
						cache[key] = current
						view.PlotId = tonumber(key)
						self.PlotChanged:Fire(player, view.PlotId, view)
						local previousStage = previous and tonumber(string.match(previous, "^(%d+)"))
						if previousStage ~= view.Stage then
							self:_emit("Farm.StageChanged", player, view.PlotId, view.Stage, view.StageName)
							if view.Ready then
								self:_emit("Farm.CropReady", player, view.PlotId, crop.Id)
							end
						end
					end
				end
			end
		end
	end
end

return FarmService
