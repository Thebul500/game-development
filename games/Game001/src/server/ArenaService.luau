--[[
	ArenaService
	Places in the world: builds (or reuses) the floating arena and the spectator deck,
	finds the lobby spawn, picks random points on the arena floor, and moves players
	between the lobby, the arena and the deck. All geometry is read from the Floor part,
	so a hand-built arena model named Config.Arena.NAME with a "Floor" part also works.

	The floor's X/Z size can be scaled for a round (Shrinking Arena modifier) with
	setFloorScale and put back with resetFloor. Bounds checks and random points read the
	floor's live size, so they follow the shrink. The spectator deck never moves.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Character = require(script.Parent.Character)

-- A character's root part sits about 3 studs above the ground; drop players from a little higher.
local ROOT_HEIGHT_ABOVE_SURFACE = 4
-- Players are spread this far (studs) around the lobby spawn so they don't stack.
local LOBBY_SCATTER = 4
-- Keep spectators this far inside the deck edges.
local DECK_EDGE_PADDING = 3
local FALLBACK_LOBBY_CFRAME = CFrame.new(0, 10, 0)
-- setFloorScale never makes the floor smaller than this fraction of its original size.
local MIN_FLOOR_SCALE = 0.1

local ArenaService = {}

local floor: BasePart? = nil
local deck: BasePart? = nil
-- The floor's size and placement when init ran, so a scaled floor can be restored exactly.
local originalFloorSize: Vector3? = nil
local originalFloorCFrame: CFrame? = nil
local lobbyCFrame = FALLBACK_LOBBY_CFRAME
local rng = Random.new()
local initialized = false

local function getFloor(): BasePart
	assert(floor ~= nil, "ArenaService.init must run first")
	return floor
end

local function buildArena(): Model
	local model = Instance.new("Model")
	model.Name = Config.Arena.NAME

	local floorPart = Instance.new("Part")
	floorPart.Name = "Floor"
	floorPart.Anchored = true
	floorPart.Size = Config.Arena.SIZE
	floorPart.CFrame = CFrame.new(Config.Arena.CENTER)
	floorPart.Material = Enum.Material.Slate
	floorPart.Color = Color3.fromRGB(99, 95, 98)
	floorPart.TopSurface = Enum.SurfaceType.Smooth
	floorPart.BottomSurface = Enum.SurfaceType.Smooth
	floorPart.Parent = model

	model.PrimaryPart = floorPart
	model.Parent = Workspace
	return model
end

local function findOrBuildArena(): BasePart
	local model = Workspace:FindFirstChild(Config.Arena.NAME)
	if model == nil then
		model = buildArena()
	end
	local floorPart = model:FindFirstChild("Floor")
	if floorPart == nil or not floorPart:IsA("BasePart") then
		error(string.format("[Game001] ArenaService: Workspace.%s exists but has no BasePart named Floor", Config.Arena.NAME))
	end
	return floorPart
end

local function findOrBuildDeck(floorPart: BasePart): BasePart
	local existing = Workspace:FindFirstChild(Config.SpectatorDeck.NAME)
	if existing ~= nil and existing:IsA("BasePart") then
		return existing
	end

	-- Axis aligned so SIZE reads as given: X is the depth towards the arena, Z runs along its edge.
	-- Players placed on it are turned to face the arena (see teleportToDeck).
	local part = Instance.new("Part")
	part.Name = Config.SpectatorDeck.NAME
	part.Anchored = true
	part.Size = Config.SpectatorDeck.SIZE
	part.CFrame = CFrame.new(floorPart.Position + Config.SpectatorDeck.OFFSET_FROM_ARENA)
	part.Material = Enum.Material.WoodPlanks
	part.Color = Color3.fromRGB(124, 92, 70)
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = Workspace
	return part
end

local function findLobbyCFrame(): CFrame
	local spawnLocation = Workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	if spawnLocation == nil then
		return FALLBACK_LOBBY_CFRAME
	end
	return CFrame.new(spawnLocation.Position + Vector3.new(0, spawnLocation.Size.Y / 2 + ROOT_HEIGHT_ABOVE_SURFACE, 0))
end

-- A CFrame at `position` turned (around the vertical axis only) towards `target`.
local function facing(position: Vector3, target: Vector3): CFrame
	local flatTarget = Vector3.new(target.X, position.Y, target.Z)
	if (flatTarget - position).Magnitude < 0.01 then
		return CFrame.new(position) -- lookAt with the same point would give NaN
	end
	return CFrame.lookAt(position, flatTarget)
end

-- Moves the player's character; false if it isn't ready (no character, dead, or no root part).
local function moveCharacter(player: Player, cframe: CFrame): boolean
	if not Character.isAlive(player) then
		return false
	end
	local character, _, root = Character.getParts(player)
	character:PivotTo(cframe)
	-- Drop any momentum (a jump or a fall) carried over from where they were.
	root.AssemblyLinearVelocity = Vector3.zero
	return true
end

function ArenaService.init()
	if initialized then
		return
	end
	floor = findOrBuildArena()
	originalFloorSize = floor.Size
	originalFloorCFrame = floor.CFrame
	deck = findOrBuildDeck(floor)
	lobbyCFrame = findLobbyCFrame()
	initialized = true
end

function ArenaService.getArenaCenter(): Vector3
	return getFloor().Position
end

-- Scales the floor's X and Z to `scale` times its original size (clamped to 0.1..1),
-- keeping its thickness, centre and rotation. Used by the Shrinking Arena modifier.
function ArenaService.setFloorScale(scale: number)
	local floorPart = getFloor()
	assert(originalFloorSize ~= nil and originalFloorCFrame ~= nil, "ArenaService.init must run first")
	-- NaN fails the comparison, so it falls back to full size too.
	local safeScale = if type(scale) == "number" and scale == scale then math.clamp(scale, MIN_FLOOR_SCALE, 1) else 1
	floorPart.Size = Vector3.new(originalFloorSize.X * safeScale, originalFloorSize.Y, originalFloorSize.Z * safeScale)
	-- Re-apply the CFrame so the floor stays centred exactly where it was.
	floorPart.CFrame = originalFloorCFrame
end

-- Puts the floor back to its original size and placement.
function ArenaService.resetFloor()
	ArenaService.setFloorScale(1)
end

-- A random point on the top surface of the floor, `padding` studs inside its edges
-- (defaults to Config.Arena.EDGE_PADDING). Padding wider than the floor collapses to the centre.
function ArenaService.randomPointOnFloor(padding: number?): Vector3
	local floorPart = getFloor()
	local edgePadding = padding or Config.Arena.EDGE_PADDING
	local size = floorPart.Size
	local halfX = math.max(0, size.X / 2 - edgePadding)
	local halfZ = math.max(0, size.Z / 2 - edgePadding)
	local localPoint = CFrame.new(rng:NextNumber(-halfX, halfX), size.Y / 2, rng:NextNumber(-halfZ, halfZ))
	return (floorPart.CFrame * localPoint).Position
end

function ArenaService.teleportToArena(player: Player): boolean
	local point = ArenaService.randomPointOnFloor(Config.Arena.EDGE_PADDING)
	local position = point + Vector3.new(0, ROOT_HEIGHT_ABOVE_SURFACE, 0)
	return moveCharacter(player, facing(position, getFloor().Position))
end

function ArenaService.teleportToLobby(player: Player): boolean
	local offset = Vector3.new(rng:NextNumber(-LOBBY_SCATTER, LOBBY_SCATTER), 0, rng:NextNumber(-LOBBY_SCATTER, LOBBY_SCATTER))
	return moveCharacter(player, lobbyCFrame + offset)
end

function ArenaService.teleportToDeck(player: Player): boolean
	assert(deck ~= nil, "ArenaService.init must run first")
	local halfX = math.max(0, deck.Size.X / 2 - DECK_EDGE_PADDING)
	local halfZ = math.max(0, deck.Size.Z / 2 - DECK_EDGE_PADDING)
	local localPoint = CFrame.new(
		rng:NextNumber(-halfX, halfX),
		deck.Size.Y / 2 + ROOT_HEIGHT_ABOVE_SURFACE,
		rng:NextNumber(-halfZ, halfZ)
	)
	local position = (deck.CFrame * localPoint).Position
	return moveCharacter(player, facing(position, getFloor().Position))
end

-- True when the player's root part has dropped Config.Arena.FALL_MARGIN studs below the floor centre.
function ArenaService.isBelowArena(player: Player): boolean
	local _, _, root = Character.getParts(player)
	if root == nil then
		return false
	end
	return root.Position.Y < getFloor().Position.Y - Config.Arena.FALL_MARGIN
end

-- How far outside the floor's footprint, or above its top, still counts as "in the arena".
local OUT_OF_BOUNDS_SIDE_MARGIN = 10
local OUT_OF_BOUNDS_HEIGHT = 25

-- True when a participant has fallen, left the arena's footprint, or is hovering far above
-- the floor (where meteors can't reach them). Server-side check against flying exploits.
function ArenaService.isOutOfBounds(player: Player): boolean
	if ArenaService.isBelowArena(player) then
		return true
	end
	local _, _, root = Character.getParts(player)
	if root == nil then
		return false
	end
	local floorPart = getFloor()
	local localPos = floorPart.CFrame:PointToObjectSpace(root.Position)
	local half = floorPart.Size / 2
	return math.abs(localPos.X) > half.X + OUT_OF_BOUNDS_SIDE_MARGIN
		or math.abs(localPos.Z) > half.Z + OUT_OF_BOUNDS_SIDE_MARGIN
		or localPos.Y > half.Y + OUT_OF_BOUNDS_HEIGHT
end

return ArenaService
