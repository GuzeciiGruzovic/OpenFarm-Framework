--[[
	OpenFarmServer

	Composes every server service, wires the player lifecycle and registers
	the built-in network actions.

		local OpenFarmServer = require(game:GetService("ServerScriptService").OpenFarmServer)
		local Content = require(game:GetService("ReplicatedStorage").MyGameContent)

		local server = OpenFarmServer.new({
			Items = Content.Items,
			Crops = Content.Crops,
			Shops = Content.Shops,
			Npcs = Content.Npcs,
			Config = { Farm = { StartingPlots = 4 } },
		})
		server:Start()

	Services (available after .new):
		server.Data, server.Inventory, server.Economy, server.Farm, server.Npc,
		server.Security, server.Network, server.Replication
	Registries: server.Items, server.Crops
	Events:     server.Events (EventBus)  e.g. server.Events:On("Farm.Harvested", fn)

	Every Roblox dependency can be replaced through options, which is how the
	automated tests run the whole server outside Roblox. See docs/api.md.
]]

local Shared = require(script.SharedModules)
local CropRegistry = require(Shared.CropRegistry)
local Errors = require(Shared.Errors)
local EventBus = require(Shared.EventBus)
local ItemRegistry = require(Shared.ItemRegistry)
local Protocol = require(Shared.Protocol)
local RobloxTransport = require(Shared.RobloxTransport)
local Signal = require(Shared.Signal)
local TableUtil = require(Shared.TableUtil)
local Validation = require(Shared.Validation)

local Config = require(script.Config)
local DataService = require(script.DataService)
local EconomyService = require(script.EconomyService)
local FarmService = require(script.FarmService)
local InventoryService = require(script.InventoryService)
local MemoryStore = require(script.Stores.MemoryStore)
local NetworkService = require(script.NetworkService)
local NpcService = require(script.NpcService)
local ReplicationService = require(script.ReplicationService)
local RobloxStore = require(script.Stores.RobloxStore)
local SecurityService = require(script.SecurityService)

local V = Validation
local Actions = Protocol.Actions

local OpenFarmServer = {}
OpenFarmServer.__index = OpenFarmServer
OpenFarmServer.Version = "0.1.0"
OpenFarmServer.Config = Config
OpenFarmServer.MemoryStore = MemoryStore
OpenFarmServer.RobloxStore = RobloxStore

--- Every event the framework emits on server.Events, for reference.
OpenFarmServer.EventNames = table.freeze({
	"Server.Started",
	"Server.Stopping",
	"Player.Ready",
	"Player.Left",
	"Data.ProfileLoaded",
	"Data.ProfileReleased",
	"Data.Changed",
	"Data.Saved",
	"Data.SaveFailed",
	"Data.SessionLost",
	"Inventory.Changed",
	"Economy.BalanceChanged",
	"Economy.Purchased",
	"Economy.Sold",
	"Farm.Planted",
	"Farm.Watered",
	"Farm.Harvested",
	"Farm.Cleared",
	"Farm.StageChanged",
	"Farm.CropReady",
	"Farm.PlotUnlocked",
	"Npc.DialogueStarted",
	"Npc.OptionChosen",
	"Npc.DialogueEnded",
	"Security.Violation",
	"Security.PlayerKicked",
})

export type ServerOptions = {
	Items: { any }?,
	Crops: { any }?,
	Shops: { [string]: any }?,
	Npcs: { any }?,
	NpcConditions: { [string]: any }?,
	NpcActions: { [string]: any }?,
	Config: { [string]: any }?,
	CustomData: { [string]: any }?,
	DataVersion: number?,
	Migrations: { [number]: (any) -> any }?,

	-- Dependency overrides (all optional; used by tests and advanced setups)
	Players: any?,
	Store: any?,
	Transport: any?,
	Now: (() -> number)?,
	Clock: (() -> number)?,
	Random: any?,
	Wait: ((number) -> any)?,
	Defer: ((() -> ()) -> any)?,
	JobId: string?,
	Kick: ((player: any, message: string) -> ())?,
	BindToClose: ((callback: () -> ()) -> ())?,
	IsStudio: boolean?,
	GetCharacterPosition: ((player: any) -> any)?,
	GetPlotPosition: ((player: any, plotId: number) -> any)?,
	ManualStep: boolean?,
}

local function defaultCharacterPosition(player)
	local character = player.Character
	if not character then
		return nil
	end
	local root = character.PrimaryPart or character:FindFirstChild("HumanoidRootPart")
	return root and root.Position
end

local function defaultJobId(): string
	if game.JobId ~= "" then
		return game.JobId
	end
	return "studio-" .. game:GetService("HttpService"):GenerateGUID(false)
end

function OpenFarmServer.new(options: ServerOptions?)
	local opts = options or {}
	local config = Config.resolve(opts.Config)

	local self = setmetatable({}, OpenFarmServer)
	self.Config = config
	-- Strict: a misspelled event name raises instead of silently never firing.
	-- Games declare their own events with server.Events:Declare({ ... }).
	self.Events = EventBus.new({ Strict = true })
	self.Events:Declare(OpenFarmServer.EventNames)
	self.PlayerReady = Signal.new() -- (player, profile)
	self.PlayerLeft = Signal.new() -- (player)

	self.Items = ItemRegistry.new(opts.Items or {})
	self.Crops = CropRegistry.new(opts.Crops or {}, self.Items)

	local now = opts.Now or function()
		return workspace:GetServerTimeNow()
	end
	local clock = opts.Clock or os.clock
	local getCharacterPosition = opts.GetCharacterPosition or defaultCharacterPosition

	self._options = opts
	self._players = opts.Players
	self._store = opts.Store
	self._transport = opts.Transport
	self._wait = opts.Wait or task.wait
	self._kick = opts.Kick or function(player, message)
		player:Kick(message)
	end
	self._ready = {}
	self._connections = {}
	self._started = false
	self._stopping = false

	local function kick(player, message)
		self._kick(player, message)
	end

	self.Data = DataService.new({
		Store = opts.Store,
		Config = config.DataStore,
		Version = opts.DataVersion or 1,
		Migrations = opts.Migrations,
		Now = now,
		Wait = self._wait,
		JobId = opts.JobId or defaultJobId(),
		Bus = self.Events,
		Kick = kick,
	})
	self.Inventory = InventoryService.new({
		Data = self.Data,
		Items = self.Items,
		Config = config.Inventory,
		Bus = self.Events,
	})
	self.Economy = EconomyService.new({
		Data = self.Data,
		Inventory = self.Inventory,
		Items = self.Items,
		Config = config.Economy,
		Shops = opts.Shops,
		Bus = self.Events,
	})
	self.Farm = FarmService.new({
		Data = self.Data,
		Inventory = self.Inventory,
		Economy = self.Economy,
		Crops = self.Crops,
		Config = config.Farm,
		Bus = self.Events,
		Now = now,
		Random = opts.Random or Random.new(),
		GetPlotPosition = opts.GetPlotPosition,
		GetCharacterPosition = getCharacterPosition,
	})
	self.Npc = NpcService.new({
		Data = self.Data,
		Inventory = self.Inventory,
		Economy = self.Economy,
		Items = self.Items,
		Config = config.Npc,
		Bus = self.Events,
		Now = now,
		GetCharacterPosition = getCharacterPosition,
		Conditions = opts.NpcConditions,
		Actions = opts.NpcActions,
		Npcs = opts.Npcs,
	})
	self.Security = SecurityService.new({
		Config = config.Security,
		Bus = self.Events,
		Clock = clock,
		Kick = kick,
	})
	self.Network = NetworkService.new({
		Data = self.Data,
		Security = self.Security,
		Config = config.Security,
		Clock = clock,
	})
	self.Replication = ReplicationService.new({
		Network = self.Network,
		Data = self.Data,
		Inventory = self.Inventory,
		Farm = self.Farm,
		Defer = opts.Defer,
	})

	-- Shops tied to an NPC require the player to be within reach of it.
	for shopId in opts.Shops or {} do
		local listing = self.Economy:GetShop(shopId)
		if listing.Npc and not self.Npc:Get(listing.Npc) then
			error(string.format("OpenFarm: shop %q refers to unknown NPC %q", shopId, listing.Npc), 2)
		end
	end
	self.Economy:SetAccessCheck(function(player, _shopId, shop)
		if shop.Npc then
			return self.Npc:CanReach(player, shop.Npc)
		end
		return true
	end)

	if config.Farm.WaterItem ~= "" and not self.Items:Has(config.Farm.WaterItem) then
		error(string.format("OpenFarm config: Farm.WaterItem %q is not a registered item", config.Farm.WaterItem), 2)
	end

	-- Plots are advanced before every save so offline time is measured correctly.
	self.Data.BeforeSave:Connect(function(player)
		self.Farm:_advanceAll(player)
	end)
	self.Data.SessionLost:Connect(function(player)
		self:_cleanupPlayer(player)
		self.Inventory:_detach(player)
	end)

	self.Data:SetTemplate({
		Currencies = self.Economy:BuildTemplate(),
		Inventory = self.Inventory:BuildTemplate(),
		Farm = self.Farm:BuildTemplate(),
		Flags = {},
		Stats = { Planted = 0, Harvests = 0, Harvested = {} },
		Custom = TableUtil.deepCopy(opts.CustomData or {}),
	})

	self:_registerBuiltInActions()
	return self
end

function OpenFarmServer:_registerBuiltInActions()
	local farm, inventory, economy, npc = self.Farm, self.Inventory, self.Economy, self.Npc
	local config = self.Config

	local plotId = V.integer({ min = 1, max = config.Farm.MaxPlots })
	local quantity = V.integer({ min = 1, max = config.Economy.MaxTradeQuantity })
	local slot = V.integer({ min = 1, max = 1000 })
	local empty = V.optional(V.object({}))

	self:RegisterAction(Actions.Sync, {
		Schema = empty,
		RateLimit = { Capacity = 3, RefillPerSecond = 0.2 },
		Handler = function(player)
			return true, self.Replication:BuildSync(player)
		end,
	})
	self:RegisterAction(Actions.Plant, {
		Schema = V.object({ PlotId = plotId, SeedId = V.identifier() }),
		Handler = function(player, payload)
			return farm:Plant(player, payload.PlotId, payload.SeedId)
		end,
	})
	self:RegisterAction(Actions.Water, {
		Schema = V.object({ PlotId = plotId }),
		Handler = function(player, payload)
			return farm:Water(player, payload.PlotId)
		end,
	})
	self:RegisterAction(Actions.Harvest, {
		Schema = V.object({ PlotId = plotId }),
		Handler = function(player, payload)
			return farm:Harvest(player, payload.PlotId)
		end,
	})
	self:RegisterAction(Actions.ClearPlot, {
		Schema = V.object({ PlotId = plotId }),
		Handler = function(player, payload)
			return farm:Clear(player, payload.PlotId)
		end,
	})
	self:RegisterAction(Actions.UnlockPlot, {
		Schema = empty,
		RateLimit = { Capacity = 2, RefillPerSecond = 1 },
		Handler = function(player)
			return farm:UnlockPlot(player)
		end,
	})
	self:RegisterAction(Actions.MoveSlot, {
		Schema = V.object({ From = slot, To = slot }),
		Handler = function(player, payload)
			return inventory:Move(player, payload.From, payload.To)
		end,
	})
	self:RegisterAction(Actions.GetShop, {
		Schema = V.object({ ShopId = V.identifier() }),
		Handler = function(player, payload)
			return economy:GetShopFor(player, payload.ShopId)
		end,
	})
	self:RegisterAction(Actions.Buy, {
		Schema = V.object({ ShopId = V.identifier(), ItemId = V.identifier(), Quantity = quantity }),
		Handler = function(player, payload)
			return economy:Buy(player, payload.ShopId, payload.ItemId, payload.Quantity)
		end,
	})
	self:RegisterAction(Actions.Sell, {
		Schema = V.object({ ShopId = V.identifier(), ItemId = V.identifier(), Quantity = quantity }),
		Handler = function(player, payload)
			return economy:Sell(player, payload.ShopId, payload.ItemId, payload.Quantity)
		end,
	})
	self:RegisterAction(Actions.Interact, {
		Schema = V.object({ NpcId = V.identifier() }),
		Handler = function(player, payload)
			return npc:Interact(player, payload.NpcId)
		end,
	})
	self:RegisterAction(Actions.Choose, {
		Schema = V.object({ NpcId = V.identifier(), Option = V.integer({ min = 1, max = 12 }) }),
		Handler = function(player, payload)
			return npc:Choose(player, payload.NpcId, payload.Option)
		end,
	})
	self:RegisterAction(Actions.CloseDialogue, {
		Schema = empty,
		Handler = function(player)
			return npc:EndDialogue(player, "Closed")
		end,
	})
end

--- Registers a custom client request. See NetworkService:RegisterAction.
function OpenFarmServer:RegisterAction(name: string, definition)
	self.Network:RegisterAction(name, definition)
end

-- Lifecycle -------------------------------------------------------------------

local function resolveStore(dataConfig, isStudio: boolean)
	local mode = dataConfig.UseMemoryStore
	if mode == true then
		return MemoryStore.new()
	end
	if mode == "auto" and isStudio then
		local ok, err = RobloxStore.probe(dataConfig.Name)
		if not ok then
			warn(
				"[OpenFarm] DataStores are unavailable in Studio ("
					.. tostring(err)
					.. "). Using an in-memory store: data will NOT persist. "
					.. "Enable 'Studio Access to API Services' to test real saving."
			)
			return MemoryStore.new()
		end
	end
	return RobloxStore.new(dataConfig.Name)
end

function OpenFarmServer:_isInGame(player): boolean
	return player.Parent ~= nil
end

function OpenFarmServer:_onPlayerAdded(player)
	if self._stopping then
		return
	end
	local profile, err = self.Data:LoadProfile(player)
	if not profile then
		if err ~= Errors.NotLoaded then
			self._kick(player, Errors.describe(err or Errors.DataError))
		end
		return
	end
	if not self:_isInGame(player) or self._stopping then
		self.Data:ReleaseProfile(player)
		return
	end

	self.Economy:_attach(player, profile)
	self.Inventory:_attach(player, profile)
	self.Farm:_attach(player, profile)
	self.Npc:_attach(player, profile)
	self._ready[player] = true

	self.Replication:PlayerReady(player)
	self.PlayerReady:Fire(player, profile)
	self.Events:Emit("Player.Ready", player, profile)
end

function OpenFarmServer:_cleanupPlayer(player)
	local wasReady = self._ready[player]
	self._ready[player] = nil
	self.Npc:_detach(player)
	self.Replication:PlayerRemoved(player)
	if wasReady then
		self.Farm:_detach(player)
	end
	self.Network:RemovePlayer(player)
	self.Security:Remove(player)
	return wasReady
end

function OpenFarmServer:_onPlayerRemoving(player)
	local wasReady = self:_cleanupPlayer(player)
	-- Release after the services are detached; Farm:_detach already advanced the plots.
	self.Data:ReleaseProfile(player)
	self.Inventory:_detach(player)
	if wasReady then
		self.PlayerLeft:Fire(player)
		self.Events:Emit("Player.Left", player)
	end
end

--- True once the player's data is loaded and attached to every service.
function OpenFarmServer:IsPlayerReady(player): boolean
	return self._ready[player] == true
end

--- Starts the server: connects remotes, players, autosave and growth ticks.
function OpenFarmServer:Start()
	assert(not self._started, "OpenFarmServer already started")
	self._started = true
	local opts = self._options

	self._players = self._players or game:GetService("Players")
	if not self._store then
		local isStudio = if opts.IsStudio ~= nil then opts.IsStudio else game:GetService("RunService"):IsStudio()
		self._store = resolveStore(self.Config.DataStore, isStudio)
	end
	self.Data:SetStore(self._store)
	self.Network:Start(self._transport or RobloxTransport.server())
	self.Replication:Start()

	table.insert(
		self._connections,
		self._players.PlayerAdded:Connect(function(player)
			self:_onPlayerAdded(player)
		end)
	)
	table.insert(
		self._connections,
		self._players.PlayerRemoving:Connect(function(player)
			self:_onPlayerRemoving(player)
		end)
	)
	for _, player in self._players:GetPlayers() do
		task.spawn(self._onPlayerAdded, self, player)
	end

	local bindToClose = opts.BindToClose or function(callback)
		game:BindToClose(callback)
	end
	bindToClose(function()
		self:Shutdown()
	end)

	if not opts.ManualStep then
		task.spawn(function()
			while self._started and not self._stopping do
				self._wait(self.Config.Farm.TickInterval)
				self.Farm:Step()
			end
		end)
		task.spawn(function()
			while self._started and not self._stopping do
				self._wait(self.Config.DataStore.AutosaveInterval)
				if not self._stopping then
					self.Data:AutosaveStep()
				end
			end
		end)
	end

	self.Events:Emit("Server.Started")
	return self
end

--- Advances growth checks and flushes replication immediately. Intended
--- for tests and for games that drive their own update loop
--- (ManualStep = true).
function OpenFarmServer:Step(now: number?)
	self.Farm:Step(now)
	self.Replication:Flush()
end

--- Saves and releases every profile. Bound to game:BindToClose by Start().
function OpenFarmServer:Shutdown()
	if self._stopping then
		return
	end
	self._stopping = true
	self.Events:Emit("Server.Stopping")
	for player in table.clone(self._ready) do
		self:_cleanupPlayer(player)
	end
	self.Data:SaveAll(true)
end

--- Stops loops and disconnects everything (does not save; see Shutdown).
function OpenFarmServer:Destroy()
	self._started = false
	self._stopping = true
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	self.Replication:Destroy()
	self.Network:Destroy()
	self.Events:Destroy()
end

return OpenFarmServer
