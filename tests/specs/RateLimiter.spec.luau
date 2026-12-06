local RateLimiter = require(Shared.RateLimiter)

describe("RateLimiter", function()
	local time
	local limiter

	beforeEach(function()
		time = 0
		limiter = RateLimiter.new({
			Capacity = 3,
			RefillPerSecond = 1,
			Clock = function()
				return time
			end,
		})
	end)

	it("allows a burst up to capacity", function()
		expect(limiter:Consume("a")).toBe(true)
		expect(limiter:Consume("a")).toBe(true)
		expect(limiter:Consume("a")).toBe(true)
		expect(limiter:Consume("a")).toBe(false)
	end)

	it("refills over time without exceeding capacity", function()
		for _ = 1, 3 do
			limiter:Consume("a")
		end
		time = 1.5
		expect(limiter:Consume("a")).toBe(true)
		expect(limiter:Consume("a")).toBe(false)
		time = 100
		expect(limiter:Peek("a")).toBeCloseTo(3)
	end)

	it("tracks keys independently", function()
		for _ = 1, 3 do
			limiter:Consume("a")
		end
		expect(limiter:Consume("a")).toBe(false)
		expect(limiter:Consume("b")).toBe(true)
	end)

	it("supports weighted costs and Remove", function()
		expect(limiter:Consume("a", 3)).toBe(true)
		expect(limiter:Consume("a")).toBe(false)
		limiter:Remove("a")
		expect(limiter:Consume("a")).toBe(true)
	end)

	it("validates its options", function()
		expect(function()
			RateLimiter.new({ Capacity = 0, RefillPerSecond = 1 })
		end).toThrow("Capacity")
	end)
end)
