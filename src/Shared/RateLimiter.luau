--[[
	RateLimiter

	Token-bucket rate limiting keyed by any value (usually a player or a
	"userId:action" string). Each key owns a bucket that holds up to
	`Capacity` tokens and refills continuously at `RefillPerSecond`.

		local limiter = RateLimiter.new({ Capacity = 10, RefillPerSecond = 5 })
		if not limiter:Consume(player) then
			return -- too many requests
		end
]]

local RateLimiter = {}
RateLimiter.__index = RateLimiter

export type RateLimiterOptions = {
	Capacity: number,
	RefillPerSecond: number,
	Clock: (() -> number)?,
}

function RateLimiter.new(options: RateLimiterOptions)
	assert(type(options) == "table", "RateLimiter.new expects an options table")
	assert(type(options.Capacity) == "number" and options.Capacity > 0, "Capacity must be a positive number")
	assert(
		type(options.RefillPerSecond) == "number" and options.RefillPerSecond >= 0,
		"RefillPerSecond must be a non-negative number"
	)
	return setmetatable({
		_capacity = options.Capacity,
		_refill = options.RefillPerSecond,
		_clock = options.Clock or os.clock,
		_buckets = {},
	}, RateLimiter)
end

function RateLimiter:_bucket(key: any)
	local now = self._clock()
	local bucket = self._buckets[key]
	if not bucket then
		bucket = { Tokens = self._capacity, Updated = now }
		self._buckets[key] = bucket
		return bucket
	end
	local elapsed = now - bucket.Updated
	if elapsed > 0 then
		bucket.Tokens = math.min(self._capacity, bucket.Tokens + elapsed * self._refill)
	end
	bucket.Updated = now
	return bucket
end

--- Removes `cost` tokens (default 1) if available. Returns true when the
--- request is allowed.
function RateLimiter:Consume(key: any, cost: number?): boolean
	local amount = cost or 1
	local bucket = self:_bucket(key)
	if bucket.Tokens + 1e-9 < amount then
		return false
	end
	bucket.Tokens -= amount
	return true
end

--- Current number of tokens for a key (after refilling).
function RateLimiter:Peek(key: any): number
	return self:_bucket(key).Tokens
end

--- Refills a key's bucket completely.
function RateLimiter:Reset(key: any)
	self._buckets[key] = nil
end

--- Forgets a key (call when a player leaves to free memory).
function RateLimiter:Remove(key: any)
	self._buckets[key] = nil
end

--- Forgets every key whose string form starts with `prefix`.
function RateLimiter:RemovePrefix(prefix: string)
	for key in self._buckets do
		if string.sub(tostring(key), 1, #prefix) == prefix then
			self._buckets[key] = nil
		end
	end
end

return RateLimiter
