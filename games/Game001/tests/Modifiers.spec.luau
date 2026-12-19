--[[
	Modifiers.spec
	Unit tests for ReplicatedStorage.Shared.Modifiers: the List definitions, get(),
	pick() (round 1 is Classic, weighted picks with a fake random source, no
	back-to-back repeat of a non-Classic modifier, clamping of a bad random value),
	hazardTuning() (rounding, floors, START <= MAX, no mutation of its input),
	arenaScaleAt(), toPublic(), and that the module is frozen. Run by RunAll.

	Weights worked out by hand from Modifiers.List, in list order:
		Classic 4, MeteorStorm 2, GiantMeteors 2, LowGravity 2, ShrinkingArena 2 (total 12)
	roll = random() * 12, and the first entry whose cumulative weight exceeds roll wins:
		Classic [0, 4), MeteorStorm [4, 6), GiantMeteors [6, 8), LowGravity [8, 10),
		ShrinkingArena [10, 12)
	With LowGravity excluded (previousId = "LowGravity") the total is 10:
		Classic [0, 4), MeteorStorm [4, 6), GiantMeteors [6, 8), ShrinkingArena [8, 10)
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local Modifiers = TestKit.requireModule("ReplicatedStorage", "Shared", "Modifiers")
	local Config = TestKit.requireModule("ReplicatedStorage", "Shared", "Config")

	-- A fake random source that always returns value.
	local function constant(value: number): () -> number
		return function()
			return value
		end
	end

	-- pick() for round 2 (any round after the first) and return the picked id.
	local function pickId(previousId: string?, value: number): string
		local definition = Modifiers.pick(previousId, 2, constant(value))
		expect.equal(type(definition), "table", "pick returned a definition for random " .. tostring(value))
		return definition.id
	end

	-- A hand-made base hazard table, so expected values do not depend on Config tuning.
	local function baseHazards()
		return {
			FOLDER_NAME = "Hazards",
			FIRST_WAVE_DELAY = 3,
			WAVE_INTERVAL_START = 4,
			WAVE_INTERVAL_MIN = 1.5,
			METEORS_PER_WAVE_START = 2,
			METEORS_PER_WAVE_MAX = 8,
			WARNING_SECONDS = 1.25,
			FALL_SECONDS = 0.9,
			DROP_HEIGHT = 80,
			IMPACT_RADIUS = 6,
			METEOR_SIZE = 5,
		}
	end

	local function countKeys(t: any): number
		local count = 0
		for _ in t do
			count += 1
		end
		return count
	end

	-- List and get()

	it("every List entry has id, name, description and a positive weight", function()
		expect.truthy(#Modifiers.List >= 1, "List is empty")
		for index, definition in Modifiers.List do
			local label = "List[" .. index .. "]"
			expect.equal(type(definition.id), "string", label .. ".id type")
			expect.truthy(#definition.id > 0, label .. ".id is empty")
			expect.equal(type(definition.name), "string", label .. ".name type")
			expect.truthy(#definition.name > 0, label .. ".name is empty")
			expect.equal(type(definition.description), "string", label .. ".description type")
			expect.truthy(#definition.description > 0, label .. ".description is empty")
			expect.equal(type(definition.weight), "number", label .. ".weight type")
			expect.truthy(definition.weight > 0 and definition.weight < math.huge, label .. ".weight must be > 0")
		end
	end)

	it("List ids are unique and include Classic", function()
		local seen = {}
		for _, definition in Modifiers.List do
			expect.falsy(seen[definition.id], "duplicate id " .. definition.id)
			seen[definition.id] = true
		end
		expect.equal(Modifiers.CLASSIC_ID, "Classic")
		expect.truthy(seen[Modifiers.CLASSIC_ID], "Classic is in List")
	end)

	it("List has the five SPEC modifiers with their world changes", function()
		for _, id in { "Classic", "MeteorStorm", "GiantMeteors", "LowGravity", "ShrinkingArena" } do
			expect.truthy(Modifiers.get(id), "missing " .. id)
		end
		expect.equal(#Modifiers.List, 5, "number of modifiers")
		expect.equal(Modifiers.get("LowGravity").gravity, 80, "LowGravity gravity")
		expect.equal(Modifiers.get("ShrinkingArena").arenaShrinkTo, 0.55, "ShrinkingArena shrinks to 55%")
	end)

	it("get returns the List entry for each id and nil for unknown ids", function()
		for _, definition in Modifiers.List do
			expect.equal(Modifiers.get(definition.id), definition, "get(" .. definition.id .. ")")
		end
		expect.equal(Modifiers.get("NoSuchModifier"), nil, "unknown id")
		expect.equal(Modifiers.get("classic"), nil, "ids are case-sensitive")
		expect.equal(Modifiers.get(""), nil, "empty id")
	end)

	-- pick()

	it("pick returns Classic for round 1 whatever random returns", function()
		for _, value in { 0, 0.3, 0.5, 0.9, 0.99 } do
			expect.equal(Modifiers.pick(nil, 1, constant(value)).id, "Classic", "round 1, random " .. value)
			expect.equal(Modifiers.pick("LowGravity", 1, constant(value)).id, "Classic", "round 1 after LowGravity")
		end
		expect.equal(Modifiers.pick(nil, 0, constant(0.99)).id, "Classic", "round 0")
	end)

	it("pick follows the cumulative weights (no previous modifier)", function()
		expect.equal(pickId(nil, 0), "Classic", "0 -> roll 0")
		expect.equal(pickId(nil, 0.3), "Classic", "0.3 -> roll 3.6")
		expect.equal(pickId(nil, 0.34), "MeteorStorm", "0.34 -> roll 4.08")
		expect.equal(pickId(nil, 0.45), "MeteorStorm", "0.45 -> roll 5.4")
		expect.equal(pickId(nil, 0.5), "GiantMeteors", "0.5 -> roll 6")
		expect.equal(pickId(nil, 0.6), "GiantMeteors", "0.6 -> roll 7.2")
		expect.equal(pickId(nil, 0.7), "LowGravity", "0.7 -> roll 8.4")
		expect.equal(pickId(nil, 0.8), "LowGravity", "0.8 -> roll 9.6")
		expect.equal(pickId(nil, 0.9), "ShrinkingArena", "0.9 -> roll 10.8")
		expect.equal(pickId(nil, 0.99), "ShrinkingArena", "0.99 -> roll 11.88")
	end)

	it("pick splits random values 0..0.99 by weight", function()
		-- i / 100 * 12: Classic i = 0..33, MeteorStorm 34..49, GiantMeteors 50..66,
		-- LowGravity 67..83, ShrinkingArena 84..99.
		local counts = {}
		for i = 0, 99 do
			local id = pickId(nil, i / 100)
			counts[id] = (counts[id] or 0) + 1
		end
		expect.equal(counts.Classic, 34, "Classic")
		expect.equal(counts.MeteorStorm, 16, "MeteorStorm")
		expect.equal(counts.GiantMeteors, 17, "GiantMeteors")
		expect.equal(counts.LowGravity, 17, "LowGravity")
		expect.equal(counts.ShrinkingArena, 16, "ShrinkingArena")
	end)

	it("pick skips the previous modifier and reweights the rest", function()
		-- LowGravity excluded: total 10.
		expect.equal(pickId("LowGravity", 0.3), "Classic", "0.3 -> roll 3")
		expect.equal(pickId("LowGravity", 0.5), "MeteorStorm", "0.5 -> roll 5")
		expect.equal(pickId("LowGravity", 0.7), "GiantMeteors", "0.7 -> roll 7")
		expect.equal(pickId("LowGravity", 0.85), "ShrinkingArena", "0.85 -> roll 8.5")
		expect.equal(pickId("LowGravity", 0.99), "ShrinkingArena", "0.99 -> roll 9.9")
	end)

	it("pick never repeats a non-Classic previous modifier", function()
		for _, definition in Modifiers.List do
			if definition.id ~= Modifiers.CLASSIC_ID then
				local reached = {}
				for i = 0, 99 do
					local id = pickId(definition.id, i / 100)
					expect.notEqual(id, definition.id, "repeat after " .. definition.id .. " at random " .. (i / 100))
					reached[id] = true
				end
				-- Every other modifier can still come up.
				for _, other in Modifiers.List do
					if other.id ~= definition.id then
						expect.truthy(reached[other.id], other.id .. " unreachable after " .. definition.id)
					end
				end
			end
		end
	end)

	it("pick may repeat Classic", function()
		expect.equal(pickId("Classic", 0), "Classic", "random 0 after Classic")
		expect.equal(pickId("Classic", 0.3), "Classic", "random 0.3 after Classic")
		-- Classic stays in the pool, so the full-list ranges still apply.
		expect.equal(pickId("Classic", 0.9), "ShrinkingArena", "random 0.9 after Classic")
	end)

	it("pick ignores an unknown previous id", function()
		expect.equal(pickId("NoSuchModifier", 0.7), "LowGravity", "0.7 -> roll 8.4")
		expect.equal(pickId("NoSuchModifier", 0), "Classic", "0 -> roll 0")
	end)

	it("pick clamps random values outside [0, 1)", function()
		-- 1 and above clamp just below 1: the last entry. Negative clamps to 0: the first.
		expect.equal(pickId(nil, 1), "ShrinkingArena", "random 1")
		expect.equal(pickId(nil, 5), "ShrinkingArena", "random 5")
		expect.equal(pickId(nil, -1), "Classic", "random -1")
		expect.equal(pickId(nil, -0.001), "Classic", "random -0.001")
		expect.equal(pickId("ShrinkingArena", 1), "LowGravity", "random 1 after ShrinkingArena")
	end)

	-- hazardTuning()

	it("hazardTuning with no modifier copies Config.Hazards unchanged", function()
		local tuning = Modifiers.hazardTuning(Config.Hazards, nil)
		expect.notEqual(tuning, Config.Hazards, "returns a new table")
		for key, value in Config.Hazards do
			expect.equal(tuning[key], value, "Hazards." .. tostring(key))
		end
		expect.equal(countKeys(tuning), countKeys(Config.Hazards), "same keys")
	end)

	it("hazardTuning for Classic, LowGravity and ShrinkingArena keeps hazard numbers", function()
		for _, id in { "Classic", "LowGravity", "ShrinkingArena" } do
			local tuning = Modifiers.hazardTuning(baseHazards(), Modifiers.get(id))
			for key, value in baseHazards() do
				expect.equal(tuning[key], value, id .. " " .. key)
			end
		end
	end)

	it("hazardTuning MeteorStorm doubles counts and shortens the interval", function()
		local tuning = Modifiers.hazardTuning(baseHazards(), Modifiers.get("MeteorStorm"))
		expect.near(tuning.WAVE_INTERVAL_START, 2.8, 1e-9, "4 * 0.7")
		expect.near(tuning.WAVE_INTERVAL_MIN, 1.05, 1e-9, "1.5 * 0.7")
		expect.equal(tuning.METEORS_PER_WAVE_START, 4, "2 * 2")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 16, "8 * 2")
		-- Untouched by MeteorStorm.
		expect.equal(tuning.METEOR_SIZE, 5, "METEOR_SIZE")
		expect.equal(tuning.IMPACT_RADIUS, 6, "IMPACT_RADIUS")
		expect.equal(tuning.WARNING_SECONDS, 1.25, "WARNING_SECONDS")
		expect.equal(tuning.FIRST_WAVE_DELAY, 3, "FIRST_WAVE_DELAY")
		expect.equal(tuning.FALL_SECONDS, 0.9, "FALL_SECONDS")
		expect.equal(tuning.DROP_HEIGHT, 80, "DROP_HEIGHT")
		expect.equal(tuning.FOLDER_NAME, "Hazards", "FOLDER_NAME")
	end)

	it("hazardTuning rounds scaled counts half up", function()
		local base = baseHazards()
		base.METEORS_PER_WAVE_START = 1.25 -- * 2 = 2.5 -> 3
		base.METEORS_PER_WAVE_MAX = 3.2 -- * 2 = 6.4 -> 6
		local tuning = Modifiers.hazardTuning(base, Modifiers.get("MeteorStorm"))
		expect.equal(tuning.METEORS_PER_WAVE_START, 3, "2.5 rounds up")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 6, "6.4 rounds down")

		base.METEORS_PER_WAVE_START = 1.2 -- * 2 = 2.4 -> 2
		base.METEORS_PER_WAVE_MAX = 2.75 -- * 2 = 5.5 -> 6
		tuning = Modifiers.hazardTuning(base, Modifiers.get("MeteorStorm"))
		expect.equal(tuning.METEORS_PER_WAVE_START, 2, "2.4 rounds down")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 6, "5.5 rounds up")
	end)

	it("hazardTuning keeps at least 1 meteor and a 0.5 s interval", function()
		local base = baseHazards()
		base.WAVE_INTERVAL_START = 0.6 -- * 0.7 = 0.42 -> 0.5
		base.WAVE_INTERVAL_MIN = 0.3 -- * 0.7 = 0.21 -> 0.5
		base.METEORS_PER_WAVE_START = 0.2 -- * 2 = 0.4 -> 0 -> 1
		base.METEORS_PER_WAVE_MAX = 0.2 -- * 2 = 0.4 -> 0 -> START (1)
		local tuning = Modifiers.hazardTuning(base, Modifiers.get("MeteorStorm"))
		expect.equal(tuning.WAVE_INTERVAL_START, 0.5, "WAVE_INTERVAL_START floor")
		expect.equal(tuning.WAVE_INTERVAL_MIN, 0.5, "WAVE_INTERVAL_MIN floor")
		expect.equal(tuning.METEORS_PER_WAVE_START, 1, "METEORS_PER_WAVE_START floor")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 1, "METEORS_PER_WAVE_MAX floor")
	end)

	it("hazardTuning GiantMeteors scales radius and size and adds warning time", function()
		local tuning = Modifiers.hazardTuning(baseHazards(), Modifiers.get("GiantMeteors"))
		expect.near(tuning.METEOR_SIZE, 9, 1e-9, "5 * 1.8")
		expect.near(tuning.IMPACT_RADIUS, 9.6, 1e-9, "6 * 1.6")
		expect.near(tuning.WARNING_SECONDS, 1.65, 1e-9, "1.25 + 0.4")
		-- Untouched by GiantMeteors.
		expect.equal(tuning.WAVE_INTERVAL_START, 4, "WAVE_INTERVAL_START")
		expect.equal(tuning.WAVE_INTERVAL_MIN, 1.5, "WAVE_INTERVAL_MIN")
		expect.equal(tuning.METEORS_PER_WAVE_START, 2, "METEORS_PER_WAVE_START")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 8, "METEORS_PER_WAVE_MAX")
	end)

	it("hazardTuning keeps 1 <= START <= MAX and 0.5 <= MIN for every modifier", function()
		local inverted = baseHazards()
		inverted.METEORS_PER_WAVE_START = 3 -- * 2 = 6
		inverted.METEORS_PER_WAVE_MAX = 2 -- * 2 = 4, raised to START (6)
		for _, definition in Modifiers.List do
			for _, base in { Config.Hazards, inverted } do
				local tuning = Modifiers.hazardTuning(base, definition)
				local label = definition.id .. (if base == inverted then " (inverted base)" else " (Config)")
				expect.truthy(tuning.METEORS_PER_WAVE_START >= 1, label .. " START >= 1")
				expect.truthy(
					tuning.METEORS_PER_WAVE_START <= tuning.METEORS_PER_WAVE_MAX,
					string.format("%s START %s > MAX %s", label, tostring(tuning.METEORS_PER_WAVE_START), tostring(tuning.METEORS_PER_WAVE_MAX))
				)
				expect.truthy(tuning.WAVE_INTERVAL_MIN >= 0.5, label .. " WAVE_INTERVAL_MIN >= 0.5")
				expect.truthy(tuning.WAVE_INTERVAL_START >= 0.5, label .. " WAVE_INTERVAL_START >= 0.5")
			end
		end
		local tuning = Modifiers.hazardTuning(inverted, Modifiers.get("MeteorStorm"))
		expect.equal(tuning.METEORS_PER_WAVE_START, 6, "inverted START")
		expect.equal(tuning.METEORS_PER_WAVE_MAX, 6, "inverted MAX raised to START")
	end)

	it("hazardTuning does not change its input", function()
		local before = {}
		for key, value in Config.Hazards do
			before[key] = value
		end
		local base = baseHazards()
		for _, definition in Modifiers.List do
			local tuning = Modifiers.hazardTuning(Config.Hazards, definition)
			expect.notEqual(tuning, Config.Hazards, definition.id .. " returns a new table")
			Modifiers.hazardTuning(base, definition)
		end
		expect.truthy(table.isfrozen(Config.Hazards), "Config.Hazards still frozen")
		for key, value in before do
			expect.equal(Config.Hazards[key], value, "Config.Hazards." .. tostring(key))
		end
		for key, value in baseHazards() do
			expect.equal(base[key], value, "base." .. key)
		end
	end)

	-- arenaScaleAt()

	it("arenaScaleAt is 1 without a shrink", function()
		for _, progress in { -1, 0, 0.5, 1, 2 } do
			expect.equal(Modifiers.arenaScaleAt(nil, progress), 1, "nil at " .. progress)
			expect.equal(Modifiers.arenaScaleAt(Modifiers.get("Classic"), progress), 1, "Classic at " .. progress)
			expect.equal(Modifiers.arenaScaleAt(Modifiers.get("LowGravity"), progress), 1, "LowGravity at " .. progress)
		end
	end)

	it("arenaScaleAt shrinks ShrinkingArena linearly from 1 to 0.55", function()
		local shrink = Modifiers.get("ShrinkingArena")
		expect.near(Modifiers.arenaScaleAt(shrink, 0), 1, 1e-9, "progress 0")
		expect.near(Modifiers.arenaScaleAt(shrink, 0.5), 0.775, 1e-9, "progress 0.5")
		expect.near(Modifiers.arenaScaleAt(shrink, 1), 0.55, 1e-9, "progress 1")
		expect.near(Modifiers.arenaScaleAt({ arenaShrinkTo = 0.5 } :: any, 0.25), 0.875, 1e-9, "custom 0.5 at 0.25")
	end)

	it("arenaScaleAt clamps progress outside 0..1", function()
		local shrink = Modifiers.get("ShrinkingArena")
		expect.near(Modifiers.arenaScaleAt(shrink, -1), 1, 1e-9, "progress -1")
		expect.near(Modifiers.arenaScaleAt(shrink, -0.01), 1, 1e-9, "progress -0.01")
		expect.near(Modifiers.arenaScaleAt(shrink, 1.5), 0.55, 1e-9, "progress 1.5")
		expect.near(Modifiers.arenaScaleAt(shrink, 100), 0.55, 1e-9, "progress 100")
	end)

	-- toPublic()

	it("toPublic(nil) is nil", function()
		expect.equal(Modifiers.toPublic(nil), nil)
	end)

	it("toPublic has only id, name and description", function()
		for _, definition in Modifiers.List do
			local public = Modifiers.toPublic(definition)
			expect.notEqual(public, definition, definition.id .. " returns a new table")
			expect.equal(public.id, definition.id, definition.id .. " id")
			expect.equal(public.name, definition.name, definition.id .. " name")
			expect.equal(public.description, definition.description, definition.id .. " description")
			expect.equal(countKeys(public), 3, definition.id .. " key count")
		end
	end)

	-- Frozen

	it("Modifiers, List and every definition are frozen", function()
		expect.truthy(table.isfrozen(Modifiers), "Modifiers frozen")
		expect.truthy(table.isfrozen(Modifiers.List), "List frozen")
		for _, definition in Modifiers.List do
			expect.truthy(table.isfrozen(definition), definition.id .. " frozen")
		end
		-- Writing back the same value: errors on a frozen table, harmless otherwise.
		expect.throws(function()
			Modifiers.pick = Modifiers.pick
		end, "write to Modifiers")
		expect.throws(function()
			local classic = Modifiers.get("Classic")
			classic.weight = classic.weight
		end, "write to a definition")
	end)
end
