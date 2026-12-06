--[[
	Runs the usage examples from README.md (content, server setup, client
	calls and the custom remote action) so the documentation stays correct.
	Keep this file in sync with the README.
]]

local OpenFarmServer = require(Server)
local Client = require(Shared.Client)
local Errors = require(Shared.Errors)
local V = require(Shared.Validation)

-- "Describe your content"
local Content = {
	Items = {
		{ Id = "wheat_seed", DisplayName = "Wheat Seeds", Category = "Seed" },
		{ Id = "wheat", DisplayName = "Wheat", Category = "Crop" },
	},
	Crops = {
		{
			Id = "wheat",
			SeedItem = "wheat_seed",
			HarvestItem = "wheat",
			GrowthTime = 60,
			Yield = { Min = 1, Max = 3 },
		},
	},
	Shops = {
		market = {
			Sells = { wheat_seed = { Price = 5 } },
			Buys = { wheat = { Price = 8 } },
		},
	},
}

describe("README examples", function()
	local h, server, ava, client, harvested

	beforeEach(function()
		-- "Start the server" (plus test-only settings: no retry delay, quiet logs)
		h = Fixtures.harness(OpenFarmServer, Mocks, {
			Items = Content.Items,
			Crops = Content.Crops,
			Shops = Content.Shops,
			Npcs = {},
			Config = {
				DataStore = { RetryDelay = 0 },
				Inventory = { StartingItems = { wheat_seed = 5 } },
				Farm = { StartingPlots = 4 },
				Security = { LogViolations = false },
			},
			NoStart = true,
		})
		server = h.Server
		harvested = {}
		server.Events:On("Farm.Harvested", function(player, result)
			table.insert(harvested, { player.Name, result.Amount, result.ItemId })
		end)

		-- "Add your own remote action"
		server:RegisterAction("Gift.Claim", {
			Schema = V.object({}),
			RateLimit = { Capacity = 2, RefillPerSecond = 0.2 },
			Handler = function(player)
				if server.Npc:GetFlag(player, "welcome_gift") then
					return false, "AlreadyClaimed"
				end
				local ok, err = server.Economy:Add(player, 25)
				if not ok then
					return false, err
				end
				server.Npc:SetFlag(player, "welcome_gift", true)
				return true, { Coins = 25 }
			end,
		})
		server:Start()

		ava = h.Join(1, "Ava")
		client = h.Client(Client, ava)
		client:Start()
	end)

	it("applies the configured starting state", function()
		expect(client:Count("wheat_seed")).toBe(5)
		expect(client:GetBalance()).toBe(50) -- default Coins.Starting
		expect(client:GetFarm().Unlocked).toBe(4)
	end)

	it("plants, reports errors with Errors.describe and fires Farm.Harvested", function()
		expect((client:Plant(1, "wheat_seed"))).toBe(true)
		local ok, result = client:Plant(1, "wheat_seed")
		expect(ok).toBe(false)
		expect(Errors.describe(result)).toBe("Something is already growing there.")

		h.Clock.Advance(60)
		expect((client:Harvest(1))).toBe(true)
		expect(harvested).toEqual({ { "Ava", 1, "wheat" } })
		expect(client:Count("wheat")).toBe(1)
	end)

	it("buys and sells at a shop that has no NPC", function()
		expect((client:Buy("market", "wheat_seed", 2))).toBe(true)
		expect(client:GetBalance()).toBe(40)
		expect(client:Count("wheat_seed")).toBe(7)
		server.Inventory:Give(ava, "wheat", 3)
		expect((client:Sell("market", "wheat", 3))).toBe(true)
		expect(client:GetBalance()).toBe(64)
	end)

	it("runs the custom action once per player and keeps the flag across sessions", function()
		local ok, data = client:Request("Gift.Claim", {})
		expect(ok).toBe(true)
		expect(data).toEqual({ Coins = 25 })
		expect(client:GetBalance()).toBe(75)
		expect(select(2, client:Request("Gift.Claim", {}))).toBe("AlreadyClaimed")
		-- Capacity 2 is used up; the limit is checked before the schema.
		expect(select(2, client:Request("Gift.Claim", {}))).toBe("RateLimited")

		h.Leave(ava)
		local again = h.Join(1, "Ava")
		local secondClient = h.Client(Client, again)
		secondClient:Start()
		expect(secondClient:GetBalance()).toBe(75)
		expect(select(2, secondClient:Request("Gift.Claim", {}))).toBe("AlreadyClaimed")
	end)
end)
