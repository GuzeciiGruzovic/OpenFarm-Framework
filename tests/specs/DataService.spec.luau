local Config = require(Server.Config)
local DataService = require(Server.DataService)
local MemoryStore = require(Server.Stores.MemoryStore)

local config = Config.resolve({
	DataStore = { RetryDelay = 0, LoadRetries = 3, SaveRetries = 2, SessionLockTimeout = 600 },
}).DataStore

local TEMPLATE = { Coins = 10, Items = {}, Settings = { Music = true } }

local function newService(store, clock, jobId: string, extra)
	local kicks = {}
	local service = DataService.new({
		Store = store,
		Config = extra and extra.Config or config,
		Template = TEMPLATE,
		Version = extra and extra.Version or 1,
		Migrations = extra and extra.Migrations,
		Now = clock.Now,
		Wait = function() end,
		JobId = jobId,
		Kick = function(player, message)
			table.insert(kicks, { player, message })
		end,
	})
	return service, kicks
end

--- A store whose requests yield, to exercise concurrent saves.
local function yieldingStore(inner)
	return {
		UpdateAsync = function(_, key, transform)
			task.wait(0.01)
			return inner:UpdateAsync(key, transform)
		end,
		GetAsync = function(_, key)
			return inner:GetAsync(key)
		end,
		RemoveAsync = function(_, key)
			return inner:RemoveAsync(key)
		end,
	}
end

describe("DataService", function()
	local store, clock, player

	beforeEach(function()
		store = MemoryStore.new()
		clock = Mocks.clock()
		player = Mocks.player(101, "Ava")
	end)

	it("gives new players a copy of the template", function()
		local service = newService(store, clock, "A")
		local profile = service:LoadProfile(player)
		expect(profile).toBeTruthy()
		expect(profile.IsNew).toBe(true)
		expect(profile.Data.Coins).toBe(10)
		expect(profile.Data.Version).toBe(1)
		profile.Data.Settings.Music = false
		expect(TEMPLATE.Settings.Music).toBe(true)
	end)

	it("persists data across servers after release", function()
		local a = newService(store, clock, "A")
		local profile = a:LoadProfile(player)
		profile.Data.Coins = 77
		a:MarkDirty(player, "Coins")
		expect((a:ReleaseProfile(player))).toBe(true)
		expect(a:GetProfile(player)).toBeNil()
		expect(store:Peek("player_101").Session).toBeNil()

		local b = newService(store, clock, "B")
		local loaded = b:LoadProfile(player)
		expect(loaded.IsNew).toBe(false)
		expect(loaded.Data.Coins).toBe(77)
	end)

	it("blocks a second server while the session lock is held", function()
		local a = newService(store, clock, "A")
		a:LoadProfile(player)
		local b = newService(store, clock, "B")
		local before = store:GetRequestCount()
		local profile, err = b:LoadProfile(player)
		expect(profile).toBeNil()
		expect(err).toBe("SessionLocked")
		expect(store:GetRequestCount() - before).toBe(3) -- LoadRetries attempts
	end)

	it("takes over a stale lock and the old server stops writing", function()
		local a, kicksA = newService(store, clock, "A")
		local profileA = a:LoadProfile(player)
		clock.Advance(601)
		local b = newService(store, clock, "B")
		local profileB = b:LoadProfile(player)
		expect(profileB).toBeTruthy()
		profileB.Data.Coins = 5
		b:SaveProfile(player)

		profileA.Data.Coins = 999999
		a:MarkDirty(player)
		local ok, err = a:SaveProfile(player)
		expect(ok).toBe(false)
		expect(err).toBe("SessionLost")
		expect(#kicksA).toBe(1)
		expect(a:GetProfile(player)).toBeNil()
		expect(store:Peek("player_101").Data.Coins).toBe(5)
	end)

	it("retries transient DataStore failures", function()
		local service = newService(store, clock, "A")
		store:FailNext(2)
		expect(service:LoadProfile(player)).toBeTruthy()

		store:FailNext(1)
		expect((service:SaveProfile(player))).toBe(true)

		store:FailNext(5)
		local ok, err = service:SaveProfile(player)
		expect(ok).toBe(false)
		expect(err).toBe("DataError")
		expect(service:GetProfile(player).Dirty).toBe(true)
	end)

	it("reports a DataError when loading keeps failing", function()
		local service = newService(store, clock, "A")
		store:FailNext(10)
		local profile, err = service:LoadProfile(player)
		expect(profile).toBeNil()
		expect(err).toBe("DataError")
	end)

	it("runs migrations in order and reconciles new template keys", function()
		store:Poke("player_101", { Data = { Version = 1, Gold = 42 } })
		local service = newService(store, clock, "A", {
			Version = 3,
			Migrations = {
				[1] = function(data)
					data.Coins = data.Gold
					data.Gold = nil
				end,
				[2] = function(data)
					data.Gems = 0
					return data
				end,
			},
		})
		local profile = service:LoadProfile(player)
		expect(profile.Data.Version).toBe(3)
		expect(profile.Data.Coins).toBe(42)
		expect(profile.Data.Gold).toBeNil()
		expect(profile.Data.Gems).toBe(0)
		expect(profile.Data.Settings).toEqual({ Music = true })
	end)

	it("refuses data from a newer schema version and releases the lock", function()
		store:Poke("player_101", { Data = { Version = 5, Coins = 1 } })
		local service = newService(store, clock, "A")
		local profile, err = service:LoadProfile(player)
		expect(profile).toBeNil()
		expect(err).toBe("DataError")
		expect(store:Peek("player_101").Session).toBeNil()
		expect(store:Peek("player_101").Data.Coins).toBe(1)
	end)

	it("refuses to save values a DataStore can't hold", function()
		local service = newService(store, clock, "A")
		local profile = service:LoadProfile(player)
		service:SaveProfile(player)
		local failures = {}
		service.SaveFailed:Connect(function(_, reason)
			table.insert(failures, reason)
		end)
		profile.Data.Coins = 0 / 0
		local ok, err = service:SaveProfile(player)
		expect(ok).toBe(false)
		expect(err).toBe("DataError")
		expect(failures[1]).toContain("data.Coins")
		expect(store:Peek("player_101").Data.Coins).toBe(10)
	end)

	it("autosave writes dirty profiles and refreshes old locks only", function()
		local service = newService(store, clock, "A")
		service:LoadProfile(player)
		service:SaveProfile(player)
		local before = store:GetRequestCount()
		service:AutosaveStep()
		expect(store:GetRequestCount()).toBe(before)

		service:MarkDirty(player, "Coins")
		service:AutosaveStep()
		expect(store:GetRequestCount()).toBe(before + 1)

		clock.Advance(201) -- more than SessionLockTimeout / 3
		service:AutosaveStep()
		expect(store:GetRequestCount()).toBe(before + 2)
		expect(store:Peek("player_101").Session.Time).toBe(clock.Now())
	end)

	it("SaveAll(true) releases every profile", function()
		local service = newService(store, clock, "A")
		local other = Mocks.player(202)
		service:LoadProfile(player)
		service:LoadProfile(other)
		service:SaveAll(true)
		expect(store:Peek("player_101").Session).toBeNil()
		expect(store:Peek("player_202").Session).toBeNil()
		expect(service:GetProfile(player)).toBeNil()
	end)

	it("concurrent releases don't report a lost session", function()
		local service, kicks = newService(yieldingStore(store), clock, "A")
		local profile = service:LoadProfile(player)
		profile.Data.Coins = 55
		service:MarkDirty(player)
		local results = {}
		task.spawn(function()
			results[1] = { service:ReleaseProfile(player) }
		end)
		task.spawn(function()
			results[2] = { service:ReleaseProfile(player) }
		end)
		task.spawn(function()
			results[3] = { service:SaveProfile(player) }
		end)
		task.wait(0.1)
		expect(results[1][1]).toBe(true)
		expect(results[2][1]).toBe(true)
		expect(#kicks).toBe(0)
		expect(store:Peek("player_101").Session).toBeNil()
		expect(store:Peek("player_101").Data.Coins).toBe(55)
	end)

	it("RemoveData deletes saved data only when the player is offline", function()
		local service = newService(store, clock, "A")
		service:LoadProfile(player)
		expect((service:RemoveData(101))).toBe(false)
		service:ReleaseProfile(player)
		expect((service:RemoveData(101))).toBe(true)
		expect(store:Peek("player_101")).toBeNil()
	end)

	it("PeekData reads another user's saved data", function()
		local service = newService(store, clock, "A")
		local profile = service:LoadProfile(player)
		profile.Data.Coins = 3
		service:ReleaseProfile(player)
		expect(service:PeekData(101).Coins).toBe(3)
		expect(service:PeekData(999)).toBeNil()
	end)
end)
