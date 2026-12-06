--[[
	SecurityService

	Tracks protocol violations per player (malformed payloads, unknown
	actions, request floods) with a decaying score. When the score crosses
	Security.KickThreshold the player is kicked (configurable).

	Ordinary gameplay failures such as "NotReady" or "InsufficientFunds"
	are not violations; a legitimate client can produce those. Only input
	a well-behaved client never sends is reported.

		server.Events:On("Security.Violation", function(player, kind, detail, score)
			-- forward to your own moderation log
		end)
]]

local Shared = require(script.Parent.SharedModules)
local Signal = require(Shared.Signal)

local SecurityService = {}
SecurityService.__index = SecurityService

function SecurityService.new(options)
	assert(options.Config, "SecurityService needs Config")
	return setmetatable({
		_config = options.Config,
		_bus = options.Bus,
		_clock = options.Clock or os.clock,
		_kick = options.Kick,
		_entries = {},
		Violation = Signal.new(), -- (player, kind, detail, score)
	}, SecurityService)
end

--- Records a violation and returns the player's new score.
function SecurityService:Report(player, kind: string, detail: any?): number
	local config = self._config
	local weight = config.Weights[kind] or config.DefaultWeight
	local now = self._clock()
	local entry = self._entries[player]
	if not entry then
		entry = { Score = 0, Updated = now, Count = 0, Kicked = false }
		self._entries[player] = entry
	end
	entry.Score = math.max(0, entry.Score - (now - entry.Updated) * config.DecayPerSecond) + weight
	entry.Updated = now
	entry.Count += 1

	if config.LogViolations and (entry.Count <= 10 or entry.Count % 50 == 0) then
		warn(
			string.format(
				"[OpenFarm] security: %s (%s) %s: %s [score %.1f, #%d]",
				tostring(player.Name),
				tostring(player.UserId),
				kind,
				tostring(detail),
				entry.Score,
				entry.Count
			)
		)
	end

	self.Violation:Fire(player, kind, detail, entry.Score)
	if self._bus then
		self._bus:Emit("Security.Violation", player, kind, detail, entry.Score)
	end

	if config.KickEnabled and not entry.Kicked and entry.Score >= config.KickThreshold then
		entry.Kicked = true
		if self._bus then
			self._bus:Emit("Security.PlayerKicked", player, kind)
		end
		if self._kick then
			self._kick(player, config.KickMessage)
		end
	end
	return entry.Score
end

--- Current (decayed) score of a player.
function SecurityService:GetScore(player): number
	local entry = self._entries[player]
	if not entry then
		return 0
	end
	return math.max(0, entry.Score - (self._clock() - entry.Updated) * self._config.DecayPerSecond)
end

--- Total number of violations recorded for a player this session.
function SecurityService:GetViolationCount(player): number
	local entry = self._entries[player]
	return entry and entry.Count or 0
end

--- Forgets a player (call on leave).
function SecurityService:Remove(player)
	self._entries[player] = nil
end

return SecurityService
