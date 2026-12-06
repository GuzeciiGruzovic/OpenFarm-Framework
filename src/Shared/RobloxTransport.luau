--[[
	RobloxTransport

	The default network transport, built on one RemoteFunction (client ->
	server requests that return a response) and one RemoteEvent (server ->
	client pushes). Both live in ReplicatedStorage.OpenFarmNet.

	A transport is any object with this shape, which lets the framework
	run against an in-memory transport in tests:

		server transport:
			:OnRequest(handler(player, action, payload) -> response)
			:Send(player, channel, ...)
			:Broadcast(channel, ...)
			:Destroy()

		client transport:
			:Request(action, payload) -> response
			:OnMessage(handler(channel, ...)) -> connection
			:Destroy()

	Server-to-client RemoteFunction invocations are never used, so a
	client can't stall the server by refusing to answer.
]]

local Protocol = require(script.Parent.Protocol)

local RobloxTransport = {}

export type ServerOptions = { Parent: Instance? }
export type ClientOptions = { Parent: Instance?, Timeout: number? }

--- Creates the remotes and returns a server transport.
function RobloxTransport.server(options: ServerOptions?)
	local container = options and options.Parent or game:GetService("ReplicatedStorage")

	local existing = container:FindFirstChild(Protocol.FolderName)
	if existing then
		warn("[OpenFarm] replacing an existing " .. Protocol.FolderName .. " folder")
		existing:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = Protocol.FolderName

	local request = Instance.new("RemoteFunction")
	request.Name = Protocol.RequestName
	request.Parent = folder

	local push = Instance.new("RemoteEvent")
	push.Name = Protocol.PushName
	push.Parent = folder

	folder.Parent = container

	local transport = {}

	function transport:OnRequest(handler)
		request.OnServerInvoke = handler
	end

	function transport:Send(player, channel, ...)
		push:FireClient(player, channel, ...)
	end

	function transport:Broadcast(channel, ...)
		push:FireAllClients(channel, ...)
	end

	function transport:Destroy()
		request.OnServerInvoke = nil
		folder:Destroy()
	end

	return transport
end

--- Waits for the remotes and returns a client transport.
function RobloxTransport.client(options: ClientOptions?)
	local container = options and options.Parent or game:GetService("ReplicatedStorage")
	local timeout = options and options.Timeout or 60

	local folder = container:WaitForChild(Protocol.FolderName, timeout)
	assert(folder, "[OpenFarm] remotes not found. Is OpenFarmServer running?")
	local request = folder:WaitForChild(Protocol.RequestName, timeout)
	local push = folder:WaitForChild(Protocol.PushName, timeout)
	assert(request and push, "[OpenFarm] remotes are incomplete")

	local transport = {}

	function transport:Request(action, payload)
		local ok, response = pcall(request.InvokeServer, request, action, payload)
		if not ok then
			return { ok = false, error = "InternalError", detail = tostring(response) }
		end
		return response
	end

	function transport:OnMessage(handler)
		return push.OnClientEvent:Connect(handler)
	end

	function transport:Destroy() end

	return transport
end

return RobloxTransport
