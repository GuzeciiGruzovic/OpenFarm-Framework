--[[
	Fixtures

	Content definitions and a harness that boots a complete OpenFarmServer
	against mocks (players, clock, random, in-memory store and network).
]]

local Fixtures = {}

function Fixtures.items()
	return {
		{ Id = "wheat_seed", DisplayName = "Wheat Seeds", Category = "Seed", MaxStack = 50 },
		{ Id = "wheat", DisplayName = "Wheat", Category = "Crop", MaxStack = 50 },
		{ Id = "tomato_seed", DisplayName = "Tomato Seeds", Category = "Seed", MaxStack = 50 },
		{ Id = "tomato", DisplayName = "Tomato", Category = "Crop", MaxStack = 50 },
		{ Id = "pumpkin_seed", DisplayName = "Pumpkin Seeds", Category = "Seed", MaxStack = 20 },
		{ Id = "pumpkin", DisplayName = "Pumpkin", Category = "Crop", MaxStack = 10 },
		{ Id = "watering_can", DisplayName = "Watering Can", Category = "Tool", MaxStack = 1 },
		{ Id = "gem", DisplayName = "Gem", MaxStack = 999 },
	}
end

function Fixtures.crops()
	return {
		{
			Id = "wheat",
			SeedItem = "wheat_seed",
			HarvestItem = "wheat",
			GrowthTime = 60,
			Yield = { Min = 1, Max = 3 },
			BonusSeedChance = 0.25,
			BonusSeedAmount = 2,
		},
		{
			Id = "tomato",
			SeedItem = "tomato_seed",
			HarvestItem = "tomato",
			GrowthTime = 100,
			Stages = { "Seed", "Sprout", "Flowering", "Ready" },
			Yield = { Min = 2, Max = 2 },
			Regrow = { Stage = 3, MaxHarvests = 3 },
		},
		{
			Id = "pumpkin",
			SeedItem = "pumpkin_seed",
			HarvestItem = "pumpkin",
			GrowthTime = 200,
			WaterSpeedMultiplier = 2,
			WaterDuration = 50,
		},
	}
end

function Fixtures.shops()
	return {
		general = {
			DisplayName = "General Store",
			Sells = {
				wheat_seed = { Price = 5 },
				tomato_seed = { Price = 12 },
				pumpkin_seed = { Price = 20 },
				watering_can = { Price = 3, Currency = "Gems" },
			},
			Buys = {
				wheat = { Price = 8 },
				tomato = { Price = 6 },
				pumpkin = { Price = 60 },
			},
		},
		market = {
			DisplayName = "Market",
			Npc = "trader",
			Buys = { wheat = { Price = 10 } },
		},
	}
end

function Fixtures.npcs()
	return {
		{
			Id = "trader",
			DisplayName = "Trader",
			InteractionDistance = 10,
			Nodes = {
				start = {
					Text = "Hi {player}!",
					Options = {
						{
							Text = "Trade 5 wheat for 40 coins",
							Conditions = { { Type = "HasItem", Item = "wheat", Count = 5 } },
							Actions = {
								{ Type = "TakeItem", Item = "wheat", Count = 5 },
								{ Type = "GiveCurrency", Amount = 40 },
							},
							Next = "thanks",
						},
						{
							Text = "Claim gift",
							Conditions = { { Type = "NotFlag", Flag = "gift" } },
							Actions = {
								{ Type = "GiveItem", Item = "pumpkin_seed", Count = 2 },
								{ Type = "SetFlag", Flag = "gift" },
							},
							Next = "thanks",
						},
						{ Text = "Open market", Actions = { { Type = "OpenShop", Shop = "market" } }, Close = true },
						{
							Text = "VIP lounge",
							Conditions = { { Type = "Flag", Flag = "vip" } },
							ShowWhenLocked = true,
							Close = true,
						},
						{ Text = "Bye", Close = true },
					},
				},
				thanks = {
					Text = "Thanks!",
					Options = {
						{ Text = "Back", Next = "start" },
						{ Text = "Bye", Close = true },
					},
				},
			},
		},
	}
end

function Fixtures.config()
	return {
		DataStore = { RetryDelay = 0 },
		Inventory = { Capacity = 10, StartingItems = { wheat_seed = 5 } },
		Economy = {
			Currencies = {
				Coins = { Starting = 100, Max = 100000 },
				Gems = { Starting = 0, Max = 50 },
			},
		},
		Farm = { StartingPlots = 3, MaxPlots = 5, PlotUnlockCost = 50, PlotUnlockCostGrowth = 2 },
		Security = {
			LogViolations = false,
			GlobalRateLimit = { Capacity = 500, RefillPerSecond = 500 },
			DefaultActionRateLimit = { Capacity = 200, RefillPerSecond = 200 },
		},
	}
end

--- Boots an OpenFarmServer against mocks and returns helpers.
--- options: Items, Crops, Shops, Npcs, Config, Store, JobId, Clock (shared clock),
---          GetPlotPosition, DataVersion, Migrations, NpcConditions, NpcActions,
---          CustomData, Players, Network, NoStart
function Fixtures.harness(OpenFarmServer, Mocks, options: { [string]: any }?)
	local opts = options or {}
	local clock = opts.Clock or Mocks.clock()
	local rng = Mocks.random()
	local players = opts.Players or Mocks.players()
	local net = opts.Network or Mocks.network()
	local store = opts.Store or OpenFarmServer.MemoryStore.new()
	local kicks = {}
	local closeCallbacks = {}

	local server = OpenFarmServer.new({
		Items = opts.Items or Fixtures.items(),
		Crops = opts.Crops or Fixtures.crops(),
		Shops = opts.Shops or Fixtures.shops(),
		Npcs = opts.Npcs or Fixtures.npcs(),
		NpcConditions = opts.NpcConditions,
		NpcActions = opts.NpcActions,
		Config = opts.Config or Fixtures.config(),
		CustomData = opts.CustomData,
		DataVersion = opts.DataVersion,
		Migrations = opts.Migrations,
		Players = players,
		Store = store,
		Transport = net.server,
		Now = clock.Now,
		Clock = clock.Now,
		Random = rng,
		Wait = function() end,
		Defer = opts.Defer or function(callback)
			callback()
		end,
		JobId = opts.JobId or "server-A",
		Kick = function(player, message)
			table.insert(kicks, { Player = player, Message = message })
			player:Kick(message)
		end,
		BindToClose = function(callback)
			table.insert(closeCallbacks, callback)
		end,
		GetCharacterPosition = function(player)
			return player.Position
		end,
		GetPlotPosition = opts.GetPlotPosition,
		ManualStep = true,
	})
	if not opts.NoStart then
		server:Start()
	end

	local harness = {
		Server = server,
		Players = players,
		Clock = clock,
		Random = rng,
		Net = net,
		Store = store,
		Kicks = kicks,
	}

	function harness.Join(userId: number, name: string?)
		local player = Mocks.player(userId, name)
		players:Join(player)
		return player
	end

	function harness.Leave(player)
		players:Leave(player)
	end

	function harness.Close()
		for _, callback in closeCallbacks do
			callback()
		end
	end

	--- Creates an OpenFarm.Client connected through the mock network.
	function harness.Client(ClientModule, player, registries)
		local transport = net.Clients[player] or net:client(player)
		return ClientModule.new({
			Transport = transport,
			Items = registries and registries.Items or server.Items,
			Crops = registries and registries.Crops or server.Crops,
			LocalUserId = player.UserId,
			Now = clock.Now,
		})
	end

	return harness
end

return Fixtures
