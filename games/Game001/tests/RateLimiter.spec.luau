--[[
	RateLimiter.spec
	Unit tests for ServerScriptService.Server.RateLimiter (token bucket per key).
	Every case injects a fake clock, so nothing here depends on real time:
	burst up to capacity, refill over time, the capacity cap, independent keys,
	forget(), a clock that goes backwards, and constructor argument checks. Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local RateLimiter = TestKit.requireModule("ServerScriptService", "Server", "RateLimiter")

	-- A clock the test moves by hand. Times are binary fractions (0.5, 0.25) so the
	-- token arithmetic is exact.
	local function fakeClock()
		local state = { now = 0 }
		local function clock(): number
			return state.now
		end
		return clock, state
	end

	-- Calls allow(key) n times and returns how many were allowed.
	local function allowCount(limiter, key: any, n: number): number
		local allowed = 0
		for _ = 1, n do
			if limiter:allow(key) then
				allowed += 1
			end
		end
		return allowed
	end

	it("starts full: allows a burst up to capacity, then denies", function()
		local clock = fakeClock()
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(limiter:allow("a"), true, "1st")
		expect.equal(limiter:allow("a"), true, "2nd")
		expect.equal(limiter:allow("a"), true, "3rd")
		expect.equal(limiter:allow("a"), false, "4th")
		expect.equal(limiter:allow("a"), false, "5th")
	end)

	it("refills over time at refillPerSecond", function()
		local clock, fake = fakeClock()
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(allowCount(limiter, "a", 3), 3, "initial burst")

		fake.now = 0.5 -- half a token: not enough
		expect.equal(limiter:allow("a"), false, "after 0.5s")
		fake.now = 1 -- one whole token
		expect.equal(limiter:allow("a"), true, "after 1s")
		expect.equal(limiter:allow("a"), false, "after 1s, second call")
		fake.now = 3 -- two more tokens
		expect.equal(allowCount(limiter, "a", 5), 2, "after 3s")
	end)

	it("refill rate above 1 per second", function()
		local clock, fake = fakeClock()
		local limiter = RateLimiter.new(2, 4, clock)
		expect.equal(allowCount(limiter, "a", 5), 2, "initial burst")
		fake.now = 0.25 -- 0.25s * 4/s = 1 token
		expect.equal(allowCount(limiter, "a", 5), 1, "after 0.25s")
		fake.now = 0.75 -- 0.5s * 4/s = 2 tokens
		expect.equal(allowCount(limiter, "a", 5), 2, "after 0.75s")
	end)

	it("refill is capped at capacity", function()
		local clock, fake = fakeClock()
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(limiter:allow("a"), true, "use one token")
		fake.now = 100
		expect.equal(allowCount(limiter, "a", 10), 3, "after a long idle, only capacity")

		fake.now = 1000 -- a key never seen before also starts at capacity, not above it
		expect.equal(allowCount(limiter, "b", 10), 3, "new key after time passed")
	end)

	it("denied requests do not dig the bucket below zero", function()
		local clock, fake = fakeClock()
		local limiter = RateLimiter.new(2, 1, clock)
		expect.equal(allowCount(limiter, "a", 2), 2, "initial burst")
		expect.equal(allowCount(limiter, "a", 20), 0, "spam while empty")
		fake.now = 1
		expect.equal(limiter:allow("a"), true, "one token back after 1s")
	end)

	it("keys are independent", function()
		local clock = fakeClock()
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(allowCount(limiter, "a", 5), 3, "key a")
		expect.equal(allowCount(limiter, "b", 5), 3, "key b still full")
		expect.equal(limiter:allow("a"), false, "key a still empty")

		-- Object keys compare by identity, not by contents.
		local p1, p2 = {}, {}
		expect.equal(allowCount(limiter, p1, 5), 3, "table key 1")
		expect.equal(allowCount(limiter, p2, 5), 3, "table key 2")
	end)

	it("separate limiters do not share buckets", function()
		local clock = fakeClock()
		local first = RateLimiter.new(1, 1, clock)
		local second = RateLimiter.new(1, 1, clock)
		expect.equal(first:allow("a"), true, "first limiter")
		expect.equal(second:allow("a"), true, "second limiter, same key")
	end)

	it("forget resets a key to a full bucket", function()
		local clock = fakeClock()
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(allowCount(limiter, "a", 5), 3, "exhaust")
		limiter:forget("a")
		expect.equal(allowCount(limiter, "a", 5), 3, "full again after forget")
		expect.equal(allowCount(limiter, "b", 5), 3, "other key unaffected")
	end)

	it("forget on an unknown key is harmless", function()
		local clock = fakeClock()
		local limiter = RateLimiter.new(1, 1, clock)
		limiter:forget("never-seen")
		expect.equal(limiter:allow("never-seen"), true)
	end)

	it("a clock going backwards neither grants nor removes tokens", function()
		local clock, fake = fakeClock()
		fake.now = 10
		local limiter = RateLimiter.new(3, 1, clock)
		expect.equal(allowCount(limiter, "a", 2), 2, "use 2 of 3 at t=10")
		fake.now = 0 -- 10 seconds into the past: no refill, and no tokens taken away
		expect.equal(allowCount(limiter, "a", 5), 1, "at t=0 only the 1 saved token")
	end)

	it("allow returns a boolean and the default clock works", function()
		local limiter = RateLimiter.new(2, 1)
		local first = limiter:allow("a")
		expect.equal(type(first), "boolean", "return type")
		expect.equal(first, true, "first call on a full bucket")
	end)

	it("constructor rejects capacity or refill that is not a positive number", function()
		local clock = fakeClock()
		local bad = {
			{ 0, 1, "capacity 0" },
			{ -1, 1, "capacity -1" },
			{ "3", 1, "capacity string" },
			{ nil, 1, "capacity nil" },
			{ 3, 0, "refill 0" },
			{ 3, -1, "refill -1" },
			{ 3, "1", "refill string" },
			{ 3, nil, "refill nil" },
		}
		for _, args in bad do
			expect.throws(function()
				RateLimiter.new(args[1], args[2], clock)
			end, args[3])
		end
	end)

	it("constructor rejects NaN capacity or refill", function()
		local clock = fakeClock()
		local nan = 0 / 0
		expect.throws(function()
			RateLimiter.new(nan, 1, clock)
		end, "capacity NaN")
		expect.throws(function()
			RateLimiter.new(3, nan, clock)
		end, "refill NaN")
	end)
end
