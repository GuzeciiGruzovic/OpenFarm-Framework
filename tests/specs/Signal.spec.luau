local Signal = require(Shared.Signal)

describe("Signal", function()
	it("calls connected handlers with the fired arguments", function()
		local signal = Signal.new()
		local received = {}
		signal:Connect(function(a, b)
			table.insert(received, { a, b })
		end)
		signal:Fire(1, "two")
		signal:Fire(3, nil)
		expect(received).toEqual({ { 1, "two" }, { 3 } })
	end)

	it("stops calling a handler after Disconnect", function()
		local signal = Signal.new()
		local calls = 0
		local connection = signal:Connect(function()
			calls += 1
		end)
		signal:Fire()
		connection:Disconnect()
		signal:Fire()
		expect(calls).toBe(1)
		expect(connection.Connected).toBe(false)
		expect(signal:GetConnectionCount()).toBe(0)
	end)

	it("Once handlers run a single time", function()
		local signal = Signal.new()
		local calls = 0
		signal:Once(function()
			calls += 1
		end)
		signal:Fire()
		signal:Fire()
		expect(calls).toBe(1)
	end)

	it("tolerates disconnecting other handlers while firing", function()
		local signal = Signal.new()
		local order = {}
		local second
		signal:Connect(function()
			table.insert(order, "first")
			second:Disconnect()
		end)
		second = signal:Connect(function()
			table.insert(order, "second")
		end)
		signal:Fire()
		signal:Fire()
		expect(order).toEqual({ "first", "first" })
	end)

	it("isolates errors so other handlers still run", function()
		local signal = Signal.new()
		local reached = false
		signal:Connect(function()
			error("boom")
		end)
		signal:Connect(function()
			reached = true
		end)
		signal:Fire()
		expect(reached).toBe(true)
	end)

	it("Wait yields until the next fire and returns its arguments", function()
		local signal = Signal.new()
		task.delay(0.01, function()
			signal:Fire("hello", 7)
		end)
		local a, b = signal:Wait()
		expect(a).toBe("hello")
		expect(b).toBe(7)
	end)

	it("Wait returns nothing after a timeout", function()
		local signal = Signal.new()
		local value = signal:Wait(0.01)
		expect(value).toBeNil()
		expect(signal:GetConnectionCount()).toBe(0)
	end)

	it("Destroy disconnects everything and ignores later fires", function()
		local signal = Signal.new()
		local calls = 0
		signal:Connect(function()
			calls += 1
		end)
		signal:Destroy()
		signal:Fire()
		expect(calls).toBe(0)
		expect(function()
			signal:Connect(function() end)
		end).toThrow("destroyed")
	end)

	it("Signal.is recognises signals", function()
		expect(Signal.is(Signal.new())).toBe(true)
		expect(Signal.is({})).toBe(false)
	end)
end)
