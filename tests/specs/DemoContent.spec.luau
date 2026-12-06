--[[
	Verifies that the demo's content module is valid and that its gameplay
	loop works end to end on the server.
]]

local OpenFarmServer = require(Server)
local Content = require(Tree.ReplicatedStorage.OpenFarmDemoContent)

describe("demo content", function()
	local h, server, player

	beforeEach(function()
		local config = Content.Config
		h = Fixtures.harness(OpenFarmServer, Mocks, {
			Items = Content.Items,
			Crops = Content.Crops,
			Shops = Content.Shops,
			Npcs = Content.Npcs,
			Config = {
				DataStore = { Name = config.DataStore.Name, RetryDelay = 0 },
				Inventory = config.Inventory,
				Economy = config.Economy,
				Farm = config.Farm,
				Security = { LogViolations = false },
			},
		})
		server = h.Server
		player = h.Join(1, "Demo")
	end)

	it("loads every definition", function()
		expect(server.Items:Count()).toBe(8)
		expect(server.Crops:Count()).toBe(4)
		expect(server.Economy:HasShop("seed_shop")).toBe(true)
		expect(server.Npc:Get("mira")).toBeTruthy()
		expect(server.Npc:Get("bram")).toBeTruthy()
	end)

	it("plays the full loop: gift, plant, grow, harvest, sell, buy", function()
		local _, view = server.Npc:Interact(player, "mira")
		expect(view.Text).toContain("Demo")
		local giftIndex = view.Options[2].Index
		local ok = server.Npc:Choose(player, "mira", giftIndex)
		expect(ok).toBe(true)
		expect(server.Inventory:Count(player, "wheat_seed")).toBe(11)
		expect(server.Inventory:Count(player, "carrot_seed")).toBe(2)

		for plot = 1, 6 do
			expect((server.Farm:Plant(player, plot, "wheat_seed"))).toBe(true)
		end
		h.Clock.Advance(30)
		for plot = 1, 6 do
			h.Random:QueueIntegers(2)
			expect((server.Farm:Harvest(player, plot))).toBe(true)
		end
		expect(server.Inventory:Count(player, "wheat")).toBe(12)

		local _, bram = server.Npc:Interact(player, "bram")
		local festival = bram.Options[2]
		expect(festival.Locked).toBe(false)
		server.Npc:Choose(player, "bram", festival.Index)
		expect(server.Economy:GetBalance(player)).toBe(120)

		expect((server.Economy:Sell(player, "produce_stand", "wheat", 2))).toBe(true)
		expect((server.Economy:Buy(player, "seed_shop", "pumpkin_seed", 1))).toBe(true)
		expect(server.Economy:GetBalance(player)).toBe(103)
	end)

	it("carrots grow faster when watered", function()
		server.Inventory:Give(player, "carrot_seed", 1)
		server.Farm:Plant(player, 1, "carrot_seed")
		server.Farm:Water(player, 1)
		h.Clock.Advance(20) -- 20 s at x1.5 = 30 of 45
		h.Clock.Advance(15)
		expect(server.Farm:GetPlot(player, 1).Ready).toBe(true)
	end)
end)
