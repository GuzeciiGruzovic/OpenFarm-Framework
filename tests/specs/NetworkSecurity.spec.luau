local OpenFarmServer = require(Server)
local Validation = require(Shared.Validation)

describe("NetworkService and SecurityService", function()
	local h, server, player, request

	beforeEach(function()
		h = Fixtures.harness(OpenFarmServer, Mocks)
		server = h.Server
		player = h.Join(1)
		local transport = h.Net:client(player)
		request = function(action, payload)
			return transport:Request(action, payload)
		end
	end)

	it("routes valid requests to handlers", function()
		local response = request("Farm.Plant", { PlotId = 1, SeedId = "wheat_seed" })
		expect(response.ok).toBe(true)
		expect(response.data.CropId).toBe("wheat")
	end)

	it("returns gameplay errors without counting them as violations", function()
		local response = request("Farm.Harvest", { PlotId = 1 })
		expect(response).toEqual({ ok = false, error = "PlotEmpty" })
		expect(server.Security:GetScore(player)).toBe(0)
	end)

	it("rejects malformed payloads and records violations", function()
		local cases = {
			{ "Farm.Plant", { PlotId = "1", SeedId = "wheat_seed" } },
			{ "Farm.Plant", { PlotId = 0 / 0, SeedId = "wheat_seed" } },
			{ "Farm.Plant", { PlotId = 1, SeedId = "wheat_seed", Admin = true } },
			{ "Farm.Plant", { PlotId = 1, SeedId = string.rep("x", 5000) } },
			{ "Farm.Plant", nil },
			{ "Shop.Buy", { ShopId = "general", ItemId = "wheat_seed", Quantity = -5 } },
			{ "Shop.Buy", { ShopId = "general", ItemId = "wheat_seed", Quantity = 1e12 } },
			{ "Npc.Choose", { NpcId = "trader", Option = 1.5 } },
		}
		for _, case in cases do
			local response = request(case[1], case[2])
			expect(response.error).toBe("InvalidPayload")
		end
		expect(server.Security:GetViolationCount(player)).toBe(#cases)
		expect(server.Inventory:Count(player, "wheat_seed")).toBe(5)
		expect(server.Economy:GetBalance(player)).toBe(100)
	end)

	it("rejects unknown and non-string actions", function()
		expect(request("Admin.GiveCoins", {}).error).toBe("UnknownAction")
		expect(request(42, {}).error).toBe("InvalidPayload")
		expect(request(string.rep("a", 65), {}).error).toBe("InvalidPayload")
	end)

	it("kicks a player whose violation score crosses the threshold", function()
		for _ = 1, 9 do
			request("Nope", {})
		end
		expect(#h.Kicks).toBe(0)
		request("Nope", {})
		expect(#h.Kicks).toBe(1)
		expect(h.Kicks[1].Message).toContain("invalid requests")
		request("Nope", {})
		expect(#h.Kicks).toBe(1)
	end)

	it("violation scores decay over time", function()
		request("Nope", {})
		expect(server.Security:GetScore(player)).toBe(10)
		h.Clock.Advance(4)
		expect(server.Security:GetScore(player)).toBe(6)
		h.Clock.Advance(100)
		expect(server.Security:GetScore(player)).toBe(0)
	end)

	it("returns NotLoaded for players whose data isn't ready", function()
		local stranger = Mocks.player(55)
		local transport = h.Net:client(stranger)
		local response = transport:Request("Farm.Plant", { PlotId = 1, SeedId = "wheat_seed" })
		expect(response.error).toBe("NotLoaded")
	end)

	it("hides handler errors from clients", function()
		server:RegisterAction("Test.Crash", {
			Schema = Validation.optional(Validation.object({})),
			Handler = function()
				error("secret internal detail")
			end,
		})
		local response = request("Test.Crash", {})
		expect(response).toEqual({ ok = false, error = "InternalError" })
		local logged = false
		for _, line in WarnLog do
			if string.find(line, "secret internal detail", 1, true) then
				logged = true
			end
		end
		expect(logged).toBe(true)
	end)

	it("supports custom actions and refuses duplicates", function()
		server:RegisterAction("Test.Echo", {
			Schema = Validation.object({ Text = Validation.string({ maxLength = 5 }) }),
			RequiresProfile = false,
			Handler = function(_, payload)
				return true, string.upper(payload.Text)
			end,
		})
		expect(request("Test.Echo", { Text = "hi" })).toEqual({ ok = true, data = "HI" })
		expect(request("Test.Echo", { Text = "toolong" }).error).toBe("InvalidPayload")
		expect(function()
			server:RegisterAction("Test.Echo", { Schema = Validation.any(), Handler = function() end })
		end).toThrow("already registered")
		expect(function()
			server:RegisterAction("Test.NoSchema", { Handler = function() end })
		end).toThrow("Schema")
	end)
end)

describe("rate limiting", function()
	it("limits each action per player and refills over time", function()
		local config = Fixtures.config()
		config.Security.DefaultActionRateLimit = { Capacity = 2, RefillPerSecond = 1 }
		local h = Fixtures.harness(OpenFarmServer, Mocks, { Config = config })
		local player = h.Join(1)
		local transport = h.Net:client(player)
		local function harvest()
			return transport:Request("Farm.Harvest", { PlotId = 1 }).error
		end
		expect(harvest()).toBe("PlotEmpty")
		expect(harvest()).toBe("PlotEmpty")
		expect(harvest()).toBe("RateLimited")
		-- Other actions have their own bucket.
		expect(transport:Request("Farm.Water", { PlotId = 1 }).error).toBe("PlotEmpty")
		h.Clock.Advance(1)
		expect(harvest()).toBe("PlotEmpty")
		expect(h.Server.Security:GetViolationCount(player)).toBe(1)
	end)

	it("applies a global limit across all actions", function()
		local config = Fixtures.config()
		config.Security.GlobalRateLimit = { Capacity = 3, RefillPerSecond = 0 }
		local h = Fixtures.harness(OpenFarmServer, Mocks, { Config = config })
		local player = h.Join(1)
		local transport = h.Net:client(player)
		transport:Request("Farm.Harvest", { PlotId = 1 })
		transport:Request("Farm.Water", { PlotId = 1 })
		transport:Request("Farm.Clear", { PlotId = 1 })
		expect(transport:Request("Npc.Close", {}).error).toBe("RateLimited")
	end)

	it("per-action overrides come from Security.ActionRateLimits", function()
		local config = Fixtures.config()
		config.Security.ActionRateLimits = { ["Farm.Harvest"] = { Capacity = 1, RefillPerSecond = 0 } }
		local h = Fixtures.harness(OpenFarmServer, Mocks, { Config = config })
		local player = h.Join(1)
		local transport = h.Net:client(player)
		transport:Request("Farm.Harvest", { PlotId = 1 })
		expect(transport:Request("Farm.Harvest", { PlotId = 1 }).error).toBe("RateLimited")
		expect(transport:Request("Farm.Water", { PlotId = 1 }).error).toBe("PlotEmpty")
	end)
end)
