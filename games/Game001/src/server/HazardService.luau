--[[
	HazardService
	Meteor waves during a round. Each meteor is telegraphed by a red ground marker, then an
	anchored, server-owned ball falls onto it. Hits are decided by a server query at the
	moment of impact (never by client Touched events) and reported through onHit.

	A hit covers a vertical column: everyone standing in the red circle or jumping up to
	COLUMN_HEIGHT studs above it is hit, so a high jump (Low Gravity) can't dodge a meteor.

	startRound takes a tuning table (Config.Hazards with the round's modifier applied, from
	Modifiers.hazardTuning); every hazard value in a round is read from it.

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
local Character = require(script.Parent.Character)

-- Only the folder name is read from Config directly; per-round values come from the tuning table.
local Hazards = Config.Hazards

local MARKER_THICKNESS = 0.2
-- How long the meteor stays visible on the ground after impact.
local IMPACT_LINGER_SECONDS = 0.5
-- Extra seconds on top of warning + fall before Debris removes a leftover hazard part.
local HAZARD_LIFETIME_MARGIN = 3
-- Height (studs) of the hit column above the impact point on the floor.
local COLUMN_HEIGHT = 30
-- A root part this much beyond the radius still counts: the body is wider than its root part.
local HIT_RADIUS_SLACK = 1.5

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

-- Seconds after which Debris removes a hazard part that somehow outlived its meteor.
local function hazardLifetime(tuning): number
	return tuning.WARNING_SECONDS + tuning.FALL_SECONDS + HAZARD_LIFETIME_MARGIN
end

local function makeMarker(target: Vector3, tuning): Part
	local marker = newHazardPart("MeteorWarning")
	marker.Shape = Enum.PartType.Cylinder
	marker.Color = Color3.fromRGB(255, 40, 40)
	marker.Transparency = 0.25
	-- The marker shows exactly the hit circle.
	local diameter = tuning.IMPACT_RADIUS * 2
	-- A cylinder's axis is its X axis; roll it 90 degrees so it lies flat on the floor.
	marker.Size = Vector3.new(MARKER_THICKNESS, diameter, diameter)
	marker.CFrame = CFrame.new(target + Vector3.new(0, MARKER_THICKNESS / 2, 0)) * CFrame.Angles(0, 0, math.rad(90))
	marker.Parent = getFolder()
	Debris:AddItem(marker, hazardLifetime(tuning))
	return marker
end

local function makeMeteor(target: Vector3, tuning): Part
	local meteor = newHazardPart("Meteor")
	meteor.Shape = Enum.PartType.Ball
	meteor.Color = Color3.fromRGB(255, 120, 30)
	meteor.Size = Vector3.one * tuning.METEOR_SIZE
	meteor.CFrame = CFrame.new(target + Vector3.new(0, tuning.DROP_HEIGHT, 0))
	meteor.Parent = getFolder()
	Debris:AddItem(meteor, hazardLifetime(tuning))
	return meteor
end

-- Harmless visual burst: zero pressure and zero joint breaking, so it never kills or pushes anyone.
local function playImpactEffect(target: Vector3, radius: number)
	local explosion = Instance.new("Explosion")
	explosion.Position = target
	explosion.BlastRadius = radius
	explosion.BlastPressure = 0
	explosion.DestroyJointRadiusPercent = 0
	explosion.ExplosionType = Enum.ExplosionType.NoCraters
	explosion.Parent = getFolder()
	Debris:AddItem(explosion, 1)
end

-- Finds every player in the hit column over `target` (a point on the floor's top surface)
-- and reports each one once. A box query finds candidates; then only players whose root
-- part is horizontally within radius + slack are kept, so the hit area is round, not square.
local function resolveImpact(target: Vector3, radius: number)
	local columnCFrame = CFrame.new(target + Vector3.new(0, COLUMN_HEIGHT / 2, 0))
	local reach = (radius + HIT_RADIUS_SLACK) * 2
	local columnSize = Vector3.new(reach, COLUMN_HEIGHT, reach)

	local candidates = {}
	for _, part in Workspace:GetPartBoundsInBox(columnCFrame, columnSize) do
		-- Accessory handles sit inside an Accessory, so look for the nearest Model ancestor.
		local model = part:FindFirstAncestorOfClass("Model")
		local player = if model then Players:GetPlayerFromCharacter(model) else nil
		if player ~= nil then
			candidates[player] = true
		end
	end

	local hitPlayers = {}
	for player in candidates do
		local _, _, root = Character.getParts(player)
		if root ~= nil then
			local offset = root.Position - target
			-- Horizontal (XZ) distance only: height inside the column doesn't matter.
			local horizontalDistance = Vector3.new(offset.X, 0, offset.Z).Magnitude
			if horizontalDistance <= radius + HIT_RADIUS_SLACK then
				hitPlayers[player] = true
			end
		end
	end

	for player in hitPlayers do
		local ok, err = pcall(onHitCallback :: any, player, "meteor")
		if not ok then
			warn("[Game001] HazardService: onHit failed: " .. tostring(err))
		end
	end
end

local function spawnMeteor(token: number, tuning)
	local target = ArenaService.randomPointOnFloor(Config.Arena.EDGE_PADDING)
	local marker = makeMarker(target, tuning)

	task.delay(tuning.WARNING_SECONDS, function()
		if not isCurrent(token) then
			marker:Destroy()
			return
		end

		local meteor = makeMeteor(target, tuning)
		local tween = TweenService:Create(
			meteor,
			TweenInfo.new(tuning.FALL_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ CFrame = CFrame.new(target + Vector3.new(0, tuning.METEOR_SIZE / 2, 0)) }
		)
		tween.Completed:Once(function(playbackState)
			marker:Destroy()
			if playbackState == Enum.PlaybackState.Completed and isCurrent(token) then
				playImpactEffect(target, tuning.IMPACT_RADIUS)
				resolveImpact(target, tuning.IMPACT_RADIUS)
			end
			Debris:AddItem(meteor, IMPACT_LINGER_SECONDS)
		end)
		tween:Play()
	end)
end

local function spawnWave(token: number, meteorCount: number, tuning)
	for _ = 1, meteorCount do
		spawnMeteor(token, tuning)
	end
end

function HazardService.init(onHit: (Player, string) -> ())
	assert(type(onHit) == "function", "HazardService.init: onHit must be a function")
	onHitCallback = onHit
	getFolder():ClearAllChildren()
end

-- Starts meteor waves for a round lasting `roundSeconds`. Waves grow and speed up as the round goes on.
-- `tuning` is Config.Hazards with the round's modifier applied (Modifiers.hazardTuning);
-- nil means plain Config.Hazards.
function HazardService.startRound(roundSeconds: number, tuning: { [string]: any }?)
	assert(onHitCallback ~= nil, "HazardService.init must run first")
	local duration = if type(roundSeconds) == "number" and roundSeconds > 0 then roundSeconds else Config.ROUND_SECONDS
	local roundTuning = if type(tuning) == "table" then tuning else Hazards

	roundToken += 1
	local token = roundToken
	getFolder():ClearAllChildren()
	local startedAt = os.clock()

	task.spawn(function()
		task.wait(roundTuning.FIRST_WAVE_DELAY)
		while isCurrent(token) do
			local progress = math.clamp((os.clock() - startedAt) / duration, 0, 1)
			local meteorCount =
				math.round(lerp(roundTuning.METEORS_PER_WAVE_START, roundTuning.METEORS_PER_WAVE_MAX, progress))
			local interval = lerp(roundTuning.WAVE_INTERVAL_START, roundTuning.WAVE_INTERVAL_MIN, progress)

			local ok, err = pcall(spawnWave, token, meteorCount, roundTuning)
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
