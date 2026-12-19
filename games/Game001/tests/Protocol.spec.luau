--[[
	Protocol.spec
	Unit tests for ReplicatedStorage.Shared.Protocol: isSnapshot() accepts a valid
	snapshot (endsAt may be nil) and rejects non-tables and missing or wrong-typed
	fields; the Status enum values; playerKey(); and that the module is frozen.
	Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local Protocol = TestKit.requireModule("ReplicatedStorage", "Shared", "Protocol")

	-- A fresh, valid snapshot each call, so a case can change one field safely.
	local function validSnapshot()
		return {
			phase = "Round",
			roundNumber = 3,
			endsAt = 1234.5,
			aliveCount = 2,
			participantCount = 4,
			message = "Dodge the meteors!",
			players = {
				["1"] = { status = Protocol.Status.Alive, afk = false, streak = 2 },
				["2"] = { status = Protocol.Status.Eliminated, afk = true, streak = 0 },
			},
		}
	end

	it("isSnapshot accepts a valid snapshot", function()
		expect.equal(Protocol.isSnapshot(validSnapshot()), true)
	end)

	it("isSnapshot accepts endsAt nil (untimed phase)", function()
		local snapshot = validSnapshot()
		snapshot.phase = "Waiting"
		snapshot.endsAt = nil
		expect.equal(Protocol.isSnapshot(snapshot), true)
	end)

	it("isSnapshot accepts the first-round shape (round 0, nobody playing)", function()
		local snapshot = validSnapshot()
		snapshot.roundNumber = 0
		snapshot.aliveCount = 0
		snapshot.participantCount = 0
		snapshot.message = ""
		snapshot.players = {}
		expect.equal(Protocol.isSnapshot(snapshot), true)
	end)

	it("isSnapshot rejects non-tables", function()
		expect.equal(Protocol.isSnapshot(nil), false, "nil")
		expect.equal(Protocol.isSnapshot(1), false, "number")
		expect.equal(Protocol.isSnapshot("snapshot"), false, "string")
		expect.equal(Protocol.isSnapshot(true), false, "boolean")
		expect.equal(Protocol.isSnapshot(function() end), false, "function")
	end)

	it("isSnapshot rejects each missing required field", function()
		local required = { "phase", "roundNumber", "aliveCount", "participantCount", "message", "players" }
		for _, field in required do
			local snapshot = validSnapshot()
			snapshot[field] = nil
			expect.equal(Protocol.isSnapshot(snapshot), false, "missing " .. field)
		end
	end)

	it("isSnapshot rejects wrong-typed fields", function()
		local wrong = {
			{ "phase", 1 },
			{ "roundNumber", "3" },
			{ "endsAt", "1234.5" },
			{ "endsAt", true },
			{ "aliveCount", "2" },
			{ "participantCount", true },
			{ "message", 5 },
			{ "players", "none" },
			{ "players", 0 },
		}
		for _, pair in wrong do
			local snapshot = validSnapshot()
			snapshot[pair[1]] = pair[2]
			expect.equal(Protocol.isSnapshot(snapshot), false, pair[1] .. " = " .. tostring(pair[2]))
		end
	end)

	it("Status has the four statuses", function()
		expect.equal(Protocol.Status.Waiting, "Waiting")
		expect.equal(Protocol.Status.Alive, "Alive")
		expect.equal(Protocol.Status.Eliminated, "Eliminated")
		expect.equal(Protocol.Status.Survived, "Survived")
		local count = 0
		for _ in Protocol.Status do
			count += 1
		end
		expect.equal(count, 4, "number of statuses")
	end)

	it("playerKey is the UserId as a string", function()
		expect.equal(Protocol.playerKey({ UserId = 42 }), "42")
		expect.equal(Protocol.playerKey({ UserId = -1 }), "-1", "Studio test players have negative ids")
	end)

	it("Protocol and Status are frozen", function()
		expect.truthy(table.isfrozen(Protocol), "Protocol frozen")
		expect.truthy(table.isfrozen(Protocol.Status), "Status frozen")
		-- Writing back the same value: errors on a frozen table, harmless otherwise.
		expect.throws(function()
			Protocol.Status.Alive = Protocol.Status.Alive
		end, "write to Status")
		expect.throws(function()
			Protocol.isSnapshot = Protocol.isSnapshot
		end, "write to Protocol")
	end)
end
