--[[
	TestKit

	A minimal BDD test framework: describe / it / beforeEach / afterEach /
	expect. Each spec file gets a fresh TestKit instance.
]]

local TestKit = {}

local function inspect(value: any, depth: number?): string
	local level = depth or 0
	local kind = typeof(value)
	if kind == "string" then
		return string.format("%q", value)
	elseif kind ~= "table" then
		return tostring(value)
	end
	if level >= 3 then
		return "{...}"
	end
	local keys = {}
	for key in value do
		table.insert(keys, key)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local parts = {}
	for index, key in keys do
		if index > 12 then
			table.insert(parts, "...")
			break
		end
		table.insert(parts, string.format("%s = %s", tostring(key), inspect(value[key], level + 1)))
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

local function deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for key, value in a do
		if not deepEqual(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

local function makeMatchers(actual: any, negated: boolean)
	local matchers = {}

	local function check(pass: boolean, message: string)
		if negated then
			pass = not pass
			message = "expected NOT: " .. message
		end
		if not pass then
			error(message, 3)
		end
	end

	function matchers.toBe(expected)
		check(actual == expected, string.format("expected %s to be %s", inspect(actual), inspect(expected)))
	end
	function matchers.toEqual(expected)
		check(deepEqual(actual, expected), string.format("expected %s to equal %s", inspect(actual), inspect(expected)))
	end
	function matchers.toBeNil()
		check(actual == nil, string.format("expected %s to be nil", inspect(actual)))
	end
	function matchers.toBeTruthy()
		check(actual ~= nil and actual ~= false, string.format("expected %s to be truthy", inspect(actual)))
	end
	function matchers.toBeFalsy()
		check(actual == nil or actual == false, string.format("expected %s to be falsy", inspect(actual)))
	end
	function matchers.toBeCloseTo(expected: number, epsilon: number?)
		local tolerance = epsilon or 1e-6
		check(
			type(actual) == "number" and math.abs(actual - expected) <= tolerance,
			string.format("expected %s to be within %s of %s", inspect(actual), tostring(tolerance), tostring(expected))
		)
	end
	function matchers.toBeGreaterThan(expected: number)
		check(actual > expected, string.format("expected %s > %s", inspect(actual), tostring(expected)))
	end
	function matchers.toBeGreaterThanOrEqual(expected: number)
		check(actual >= expected, string.format("expected %s >= %s", inspect(actual), tostring(expected)))
	end
	function matchers.toBeLessThan(expected: number)
		check(actual < expected, string.format("expected %s < %s", inspect(actual), tostring(expected)))
	end
	function matchers.toBeLessThanOrEqual(expected: number)
		check(actual <= expected, string.format("expected %s <= %s", inspect(actual), tostring(expected)))
	end
	function matchers.toHaveLength(expected: number)
		check(#actual == expected, string.format("expected length %d, got %d (%s)", expected, #actual, inspect(actual)))
	end
	function matchers.toContain(expected)
		local found
		if type(actual) == "string" then
			found = string.find(actual, expected, 1, true) ~= nil
		else
			found = table.find(actual, expected) ~= nil
		end
		check(found, string.format("expected %s to contain %s", inspect(actual), inspect(expected)))
	end
	function matchers.toBeType(expected: string)
		check(typeof(actual) == expected, string.format("expected type %s, got %s", expected, typeof(actual)))
	end
	function matchers.toThrow(fragment: string?)
		assert(type(actual) == "function", "toThrow expects a function")
		local ok, err = pcall(actual)
		local message = tostring(err)
		local pass = not ok and (fragment == nil or string.find(message, fragment, 1, true) ~= nil)
		check(
			pass,
			if ok
				then "expected function to throw"
				else string.format("expected error containing %q, got %q", tostring(fragment), message)
		)
	end

	return matchers
end

function TestKit.expect(actual: any)
	local matchers = makeMatchers(actual, false)
	matchers.never = makeMatchers(actual, true)
	return matchers
end

function TestKit.new()
	local root = { Name = nil, Items = {}, Before = {}, After = {}, Parent = nil }
	local current = root

	local api = {}

	function api.describe(name: string, body: () -> ())
		local suite = { Name = name, Items = {}, Before = {}, After = {}, Parent = current }
		table.insert(current.Items, { Kind = "suite", Suite = suite })
		local previous = current
		current = suite
		body()
		current = previous
	end

	function api.it(name: string, body: () -> ())
		table.insert(current.Items, { Kind = "test", Name = name, Body = body })
	end

	function api.beforeEach(body: () -> ())
		table.insert(current.Before, body)
	end

	function api.afterEach(body: () -> ())
		table.insert(current.After, body)
	end

	api.expect = TestKit.expect

	local function chain(suite)
		local suites = {}
		local node = suite
		while node do
			table.insert(suites, 1, node)
			node = node.Parent
		end
		return suites
	end

	local function runSuite(suite, prefix: string, results)
		for _, item in suite.Items do
			if item.Kind == "suite" then
				runSuite(item.Suite, prefix .. item.Suite.Name .. " > ", results)
			else
				local name = prefix .. item.Name
				local suites = chain(suite)
				local ok, err = true, nil
				for _, s in suites do
					for _, hook in s.Before do
						if ok then
							ok, err = pcall(hook)
						end
					end
				end
				if ok then
					ok, err = pcall(item.Body)
				end
				for index = #suites, 1, -1 do
					for _, hook in suites[index].After do
						local hookOk, hookErr = pcall(hook)
						if ok and not hookOk then
							ok, err = false, hookErr
						end
					end
				end
				table.insert(results, { Name = name, Ok = ok, Error = if ok then nil else tostring(err) })
			end
		end
	end

	function api.run()
		local results = {}
		runSuite(root, "", results)
		return results
	end

	return api
end

return TestKit
