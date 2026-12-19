--[[
	Config.spec
	Sanity checks for ReplicatedStorage.Shared.Config: positive durations, a sensible
	player minimum, hazard ranges that make sense, an arena larger than its edge
	padding, a rate limit for every client -> server remote, stats save settings that
	fit DataStore limits and Roblox's shutdown window, and a deep-frozen table that
	errors on writes. Catches a bad edit to a tunable before a playtest does.
	Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local Config = TestKit.requireModule("ReplicatedStorage", "Shared", "Config")

	local function expectPositive(value: any, name: string)
		expect.equal(type(value), "number", name .. " type")
		expect.truthy(value > 0 and value < math.huge, name .. " must be > 0 and finite, got " .. tostring(value))
	end

	it("phase durations and tick are positive", function()
		expectPositive(Config.INTERMISSION_SECONDS, "INTERMISSION_SECONDS")
		expectPositive(Config.ROUND_SECONDS, "ROUND_SECONDS")
		expectPositive(Config.RESULTS_SECONDS, "RESULTS_SECONDS")
		expectPositive(Config.TICK_SECONDS, "TICK_SECONDS")
	end)

	it("tick is shorter than every phase", function()
		local shortest = math.min(Config.INTERMISSION_SECONDS, Config.ROUND_SECONDS, Config.RESULTS_SECONDS)
		expect.truthy(Config.TICK_SECONDS < shortest, "TICK_SECONDS " .. tostring(Config.TICK_SECONDS))
	end)

	it("MIN_PLAYERS is a whole number of at least 1", function()
		expect.equal(type(Config.MIN_PLAYERS), "number", "type")
		expect.truthy(Config.MIN_PLAYERS >= 1, "MIN_PLAYERS " .. tostring(Config.MIN_PLAYERS))
		expect.equal(math.floor(Config.MIN_PLAYERS), Config.MIN_PLAYERS, "whole number")
	end)

	it("hazard timings and sizes are positive", function()
		local hazards = Config.Hazards
		expect.truthy(type(hazards.FIRST_WAVE_DELAY) == "number" and hazards.FIRST_WAVE_DELAY >= 0, "FIRST_WAVE_DELAY >= 0")
		expectPositive(hazards.WARNING_SECONDS, "WARNING_SECONDS")
		expectPositive(hazards.FALL_SECONDS, "FALL_SECONDS")
		expectPositive(hazards.DROP_HEIGHT, "DROP_HEIGHT")
		expectPositive(hazards.IMPACT_RADIUS, "IMPACT_RADIUS")
		expectPositive(hazards.METEOR_SIZE, "METEOR_SIZE")
	end)

	it("wave interval range is valid (0 < MIN <= START)", function()
		local hazards = Config.Hazards
		expectPositive(hazards.WAVE_INTERVAL_MIN, "WAVE_INTERVAL_MIN")
		expectPositive(hazards.WAVE_INTERVAL_START, "WAVE_INTERVAL_START")
		expect.truthy(
			hazards.WAVE_INTERVAL_MIN <= hazards.WAVE_INTERVAL_START,
			string.format("WAVE_INTERVAL_MIN %s > START %s", tostring(hazards.WAVE_INTERVAL_MIN), tostring(hazards.WAVE_INTERVAL_START))
		)
	end)

	it("meteors per wave range is valid (1 <= START <= MAX)", function()
		local hazards = Config.Hazards
		expect.truthy(hazards.METEORS_PER_WAVE_START >= 1, "METEORS_PER_WAVE_START >= 1")
		expect.truthy(
			hazards.METEORS_PER_WAVE_START <= hazards.METEORS_PER_WAVE_MAX,
			string.format("START %s > MAX %s", tostring(hazards.METEORS_PER_WAVE_START), tostring(hazards.METEORS_PER_WAVE_MAX))
		)
	end)

	it("arena is wider than twice its edge padding", function()
		local arena = Config.Arena
		expect.truthy(arena.EDGE_PADDING >= 0, "EDGE_PADDING >= 0")
		expect.truthy(arena.EDGE_PADDING * 2 < arena.SIZE.X, "EDGE_PADDING * 2 < SIZE.X")
		expect.truthy(arena.EDGE_PADDING * 2 < arena.SIZE.Z, "EDGE_PADDING * 2 < SIZE.Z")
		expectPositive(arena.FALL_MARGIN, "FALL_MARGIN")
	end)

	it("every client -> server remote has a valid rate limit", function()
		for key, remoteName in Config.Remotes do
			-- FOLDER_NAME is the folder, not a remote; STATE_CHANGED is server -> client only.
			if key ~= "FOLDER_NAME" and key ~= "STATE_CHANGED" then
				expect.equal(type(remoteName), "string", key .. " name type")
				local limit = Config.RateLimits[remoteName]
				expect.truthy(limit, "no RateLimits entry for " .. tostring(remoteName))
				expectPositive(limit.capacity, remoteName .. ".capacity")
				expectPositive(limit.refillPerSecond, remoteName .. ".refillPerSecond")
			end
		end
	end)

	it("every rate limit belongs to a client -> server remote", function()
		local clientRemotes = {}
		for key, remoteName in Config.Remotes do
			if key ~= "FOLDER_NAME" and key ~= "STATE_CHANGED" then
				clientRemotes[remoteName] = true
			end
		end
		for remoteName in Config.RateLimits do
			expect.truthy(clientRemotes[remoteName], "RateLimits." .. tostring(remoteName) .. " has no matching remote")
		end
	end)

	it("remote names are unique non-empty strings", function()
		local seen = {}
		for key, remoteName in Config.Remotes do
			expect.equal(type(remoteName), "string", key .. " type")
			expect.truthy(#remoteName > 0, key .. " is empty")
			expect.falsy(seen[remoteName], "duplicate name " .. remoteName)
			seen[remoteName] = true
		end
	end)

	it("Config.Stats has valid save settings", function()
		local stats = Config.Stats
		expect.equal(type(stats), "table", "Config.Stats exists")
		expect.equal(type(stats.ENABLED), "boolean", "ENABLED type")
		expectPositive(stats.AUTOSAVE_SECONDS, "AUTOSAVE_SECONDS")
		expect.equal(type(stats.MAX_RETRIES), "number", "MAX_RETRIES type")
		expect.truthy(stats.MAX_RETRIES >= 1, "MAX_RETRIES >= 1, got " .. tostring(stats.MAX_RETRIES))
		expect.equal(math.floor(stats.MAX_RETRIES), stats.MAX_RETRIES, "MAX_RETRIES whole number")
		-- Shutdown saves must finish inside Roblox's 30 s BindToClose window.
		expectPositive(stats.SHUTDOWN_WAIT_SECONDS, "SHUTDOWN_WAIT_SECONDS")
		expect.truthy(stats.SHUTDOWN_WAIT_SECONDS < 30, "SHUTDOWN_WAIT_SECONDS < 30, got " .. tostring(stats.SHUTDOWN_WAIT_SECONDS))
	end)

	it("Config.Stats store name and key fit DataStore's 50-character limits", function()
		local stats = Config.Stats
		local DATASTORE_NAME_LIMIT = 50
		local DATASTORE_KEY_LIMIT = 50
		expect.equal(type(stats.STORE_NAME), "string", "STORE_NAME type")
		expect.equal(type(stats.STUDIO_STORE_SUFFIX), "string", "STUDIO_STORE_SUFFIX type")
		expect.equal(type(stats.KEY_PREFIX), "string", "KEY_PREFIX type")
		expect.truthy(#stats.STORE_NAME > 0, "STORE_NAME is empty")
		expect.truthy(#stats.STUDIO_STORE_SUFFIX > 0, "STUDIO_STORE_SUFFIX is empty (Studio would share the live store)")
		expect.equal(stats.KEY_PREFIX, "User_", "KEY_PREFIX (Right to Erasure templates expect User_<UserId>)")

		-- The store name and the key are separate limits.
		local liveName = stats.STORE_NAME
		local studioName = stats.STORE_NAME .. stats.STUDIO_STORE_SUFFIX
		expect.truthy(#liveName <= DATASTORE_NAME_LIMIT, "store name too long: " .. liveName)
		expect.truthy(#studioName <= DATASTORE_NAME_LIMIT, "Studio store name too long: " .. studioName)
		-- UserIds are 64-bit: at most 20 characters (19 digits and a sign, or 20 digits).
		local longestKey = stats.KEY_PREFIX .. string.rep("9", 20)
		expect.truthy(#longestKey <= DATASTORE_KEY_LIMIT, "key too long: " .. longestKey)
	end)

	it("Config.Stats is frozen", function()
		expect.truthy(table.isfrozen(Config.Stats), "Config.Stats is not frozen")
		expect.throws(function()
			Config.Stats.AUTOSAVE_SECONDS = Config.Stats.AUTOSAVE_SECONDS
		end, "Config.Stats.AUTOSAVE_SECONDS")
		expect.throws(function()
			Config.Stats.STORE_NAME = Config.Stats.STORE_NAME
		end, "Config.Stats.STORE_NAME")
	end)

	it("Config is deep-frozen", function()
		local function checkFrozen(t: any, path: string)
			expect.truthy(table.isfrozen(t), path .. " is not frozen")
			for key, value in t do
				if type(value) == "table" then
					checkFrozen(value, path .. "." .. tostring(key))
				end
			end
		end
		checkFrozen(Config, "Config")
	end)

	it("writing to Config errors", function()
		-- Writing back the same value: errors on a frozen table, harmless otherwise,
		-- so a failure here never changes the running game's settings.
		expect.throws(function()
			Config.MIN_PLAYERS = Config.MIN_PLAYERS
		end, "Config.MIN_PLAYERS")
		expect.throws(function()
			Config.Hazards.IMPACT_RADIUS = Config.Hazards.IMPACT_RADIUS
		end, "Config.Hazards.IMPACT_RADIUS")
		for remoteName, limit in Config.RateLimits do
			expect.throws(function()
				limit.capacity = limit.capacity
			end, "Config.RateLimits." .. tostring(remoteName) .. ".capacity")
		end
	end)
end
