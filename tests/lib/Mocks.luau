--[[
	Mocks

	Stand-ins for Roblox objects used by the specs: players, the Players
	service, a controllable clock, a scripted random generator and an
	in-memory network that behaves like RemoteFunction/RemoteEvent
	(arguments are copied, and values remotes can't carry raise errors).
]]

local roblox = require("@lune/roblox")

local Vector3 = roblox.Vector3

local Mocks = {}

--- `Signal` is the framework's Signal module (loaded through VirtualTree).
function Mocks.create(Signal)
	local M = {}

	-- Players ---------------------------------------------------------------

	function M.player(userId: number, name: string?)
		local player = {
			UserId = userId,
			Name = name or ("Player" .. userId),
			DisplayName = name or ("Player" .. userId),
			Parent = nil,
			Position = Vector3.new(0, 0, 0),
			KickMessage = nil,
		}
		function player:Kick(message)
			self.KickMessage = message or ""
		end
		return player
	end

	function M.players()
		local service = {
			PlayerAdded = Signal.new(),
			PlayerRemoving = Signal.new(),
			_list = {},
		}
		function service:GetPlayers()
			return table.clone(self._list)
		end
		function service:Join(player)
			player.Parent = self
			table.insert(self._list, player)
			self.PlayerAdded:Fire(player)
			return player
		end
		function service:Leave(player)
			self.PlayerRemoving:Fire(player)
			local index = table.find(self._list, player)
			if index then
				table.remove(self._list, index)
			end
			player.Parent = nil
		end
		return service
	end

	-- Time & randomness -----------------------------------------------------

	function M.clock(start: number?)
		local clock = { Time = start or 1700000000 }
		function clock.Now()
			return clock.Time
		end
		function clock.Advance(seconds: number)
			clock.Time += seconds
		end
		return clock
	end

	--- A deterministic Random replacement. Queue values with :QueueIntegers
	--- and :QueueNumbers; when a queue is empty, NextInteger returns `min`
	--- and NextNumber returns 0.99 (so bonus chances don't trigger).
	function M.random()
		local rng = { _integers = {}, _numbers = {} }
		function rng:QueueIntegers(...)
			for _, value in { ... } do
				table.insert(self._integers, value)
			end
		end
		function rng:QueueNumbers(...)
			for _, value in { ... } do
				table.insert(self._numbers, value)
			end
		end
		function rng:NextInteger(min: number, max: number)
			local value = table.remove(self._integers, 1)
			if value == nil then
				return min
			end
			return math.clamp(value, min, max)
		end
		function rng:NextNumber()
			return table.remove(self._numbers, 1) or 0.99
		end
		return rng
	end

	-- Network -----------------------------------------------------------------

	local function remoteCopy(value: any, path: string): any
		local kind = type(value)
		if kind == "function" or kind == "thread" then
			error("value cannot be sent over a remote: " .. kind .. " at " .. path, 0)
		end
		if kind ~= "table" then
			return value
		end
		local hasString, hasNumber = false, false
		for key in value do
			if type(key) == "string" then
				hasString = true
			elseif type(key) == "number" then
				hasNumber = true
			else
				error("remote tables need string or number keys at " .. path, 0)
			end
		end
		if hasString and hasNumber then
			error("mixed table cannot be sent over a remote at " .. path, 0)
		end
		if hasNumber then
			local count = 0
			for _ in value do
				count += 1
			end
			for index = 1, count do
				if value[index] == nil then
					error("sparse array cannot be sent over a remote at " .. path, 0)
				end
			end
		end
		local copy = {}
		for key, item in value do
			copy[key] = remoteCopy(item, path .. "." .. tostring(key))
		end
		return copy
	end
	M.remoteCopy = remoteCopy

	--- An in-memory transport pair. net.server is passed to OpenFarmServer;
	--- net:client(player) returns a client transport for OpenFarm.Client.
	function M.network()
		local net = { Clients = {}, Log = {} }

		local server = {}
		function server:OnRequest(handler)
			net.Handler = handler
		end
		function server:Send(player, channel, ...)
			table.insert(net.Log, { To = player, Channel = channel })
			local client = net.Clients[player]
			if client then
				client:_deliver(channel, ...)
			end
		end
		function server:Broadcast(channel, ...)
			table.insert(net.Log, { To = "all", Channel = channel })
			for _, client in net.Clients do
				client:_deliver(channel, ...)
			end
		end
		function server:Destroy() end
		net.server = server

		function net:client(player)
			local client = { Player = player, _handlers = {} }
			function client:Request(action, payload)
				assert(net.Handler, "server transport has no request handler")
				local response = net.Handler(player, action, remoteCopy(payload, "payload"))
				return remoteCopy(response, "response")
			end
			function client:OnMessage(handler)
				table.insert(self._handlers, handler)
				local handlers = self._handlers
				return {
					Disconnect = function()
						local index = table.find(handlers, handler)
						if index then
							table.remove(handlers, index)
						end
					end,
				}
			end
			function client:_deliver(channel, ...)
				local packed = table.pack(...)
				local args = {}
				for index = 1, packed.n do
					args[index] = remoteCopy(packed[index], string.format("message:%s[%d]", tostring(channel), index))
				end
				for _, handler in table.clone(self._handlers) do
					handler(channel, table.unpack(args, 1, packed.n))
				end
			end
			function client:Destroy() end
			net.Clients[player] = client
			return client
		end

		function net:disconnect(player)
			net.Clients[player] = nil
		end

		function net:count(channel: string): number
			local total = 0
			for _, entry in net.Log do
				if entry.Channel == channel then
					total += 1
				end
			end
			return total
		end

		return net
	end

	return M
end

return Mocks
