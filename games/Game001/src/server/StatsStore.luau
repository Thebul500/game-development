--[[
	StatsStore
	Loads and saves each player's lifetime stats with DataStoreService.

	- Load once on join (GetAsync, retried with exponential backoff and jitter).
	- During play, changes collect in a per-player "session" (deltas and bests).
	- Saves use UpdateAsync and ADD the session to whatever is stored, so a save never
	  blindly overwrites newer data from another server. Before a save the session is
	  swapped for a fresh one; if the save fails the unsaved changes are merged back.
	- Autosave every Config.Stats.AUTOSAVE_SECONDS (with up to 30 s jitter), save on
	  PlayerRemoving, and save everyone in parallel in game:BindToClose.
	- If DataStores can't be used (unpublished place, Studio API access off, or a load
	  that fails every retry) the store warns once and keeps stats in memory for this
	  server only. Config.Stats.ENABLED = false gives memory only with no warning.

	No public function here ever errors because of a DataStore failure.
	StatsStore requires nothing from other server services; PlayerStatusService reads
	values with getLifetime() and is told about finished loads through the onLoaded
	callback passed to init(), so there is no circular require.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local StatsSchema = require(script.Parent.StatsSchema)

local StatsConfig = Config.Stats

-- Backoff between retries: BASE * 2^(attempt - 1) seconds plus up to JITTER seconds.
local RETRY_BASE_SECONDS = 1
local RETRY_JITTER_SECONDS = 0.5
-- Autosave timing jitter (seconds either way), so servers and players don't save in lockstep.
local AUTOSAVE_JITTER_SECONDS = 30
local MIN_AUTOSAVE_SECONDS = 30
-- How often a waiting save or the shutdown wait checks again.
local POLL_SECONDS = 0.1

local StatsStore = {}

-- "datastore" while saving works; "memory" once it's off for this server.
local mode = "memory"
local store: GlobalDataStore? = nil
local warnedUnavailable = false
local shuttingDown = false
local initialized = false
local onLoadedCallback: ((Player) -> ())? = nil
local rng = Random.new()

--[[
	[Player] = {
		player: Player,
		key: string,
		loaded: Record,        -- last known stored value (default until the load finishes)
		session: Session,      -- changes not yet handed to a save
		inFlight: Session?,    -- changes inside a save that hasn't finished yet
		loadDone: boolean,
		storedValueKnown: boolean, -- a successful save already gave us the stored value
		saving: boolean,
	}
]]
local records = {}

local function keyFor(player: Player): string
	return StatsConfig.KEY_PREFIX .. tostring(player.UserId)
end

-- Errors that retrying won't fix: the place isn't published, or Studio API access is off.
local function isAccessError(err: any): boolean
	local message = string.lower(tostring(err))
	return string.find(message, "http 403", 1, true) ~= nil
		or string.find(message, "403 (forbidden)", 1, true) ~= nil
		or string.find(message, "studioaccesstoapisnotallowed", 1, true) ~= nil
		or string.find(message, "publish", 1, true) ~= nil
		or string.find(message, "api access", 1, true) ~= nil
		or string.find(message, "access to api", 1, true) ~= nil
end

-- Turns saving off for the rest of this server's life. Warns once.
local function switchToMemory(reason: any)
	mode = "memory"
	store = nil
	-- Several loads can fail at once; only the first one warns.
	if not warnedUnavailable then
		warnedUnavailable = true
		warn(string.format(
			"[Game001] Stats: saving unavailable (%s); stats are kept for this session only",
			tostring(reason)
		))
	end
end

--[[
	Calls fn inside pcall, retrying up to Config.Stats.MAX_RETRIES more times with backoff.
	`keepGoing()` is checked before each retry (for example: player still here, saving
	still on). Returns ok, result, and a reason when it gave up: "access", "failed" or "stopped".
]]
local function callWithRetry(fn: () -> any, keepGoing: () -> boolean): (boolean, any, string?)
	local attempts = 1 + math.max(0, StatsConfig.MAX_RETRIES)
	local lastError = nil
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result, nil
		end
		lastError = result
		if isAccessError(result) then
			return false, result, "access"
		end
		if attempt < attempts then
			task.wait(RETRY_BASE_SECONDS * 2 ^ (attempt - 1) + rng:NextNumber(0, RETRY_JITTER_SECONDS))
			if not keepGoing() then
				return false, lastError, "stopped"
			end
		end
	end
	return false, lastError, "failed"
end

-- Tells PlayerStatusService (through the init callback) that this player's values changed.
local function notifyLoaded(record)
	local callback = onLoadedCallback
	if callback == nil or records[record.player] ~= record or record.player.Parent == nil then
		return
	end
	local ok, err = pcall(callback, record.player)
	if not ok then
		warn("[Game001] Stats: onLoaded callback failed: " .. tostring(err))
	end
end

-- Marks a load finished. `value` is the raw stored value (nil for a new player or memory only).
local function finishLoad(record, value: any)
	if record.loadDone then
		return
	end
	-- A save that finished while the load was still running already gave us a newer value.
	if not record.storedValueKnown then
		record.loaded = StatsSchema.sanitize(value)
	end
	record.loadDone = true
	notifyLoaded(record)
end

local function loadPlayer(record)
	if mode ~= "datastore" then
		finishLoad(record, nil)
		return
	end
	local dataStore = store :: GlobalDataStore
	local function keepGoing(): boolean
		return mode == "datastore" and records[record.player] == record
	end
	local ok, result, reason = callWithRetry(function()
		return dataStore:GetAsync(record.key)
	end, keepGoing)

	if ok then
		finishLoad(record, result)
		return
	end
	if reason == "stopped" and records[record.player] ~= record then
		return -- the player left during the load; their leave-save already ran or is running
	end
	if reason == "access" then
		-- The place can't use DataStores at all (unpublished, or Studio API access off).
		switchToMemory(result)
	elseif reason == "failed" then
		-- One player's load failed (for example a short outage). Saving stays on: saves
		-- only add this session's changes, and the next save's result fills in the stored value.
		warn("[Game001] Stats: could not load " .. record.key .. "; showing this session's stats until the next save")
	end
	finishLoad(record, nil)
end

-- Adds `from` (an unsaved session) back into `into`.
local function mergeSession(into, from)
	into.survivalsDelta += from.survivalsDelta
	into.roundsPlayedDelta += from.roundsPlayedDelta
	into.bestStreak = math.max(into.bestStreak, from.bestStreak)
	into.bestSeconds = math.max(into.bestSeconds, from.bestSeconds)
end

-- Saves one player's unsaved changes. Yields. Only one save per player runs at a time.
local function savePlayer(record)
	-- Wait for an earlier save of this player (for example an autosave when they leave).
	while record.saving do
		task.wait(POLL_SECONDS)
	end
	if mode ~= "datastore" or StatsSchema.isSessionEmpty(record.session) then
		return
	end

	local dataStore = store :: GlobalDataStore
	record.saving = true
	-- Swap first: rounds that finish during the save go into the fresh session.
	local pending = record.session
	record.session = StatsSchema.newSession()
	record.inFlight = pending

	local ok, result, reason = callWithRetry(function()
		-- The transform must not yield; applySession is pure and builds a new table.
		return dataStore:UpdateAsync(record.key, function(old)
			return StatsSchema.applySession(old, pending)
		end)
	end, function()
		return mode == "datastore"
	end)

	record.inFlight = nil
	if ok then
		record.loaded = StatsSchema.sanitize(result)
		record.storedValueKnown = true
	else
		mergeSession(record.session, pending)
		if reason == "access" then
			switchToMemory(result)
		elseif reason == "failed" then
			warn(string.format("[Game001] Stats: save failed for %s: %s", record.player.Name, tostring(result)))
		end
	end
	record.saving = false
end

-- Runs savePlayer without ever letting an error escape.
local function safeSave(record)
	local ok, err = pcall(savePlayer, record)
	if not ok then
		record.saving = false
		warn("[Game001] Stats: save error: " .. tostring(err))
	end
end

local function onPlayerAdded(player: Player)
	if records[player] ~= nil then
		return
	end
	local record = {
		player = player,
		key = keyFor(player),
		loaded = StatsSchema.default(),
		session = StatsSchema.newSession(),
		inFlight = nil,
		loadDone = false,
		storedValueKnown = false,
		saving = false,
	}
	records[player] = record
	task.spawn(function()
		local ok, err = pcall(loadPlayer, record)
		if not ok then
			warn("[Game001] Stats: load error: " .. tostring(err))
			pcall(finishLoad, record, nil)
		end
	end)
end

local function onPlayerRemoving(player: Player)
	local record = records[player]
	if record == nil then
		return
	end
	task.spawn(function()
		safeSave(record)
		-- Keep the record until the save ends, so BindToClose can still wait on it.
		if records[player] == record then
			records[player] = nil
		end
	end)
end

local function autosaveLoop()
	while not shuttingDown do
		local delaySeconds = StatsConfig.AUTOSAVE_SECONDS + rng:NextNumber(-AUTOSAVE_JITTER_SECONDS, AUTOSAVE_JITTER_SECONDS)
		task.wait(math.max(MIN_AUTOSAVE_SECONDS, delaySeconds))
		if mode ~= "datastore" or shuttingDown then
			return -- saving is off for good, or BindToClose is saving everyone now
		end
		for player, record in records do
			-- Leaving players are saved by onPlayerRemoving; unloaded ones wait for their load.
			if record.loadDone and player.Parent ~= nil then
				task.spawn(safeSave, record)
			end
		end
	end
end

local function onClose()
	shuttingDown = true
	if mode ~= "datastore" then
		return
	end
	local running = 0
	for _, record in records do
		running += 1
		task.spawn(function()
			safeSave(record)
			running -= 1
		end)
	end
	-- Roblox allows 30 s here; stop waiting a little earlier.
	local deadline = os.clock() + StatsConfig.SHUTDOWN_WAIT_SECONDS
	while running > 0 and os.clock() < deadline do
		task.wait(POLL_SECONDS)
	end
end

--[[
	Starts loading and saving. `onLoaded(player)` is called (inside pcall) when a player's
	saved stats finish loading, or when the store falls back to memory for them.
]]
function StatsStore.init(onLoaded: ((Player) -> ())?)
	if initialized then
		return
	end
	initialized = true
	onLoadedCallback = onLoaded

	if StatsConfig.ENABLED then
		local ok, result = pcall(function()
			local suffix = if RunService:IsStudio() then StatsConfig.STUDIO_STORE_SUFFIX else ""
			return DataStoreService:GetDataStore(StatsConfig.STORE_NAME .. suffix)
		end)
		if ok and result ~= nil then
			store = result
			mode = "datastore"
		else
			switchToMemory(if ok then "no data store" else result)
		end
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	task.spawn(autosaveLoop)
	game:BindToClose(onClose)
end

-- The player's lifetime stats: stored value plus everything not saved yet. Never errors;
-- unknown players get a default record. Returns a new table each call.
function StatsStore.getLifetime(player: Player): StatsSchema.Record
	local record = records[player]
	if record == nil then
		return StatsSchema.default()
	end
	local base = record.loaded
	if record.inFlight ~= nil then
		base = StatsSchema.applySession(base, record.inFlight)
	end
	return StatsSchema.applySession(base, record.session)
end

local function isUsableNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value >= 0
end

-- Records one finished round for a player: it counts as played, and as a survival if
-- `survived`. `streakNow` is their streak after the round; `secondsSurvived` how long they lasted.
function StatsStore.recordRound(player: Player, survived: boolean, streakNow: number, secondsSurvived: number)
	local record = records[player]
	if record == nil then
		return
	end
	local session = record.session
	session.roundsPlayedDelta += 1
	if survived == true then
		session.survivalsDelta += 1
	end
	if isUsableNumber(streakNow) then
		session.bestStreak = math.max(session.bestStreak, math.floor(streakNow))
	end
	if isUsableNumber(secondsSurvived) then
		session.bestSeconds = math.max(session.bestSeconds, math.floor(secondsSurvived * 10 + 0.5) / 10)
	end
end

-- True while stats are being saved to DataStores (false when memory only).
function StatsStore.isPersistent(): boolean
	return mode == "datastore"
end

return StatsStore
