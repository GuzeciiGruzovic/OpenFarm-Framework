--[[
	RobloxDom

	Wraps Lune's Roblox instance model (@lune/roblox) so presentation code
	(the demo world and UI) can run in tests:

	* Property reads and writes go to real Lune instances, which validate
	  property names and value types against Roblox's reflection database.
	  A typo such as `part.Colour = ...` fails the test.
	* Engine-only features that Lune doesn't provide are simulated:
	  events (Activated, ChildAdded, ...), GetAttributeChangedSignal and
	  Model:GetPivot.
]]

local roblox = require("@lune/roblox")

local RobloxDom = {}

local EVENTS = {
	Activated = true,
	MouseButton1Click = true,
	ChildAdded = true,
	ChildRemoved = true,
	Triggered = true,
	PromptTriggered = true,
}

function RobloxDom.create(Signal)
	local proxies = setmetatable({}, { __mode = "k" }) -- real -> proxy
	local states = setmetatable({}, { __mode = "k" }) -- proxy -> state
	local Meta = {}

	local function wrap(value)
		if typeof(value) ~= "Instance" then
			return value
		end
		local existing = proxies[value]
		if existing then
			return existing
		end
		local proxy = setmetatable({}, Meta)
		proxies[value] = proxy
		states[proxy] = { Real = value, Events = {} }
		return proxy
	end

	local function unwrap(value)
		local state = type(value) == "table" and states[value]
		return if state then state.Real else value
	end

	local function event(proxy, name: string)
		local state = states[proxy]
		local signal = state.Events[name]
		if not signal then
			signal = Signal.new()
			state.Events[name] = signal
		end
		return signal
	end

	Meta.__index = function(proxy, key)
		local state = states[proxy]
		if EVENTS[key] then
			return event(proxy, key)
		end
		if key == "GetAttributeChangedSignal" then
			return function(self, attribute)
				return event(self, "Attribute:" .. attribute)
			end
		end
		if key == "WaitForChild" then
			-- Everything exists up front in tests, so no yielding is needed.
			return function(self, name)
				return wrap(states[self].Real:FindFirstChild(name))
			end
		end
		if key == "GetPivot" then
			return function(self)
				local primary = states[self].Real.PrimaryPart
				return if primary then primary.CFrame else roblox.CFrame.new()
			end
		end
		local value = state.Real[key] -- raises for unknown members, like Roblox
		if type(value) == "function" then
			return function(self, ...)
				local args = table.pack(...)
				for index = 1, args.n do
					args[index] = unwrap(args[index])
				end
				local results = table.pack(value(unwrap(self), table.unpack(args, 1, args.n)))
				if key == "SetAttribute" then
					event(self, "Attribute:" .. tostring(args[1])):Fire()
				end
				for index = 1, results.n do
					local result = results[index]
					if type(result) == "table" then
						local mapped = {}
						for k, v in result do
							mapped[k] = wrap(v)
						end
						results[index] = mapped
					else
						results[index] = wrap(result)
					end
				end
				return table.unpack(results, 1, results.n)
			end
		end
		return wrap(value)
	end

	Meta.__newindex = function(proxy, key, value)
		states[proxy].Real[key] = unwrap(value)
		if key == "Parent" and type(value) == "table" and states[value] then
			event(value, "ChildAdded"):Fire(proxy)
		end
	end

	Meta.__tostring = function(proxy)
		return states[proxy].Real.Name
	end

	local dom = {}

	dom.Instance = {
		new = function(className: string)
			return wrap(roblox.Instance.new(className))
		end,
	}

	function dom.typeof(value: any): string
		if type(value) == "table" and states[value] then
			return "Instance"
		end
		return typeof(value)
	end

	--- Fires a simulated event on a wrapped instance (e.g. a button's Activated).
	function dom.fire(proxy, eventName: string, ...)
		event(proxy, eventName):Fire(...)
	end

	--- Globals for a module environment that uses this DOM.
	dom.Globals = {
		Instance = dom.Instance,
		typeof = dom.typeof,
		Enum = roblox.Enum,
		Color3 = roblox.Color3,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		CFrame = roblox.CFrame,
	}

	return dom
end

return RobloxDom
