--[[
	ModifierService
	Holds the current round modifier (src/shared/Modifiers.luau) and applies it to the world.

	Flow (driven by RoundService):
	- Intermission starts: rollNext(nextRoundNumber) picks the upcoming modifier; the
	  snapshot announces it through getPublic().
	- Round starts: applyForRound(roundSeconds) sets gravity, starts the arena shrink and
	  returns the hazard tuning for HazardService.
	- Results, error recovery: reset() restores gravity and the floor. clear() forgets the
	  modifier (used when the game goes back to Waiting, where none is shown).

	Like HazardService, a round token guards delayed work: the shrink loop stops as soon
	as reset() or a new applyForRound() bumps the token.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Modifiers = require(Shared:WaitForChild("Modifiers"))
local Protocol = require(Shared:WaitForChild("Protocol"))

local ArenaService = require(script.Parent.ArenaService)
local Character = require(script.Parent.Character)

-- How often (seconds) the shrinking floor is resized.
local SHRINK_STEP_SECONDS = 0.25
-- Roblox's default Workspace.Gravity, used if init somehow didn't capture one.
local DEFAULT_GRAVITY = 196.2

local ModifierService = {}

local current: Modifiers.Definition? = nil
-- Id of the last rolled modifier, so a non-Classic one isn't rolled twice in a row.
local previousId: string? = nil
local originalGravity = DEFAULT_GRAVITY
local roundToken = 0
local rng = Random.new()
local initialized = false
-- [Humanoid] = JumpHeight before Low Gravity scaled it, so reset() can put it back.
local jumpRestore = {}

--[[
	New places default to CharacterUseJumpPower = false: the engine then keeps the jump
	HEIGHT fixed and only slows it under low gravity. Scale JumpHeight by the gravity
	ratio so jumps really get higher. Humanoids using JumpPower get higher jumps from
	gravity alone, so they're left alone.
]]
local function scaleJumpHeights(gravity: number)
	if gravity <= 0 then
		return
	end
	for _, player in Players:GetPlayers() do
		local _, humanoid = Character.getParts(player)
		if humanoid ~= nil and not humanoid.UseJumpPower and jumpRestore[humanoid] == nil then
			jumpRestore[humanoid] = humanoid.JumpHeight
			humanoid.JumpHeight = humanoid.JumpHeight * (originalGravity / gravity)
		end
	end
end

local function restoreJumpHeights()
	for humanoid, height in jumpRestore do
		if humanoid.Parent ~= nil then
			humanoid.JumpHeight = height
		end
	end
	table.clear(jumpRestore)
end

-- Captures the place's own gravity once, so reset() restores it exactly.
function ModifierService.init()
	if initialized then
		return
	end
	initialized = true
	originalGravity = Workspace.Gravity
end

-- Picks the modifier for round `nextRoundNumber` and makes it current. Returns it.
function ModifierService.rollNext(nextRoundNumber: number): Modifiers.Definition
	local definition = Modifiers.pick(previousId, nextRoundNumber, function()
		return rng:NextNumber()
	end)
	current = definition
	previousId = definition.id
	return definition
end

-- The current modifier definition, or nil when none is rolled (Waiting).
function ModifierService.getCurrent(): Modifiers.Definition?
	return current
end

-- The small table the snapshot carries for clients (nil when there's no modifier).
function ModifierService.getPublic(): Protocol.PublicModifier?
	return Modifiers.toPublic(current)
end

-- Starts the shrink loop for this round; it runs until the token changes.
local function startShrink(definition: Modifiers.Definition, roundSeconds: number, token: number)
	local startedAt = os.clock()
	task.spawn(function()
		while token == roundToken do
			local progress = (os.clock() - startedAt) / roundSeconds
			-- No yield between the token check and this call, so a reset() can't be undone here.
			local ok, err = pcall(ArenaService.setFloorScale, Modifiers.arenaScaleAt(definition, progress))
			if not ok then
				warn("[Game001] ModifierService: arena shrink failed: " .. tostring(err))
				return
			end
			if progress >= 1 then
				return -- fully shrunk; reset() restores it at Results
			end
			task.wait(SHRINK_STEP_SECONDS)
		end
	end)
end

--[[
	Applies the current modifier for a round lasting `roundSeconds` and returns the hazard
	tuning table for HazardService.startRound (Config.Hazards when there's no modifier).
	World changes that fail are logged and skipped; the round still runs.
]]
function ModifierService.applyForRound(roundSeconds: number): { [string]: any }
	roundToken += 1
	local token = roundToken
	local definition = current
	local duration = if type(roundSeconds) == "number" and roundSeconds > 0 then roundSeconds else Config.ROUND_SECONDS

	if definition ~= nil and definition.gravity ~= nil then
		local ok, err = pcall(function()
			Workspace.Gravity = definition.gravity
			scaleJumpHeights(definition.gravity)
		end)
		if not ok then
			warn("[Game001] ModifierService: could not set gravity: " .. tostring(err))
		end
	end
	if definition ~= nil and definition.arenaShrinkTo ~= nil then
		startShrink(definition, duration, token)
	end

	return Modifiers.hazardTuning(Config.Hazards, definition)
end

-- Stops any shrink and puts gravity and the arena floor back. Safe to call any time,
-- any number of times; each step is guarded so one failure doesn't skip the other.
function ModifierService.reset()
	roundToken += 1
	local ok, err = pcall(function()
		Workspace.Gravity = originalGravity
	end)
	if not ok then
		warn("[Game001] ModifierService: could not restore gravity: " .. tostring(err))
	end
	ok, err = pcall(restoreJumpHeights)
	if not ok then
		warn("[Game001] ModifierService: could not restore jump heights: " .. tostring(err))
	end
	ok, err = pcall(ArenaService.resetFloor)
	if not ok then
		warn("[Game001] ModifierService: could not restore the arena floor: " .. tostring(err))
	end
end

-- Forgets the current modifier (the snapshot then carries none). Doesn't touch the world.
function ModifierService.clear()
	current = nil
end

return ModifierService
