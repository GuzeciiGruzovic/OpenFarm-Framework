--[[
	EventBus

	A named publish/subscribe hub built on Signal. Services announce what
	happened ("Farm.Harvested", "Economy.Purchased", ...) without knowing
	who listens, which keeps game code decoupled from framework internals.

	Features:
	* Exact subscriptions:      bus:On("Farm.Harvested", fn)
	* Prefix wildcards:         bus:On("Farm.*", fn)  -- fn(eventName, ...)
	* Catch-all listeners:      bus:OnAny(fn)         -- fn(eventName, ...)
	* One-shot / waiting:       bus:Once(name, fn), bus:Wait(name, timeout)
	* Optional strict mode that rejects undeclared event names, which
	  catches typos such as "Farm.Harvsted" at the call site.

	Example:
		local bus = EventBus.new()
		bus:On("Farm.Harvested", function(player, result)
			print(player.Name, "harvested", result.Amount, result.ItemId)
		end)
		bus:Emit("Farm.Harvested", player, { ItemId = "wheat", Amount = 2 })
]]

local Signal = require(script.Parent.Signal)

local EventBus = {}
EventBus.__index = EventBus

export type EventBusOptions = {
	Strict: boolean?,
	Events: { string }?,
}

local function isWildcard(name: string): boolean
	return name == "*" or string.sub(name, -2) == ".*"
end

local function wildcardPrefix(name: string): string
	if name == "*" then
		return ""
	end
	return string.sub(name, 1, -2) -- keeps the trailing "."
end

--- Creates a bus. With `Strict = true`, only names passed to :Declare (or
--- listed in options.Events) may be emitted or subscribed to.
function EventBus.new(options: EventBusOptions?)
	local self = setmetatable({
		_signals = {},
		_wildcards = {},
		_any = Signal.new(),
		_strict = options ~= nil and options.Strict == true,
		_declared = {},
		_destroyed = false,
	}, EventBus)

	if options and options.Events then
		self:Declare(options.Events)
	end
	return self
end

--- Declares event names (used by strict mode and for documentation).
function EventBus:Declare(names: { string })
	for _, name in names do
		assert(type(name) == "string" and name ~= "", "Event names must be non-empty strings")
		self._declared[name] = true
	end
end

--- Returns the declared names, sorted.
function EventBus:GetDeclared(): { string }
	local names = {}
	for name in self._declared do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

function EventBus:_check(name: string)
	assert(not self._destroyed, "EventBus has been destroyed")
	assert(type(name) == "string" and name ~= "", "Event name must be a non-empty string")
	if not self._strict or isWildcard(name) then
		return
	end
	if not self._declared[name] then
		error(string.format("EventBus: event %q was not declared", name), 3)
	end
end

--- Returns the underlying Signal for an exact event name (created lazily).
function EventBus:GetSignal(name: string)
	self:_check(name)
	local signal = self._signals[name]
	if not signal then
		signal = Signal.new()
		self._signals[name] = signal
	end
	return signal
end

--- Subscribes to an event. Wildcard handlers ("Farm.*" or "*") receive the
--- event name as their first argument.
function EventBus:On(name: string, handler: (...any) -> ())
	self:_check(name)
	if isWildcard(name) then
		local prefix = wildcardPrefix(name)
		local signal = self._wildcards[prefix]
		if not signal then
			signal = Signal.new()
			self._wildcards[prefix] = signal
		end
		return signal:Connect(handler)
	end
	return self:GetSignal(name):Connect(handler)
end

--- Subscribes for a single emission.
function EventBus:Once(name: string, handler: (...any) -> ())
	local connection
	connection = self:On(name, function(...)
		connection:Disconnect()
		handler(...)
	end)
	return connection
end

--- Subscribes to every event. handler(eventName, ...)
function EventBus:OnAny(handler: (string, ...any) -> ())
	assert(not self._destroyed, "EventBus has been destroyed")
	return self._any:Connect(handler)
end

--- Yields until the event fires (or `timeout` seconds pass) and returns
--- its arguments.
function EventBus:Wait(name: string, timeout: number?): ...any
	return self:GetSignal(name):Wait(timeout)
end

--- Emits an event to exact, wildcard and catch-all subscribers.
function EventBus:Emit(name: string, ...: any)
	self:_check(name)
	if isWildcard(name) then
		error("EventBus: cannot emit a wildcard name", 2)
	end

	local signal = self._signals[name]
	if signal then
		signal:Fire(...)
	end

	for prefix, wildcard in self._wildcards do
		if prefix == "" or string.sub(name, 1, #prefix) == prefix then
			wildcard:Fire(name, ...)
		end
	end

	self._any:Fire(name, ...)
end

--- Number of handlers listening to an exact event name.
function EventBus:GetListenerCount(name: string): number
	local signal = self._signals[name]
	return if signal then signal:GetConnectionCount() else 0
end

--- Disconnects all handlers of one event, or of every event when omitted.
function EventBus:Clear(name: string?)
	if name then
		local signal = self._signals[name]
		if signal then
			signal:DisconnectAll()
		end
		local wildcard = isWildcard(name) and self._wildcards[wildcardPrefix(name)]
		if wildcard then
			wildcard:DisconnectAll()
		end
		return
	end
	for _, signal in self._signals do
		signal:DisconnectAll()
	end
	for _, signal in self._wildcards do
		signal:DisconnectAll()
	end
	self._any:DisconnectAll()
end

function EventBus:Destroy()
	self:Clear()
	self._destroyed = true
end

return EventBus
