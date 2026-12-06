--[[
	Signal

	A small, dependency-free event primitive with an API that mirrors
	RBXScriptSignal (Connect / Once / Wait / Fire).

	* Handlers run in their own thread (task.spawn), so one failing or
	  yielding handler never blocks the others.
	* Connecting or disconnecting while the signal is firing is safe:
	  Fire iterates over a snapshot of the connection list.

	Example:
		local Signal = require(path.to.Signal)
		local changed = Signal.new()
		local connection = changed:Connect(function(value) print(value) end)
		changed:Fire(42)
		connection:Disconnect()
]]

local Connection = {}
Connection.__index = Connection

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
	Destroy: (self: Connection) -> (),
}

function Connection:Disconnect()
	if not self.Connected then
		return
	end
	self.Connected = false

	local handlers = self._signal._handlers
	for index = #handlers, 1, -1 do
		if handlers[index] == self then
			table.remove(handlers, index)
			break
		end
	end
end

Connection.Destroy = Connection.Disconnect

local Signal = {}
Signal.__index = Signal

export type Signal = typeof(setmetatable({} :: { _handlers: { any }, _destroyed: boolean }, Signal))

--- Creates a new signal.
function Signal.new()
	return setmetatable({
		_handlers = {},
		_destroyed = false,
	}, Signal)
end

--- Returns true if `value` is a Signal created by this module.
function Signal.is(value: any): boolean
	return type(value) == "table" and getmetatable(value) == Signal
end

--- Connects a handler. Returns a Connection with :Disconnect().
function Signal:Connect(handler: (...any) -> ())
	assert(type(handler) == "function", "Signal:Connect expects a function")
	assert(not self._destroyed, "Cannot connect to a destroyed Signal")

	local connection = setmetatable({
		Connected = true,
		_signal = self,
		_handler = handler,
	}, Connection)
	table.insert(self._handlers, connection)
	return connection
end

--- Connects a handler that disconnects itself after the first call.
function Signal:Once(handler: (...any) -> ())
	assert(type(handler) == "function", "Signal:Once expects a function")
	local connection
	connection = self:Connect(function(...)
		connection:Disconnect()
		handler(...)
	end)
	return connection
end

--- Fires the signal. Every connected handler runs in its own thread.
function Signal:Fire(...: any)
	if self._destroyed then
		return
	end
	local snapshot = table.clone(self._handlers)
	for _, connection in snapshot do
		if connection.Connected then
			task.spawn(connection._handler, ...)
		end
	end
end

--- Yields the current thread until the signal fires and returns the fired
--- arguments. If `timeout` (seconds) elapses first, returns nothing.
function Signal:Wait(timeout: number?): ...any
	local thread = coroutine.running()
	local finished = false
	local connection
	local timer

	connection = self:Connect(function(...)
		if finished then
			return
		end
		finished = true
		connection:Disconnect()
		if timer then
			task.cancel(timer)
		end
		task.spawn(thread, ...)
	end)

	if timeout then
		timer = task.delay(timeout, function()
			if finished then
				return
			end
			finished = true
			connection:Disconnect()
			task.spawn(thread)
		end)
	end

	return coroutine.yield()
end

--- Number of currently connected handlers.
function Signal:GetConnectionCount(): number
	return #self._handlers
end

--- Disconnects every handler but keeps the signal usable.
function Signal:DisconnectAll()
	for _, connection in table.clone(self._handlers) do
		connection:Disconnect()
	end
end

--- Disconnects every handler and makes the signal inert.
function Signal:Destroy()
	self:DisconnectAll()
	self._destroyed = true
end

return Signal
