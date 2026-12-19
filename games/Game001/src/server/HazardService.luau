--[[
	HazardService
	Meteor waves during a round. Each meteor is telegraphed by a red ground marker, then an
	anchored, server-owned ball falls onto it. Hits are decided by a server radius query at
	the moment of impact (never by client Touched events) and reported through onHit.

	Every startRound/stopRound bumps a round token; delayed work checks the token first, so
	nothing from an old round can spawn or hit anyone after the round ends.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ArenaService = require(script.Parent.ArenaService)

local Hazards = Config.Hazards

local MARKER_THICKNESS = 0.2
-- How long the meteor stays visible on the ground after impact.
local IMPACT_LINGER_SECONDS = 0.5
-- Safety net: anything still around this long after it was made is removed by Debris.
local MAX_HAZARD_LIFETIME = Hazards.WARNING_SECONDS + Hazards.FALL_SECONDS + 3

local HazardService = {}

local onHitCallback: ((Player, string) -> ())? = nil
local hazardsFolder: Folder? = nil
local roundToken = 0

local function getFolder(): Folder
	-- Recreate the folder if something removed it.
	if hazardsFolder == nil or hazardsFolder.Parent == nil then
		local existing = Workspace:FindFirstChild(Hazards.FOLDER_NAME)
		if existing ~= nil and existing:IsA("Folder") then
			hazardsFolder = existing
		else
			local folder = Instance.new("Folder")
			folder.Name = Hazards.FOLDER_NAME
			folder.Parent = Workspace
			hazardsFolder = folder
		end
	end
	return hazardsFolder
end

local function isCurrent(token: number): boolean
	return token == roundToken
end

local function lerp(from: number, to: number, alpha: number): number
	return from + (to - from) * alpha
end

-- Visual-only part: anchored and invisible to collisions, queries and touches.
local function newHazardPart(name: string): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	return part
end

local function makeMarker(target: Vector3): Part
	local marker = newHazardPart("MeteorWarning")
	marker.Shape = Enum.PartType.Cylinder
	marker.Color = Color3.fromRGB(255, 40, 40)
	marker.Transparency = 0.25
	local diameter = Hazards.IMPACT_RADIUS * 2
	-- A cylinder's axis is its X axis; roll it 90 degrees so it lies flat on the floor.
	marker.Size = Vector3.new(MARKER_THICKNESS, diameter, diameter)
	marker.CFrame = CFrame.new(target + Vector3.new(0, MARKER_THICKNESS / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	marker.Parent = getFolder()
	Debris:AddItem(marker, MAX_HAZARD_LIFETIME)
	return marker
end

local function makeMeteor(target: Vector3): Part
	local meteor = newHazardPart("Meteor")
	meteor.Shape = Enum.PartType.Ball
	meteor.Color = Color3.fromRGB(255, 120, 30)
	meteor.Size = Vector3.one * Hazards.METEOR_SIZE
	meteor.CFrame = CFrame.new(target + Vector3.new(0, Hazards.DROP_HEIGHT, 0))
	meteor.Parent = getFolder()
	Debris:AddItem(meteor, MAX_HAZARD_LIFETIME)
	return meteor
end

-- Harmless visual burst: zero pressure and zero joint breaking, so it never kills or pushes anyone.
local function playImpactEffect(target: Vector3)
	local explosion = Instance.new("Explosion")
	explosion.Position = target
	explosion.BlastRadius = Hazards.IMPACT_RADIUS
	explosion.BlastPressure = 0
	explosion.DestroyJointRadiusPercent = 0
	explosion.ExplosionType = Enum.ExplosionType.NoCraters
	explosion.Parent = getFolder()
	Debris:AddItem(explosion, 1)
end

-- Finds every player with a character part within IMPACT_RADIUS and reports each one once.
local function resolveImpact(target: Vector3)
	local hitPlayers = {}
	for _, part in Workspace:GetPartBoundsInRadius(target, Hazards.IMPACT_RADIUS) do
		-- Accessory handles sit inside an Accessory, so look for the nearest Model ancestor.
		local model = part:FindFirstAncestorOfClass("Model")
		local player = if model then Players:GetPlayerFromCharacter(model) else nil
		if player ~= nil then
			hitPlayers[player] = true
		end
	end

	for player in hitPlayers do
		local ok, err = pcall(onHitCallback :: any, player, "meteor")
		if not ok then
			warn("[Game001] HazardService: onHit failed: " .. tostring(err))
		end
	end
end

local function spawnMeteor(token: number)
	local target = ArenaService.randomPointOnFloor(Config.Arena.EDGE_PADDING)
	local marker = makeMarker(target)

	task.delay(Hazards.WARNING_SECONDS, function()
		if not isCurrent(token) then
			marker:Destroy()
			return
		end

		local meteor = makeMeteor(target)
		local tween = TweenService:Create(
			meteor,
			TweenInfo.new(Hazards.FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ CFrame = CFrame.new(target + Vector3.new(0, Hazards.METEOR_SIZE / 2, 0)) }
		)
		tween.Completed:Once(function(playbackState)
			marker:Destroy()
			if playbackState == Enum.PlaybackState.Completed and isCurrent(token) then
				playImpactEffect(target)
				resolveImpact(target)
			end
			Debris:AddItem(meteor, IMPACT_LINGER_SECONDS)
		end)
		tween:Play()
	end)
end

local function spawnWave(token: number, meteorCount: number)
	for _ = 1, meteorCount do
		spawnMeteor(token)
	end
end

function HazardService.init(onHit: (Player, string) -> ())
	assert(type(onHit) == "function", "HazardService.init: onHit must be a function")
	onHitCallback = onHit
	getFolder():ClearAllChildren()
end

-- Starts meteor waves for a round lasting `roundSeconds`. Waves grow and speed up as the round goes on.
function HazardService.startRound(roundSeconds: number)
	assert(onHitCallback ~= nil, "HazardService.init must run first")
	local duration = if type(roundSeconds) == "number" and roundSeconds > 0 then roundSeconds else Config.ROUND_SECONDS

	roundToken += 1
	local token = roundToken
	getFolder():ClearAllChildren()
	local startedAt = os.clock()

	task.spawn(function()
		task.wait(Hazards.FIRST_WAVE_DELAY)
		while isCurrent(token) do
			local progress = math.clamp((os.clock() - startedAt) / duration, 0, 1)
			local meteorCount = math.round(lerp(Hazards.METEORS_PER_WAVE_START, Hazards.METEORS_PER_WAVE_MAX, progress))
			local interval = lerp(Hazards.WAVE_INTERVAL_START, Hazards.WAVE_INTERVAL_MIN, progress)

			local ok, err = pcall(spawnWave, token, meteorCount)
			if not ok then
				warn("[Game001] HazardService: wave failed: " .. tostring(err))
			end
			task.wait(interval)
		end
	end)
end

-- Ends the current round's waves and removes every hazard part.
function HazardService.stopRound()
	roundToken += 1
	getFolder():ClearAllChildren()
end

return HazardService
