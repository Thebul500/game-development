--[[
	Config
	Tunable settings for Game001, shared by server and client.
	Nothing secret belongs here: everything in ReplicatedStorage is visible to clients.
	The whole table is deep-frozen, so a typo that tries to write to it errors loudly.
]]

local function deepFreeze<T>(t: T): T
	for _, value in t :: any do
		if type(value) == "table" and not table.isfrozen(value) then
			deepFreeze(value)
		end
	end
	return table.freeze(t :: any)
end

local Config = {
	-- Players needed before a round can start. 1 lets you playtest solo in Studio.
	MIN_PLAYERS = 1,

	-- Phase lengths in seconds. Research note: 15 to 30s intermissions are common;
	-- 20s gives a mid-round joiner a short wait. Shorten while playtesting if you like.
	INTERMISSION_SECONDS = 20,
	ROUND_SECONDS = 60,
	RESULTS_SECONDS = 6,

	-- How often the server round loop runs (seconds).
	TICK_SECONDS = 0.25,

	Arena = {
		NAME = "Game001_Arena",
		CENTER = Vector3.new(0, 60, 250),
		SIZE = Vector3.new(90, 4, 90),
		-- A participant whose root part drops this far below the floor centre is eliminated.
		FALL_MARGIN = 15,
		-- Spawns and meteor targets stay this many studs inside the floor edge.
		EDGE_PADDING = 8,
	},

	-- Where eliminated players watch the rest of the round (keeps them engaged).
	SpectatorDeck = {
		NAME = "Game001_SpectatorDeck",
		-- Placed beside the arena, slightly higher, facing it.
		OFFSET_FROM_ARENA = Vector3.new(85, 12, 0), -- ~28 stud gap: too far to jump back in
		SIZE = Vector3.new(24, 2, 40),
	},

	Hazards = {
		FOLDER_NAME = "Game001_Hazards",
		FIRST_WAVE_DELAY = 3,
		WAVE_INTERVAL_START = 4,
		WAVE_INTERVAL_MIN = 1.5,
		METEORS_PER_WAVE_START = 2,
		METEORS_PER_WAVE_MAX = 8,
		-- Telegraph: the ground marker shows this long before the meteor starts falling.
		WARNING_SECONDS = 1.25,
		FALL_SECONDS = 0.9,
		DROP_HEIGHT = 80,
		IMPACT_RADIUS = 6,
		METEOR_SIZE = 5,
	},

	Remotes = {
		FOLDER_NAME = "Game001Remotes",
		STATE_CHANGED = "StateChanged", -- server -> client: full snapshot
		REQUEST_SNAPSHOT = "RequestSnapshot", -- client -> server: no args
		SET_AFK = "SetAfk", -- client -> server: (isAfk: boolean)
	},

	-- Token bucket per player per remote: `capacity` requests at once, refilling
	-- `refillPerSecond` tokens each second.
	RateLimits = {
		RequestSnapshot = { capacity = 3, refillPerSecond = 1 },
		SetAfk = { capacity = 3, refillPerSecond = 1 },
	},

	-- Persistent stats (DataStoreService). Lifetime Survivals, best streak, rounds played and
	-- best seconds survived are saved per player under the key "User_<UserId>" (the format
	-- Roblox's Right to Erasure templates expect). If DataStores are unavailable (for example
	-- an unpublished place, or Studio API access off) the game keeps stats in memory only.
	Stats = {
		ENABLED = true,
		STORE_NAME = "Game001_PlayerStats_v1",
		-- Studio playtests use a separate store so test data never mixes with live players.
		STUDIO_STORE_SUFFIX = "_Studio",
		KEY_PREFIX = "User_",
		AUTOSAVE_SECONDS = 180,
		MAX_RETRIES = 3,
		-- Shutdown saves must finish inside Roblox's 30 s BindToClose window.
		SHUTDOWN_WAIT_SECONDS = 25,
	},

	-- All-time Survivals leaderboard: an OrderedDataStore plus a board in the lobby. Uses the
	-- same key format and Studio suffix as Stats. Without DataStores it ranks this server only.
	Leaderboard = {
		ENABLED = true,
		STORE_NAME = "Game001_Survivals_v1",
		MAX_ENTRIES = 10,
		REFRESH_SECONDS = 60,
		BOARD_NAME = "Game001_Leaderboard",
		-- Board centre relative to the lobby SpawnLocation; it faces the spawn.
		BOARD_OFFSET = Vector3.new(0, 8, -24),
		BOARD_SIZE = Vector3.new(16, 14, 1),
	},

	-- Server-side analytics (AnalyticsService). Calls are wrapped so failures never break play.
	ANALYTICS_ENABLED = true,

	-- Runs ServerStorage.Tests.RunAll when a Studio playtest starts. Never runs in live servers.
	RUN_TESTS_IN_STUDIO = true,

	-- Extra logging with the [Game001] prefix.
	DEBUG = false,
}

return deepFreeze(Config)
