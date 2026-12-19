--[[
	RoundService
	The game loop. Every Config.TICK_SECONDS it asks RoundStateMachine whether to change
	phase, then starts rounds (teleport eligible players, start meteors), handles
	eliminations, finishes rounds (rewards, results message) and broadcasts Protocol
	snapshots to every client whenever something changed.

	Round modifiers (ModifierService): rolled when Intermission starts, applied when the
	Round starts, and undone (gravity, floor size) at Results and in recover().

	Who is in the current round is tracked here in `participants`, not from statuses or AFK,
	so toggling AFK mid-round never changes the round.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Modifiers = require(Shared:WaitForChild("Modifiers"))
local Protocol = require(Shared:WaitForChild("Protocol"))
local RoundStateMachine = require(Shared:WaitForChild("RoundStateMachine"))

local Analytics = require(script.Parent.Analytics)
local ArenaService = require(script.Parent.ArenaService)
local Character = require(script.Parent.Character)
local HazardService = require(script.Parent.HazardService)
local ModifierService = require(script.Parent.ModifierService)
local Net = require(script.Parent.Net)
local PlayerStatusService = require(script.Parent.PlayerStatusService)
local Validate = require(script.Parent.Validate)

local Phase = RoundStateMachine.Phase
local Status = Protocol.Status

-- After this many failed ticks in a row, wait longer before the next try.
local ERRORS_BEFORE_BACKOFF = 3
local ERROR_BACKOFF_SECONDS = 5
-- The results banner names at most this many survivors, then "and N more".
local MAX_NAMES_IN_RESULTS = 5
-- How long a fresh character may take to get its root part before we give up moving it.
local ROOT_PART_TIMEOUT = 5

local WAITING_MESSAGE = "Waiting for players"
local ROUND_MESSAGE = "Dodge the meteors! Stay on the arena."

local RoundService = {}

local state = {
	phase = Phase.Waiting,
	roundNumber = 0,
	endsAt = nil :: number?,
	message = WAITING_MESSAGE,
	participantCount = 0,
}

-- [Player] = { alive: boolean, eliminatedAt: number?, connections: { RBXScriptConnection } }
-- for everyone who started the current round. Kept through Results so aliveCount still
-- shows the survivors. eliminatedAt is the server time they were knocked out.
local participants = {}
-- [Player] = true for players moved to the spectator deck this round.
local spectators = {}
-- [Player] = CharacterAdded connection, for every player in the server.
local characterConnections = {}
local roundStartedAt = 0
local initialized = false
local started = false

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

-- Id of the current round's modifier for analytics, or nil when none is set.
local function currentModifierId(): string?
	local modifier = ModifierService.getCurrent()
	return if modifier ~= nil then modifier.id else nil
end

local function countAlive(): number
	local count = 0
	for player, record in participants do
		if record.alive and player.Parent ~= nil then
			count += 1
		end
	end
	return count
end

local function buildSnapshot(): Protocol.Snapshot
	return {
		phase = state.phase,
		roundNumber = state.roundNumber,
		endsAt = state.endsAt,
		aliveCount = countAlive(),
		participantCount = state.participantCount,
		message = state.message,
		modifier = ModifierService.getPublic(), -- nil in Waiting (cleared there)
		players = PlayerStatusService.snapshotPlayers(),
	}
end

local function broadcast()
	-- This snapshot carries every pending status change, so clear the flag first.
	PlayerStatusService.consumeDirty()
	Net.fireAll(Config.Remotes.STATE_CHANGED, buildSnapshot())
end

-- Stops listening to a participant's character; the record stays so it can still be counted.
local function releaseParticipant(player: Player)
	local record = participants[player]
	if record == nil then
		return
	end
	for _, connection in record.connections do
		connection:Disconnect()
	end
	table.clear(record.connections)
end

local function clearParticipants()
	for player in participants do
		releaseParticipant(player)
	end
	table.clear(participants)
	table.clear(spectators)
	state.participantCount = 0
end

-- Knocks a participant out of the current round. Safe to call repeatedly: only a living
-- participant is affected, so the Died signal our own Health = 0 fires changes nothing.
function RoundService.eliminate(player: Player, cause: string)
	if state.phase ~= Phase.Round then
		return
	end
	local record = participants[player]
	if record == nil or not record.alive then
		return
	end

	-- Mark them out before killing the character, so the resulting Died event is a no-op.
	record.alive = false
	record.eliminatedAt = serverNow()
	PlayerStatusService.set(player, Status.Eliminated)

	if cause == "meteor" or cause == "fell" then
		local _, humanoid = Character.getParts(player)
		if humanoid ~= nil and humanoid.Health > 0 then
			humanoid.Health = 0 -- bypasses ForceFields, unlike TakeDamage
		end
	end

	Analytics.eliminated(player, cause, record.eliminatedAt - roundStartedAt, currentModifierId())
end

local function addParticipant(player: Player)
	local record = { alive = true, eliminatedAt = nil, connections = {} }
	participants[player] = record

	local _, humanoid = Character.getParts(player)
	if humanoid ~= nil then
		-- Any death we didn't cause ourselves is the player resetting.
		table.insert(
			record.connections,
			humanoid.Died:Connect(function()
				RoundService.eliminate(player, "reset")
			end)
		)
	end
	-- A character replaced without dying (for example by another script) also ends their round.
	table.insert(
		record.connections,
		player.CharacterRemoving:Connect(function()
			-- Deferred so a player who is leaving is already gone (Parent nil) and logs as "left".
			task.defer(function()
				RoundService.eliminate(player, if player.Parent == nil then "left" else "respawned")
			end)
		end)
	)
end

-- Character physics is client-owned, so for a moment after the teleport the server can
-- still see lobby positions. Skip the bounds check briefly; meteors only start after 3 s.
local FALL_CHECK_GRACE_SECONDS = 1.5

local function checkFalls()
	if serverNow() - roundStartedAt < FALL_CHECK_GRACE_SECONDS then
		return
	end
	for player, record in participants do
		if record.alive then
			-- A participant whose character lost its Humanoid or root part can't be hit or
			-- bounds-checked (an exploiter could delete them), so that counts as out.
			local _, humanoid, root = Character.getParts(player)
			if humanoid == nil or root == nil or ArenaService.isOutOfBounds(player) then
				RoundService.eliminate(player, "fell")
			end
		end
	end
end

local function startRound()
	clearParticipants()
	state.roundNumber += 1
	local modifier = ModifierService.getCurrent()
	state.message = if modifier ~= nil and modifier.id ~= Modifiers.CLASSIC_ID
		then string.format("%s! %s", modifier.name, ROUND_MESSAGE)
		else ROUND_MESSAGE
	roundStartedAt = serverNow()

	local count = 0
	for _, player in PlayerStatusService.getEligiblePlayers() do
		if ArenaService.teleportToArena(player) then
			addParticipant(player)
			PlayerStatusService.set(player, Status.Alive)
			Analytics.roundStarted(player)
			count += 1
		end
	end
	state.participantCount = count

	-- Gravity, arena shrink and hazard tuning for this round's modifier.
	local tuning = ModifierService.applyForRound(Config.ROUND_SECONDS)
	HazardService.startRound(Config.ROUND_SECONDS, tuning)
end

local function resultsMessage(survivors: { Player }): string
	local count = #survivors
	if count == 0 then
		return "No one survived!"
	end
	local names = {}
	for index = 1, math.min(count, MAX_NAMES_IN_RESULTS) do
		names[index] = survivors[index].DisplayName
	end
	local message = string.format("%d survived: %s", count, table.concat(names, ", "))
	if count > MAX_NAMES_IN_RESULTS then
		message ..= string.format(" and %d more", count - MAX_NAMES_IN_RESULTS)
	end
	return message
end

-- Seconds a participant lasted: until elimination, or the full round for survivors.
local function secondsSurvived(record): number
	if record.alive or record.eliminatedAt == nil then
		return Config.ROUND_SECONDS
	end
	return math.clamp(record.eliminatedAt - roundStartedAt, 0, Config.ROUND_SECONDS)
end

local function finishRound()
	HazardService.stopRound()
	-- Gravity and floor size go back to normal before anyone is moved.
	ModifierService.reset()
	local modifierId = currentModifierId()

	local survivors = {}
	for player, record in participants do
		releaseParticipant(player)
		if player.Parent ~= nil then
			if record.alive then
				table.insert(survivors, player)
			else
				PlayerStatusService.recordRoundResult(player, false, secondsSurvived(record))
				Analytics.roundEnded(player, false, modifierId)
			end
		end
	end
	table.sort(survivors, function(a, b)
		return a.DisplayName < b.DisplayName
	end)

	for _, player in survivors do
		PlayerStatusService.set(player, Status.Survived)
		PlayerStatusService.recordRoundResult(player, true, Config.ROUND_SECONDS)
		Analytics.roundEnded(player, true, modifierId)
		ArenaService.teleportToLobby(player)
	end
	-- The round is over, so spectators come back down too.
	for player in spectators do
		if player.Parent ~= nil then
			ArenaService.teleportToLobby(player)
		end
	end
	table.clear(spectators)

	state.message = resultsMessage(survivors)
end

local function enterPhase(phase: RoundStateMachine.Phase)
	state.phase = phase
	local duration = RoundStateMachine.durationFor(phase, Config)
	state.endsAt = if duration then serverNow() + duration else nil

	if phase == Phase.Waiting then
		clearParticipants()
		PlayerStatusService.setAll(Status.Waiting)
		-- No modifier is shown while waiting; the next Intermission rolls a fresh one.
		ModifierService.clear()
		state.message = WAITING_MESSAGE
	elseif phase == Phase.Intermission then
		clearParticipants()
		PlayerStatusService.setAll(Status.Waiting)
		local modifier = ModifierService.rollNext(state.roundNumber + 1)
		state.message = string.format("Next round: %s", modifier.name)
	elseif phase == Phase.Round then
		startRound()
	elseif phase == Phase.Results then
		finishRound()
	end

	broadcast()
end

local function runTick()
	if state.phase == Phase.Round then
		checkFalls()
	end

	local context = {
		timeLeft = if state.endsAt then state.endsAt - serverNow() else nil,
		eligibleCount = #PlayerStatusService.getEligiblePlayers(),
		aliveCount = countAlive(),
		minPlayers = Config.MIN_PLAYERS,
	}
	local nextPhase = RoundStateMachine.nextPhase(state.phase, context)
	if nextPhase ~= nil then
		enterPhase(nextPhase)
	elseif PlayerStatusService.consumeDirty() then
		broadcast()
	end
end

-- After a tick error: stop hazards, bring everyone back to a clean Waiting state.
-- Each step is guarded on its own so one failure doesn't skip the rest.
local function recover()
	local steps = {
		{ "stop hazards", HazardService.stopRound },
		{
			"reset modifier",
			function()
				-- Restores gravity and the floor even if the error hit mid-round.
				ModifierService.reset()
				ModifierService.clear()
			end,
		},
		{
			"return players to lobby",
			function()
				for player, record in participants do
					if record.alive and player.Parent ~= nil then
						ArenaService.teleportToLobby(player)
					end
				end
				for player in spectators do
					if player.Parent ~= nil then
						ArenaService.teleportToLobby(player)
					end
				end
			end,
		},
		{ "release participants", clearParticipants },
		{
			"reset statuses",
			function()
				PlayerStatusService.setAll(Status.Waiting)
			end,
		},
	}
	for _, step in steps do
		local ok, err = pcall(step[2])
		if not ok then
			warn(string.format("[Game001] RoundService: recovery step %q failed: %s", step[1], tostring(err)))
		end
	end

	state.phase = Phase.Waiting
	state.endsAt = nil
	state.message = WAITING_MESSAGE
	state.participantCount = 0

	local ok, err = pcall(broadcast)
	if not ok then
		warn("[Game001] RoundService: recovery broadcast failed: " .. tostring(err))
	end
end

-- New characters during a round go to the spectator deck: eliminated participants after
-- they respawn, and players who joined mid-round.
local function onCharacterAdded(player: Player, character: Model)
	if state.phase ~= Phase.Round then
		return
	end
	-- Defer so Roblox finishes placing the character at its spawn before we move it.
	task.defer(function()
		if character:FindFirstChild("HumanoidRootPart") == nil then
			character:WaitForChild("HumanoidRootPart", ROOT_PART_TIMEOUT)
		end
		if state.phase ~= Phase.Round or player.Parent == nil or player.Character ~= character then
			return
		end
		if ArenaService.teleportToDeck(player) then
			spectators[player] = true
		end
	end)
end

local function trackPlayer(player: Player)
	if characterConnections[player] ~= nil then
		return
	end
	characterConnections[player] = player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	-- The character may already exist if it loaded before this ran.
	if player.Character ~= nil then
		onCharacterAdded(player, player.Character)
	end
end

local function onPlayerRemoving(player: Player)
	RoundService.eliminate(player, "left")
	releaseParticipant(player)
	participants[player] = nil
	spectators[player] = nil

	local connection = characterConnections[player]
	if connection ~= nil then
		connection:Disconnect()
		characterConnections[player] = nil
	end
end

function RoundService.init()
	if initialized then
		return
	end
	initialized = true

	Net.onClientEvent(Config.Remotes.REQUEST_SNAPSHOT, Validate.isEmptyPayload, function(player)
		Net.fireClient(Config.Remotes.STATE_CHANGED, player, buildSnapshot())
	end)
	-- AFK only changes eligibility for the next round; participants are fixed at round start.
	Net.onClientEvent(Config.Remotes.SET_AFK, Validate.isSetAfkPayload, function(player, isAfk)
		PlayerStatusService.setAfk(player, isAfk)
	end)

	Players.PlayerAdded:Connect(trackPlayer)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		trackPlayer(player)
	end
end

-- Starts the round loop. Call once, after init.
function RoundService.start()
	assert(initialized, "RoundService.init must run before RoundService.start")
	if started then
		return
	end
	started = true

	task.spawn(function()
		local errorsInARow = 0
		while true do
			local ok, err = xpcall(runTick, debug.traceback)
			if ok then
				errorsInARow = 0
				task.wait(Config.TICK_SECONDS)
			else
				errorsInARow += 1
				warn("[Game001] RoundService: tick failed, resetting to Waiting:\n" .. tostring(err))
				recover()
				task.wait(if errorsInARow >= ERRORS_BEFORE_BACKOFF then ERROR_BACKOFF_SECONDS else Config.TICK_SECONDS)
			end
		end
	end)
end

-- Read-only copy of the current snapshot (handy from the Studio command bar).
function RoundService.getSnapshot(): Protocol.Snapshot
	return buildSnapshot()
end

return RoundService
