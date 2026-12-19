--[[
	StatsSchema
	Pure rules for the saved stats record: its default shape, how any stored value is
	cleaned into a valid record, and how a session's changes are merged into it.
	No Roblox services or globals here, so every rule is unit tested (tests/StatsSchema.spec).

	Stored record (DataStore value under "User_<UserId>"):
		{ version = 1, survivals, bestStreak, roundsPlayed, bestSeconds }
	Session (kept in memory by StatsStore between saves):
		{ survivalsDelta, roundsPlayedDelta, bestStreak, bestSeconds }

	Saves add the session's deltas to whatever is stored (UpdateAsync), so two servers
	writing the same key never wipe each other's progress.
]]

local StatsSchema = {}

StatsSchema.CURRENT_VERSION = 1

export type Record = {
	version: number,
	survivals: number,
	bestStreak: number,
	roundsPlayed: number,
	bestSeconds: number,
}

export type Session = {
	survivalsDelta: number,
	roundsPlayedDelta: number,
	bestStreak: number,
	bestSeconds: number,
}

-- True for a real number that is not NaN or +/-inf and is zero or more.
local function isUsableNumber(value: any): boolean
	-- NaN is the only value not equal to itself; -inf fails the >= 0 check.
	return type(value) == "number" and value == value and value ~= math.huge and value >= 0
end

-- A whole number >= 0, or 0 for anything unusable.
local function toCount(value: any): number
	if not isUsableNumber(value) then
		return 0
	end
	return math.floor(value)
end

-- Seconds >= 0 rounded to one decimal place, or 0 for anything unusable.
local function toSeconds(value: any): number
	if not isUsableNumber(value) then
		return 0
	end
	local rounded = math.floor(value * 10 + 0.5) / 10
	-- A huge finite number can overflow to inf when multiplied by 10.
	if not isUsableNumber(rounded) then
		return 0
	end
	return rounded
end

-- A fresh record for a player with no saved data (a new table every call).
function StatsSchema.default(): Record
	return {
		version = StatsSchema.CURRENT_VERSION,
		survivals = 0,
		bestStreak = 0,
		roundsPlayed = 0,
		bestSeconds = 0,
	}
end

-- Turns ANY value (nil, a string, a corrupt or old table) into a valid record.
-- Unknown keys are dropped and the version is set to CURRENT_VERSION.
function StatsSchema.sanitize(raw: any): Record
	if type(raw) ~= "table" then
		return StatsSchema.default()
	end
	return {
		version = StatsSchema.CURRENT_VERSION,
		survivals = toCount(raw.survivals),
		bestStreak = toCount(raw.bestStreak),
		roundsPlayed = toCount(raw.roundsPlayed),
		bestSeconds = toSeconds(raw.bestSeconds),
	}
end

-- An empty session: nothing to add yet.
function StatsSchema.newSession(): Session
	return {
		survivalsDelta = 0,
		roundsPlayedDelta = 0,
		bestStreak = 0,
		bestSeconds = 0,
	}
end

-- Cleans a session the same way as a record: bad or negative values count as 0.
local function sanitizeSession(session: any): Session
	if type(session) ~= "table" then
		return StatsSchema.newSession()
	end
	return {
		survivalsDelta = toCount(session.survivalsDelta),
		roundsPlayedDelta = toCount(session.roundsPlayedDelta),
		bestStreak = toCount(session.bestStreak),
		bestSeconds = toSeconds(session.bestSeconds),
	}
end

-- Returns a NEW record: the stored record (cleaned) with the session's counts added and
-- its bests kept if higher. Never changes either input. Safe inside an UpdateAsync
-- callback because it never yields.
function StatsSchema.applySession(stored: any, session: any): Record
	-- sanitize always builds a new table, so `stored` is never modified.
	local record = StatsSchema.sanitize(stored)
	local changes = sanitizeSession(session)
	record.survivals += changes.survivalsDelta
	record.roundsPlayed += changes.roundsPlayedDelta
	record.bestStreak = math.max(record.bestStreak, changes.bestStreak)
	record.bestSeconds = math.max(record.bestSeconds, changes.bestSeconds)
	return record
end

-- True when saving this session would change nothing.
function StatsSchema.isSessionEmpty(session: any): boolean
	local changes = sanitizeSession(session)
	return changes.survivalsDelta == 0
		and changes.roundsPlayedDelta == 0
		and changes.bestStreak == 0
		and changes.bestSeconds == 0
end

return table.freeze(StatsSchema)
