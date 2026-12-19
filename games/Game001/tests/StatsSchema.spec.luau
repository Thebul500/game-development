--[[
	StatsSchema.spec
	Unit tests for ServerScriptService.Server.StatsSchema, the pure rules for saved
	player stats: default() shape, sanitize() turning any stored value into a valid
	record (nil, wrong types, negatives, NaN, infinities, fractions, unknown keys,
	bestSeconds rounded to 0.1), newSession(), applySession() (adds deltas, keeps
	maxima, ignores bad session values, never mutates its inputs) and isSessionEmpty().
	Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local StatsSchema = TestKit.requireModule("ServerScriptService", "Server", "StatsSchema")

	local NAN = 0 / 0
	local INF = math.huge
	local RECORD_KEYS = { "version", "survivals", "bestStreak", "roundsPlayed", "bestSeconds" }

	local function countKeys(t: any): number
		local count = 0
		for _ in t do
			count += 1
		end
		return count
	end

	-- Checks that record is a valid record with exactly these values (version 1).
	local function expectRecord(record: any, survivals: number, bestStreak: number, roundsPlayed: number, bestSeconds: number, label: string)
		expect.equal(type(record), "table", label .. " is a table")
		expect.equal(record.version, 1, label .. " version")
		expect.equal(record.survivals, survivals, label .. " survivals")
		expect.equal(record.bestStreak, bestStreak, label .. " bestStreak")
		expect.equal(record.roundsPlayed, roundsPlayed, label .. " roundsPlayed")
		expect.near(record.bestSeconds, bestSeconds, 1e-9, label .. " bestSeconds")
		expect.equal(countKeys(record), #RECORD_KEYS, label .. " key count")
	end

	local function copy(t: any): any
		local result = {}
		for key, value in t do
			result[key] = value
		end
		return result
	end

	-- Checks that t still holds exactly the values in original.
	local function expectUnchanged(t: any, original: any, label: string)
		for key, value in original do
			expect.equal(t[key], value, label .. "." .. tostring(key))
		end
		expect.equal(countKeys(t), countKeys(original), label .. " key count")
	end

	local function session(survivalsDelta: number, roundsPlayedDelta: number, bestStreak: number, bestSeconds: number)
		return {
			survivalsDelta = survivalsDelta,
			roundsPlayedDelta = roundsPlayedDelta,
			bestStreak = bestStreak,
			bestSeconds = bestSeconds,
		}
	end

	local function stored(survivals: number, bestStreak: number, roundsPlayed: number, bestSeconds: number)
		return {
			version = 1,
			survivals = survivals,
			bestStreak = bestStreak,
			roundsPlayed = roundsPlayed,
			bestSeconds = bestSeconds,
		}
	end

	-- default()

	it("CURRENT_VERSION is 1", function()
		expect.equal(StatsSchema.CURRENT_VERSION, 1)
	end)

	it("default is a zeroed version-1 record", function()
		expectRecord(StatsSchema.default(), 0, 0, 0, 0, "default")
	end)

	it("default returns a new table each call", function()
		local a = StatsSchema.default()
		local b = StatsSchema.default()
		expect.notEqual(a, b, "same table returned twice")
		a.survivals = 99
		expect.equal(b.survivals, 0, "changing one default changed another")
		expect.equal(StatsSchema.default().survivals, 0, "changing one default changed later ones")
	end)

	-- sanitize()

	it("sanitize turns non-tables into the default record", function()
		expectRecord(StatsSchema.sanitize(nil), 0, 0, 0, 0, "nil")
		expectRecord(StatsSchema.sanitize("corrupt"), 0, 0, 0, 0, "string")
		expectRecord(StatsSchema.sanitize(12), 0, 0, 0, 0, "number")
		expectRecord(StatsSchema.sanitize(true), 0, 0, 0, 0, "boolean")
	end)

	it("sanitize keeps a valid record", function()
		expectRecord(StatsSchema.sanitize(stored(12, 5, 40, 51.5)), 12, 5, 40, 51.5, "valid")
		expectRecord(StatsSchema.sanitize(stored(0, 0, 0, 0)), 0, 0, 0, 0, "zeros")
		expectRecord(StatsSchema.sanitize(stored(1000000, 300, 2000000, 60)), 1000000, 300, 2000000, 60, "large")
	end)

	it("sanitize zeroes negative values", function()
		expectRecord(StatsSchema.sanitize(stored(-1, -5, -0.5, -42.4)), 0, 0, 0, 0, "negative")
	end)

	it("sanitize zeroes NaN and infinities", function()
		expectRecord(StatsSchema.sanitize(stored(NAN, NAN, NAN, NAN)), 0, 0, 0, 0, "NaN")
		expectRecord(StatsSchema.sanitize(stored(INF, INF, INF, INF)), 0, 0, 0, 0, "inf")
		expectRecord(StatsSchema.sanitize(stored(-INF, -INF, -INF, -INF)), 0, 0, 0, 0, "-inf")
	end)

	it("sanitize zeroes wrong-typed and missing fields", function()
		local wrong = {
			version = 1,
			survivals = "12",
			bestStreak = true,
			roundsPlayed = {},
			bestSeconds = "51.5",
		}
		expectRecord(StatsSchema.sanitize(wrong), 0, 0, 0, 0, "wrong types")
		expectRecord(StatsSchema.sanitize({}), 0, 0, 0, 0, "empty table")
		expectRecord(StatsSchema.sanitize({ survivals = 3 }), 3, 0, 0, 0, "only survivals")
	end)

	it("sanitize floors fractional counts", function()
		expectRecord(StatsSchema.sanitize(stored(3.7, 2.2, 9.99, 0)), 3, 2, 9, 0, "fractions")
		expectRecord(StatsSchema.sanitize(stored(0.5, 0.999, 1.0, 0)), 0, 0, 1, 0, "below one")
	end)

	it("sanitize rounds bestSeconds to one decimal, half up", function()
		-- math.floor(x * 10 + 0.5) / 10
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 42.36)).bestSeconds, 42.4, 1e-9, "42.36")
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 42.34)).bestSeconds, 42.3, 1e-9, "42.34")
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 42.25)).bestSeconds, 42.3, 1e-9, "42.25 (half up)")
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 42.04)).bestSeconds, 42, 1e-9, "42.04")
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 51)).bestSeconds, 51, 1e-9, "51")
		expect.near(StatsSchema.sanitize(stored(0, 0, 0, 0.04)).bestSeconds, 0, 1e-9, "0.04")
	end)

	it("sanitize drops unknown keys and forces the version", function()
		local raw = stored(4, 2, 9, 30)
		raw.hacked = true
		raw.coins = 1000000
		raw[1] = "array part"
		raw.version = 99
		local record = StatsSchema.sanitize(raw)
		expectRecord(record, 4, 2, 9, 30, "unknown keys")
		expect.equal(record.hacked, nil, "hacked")
		expect.equal(record.coins, nil, "coins")
		expect.equal(record[1], nil, "array part")

		for _, version in { 0, -1, 2, "1", NAN } do
			local other = stored(1, 1, 1, 1)
			other.version = version
			expect.equal(StatsSchema.sanitize(other).version, 1, "version " .. tostring(version))
		end
		local missing = stored(1, 1, 1, 1)
		missing.version = nil
		expect.equal(StatsSchema.sanitize(missing).version, 1, "version missing")
	end)

	it("sanitize returns a new table and leaves its input alone", function()
		local raw = stored(-3, 2.5, NAN, 42.36)
		raw.extra = "x"
		local original = copy(raw)
		local record = StatsSchema.sanitize(raw)
		expect.notEqual(record, raw, "returned the input table")
		-- NaN never equals itself, so check that field separately.
		expect.truthy(raw.roundsPlayed ~= raw.roundsPlayed, "roundsPlayed still NaN")
		original.roundsPlayed = nil
		for key, value in original do
			expect.equal(raw[key], value, "raw." .. key)
		end

		local valid = stored(1, 2, 3, 4.5)
		expect.notEqual(StatsSchema.sanitize(valid), valid, "returned a valid input table")
	end)

	-- newSession() and isSessionEmpty()

	it("newSession is an empty session and a new table each call", function()
		local a = StatsSchema.newSession()
		expect.equal(a.survivalsDelta, 0, "survivalsDelta")
		expect.equal(a.roundsPlayedDelta, 0, "roundsPlayedDelta")
		expect.equal(a.bestStreak, 0, "bestStreak")
		expect.equal(a.bestSeconds, 0, "bestSeconds")
		expect.equal(countKeys(a), 4, "key count")
		local b = StatsSchema.newSession()
		expect.notEqual(a, b, "same table returned twice")
		a.survivalsDelta = 5
		expect.equal(b.survivalsDelta, 0, "changing one session changed another")
	end)

	it("isSessionEmpty is true only when nothing changed", function()
		expect.equal(StatsSchema.isSessionEmpty(StatsSchema.newSession()), true, "newSession")
		expect.equal(StatsSchema.isSessionEmpty(session(0, 0, 0, 0)), true, "all zero")
		expect.equal(StatsSchema.isSessionEmpty(session(1, 0, 0, 0)), false, "survivalsDelta")
		expect.equal(StatsSchema.isSessionEmpty(session(0, 1, 0, 0)), false, "roundsPlayedDelta")
		expect.equal(StatsSchema.isSessionEmpty(session(0, 0, 1, 0)), false, "bestStreak")
		expect.equal(StatsSchema.isSessionEmpty(session(0, 0, 0, 0.5)), false, "bestSeconds")
		expect.equal(StatsSchema.isSessionEmpty(session(2, 3, 2, 12.5)), false, "everything")
	end)

	-- applySession()

	it("applySession adds deltas and raises maxima", function()
		local result = StatsSchema.applySession(stored(10, 4, 20, 30.5), session(2, 3, 6, 41.5))
		expectRecord(result, 12, 6, 23, 41.5, "higher session maxima")
	end)

	it("applySession keeps stored maxima that are higher", function()
		local result = StatsSchema.applySession(stored(10, 4, 20, 30.5), session(1, 1, 2, 12.5))
		expectRecord(result, 11, 4, 21, 30.5, "lower session maxima")
	end)

	it("applySession with an empty session returns the same values", function()
		local result = StatsSchema.applySession(stored(7, 3, 15, 22.5), StatsSchema.newSession())
		expectRecord(result, 7, 3, 15, 22.5, "empty session")
	end)

	it("applySession treats negative, NaN and infinite session values as 0", function()
		local base = stored(10, 4, 20, 30.5)
		expectRecord(StatsSchema.applySession(base, session(-5, -2, -1, -10)), 10, 4, 20, 30.5, "negative")
		expectRecord(StatsSchema.applySession(base, session(NAN, NAN, NAN, NAN)), 10, 4, 20, 30.5, "NaN")
		expectRecord(StatsSchema.applySession(base, session(INF, INF, INF, INF)), 10, 4, 20, 30.5, "inf")
		-- One bad field does not spoil the others.
		expectRecord(StatsSchema.applySession(base, session(NAN, 2, -1, 35)), 10, 4, 22, 35, "mixed")
	end)

	it("applySession sanitizes a garbage stored value", function()
		local s = session(2, 3, 5, 18.5)
		expectRecord(StatsSchema.applySession(nil, s), 2, 5, 3, 18.5, "nil stored")
		expectRecord(StatsSchema.applySession("corrupt", s), 2, 5, 3, 18.5, "string stored")
		local garbage = { survivals = -1, bestStreak = "x", roundsPlayed = NAN, bestSeconds = INF, junk = 1, version = 7 }
		local result = StatsSchema.applySession(garbage, s)
		expectRecord(result, 2, 5, 3, 18.5, "garbage stored")
		expect.equal(result.junk, nil, "unknown key dropped")
	end)

	it("applySession results chain across sessions", function()
		local record = StatsSchema.default()
		record = StatsSchema.applySession(record, session(1, 2, 1, 20))
		record = StatsSchema.applySession(record, session(3, 4, 3, 15.5))
		record = StatsSchema.applySession(record, session(0, 1, 0, 0))
		expectRecord(record, 4, 3, 7, 20, "three sessions")
	end)

	it("applySession returns a new record and does not mutate its inputs", function()
		local base = stored(10, 4, 20, 30.5)
		local s = session(2, 3, 6, 41.5)
		local baseBefore = copy(base)
		local sessionBefore = copy(s)
		local result = StatsSchema.applySession(base, s)
		expect.notEqual(result, base, "returned the stored table")
		expect.notEqual(result, s, "returned the session table")
		expectUnchanged(base, baseBefore, "stored")
		expectUnchanged(s, sessionBefore, "session")

		-- Changing the result later must not reach the inputs either.
		result.survivals = 999
		expect.equal(base.survivals, 10, "stored.survivals after editing result")
	end)
end
