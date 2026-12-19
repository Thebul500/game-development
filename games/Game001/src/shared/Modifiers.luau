--[[
	Modifiers
	Pure definitions and rules for per-round modifiers ("Low Gravity", "Meteor Storm"...).
	No Roblox services here, so the picking and tuning rules are unit tested.

	Flow: the server rolls the next modifier when Intermission starts, the snapshot
	announces it to clients during Intermission, and the server applies it for the Round.
]]

local Modifiers = {}

export type Definition = {
	id: string,
	name: string, -- shown on the HUD
	description: string, -- one short line shown on the HUD
	weight: number, -- relative chance of being picked
	-- Multipliers applied to Config.Hazards by hazardTuning(); missing means 1.
	waveIntervalScale: number?,
	meteorsPerWaveScale: number?,
	meteorSizeScale: number?,
	impactRadiusScale: number?,
	warningExtraSeconds: number?,
	-- World changes the server applies for the round; missing means none.
	gravity: number?, -- Workspace.Gravity during the round (default is 196.2)
	arenaShrinkTo: number?, -- floor X/Z scale reached at the end of the round (0..1]
}

Modifiers.CLASSIC_ID = "Classic"

-- Every modifier the game can roll. Keep ids stable: analytics records them.
Modifiers.List = table.freeze({
	table.freeze({
		id = "Classic",
		name = "Classic",
		description = "Dodge the meteors. Red circles show where they land.",
		weight = 4,
	}),
	table.freeze({
		id = "MeteorStorm",
		name = "Meteor Storm",
		description = "Twice as many meteors, coming faster.",
		weight = 2,
		waveIntervalScale = 0.7,
		meteorsPerWaveScale = 2,
	}),
	table.freeze({
		id = "GiantMeteors",
		name = "Giant Meteors",
		description = "Bigger meteors with bigger blasts. More warning time.",
		weight = 2,
		meteorSizeScale = 1.8,
		impactRadiusScale = 1.6,
		warningExtraSeconds = 0.4,
	}),
	table.freeze({
		id = "LowGravity",
		name = "Low Gravity",
		description = "You jump much higher. Meteors still hit the whole column.",
		weight = 2,
		gravity = 80,
	}),
	table.freeze({
		id = "ShrinkingArena",
		name = "Shrinking Arena",
		description = "The arena shrinks as the round goes on. Stay near the middle.",
		weight = 2,
		arenaShrinkTo = 0.55,
	}),
})

local byId = {}
for _, definition in Modifiers.List do
	assert(byId[definition.id] == nil, "duplicate modifier id " .. definition.id)
	byId[definition.id] = definition
end
table.freeze(byId)

function Modifiers.get(id: string): Definition?
	return byId[id]
end

--[[
	Picks the modifier for the round numbered `nextRoundNumber`.
	- Round 1 of a server is always Classic, so new players learn the basics first.
	- A non-Classic modifier never repeats twice in a row.
	`random` returns a number in [0, 1); pass math.random or a Random object's NextNumber
	wrapped in a function. Injected so tests are deterministic.
]]
function Modifiers.pick(previousId: string?, nextRoundNumber: number, random: () -> number): Definition
	if nextRoundNumber <= 1 then
		return byId[Modifiers.CLASSIC_ID]
	end

	local candidates = {}
	local totalWeight = 0
	for _, definition in Modifiers.List do
		local isRepeat = definition.id == previousId and definition.id ~= Modifiers.CLASSIC_ID
		if not isRepeat and definition.weight > 0 then
			table.insert(candidates, definition)
			totalWeight += definition.weight
		end
	end
	if totalWeight <= 0 then
		return byId[Modifiers.CLASSIC_ID]
	end

	-- Clamp so a misbehaving random source can't index past the list.
	local roll = math.clamp(random(), 0, 0.999999) * totalWeight
	for _, definition in candidates do
		roll -= definition.weight
		if roll < 0 then
			return definition
		end
	end
	return candidates[#candidates]
end

--[[
	Returns a new table of hazard settings: Config.Hazards with the modifier applied.
	Counts are rounded and clamped so a wave always has at least one meteor, and the
	interval never drops below 0.5 s.
]]
function Modifiers.hazardTuning(baseHazards: any, definition: Definition?): { [string]: any }
	local tuning = table.clone(baseHazards)
	if definition == nil then
		return tuning
	end

	local intervalScale = definition.waveIntervalScale or 1
	local countScale = definition.meteorsPerWaveScale or 1
	local sizeScale = definition.meteorSizeScale or 1
	local radiusScale = definition.impactRadiusScale or 1

	tuning.WAVE_INTERVAL_START = math.max(0.5, baseHazards.WAVE_INTERVAL_START * intervalScale)
	tuning.WAVE_INTERVAL_MIN = math.max(0.5, baseHazards.WAVE_INTERVAL_MIN * intervalScale)
	tuning.METEORS_PER_WAVE_START = math.max(1, math.floor(baseHazards.METEORS_PER_WAVE_START * countScale + 0.5))
	tuning.METEORS_PER_WAVE_MAX =
		math.max(tuning.METEORS_PER_WAVE_START, math.floor(baseHazards.METEORS_PER_WAVE_MAX * countScale + 0.5))
	tuning.METEOR_SIZE = baseHazards.METEOR_SIZE * sizeScale
	tuning.IMPACT_RADIUS = baseHazards.IMPACT_RADIUS * radiusScale
	tuning.WARNING_SECONDS = baseHazards.WARNING_SECONDS + (definition.warningExtraSeconds or 0)
	return tuning
end

-- Floor X/Z scale at `progress` (0 at round start, 1 at round end) for this modifier.
function Modifiers.arenaScaleAt(definition: Definition?, progress: number): number
	local target = if definition and definition.arenaShrinkTo then definition.arenaShrinkTo else 1
	local p = math.clamp(progress, 0, 1)
	return 1 + (target - 1) * p
end

-- The small table sent to clients in the snapshot.
function Modifiers.toPublic(definition: Definition?): { id: string, name: string, description: string }?
	if definition == nil then
		return nil
	end
	return { id = definition.id, name = definition.name, description = definition.description }
end

return table.freeze(Modifiers)
