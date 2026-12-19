--[[
	RateLimiter
	Token bucket per key (the server keys it by player.UserId). Each key starts with
	`capacity` tokens; every allowed request spends one, and tokens refill at
	`refillPerSecond` up to `capacity`. Pure Luau: no Roblox services, so it can be unit tested.

	local limiter = RateLimiter.new(3, 1)
	if limiter:allow(player.UserId) then ... end
	limiter:forget(player.UserId) -- when the player leaves
]]

local RateLimiter = {}
RateLimiter.__index = RateLimiter

local function isPositiveNumber(value: any): boolean
	-- NaN fails `> 0`, so it is rejected here too.
	return type(value) == "number" and value > 0
end

function RateLimiter.new(capacity: number, refillPerSecond: number, clock: (() -> number)?)
	if not isPositiveNumber(capacity) then
		error(string.format("RateLimiter.new: capacity must be a positive number, got %s", tostring(capacity)), 2)
	end
	if not isPositiveNumber(refillPerSecond) then
		error(
			string.format("RateLimiter.new: refillPerSecond must be a positive number, got %s", tostring(refillPerSecond)),
			2
		)
	end
	if clock ~= nil and type(clock) ~= "function" then
		error("RateLimiter.new: clock must be a function or nil", 2)
	end

	return setmetatable({
		_capacity = capacity,
		_refillPerSecond = refillPerSecond,
		_clock = clock or os.clock,
		_buckets = {}, -- [key] = { tokens: number, updatedAt: number }
	}, RateLimiter)
end

-- Spends one token for `key` and returns true, or returns false if the bucket is empty.
function RateLimiter:allow(key: any): boolean
	if key == nil then
		error("RateLimiter:allow: key must not be nil", 2)
	end

	local now = self._clock()
	local bucket = self._buckets[key]
	if bucket == nil then
		-- New keys start full.
		bucket = { tokens = self._capacity, updatedAt = now }
		self._buckets[key] = bucket
	else
		-- max(0, ...) so a clock that steps backwards never drains tokens.
		local elapsed = math.max(0, now - bucket.updatedAt)
		bucket.tokens = math.min(self._capacity, bucket.tokens + elapsed * self._refillPerSecond)
		bucket.updatedAt = now
	end

	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

-- Drops the bucket for `key`; the next request from it starts full again.
function RateLimiter:forget(key: any)
	if key ~= nil then
		self._buckets[key] = nil
	end
end

return RateLimiter
