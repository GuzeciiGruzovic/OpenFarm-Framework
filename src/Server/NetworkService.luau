--[[
	NetworkService

	The single entry point for client requests. Every request passes, in
	order, through:

	  1. type checks on the action name
	  2. a per-player global rate limit (all actions combined)
	  3. a per-player, per-action rate limit
	  4. a loaded-profile check
	  5. the action's payload schema (strict: unexpected keys are rejected)
	  6. the handler, wrapped in pcall so a bug never leaks an error to the
	     client or breaks the remote

	Protocol violations are reported to SecurityService. Handlers return
	(ok, dataOrErrorCode); the client receives { ok, data } or { ok, error }.

	Register your own actions:
		server:RegisterAction("Quest.Claim", {
			Schema = Validation.object({ QuestId = Validation.identifier() }),
			Handler = function(player, payload)
				return quests:Claim(player, payload.QuestId)
			end,
			RateLimit = { Capacity = 2, RefillPerSecond = 0.5 },
		})
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local RateLimiter = require(Shared.RateLimiter)

local NetworkService = {}
NetworkService.__index = NetworkService

local MAX_ACTION_LENGTH = 64

function NetworkService.new(options)
	assert(options.Data and options.Security and options.Config, "NetworkService: missing dependencies")
	local config = options.Config
	local clock = options.Clock or os.clock
	return setmetatable({
		_transport = options.Transport,
		_data = options.Data,
		_security = options.Security,
		_config = config,
		_clock = clock,
		_actions = {},
		_global = RateLimiter.new({
			Capacity = config.GlobalRateLimit.Capacity,
			RefillPerSecond = config.GlobalRateLimit.RefillPerSecond,
			Clock = clock,
		}),
		_started = false,
	}, NetworkService)
end

--- Registers a request handler.
--- definition = {
---     Schema = Validator,                  -- validates the payload
---     Handler = (player, payload) -> (ok, dataOrErrorCode),
---     RateLimit = { Capacity, RefillPerSecond }?,
---     RequiresProfile = boolean?,          -- default true
--- }
function NetworkService:RegisterAction(name: string, definition)
	assert(type(name) == "string" and #name > 0 and #name <= MAX_ACTION_LENGTH, "invalid action name")
	assert(self._actions[name] == nil, "action already registered: " .. name)
	assert(type(definition) == "table", "action definition must be a table")
	assert(type(definition.Schema) == "function", "action " .. name .. " needs a Schema validator")
	assert(type(definition.Handler) == "function", "action " .. name .. " needs a Handler")

	local limit = definition.RateLimit or self._config.ActionRateLimits[name] or self._config.DefaultActionRateLimit
	self._actions[name] = {
		Schema = definition.Schema,
		Handler = definition.Handler,
		RequiresProfile = definition.RequiresProfile ~= false,
		Limiter = RateLimiter.new({
			Capacity = limit.Capacity,
			RefillPerSecond = limit.RefillPerSecond,
			Clock = self._clock,
		}),
	}
end

function NetworkService:HasAction(name: string): boolean
	return self._actions[name] ~= nil
end

local function failure(code: string)
	return { ok = false, error = code }
end

--- Processes one request and returns the response table. Public so tests
--- and custom transports can call it directly.
function NetworkService:HandleRequest(player, action: any, payload: any)
	if type(action) ~= "string" or #action == 0 or #action > MAX_ACTION_LENGTH then
		self._security:Report(player, "InvalidPayload", "action name is not a valid string")
		return failure(Errors.InvalidPayload)
	end
	local definition = self._actions[action]
	if not definition then
		self._security:Report(player, "UnknownAction", action)
		return failure(Errors.UnknownAction)
	end
	if not self._global:Consume(player) or not definition.Limiter:Consume(player) then
		self._security:Report(player, "RateLimited", action)
		return failure(Errors.RateLimited)
	end
	if definition.RequiresProfile and not self._data:GetProfile(player) then
		return failure(Errors.NotLoaded)
	end
	local valid, reason = definition.Schema(payload, "payload")
	if not valid then
		self._security:Report(player, "InvalidPayload", action .. ": " .. tostring(reason))
		return failure(Errors.InvalidPayload)
	end

	local called, ok, result = xpcall(definition.Handler, debug.traceback, player, payload)
	if not called then
		warn(string.format("[OpenFarm] error in action %s: %s", action, tostring(ok)))
		return failure(Errors.InternalError)
	end
	if ok then
		return { ok = true, data = result }
	end
	return failure(if type(result) == "string" then result else Errors.InternalError)
end

--- Connects the transport. Call once.
function NetworkService:Start(transport)
	assert(not self._started, "NetworkService already started")
	self._started = true
	self._transport = transport or self._transport
	assert(self._transport, "NetworkService needs a transport")
	self._transport:OnRequest(function(player, action, payload)
		return self:HandleRequest(player, action, payload)
	end)
end

--- Sends a push message to one player.
function NetworkService:Send(player, channel: string, ...)
	if self._transport then
		self._transport:Send(player, channel, ...)
	end
end

--- Sends a push message to every player.
function NetworkService:Broadcast(channel: string, ...)
	if self._transport then
		self._transport:Broadcast(channel, ...)
	end
end

--- Frees per-player rate limit state (call on leave).
function NetworkService:RemovePlayer(player)
	self._global:Remove(player)
	for _, definition in self._actions do
		definition.Limiter:Remove(player)
	end
end

function NetworkService:Destroy()
	if self._transport and self._transport.Destroy then
		self._transport:Destroy()
	end
end

return NetworkService
