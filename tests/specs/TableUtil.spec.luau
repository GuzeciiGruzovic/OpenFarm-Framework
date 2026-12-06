local TableUtil = require(Shared.TableUtil)

describe("TableUtil", function()
	it("deepCopy produces independent nested tables", function()
		local original = { a = { b = { 1, 2 } } }
		local copy = TableUtil.deepCopy(original)
		copy.a.b[1] = 99
		expect(original.a.b[1]).toBe(1)
		expect(TableUtil.deepEqual(original, { a = { b = { 1, 2 } } })).toBe(true)
	end)

	it("reconcile fills missing keys without overwriting", function()
		local data = { Coins = 5, Farm = { Unlocked = 9 } }
		TableUtil.reconcile(data, { Coins = 0, Gems = 0, Farm = { Unlocked = 6, Plots = {} } })
		expect(data).toEqual({ Coins = 5, Gems = 0, Farm = { Unlocked = 9, Plots = {} } })
	end)

	it("deepFreeze freezes nested tables", function()
		local frozen = TableUtil.deepFreeze({ inner = { 1 } })
		expect(table.isfrozen(frozen)).toBe(true)
		expect(table.isfrozen(frozen.inner)).toBe(true)
	end)

	describe("isDataStoreSafe", function()
		it("accepts arrays, dictionaries and primitives", function()
			expect((TableUtil.isDataStoreSafe({ a = 1, b = { 1, 2, 3 }, c = "x", d = true }))).toBe(true)
		end)

		it("rejects NaN and infinity", function()
			local ok, err = TableUtil.isDataStoreSafe({ Coins = 0 / 0 })
			expect(ok).toBe(false)
			expect(err).toContain("data.Coins")
			expect((TableUtil.isDataStoreSafe({ x = math.huge }))).toBe(false)
		end)

		it("rejects mixed and sparse tables", function()
			expect((TableUtil.isDataStoreSafe({ 1, 2, x = 3 }))).toBe(false)
			expect((TableUtil.isDataStoreSafe({ [1] = "a", [3] = "c" }))).toBe(false)
			expect((TableUtil.isDataStoreSafe({ [1.5] = true }))).toBe(false)
		end)

		it("rejects functions, metatables and cycles", function()
			expect((TableUtil.isDataStoreSafe({ f = function() end }))).toBe(false)
			expect((TableUtil.isDataStoreSafe({ m = setmetatable({}, {}) }))).toBe(false)
			local cyclic = {}
			cyclic.self = cyclic
			local ok, err = TableUtil.isDataStoreSafe(cyclic)
			expect(ok).toBe(false)
			expect(err).toContain("cyclic")
		end)
	end)

	it("keys returns sorted keys and count counts them", function()
		expect(TableUtil.keys({ b = 1, a = 2, c = 3 })).toEqual({ "a", "b", "c" })
		expect(TableUtil.count({ x = 1, y = 2 })).toBe(2)
	end)
end)
