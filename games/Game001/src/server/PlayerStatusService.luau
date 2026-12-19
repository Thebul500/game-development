--[[
	PlayerStatusService
	Server record of every player's round status, AFK flag and stats. Stats live in a
	"leaderstats" folder so they show in the player list:
		Survivals - lifetime survivals (saved, from StatsStore)
		Streak    - current survival streak (this session only)
		Best      - lifetime best streak (saved, from StatsStore)
	Lifetime values are read from StatsStore.getLifetime(); StatsStore never requires this
	module (Main passes refreshLifetime as StatsStore's onLoaded callback instead).
	Any change marks the service dirty; RoundService calls consumeDirty() each tick and
	broadcasts a snapshot when something changed.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))

local Character = require(script.Parent.Character)
local StatsStore = require(script.Parent.StatsStore)

local Status = Protocol.Status

local PlayerStatusService = {}

local statuses = {} -- [Player] = Status; a player is "tracked" while they have an entry here
local afk = {} -- [Player] = boolean
local stats = {} -- [Player] = { survivals: IntValue, streak: IntValue, best: IntValue }
local lifetime = {} -- [Player] = StatsSchema record from StatsStore.getLifetime (cached for snapshots)
local lastSeconds = {} -- [Player] = seconds survived in their most recent round (absent before one)
local dirty = false
local initialized = false

local function markDirty()
	dirty = true
end

local function isValidStatus(status: any): boolean
	return type(status) == "string" and Status[status] == status
end

local function newIntValue(name: string, parent: Instance): IntValue
	local value = Instance.new("IntValue")
	value.Name = name
	value.Value = 0
	value.Parent = parent
	return value
end

local function addPlayer(player: Player)
	if statuses[player] ~= nil then
		return
	end
	statuses[player] = Status.Waiting
	afk[player] = false

	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats" -- exact name the player list looks for
	local survivals = newIntValue("Survivals", leaderstats)
	local streak = newIntValue("Streak", leaderstats)
	local best = newIntValue("Best", leaderstats)
	leaderstats.Parent = player
	stats[player] = { survivals = survivals, streak = streak, best = best }

	-- Whatever StatsStore knows now (zeros until their saved stats load; the load calls refreshLifetime).
	PlayerStatusService.refreshLifetime(player)
	markDirty()
end

local function removePlayer(player: Player)
	if statuses[player] == nil then
		return
	end
	statuses[player] = nil
	afk[player] = nil
	stats[player] = nil
	lifetime[player] = nil
	lastSeconds[player] = nil
	markDirty()
end

function PlayerStatusService.init()
	if initialized then
		return
	end
	initialized = true
	Players.PlayerAdded:Connect(addPlayer)
	Players.PlayerRemoving:Connect(removePlayer)
	-- Players who joined before this script ran (common in Studio) get no PlayerAdded.
	for _, player in Players:GetPlayers() do
		addPlayer(player)
	end
end

function PlayerStatusService.get(player: Player): Protocol.Status?
	return statuses[player]
end

-- Sets a player's status. Players who already left are ignored.
function PlayerStatusService.set(player: Player, status: Protocol.Status)
	assert(isValidStatus(status), string.format("PlayerStatusService.set: invalid status %s", tostring(status)))
	local current = statuses[player]
	if current == nil or current == status then
		return
	end
	statuses[player] = status
	markDirty()
end

function PlayerStatusService.setAll(status: Protocol.Status)
	assert(isValidStatus(status), string.format("PlayerStatusService.setAll: invalid status %s", tostring(status)))
	for player, current in statuses do
		if current ~= status then
			statuses[player] = status
			markDirty()
		end
	end
end

function PlayerStatusService.isAfk(player: Player): boolean
	return afk[player] == true
end

-- AFK only decides who joins the next round; RoundService never reads it mid-round.
function PlayerStatusService.setAfk(player: Player, isAfk: boolean)
	assert(type(isAfk) == "boolean", "PlayerStatusService.setAfk: isAfk must be a boolean")
	if statuses[player] == nil or afk[player] == isAfk then
		return
	end
	afk[player] = isAfk
	markDirty()
end

-- Players who could join a round right now: present, not AFK, with a living character.
function PlayerStatusService.getEligiblePlayers(): { Player }
	local eligible = {}
	for player in statuses do
		if player.Parent == Players and not afk[player] and Character.isAlive(player) then
			table.insert(eligible, player)
		end
	end
	return eligible
end

function PlayerStatusService.countWithStatus(status: Protocol.Status): number
	local count = 0
	for _, current in statuses do
		if current == status then
			count += 1
		end
	end
	return count
end

-- Re-reads the player's lifetime stats from StatsStore into leaderstats and the snapshot
-- cache. Called on join, when their saved stats finish loading, and after each round.
function PlayerStatusService.refreshLifetime(player: Player)
	local playerStats = stats[player]
	if playerStats == nil then
		return -- not tracked yet (addPlayer reads it then) or already left
	end
	local record = StatsStore.getLifetime(player)
	lifetime[player] = record
	playerStats.survivals.Value = record.survivals
	playerStats.best.Value = record.bestStreak
	markDirty()
end

--[[
	Records a finished round for a participant still in the server: a survival adds 1 to
	their streak, an elimination resets it; `secondsSurvived` becomes their lastSeconds.
	The result goes to StatsStore (lifetime counts and bests), then leaderstats refresh.
]]
function PlayerStatusService.recordRoundResult(player: Player, survived: boolean, secondsSurvived: number)
	local playerStats = stats[player]
	if playerStats == nil then
		return
	end
	if survived then
		playerStats.streak.Value += 1
	else
		playerStats.streak.Value = 0
	end
	-- Ignore NaN/inf/negative values rather than showing them on the HUD.
	local isUsableSeconds = type(secondsSurvived) == "number"
		and secondsSurvived == secondsSurvived -- false only for NaN
		and secondsSurvived >= 0
		and secondsSurvived ~= math.huge
	if isUsableSeconds then
		lastSeconds[player] = math.floor(secondsSurvived * 10 + 0.5) / 10
	end
	StatsStore.recordRound(player, survived, playerStats.streak.Value, secondsSurvived)
	PlayerStatusService.refreshLifetime(player)
	markDirty()
end

-- The `players` table of a Protocol snapshot, keyed by tostring(UserId).
function PlayerStatusService.snapshotPlayers(): { [string]: Protocol.PlayerEntry }
	local entries = {}
	for player, status in statuses do
		local playerStats = stats[player]
		local record = lifetime[player]
		entries[Protocol.playerKey(player)] = {
			status = status,
			afk = afk[player] == true,
			streak = if playerStats then playerStats.streak.Value else 0,
			bestStreak = if record then record.bestStreak else 0,
			survivals = if record then record.survivals else 0,
			lastSeconds = lastSeconds[player], -- nil before their first round
			bestSeconds = if record then record.bestSeconds else 0,
		}
	end
	return entries
end

-- Returns true if anything changed since the last call, and clears the flag.
function PlayerStatusService.consumeDirty(): boolean
	local wasDirty = dirty
	dirty = false
	return wasDirty
end

return PlayerStatusService
