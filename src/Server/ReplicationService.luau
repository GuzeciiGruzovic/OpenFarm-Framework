--[[
	ReplicationService

	Keeps clients in sync with server state.

	* Private data (inventory, currencies, flags, stats) goes only to its owner.
	* Farms are public: every client receives every loaded farm, so players
	  can see each other's crops.
	* Changes are coalesced: many changes in the same frame become one
	  message per domain or plot, sent on the next deferred flush.

	Message order on join: the new player receives their Snapshot plus every
	other farm; everyone receives the new player's farm. Clients also call
	the Sync action on start, which covers messages sent before they began
	listening.
]]

local Shared = require(script.Parent.SharedModules)
local Protocol = require(Shared.Protocol)
local TableUtil = require(Shared.TableUtil)

local Channels = Protocol.Channels

local ReplicationService = {}
ReplicationService.__index = ReplicationService

local PRIVATE_DOMAINS = {
	Inventory = Channels.Inventory,
	Currencies = Channels.Currencies,
	Flags = Channels.Flags,
	Stats = Channels.Stats,
}

function ReplicationService.new(options)
	assert(options.Network and options.Data and options.Inventory and options.Farm, "ReplicationService: missing dependencies")
	return setmetatable({
		_network = options.Network,
		_data = options.Data,
		_inventory = options.Inventory,
		_farm = options.Farm,
		_defer = options.Defer or task.defer,
		_ready = {},
		_private = {}, -- [player] = { [domain] = true }
		_plots = {}, -- [player] = { [plotId] = true }
		_farms = {}, -- [player] = true
		_scheduled = false,
		_connections = {},
	}, ReplicationService)
end

function ReplicationService:Start()
	table.insert(
		self._connections,
		self._data.Changed:Connect(function(player, domain)
			if PRIVATE_DOMAINS[domain] then
				self:_queue(self._private, player, domain)
			end
		end)
	)
	table.insert(
		self._connections,
		self._farm.PlotChanged:Connect(function(player, plotId)
			self:_queue(self._plots, player, plotId)
		end)
	)
	table.insert(
		self._connections,
		self._farm.FarmChanged:Connect(function(player)
			self._farms[player] = true
			self:_schedule()
		end)
	)
end

function ReplicationService:_queue(map, player, key)
	local entry = map[player]
	if not entry then
		entry = {}
		map[player] = entry
	end
	entry[key] = true
	self:_schedule()
end

function ReplicationService:_schedule()
	if self._scheduled then
		return
	end
	self._scheduled = true
	self._defer(function()
		self._scheduled = false
		self:Flush()
	end)
end

function ReplicationService:_domainData(player, domain: string)
	local profile = self._data:GetProfile(player)
	if not profile then
		return nil
	end
	if domain == "Inventory" then
		return self._inventory:Snapshot(player)
	end
	return TableUtil.deepCopy(profile.Data[domain])
end

--- Full private state of a player, as sent on the Snapshot channel.
function ReplicationService:BuildSnapshot(player)
	local profile = self._data:GetProfile(player)
	if not profile then
		return nil
	end
	return {
		UserId = player.UserId,
		Currencies = TableUtil.deepCopy(profile.Data.Currencies),
		Inventory = self._inventory:Snapshot(player),
		Flags = TableUtil.deepCopy(profile.Data.Flags),
		Stats = TableUtil.deepCopy(profile.Data.Stats),
		Farm = self._farm:GetFarmSnapshot(player),
	}
end

--- Response of the Sync action: the caller's snapshot plus every farm.
--- Farm keys are user ids as strings (remotes can't carry sparse arrays).
function ReplicationService:BuildSync(player)
	local farms = {}
	for other in self._ready do
		farms[tostring(other.UserId)] = self._farm:GetFarmSnapshot(other)
	end
	return { Snapshot = self:BuildSnapshot(player), Farms = farms }
end

--- Called once the player's data is attached to every service.
function ReplicationService:PlayerReady(player)
	self._ready[player] = true
	self._network:Send(player, Channels.Snapshot, self:BuildSnapshot(player))
	for other in self._ready do
		if other ~= player then
			self._network:Send(player, Channels.Farm, other.UserId, self._farm:GetFarmSnapshot(other))
		end
	end
	self._network:Broadcast(Channels.Farm, player.UserId, self._farm:GetFarmSnapshot(player))
end

--- Called when the player leaves.
function ReplicationService:PlayerRemoved(player)
	if not self._ready[player] then
		return
	end
	self._ready[player] = nil
	self._private[player] = nil
	self._plots[player] = nil
	self._farms[player] = nil
	self._network:Broadcast(Channels.FarmRemoved, player.UserId)
end

--- Sends every queued change now.
function ReplicationService:Flush()
	local private, plots, farms = self._private, self._plots, self._farms
	self._private, self._plots, self._farms = {}, {}, {}

	for player, domains in private do
		if self._ready[player] then
			for domain in domains do
				local data = self:_domainData(player, domain)
				if data ~= nil then
					self._network:Send(player, PRIVATE_DOMAINS[domain], data)
				end
			end
		end
	end

	for player in farms do
		if self._ready[player] then
			self._network:Broadcast(Channels.Farm, player.UserId, self._farm:GetFarmSnapshot(player))
			plots[player] = nil -- the full farm already contains these plots
		end
	end

	for player, plotIds in plots do
		if self._ready[player] then
			for plotId in plotIds do
				local view = self._farm:GetPlot(player, plotId)
				self._network:Broadcast(Channels.FarmPlot, player.UserId, plotId, view or false)
			end
		end
	end
end

function ReplicationService:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
end

return ReplicationService
