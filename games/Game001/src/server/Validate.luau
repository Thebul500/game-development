--[[
	Validate
	Type checks for client requests. Everything a client sends is untrusted, so each
	remote handler runs one of these before touching game state.
	Pure Luau: no Roblox services, so it can be unit tested.
]]

local Validate = {}

function Validate.isBoolean(value: any): boolean
	return type(value) == "boolean"
end

-- True for real numbers only: rejects non-numbers, NaN, and positive or negative infinity.
function Validate.isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- RequestSnapshot takes no arguments. select("#") counts explicit nils, so (nil) is rejected too.
function Validate.isEmptyPayload(...: any): boolean
	return select("#", ...) == 0
end

-- SetAfk takes exactly one boolean.
function Validate.isSetAfkPayload(...: any): boolean
	return select("#", ...) == 1 and type((...)) == "boolean"
end

return Validate
