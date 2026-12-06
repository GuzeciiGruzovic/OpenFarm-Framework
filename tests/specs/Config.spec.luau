local Config = require(Server.Config)
local OpenFarmServer = require(Server)

describe("Config", function()
	it("returns frozen defaults", function()
		local config = Config.resolve()
		expect(config.Farm.StartingPlots).toBe(6)
		expect(config.Economy.DefaultCurrency).toBe("Coins")
		expect(table.isfrozen(config.Farm)).toBe(true)
	end)

	it("merges overrides per key", function()
		local config = Config.resolve({ Farm = { StartingPlots = 2 } })
		expect(config.Farm.StartingPlots).toBe(2)
		expect(config.Farm.MaxPlots).toBe(12)
	end)

	it("replaces dictionary settings as a whole", function()
		local config = Config.resolve({
			Economy = { Currencies = { Gold = { Starting = 1, Max = 10 } }, DefaultCurrency = "Gold" },
		})
		expect(config.Economy.Currencies.Coins).toBeNil()
		expect(config.Economy.Currencies.Gold.Max).toBe(10)
	end)

	it("rejects unknown sections and keys", function()
		expect(function()
			Config.resolve({ Farms = {} })
		end).toThrow("unknown section")
		expect(function()
			Config.resolve({ Farm = { StartingPlot = 3 } })
		end).toThrow("unknown key Farm.StartingPlot")
	end)

	it("rejects invalid values", function()
		expect(function()
			Config.resolve({ Farm = { MaxPlots = "12" } })
		end).toThrow("Farm.MaxPlots")
		expect(function()
			Config.resolve({ DataStore = { UseMemoryStore = "yes" } })
		end).toThrow("DataStore.UseMemoryStore")
		expect(function()
			Config.resolve({ Security = { GlobalRateLimit = { Capacity = 0, RefillPerSecond = 1 } } })
		end).toThrow("Capacity")
	end)

	it("checks relationships between settings", function()
		expect(function()
			Config.resolve({ Farm = { StartingPlots = 13 } })
		end).toThrow("StartingPlots cannot exceed")
		expect(function()
			Config.resolve({ Economy = { DefaultCurrency = "Gems" } })
		end).toThrow("DefaultCurrency")
		expect(function()
			Config.resolve({ Farm = { PlotUnlockCurrency = "Gems" } })
		end).toThrow("PlotUnlockCurrency")
		expect(function()
			Config.resolve({ Economy = { Currencies = { Coins = { Starting = 50, Max = 10 } } } })
		end).toThrow("exceeds Max")
	end)
end)

describe("OpenFarmServer construction", function()
	local function build(overrides)
		local options = {
			Items = Fixtures.items(),
			Crops = Fixtures.crops(),
			Shops = Fixtures.shops(),
			Npcs = Fixtures.npcs(),
			Config = Fixtures.config(),
			JobId = "test",
			Now = function()
				return 0
			end,
			Random = Mocks.random(),
		}
		for key, value in overrides do
			options[key] = value
		end
		return function()
			OpenFarmServer.new(options)
		end
	end

	it("builds with valid content", function()
		expect(build({})).never.toThrow()
	end)

	it("rejects shops tied to unknown NPCs", function()
		expect(build({ Npcs = {} })).toThrow("unknown NPC")
	end)

	it("rejects unknown starting items and water items", function()
		local config = Fixtures.config()
		config.Inventory.StartingItems = { dragon_egg = 1 }
		expect(build({ Config = config })).toThrow("StartingItems.dragon_egg")
		local config2 = Fixtures.config()
		config2.Farm.WaterItem = "hose"
		expect(build({ Config = config2 })).toThrow("WaterItem")
	end)

	it("rejects starting items that don't fit the inventory", function()
		local config = Fixtures.config()
		config.Inventory.Capacity = 1
		config.Inventory.StartingItems = { wheat_seed = 51 }
		expect(build({ Config = config })).toThrow("InventoryFull")
	end)

	it("lists every emitted event name", function()
		expect(table.find(OpenFarmServer.EventNames, "Farm.Harvested")).toBeTruthy()
		expect(table.find(OpenFarmServer.EventNames, "Security.Violation")).toBeTruthy()
	end)
end)
