--[[
	DemoContent

	Game content for the demo place: items, crops, shops, NPCs and config.
	It lives in ReplicatedStorage because both the server and the client
	need the item and crop definitions (display names, growth stages).

	Copy this module as a starting point for your own game.
	Custom.Color values are plain { r, g, b } arrays (0-255) so this module
	has no Roblox-only dependencies and can be loaded by the test suite.
]]

local Items = {
	{ Id = "wheat_seed", DisplayName = "Wheat Seeds", Category = "Seed", MaxStack = 99 },
	{ Id = "carrot_seed", DisplayName = "Carrot Seeds", Category = "Seed", MaxStack = 99 },
	{ Id = "tomato_seed", DisplayName = "Tomato Seeds", Category = "Seed", MaxStack = 99 },
	{ Id = "pumpkin_seed", DisplayName = "Pumpkin Seeds", Category = "Seed", MaxStack = 50 },

	{ Id = "wheat", DisplayName = "Wheat", Category = "Crop", MaxStack = 99 },
	{ Id = "carrot", DisplayName = "Carrot", Category = "Crop", MaxStack = 99 },
	{ Id = "tomato", DisplayName = "Tomato", Category = "Crop", MaxStack = 99 },
	{ Id = "pumpkin", DisplayName = "Pumpkin", Category = "Crop", MaxStack = 20 },
}

local Crops = {
	{
		Id = "wheat",
		DisplayName = "Wheat",
		SeedItem = "wheat_seed",
		HarvestItem = "wheat",
		GrowthTime = 30,
		Yield = { Min = 1, Max = 3 },
		BonusSeedChance = 0.2,
		Custom = { Color = { 222, 190, 90 } },
	},
	{
		Id = "carrot",
		DisplayName = "Carrot",
		SeedItem = "carrot_seed",
		HarvestItem = "carrot",
		GrowthTime = 45,
		Yield = { Min = 1, Max = 2 },
		WaterSpeedMultiplier = 1.5,
		WaterDuration = 20,
		Custom = { Color = { 235, 130, 40 } },
	},
	{
		Id = "tomato",
		DisplayName = "Tomato",
		SeedItem = "tomato_seed",
		HarvestItem = "tomato",
		GrowthTime = 60,
		Stages = { "Seed", "Sprout", "Flowering", "Ripe" },
		Yield = { Min = 2, Max = 3 },
		Regrow = { Stage = 3, MaxHarvests = 3 },
		Custom = { Color = { 215, 50, 45 } },
	},
	{
		Id = "pumpkin",
		DisplayName = "Pumpkin",
		SeedItem = "pumpkin_seed",
		HarvestItem = "pumpkin",
		GrowthTime = 120,
		WaterSpeedMultiplier = 2,
		WaterDuration = 30,
		Custom = { Color = { 240, 150, 30 } },
	},
}

local Shops = {
	seed_shop = {
		DisplayName = "Mira's Seeds",
		Npc = "mira",
		Sells = {
			wheat_seed = { Price = 5 },
			carrot_seed = { Price = 8 },
			tomato_seed = { Price = 15 },
			pumpkin_seed = { Price = 25 },
		},
	},
	produce_stand = {
		DisplayName = "Bram's Produce Stand",
		Npc = "bram",
		Buys = {
			wheat = { Price = 4 },
			carrot = { Price = 7 },
			tomato = { Price = 6 },
			pumpkin = { Price = 45 },
		},
	},
}

local Npcs = {
	{
		Id = "mira",
		DisplayName = "Mira",
		InteractionDistance = 14,
		Nodes = {
			start = {
				Text = "Welcome to the valley, {player}! Need seeds?",
				Options = {
					{ Text = "Show me your seeds.", Actions = { { Type = "OpenShop", Shop = "seed_shop" } }, Close = true },
					{
						Text = "I'm new here. Could you spare some seeds?",
						Conditions = { { Type = "NotFlag", Flag = "mira_starter_gift" } },
						Actions = {
							{ Type = "GiveItem", Item = "wheat_seed", Count = 5 },
							{ Type = "GiveItem", Item = "carrot_seed", Count = 2 },
							{ Type = "SetFlag", Flag = "mira_starter_gift" },
						},
						Next = "gift",
					},
					{ Text = "Any farming tips?", Next = "tips" },
					{ Text = "Goodbye.", Close = true },
				},
			},
			gift = {
				Text = "Here you go: five wheat seeds and two carrot seeds. Plant them on your plots!",
				Options = { { Text = "Thank you!", Close = true } },
			},
			tips = {
				Text = "Carrots and pumpkins grow faster when watered. Tomatoes keep producing after a harvest.",
				Options = {
					{ Text = "Back", Next = "start" },
					{ Text = "Thanks, bye.", Close = true },
				},
			},
		},
	},
	{
		Id = "bram",
		DisplayName = "Bram",
		InteractionDistance = 14,
		Nodes = {
			start = {
				Text = "Fresh produce? I pay fair prices.",
				Options = {
					{ Text = "I'd like to sell.", Actions = { { Type = "OpenShop", Shop = "produce_stand" } }, Close = true },
					{
						Text = "Here's the festival delivery (10 wheat).",
						Conditions = {
							{ Type = "HasItem", Item = "wheat", Count = 10 },
							{ Type = "NotFlag", Flag = "bram_festival" },
						},
						ShowWhenLocked = true,
						Actions = {
							{ Type = "TakeItem", Item = "wheat", Count = 10 },
							{ Type = "GiveCurrency", Amount = 80 },
							{ Type = "SetFlag", Flag = "bram_festival" },
						},
						Next = "festival",
					},
					{ Text = "Goodbye.", Close = true },
				},
			},
			festival = {
				Text = "Wonderful! Here are 80 coins for your trouble.",
				Options = { { Text = "Glad to help.", Close = true } },
			},
		},
	},
}

local Config = {
	DataStore = { Name = "OpenFarmDemo_PlayerData" },
	Inventory = { Capacity = 20, StartingItems = { wheat_seed = 6 } },
	Economy = { Currencies = { Coins = { Starting = 40, Max = 1000000000 } } },
	Farm = { StartingPlots = 6, MaxPlots = 12, PlotUnlockCost = 75, PlotUnlockCostGrowth = 1.5 },
}

return {
	Items = Items,
	Crops = Crops,
	Shops = Shops,
	Npcs = Npcs,
	Config = Config,
}
