--[[
	Character
	Small helpers for reading a player's character safely. A character can be missing,
	half-loaded or dead at any moment, so every caller goes through these checks.
]]

local Character = {}

-- Returns the character, its Humanoid and its HumanoidRootPart; any of them may be nil.
function Character.getParts(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if character == nil or character.Parent == nil then
		return nil, nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and not root:IsA("BasePart") then
		root = nil
	end
	return character, humanoid, root
end

-- True when the player has a character with a living Humanoid and a root part.
function Character.isAlive(player: Player): boolean
	local character, humanoid, root = Character.getParts(player)
	return character ~= nil and humanoid ~= nil and humanoid.Health > 0 and root ~= nil
end

return Character
