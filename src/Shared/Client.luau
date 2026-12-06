--[[
	OpenFarm Client

	Client-side state mirror and request helpers. The server is the single
	source of truth: this module only stores what the server pushes and
	sends validated requests. Nothing here can change saved data directly.

		local OpenFarm = require(ReplicatedStorage.OpenFarm)
		local Content = require(ReplicatedStorage.MyGameContent)

		local client = OpenFarm.Client.new({
			Items = OpenFarm.ItemRegistry.new(Content.Items),
			Crops = OpenFarm.CropRegistry.new(Content.Crops, items),
		}):Start()

		client.InventoryChanged:Connect(function(inventory) ... end)
		local ok, result = client:Plant(1, "wheat_seed")
		if not ok then print(OpenFarm.Errors.describe(result)) end

	State layout (read-only by convention):
		client.State.Loaded       boolean, true after the first snapshot
		client.State.Currencies   { [currency] = number }
		client.State.Inventory    { Capacity, Slots = { { Id, Count } } }
		client.State.Flags        { [flag] = true }
		client.State.Stats        { Planted, Harvests, Harvested = { [cropId] = n } }
		client.State.Farms        { [userId] = { Unlocked, MaxPlots, UnlockCost, Plots = { ["1"] = view } } }
]]

local GrowthModel = require(script.Parent.GrowthModel)
local Protocol = require(script.Parent.Protocol)
local RobloxTransport = require(script.Parent.RobloxTransport)
local Signal = require(script.Parent.Signal)

local Actions = Protocol.Actions
local Channels = Protocol.Channels

local Client = {}
Client.__index = Client

export type ClientOptions = {
	Transport: any?,
	Items: any?,
	Crops: any?,
	LocalUserId: number?,
	Now: (() -> number)?,
}

function Client.new(options: ClientOptions?)
	local opts = options or {}
	local self = setmetatable({
		Items = opts.Items,
		Crops = opts.Crops,
		LocalUserId = opts.LocalUserId,
		State = {
			Loaded = false,
			Currencies = {},
			Inventory = { Capacity = 0, Slots = {} },
			Flags = {},
			Stats = {},
			Farms = {},
		},

		Ready = Signal.new(), -- ()
		Changed = Signal.new(), -- (domain: string)
		CurrenciesChanged = Signal.new(), -- (currencies)
		InventoryChanged = Signal.new(), -- (inventory)
		FlagsChanged = Signal.new(), -- (flags)
		StatsChanged = Signal.new(), -- (stats)
		FarmChanged = Signal.new(), -- (userId, plotId?) plotId nil = whole farm
		FarmRemoved = Signal.new(), -- (userId)
		Notice = Signal.new(), -- (code, message)

		_transport = opts.Transport,
		_now = opts.Now,
		_connection = nil,
		_started = false,
	}, Client)
	return self
end

--- Connects to the server and requests a full state sync. Returns self.
function Client:Start()
	assert(not self._started, "Client already started")
	self._started = true

	if self.LocalUserId == nil then
		self.LocalUserId = game:GetService("Players").LocalPlayer.UserId
	end
	if self._now == nil then
		self._now = function()
			return workspace:GetServerTimeNow()
		end
	end
	if self._transport == nil then
		self._transport = RobloxTransport.client()
	end

	self._connection = self._transport:OnMessage(function(channel, ...)
		self:_onMessage(channel, ...)
	end)

	local ok, sync = self:Request(Actions.Sync)
	if ok and type(sync) == "table" then
		self:_applySync(sync)
	end
	return self
end

function Client:Destroy()
	if self._connection then
		self._connection:Disconnect()
		self._connection = nil
	end
	for _, value in self do
		if Signal.is(value) then
			value:Destroy()
		end
	end
end

-- Incoming state ----------------------------------------------------------

function Client:_setFarm(userId: number, farm)
	if type(farm) ~= "table" then
		return
	end
	farm.Plots = farm.Plots or {}
	self.State.Farms[userId] = farm
	self.FarmChanged:Fire(userId, nil)
end

function Client:_applySnapshot(snapshot)
	if type(snapshot) ~= "table" then
		return
	end
	local state = self.State
	state.Currencies = snapshot.Currencies or {}
	state.Inventory = snapshot.Inventory or { Capacity = 0, Slots = {} }
	state.Flags = snapshot.Flags or {}
	state.Stats = snapshot.Stats or {}
	if snapshot.Farm then
		self:_setFarm(snapshot.UserId or self.LocalUserId, snapshot.Farm)
	end
	self.CurrenciesChanged:Fire(state.Currencies)
	self.InventoryChanged:Fire(state.Inventory)
	self.FlagsChanged:Fire(state.Flags)
	self.StatsChanged:Fire(state.Stats)
	self.Changed:Fire("Snapshot")
	if not state.Loaded then
		state.Loaded = true
		self.Ready:Fire()
	end
end

function Client:_applySync(sync)
	if type(sync.Farms) == "table" then
		for userIdText, farm in sync.Farms do
			local userId = tonumber(userIdText)
			if userId then
				self:_setFarm(userId, farm)
			end
		end
	end
	self:_applySnapshot(sync.Snapshot)
end

function Client:_onMessage(channel: string, ...)
	local state = self.State
	if channel == Channels.Snapshot then
		self:_applySnapshot(...)
	elseif channel == Channels.Inventory then
		state.Inventory = (...) or state.Inventory
		self.InventoryChanged:Fire(state.Inventory)
		self.Changed:Fire("Inventory")
	elseif channel == Channels.Currencies then
		state.Currencies = (...) or state.Currencies
		self.CurrenciesChanged:Fire(state.Currencies)
		self.Changed:Fire("Currencies")
	elseif channel == Channels.Flags then
		state.Flags = (...) or state.Flags
		self.FlagsChanged:Fire(state.Flags)
		self.Changed:Fire("Flags")
	elseif channel == Channels.Stats then
		state.Stats = (...) or state.Stats
		self.StatsChanged:Fire(state.Stats)
		self.Changed:Fire("Stats")
	elseif channel == Channels.Farm then
		local userId, farm = ...
		self:_setFarm(userId, farm)
	elseif channel == Channels.FarmPlot then
		local userId, plotId, view = ...
		local farm = state.Farms[userId]
		if not farm then
			farm = { Unlocked = 0, Plots = {} }
			state.Farms[userId] = farm
		end
		farm.Plots[tostring(plotId)] = if view then view else nil
		self.FarmChanged:Fire(userId, plotId)
	elseif channel == Channels.FarmRemoved then
		local userId = ...
		state.Farms[userId] = nil
		self.FarmRemoved:Fire(userId)
	elseif channel == Channels.Notice then
		self.Notice:Fire(...)
	end
end

-- Requests ----------------------------------------------------------------

--- Sends a request. Returns (true, data) on success or (false, errorCode).
function Client:Request(action: string, payload: any?): (boolean, any)
	assert(self._transport, "Client:Start() must be called before sending requests")
	local response = self._transport:Request(action, payload)
	if type(response) ~= "table" then
		return false, "InternalError"
	end
	if response.ok then
		return true, response.data
	end
	return false, response.error or "InternalError"
end

function Client:Plant(plotId: number, seedId: string)
	return self:Request(Actions.Plant, { PlotId = plotId, SeedId = seedId })
end

function Client:Water(plotId: number)
	return self:Request(Actions.Water, { PlotId = plotId })
end

function Client:Harvest(plotId: number)
	return self:Request(Actions.Harvest, { PlotId = plotId })
end

function Client:ClearPlot(plotId: number)
	return self:Request(Actions.ClearPlot, { PlotId = plotId })
end

function Client:UnlockPlot()
	return self:Request(Actions.UnlockPlot, {})
end

function Client:MoveSlot(from: number, to: number)
	return self:Request(Actions.MoveSlot, { From = from, To = to })
end

function Client:GetShop(shopId: string)
	return self:Request(Actions.GetShop, { ShopId = shopId })
end

function Client:Buy(shopId: string, itemId: string, quantity: number?)
	return self:Request(Actions.Buy, { ShopId = shopId, ItemId = itemId, Quantity = quantity or 1 })
end

function Client:Sell(shopId: string, itemId: string, quantity: number?)
	return self:Request(Actions.Sell, { ShopId = shopId, ItemId = itemId, Quantity = quantity or 1 })
end

function Client:Interact(npcId: string)
	return self:Request(Actions.Interact, { NpcId = npcId })
end

function Client:Choose(npcId: string, optionIndex: number)
	return self:Request(Actions.Choose, { NpcId = npcId, Option = optionIndex })
end

function Client:CloseDialogue()
	return self:Request(Actions.CloseDialogue, {})
end

-- Queries -------------------------------------------------------------------

--- Balance of a currency (default "Coins").
function Client:GetBalance(currency: string?): number
	return self.State.Currencies[currency or "Coins"] or 0
end

--- Total amount of an item in the local player's inventory.
function Client:Count(itemId: string): number
	local total = 0
	for _, slot in self.State.Inventory.Slots do
		if slot.Id == itemId then
			total += slot.Count
		end
	end
	return total
end

--- The farm of a player (defaults to the local player), or nil.
function Client:GetFarm(userId: number?)
	return self.State.Farms[userId or self.LocalUserId]
end

--- The replicated view of a plot, or nil if empty.
function Client:GetPlot(userId: number?, plotId: number)
	local farm = self:GetFarm(userId)
	return farm and farm.Plots[tostring(plotId)]
end

--- Predicts a plot's current growth from its last replicated view, so
--- progress bars can move smoothly between server updates. Requires the
--- Crops registry to be passed to Client.new.
function Client:PredictPlot(userId: number?, plotId: number)
	local view = self:GetPlot(userId, plotId)
	if not view or not self.Crops then
		return nil
	end
	local crop = self.Crops:Get(view.CropId)
	if not crop then
		return nil
	end
	local now = self._now()
	local record = {
		CropId = view.CropId,
		Progress = view.Progress,
		LastTick = view.LastTick,
		WateredUntil = view.WateredUntil,
		Harvests = view.Harvests,
		PlantedAt = view.PlantedAt,
	}
	return GrowthModel.view(crop, record, now)
end

return Client
