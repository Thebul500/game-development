--[[
	RoundStateMachine.spec
	Unit tests for ReplicatedStorage.Shared.RoundStateMachine: every phase transition
	of nextPhase(), the untimed rule (timeLeft nil is never "time up"), errors on an
	unknown phase, and durationFor() against Config. Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local RoundStateMachine = TestKit.requireModule("ReplicatedStorage", "Shared", "RoundStateMachine")
	local Config = TestKit.requireModule("ReplicatedStorage", "Shared", "Config")
	local Phase = RoundStateMachine.Phase
	local nextPhase = RoundStateMachine.nextPhase

	-- Builds a tick context. timeLeft may be nil (untimed); minPlayers defaults to 1.
	local function ctx(timeLeft: number?, eligibleCount: number, aliveCount: number, minPlayers: number?)
		return {
			timeLeft = timeLeft,
			eligibleCount = eligibleCount,
			aliveCount = aliveCount,
			minPlayers = if minPlayers ~= nil then minPlayers else 1,
		}
	end

	it("Phase enum has the four phases and is frozen", function()
		expect.equal(Phase.Waiting, "Waiting")
		expect.equal(Phase.Intermission, "Intermission")
		expect.equal(Phase.Round, "Round")
		expect.equal(Phase.Results, "Results")
		expect.truthy(table.isfrozen(Phase), "Phase frozen")
	end)

	-- Waiting

	it("Waiting stays without enough players", function()
		expect.equal(nextPhase(Phase.Waiting, ctx(nil, 0, 0, 1)), nil, "no players")
		expect.equal(nextPhase(Phase.Waiting, ctx(nil, 1, 0, 2)), nil, "1 of 2 needed")
	end)

	it("Waiting -> Intermission once enough players are eligible", function()
		expect.equal(nextPhase(Phase.Waiting, ctx(nil, 1, 0, 1)), Phase.Intermission, "1 of 1")
		expect.equal(nextPhase(Phase.Waiting, ctx(nil, 2, 0, 2)), Phase.Intermission, "exactly minPlayers")
		expect.equal(nextPhase(Phase.Waiting, ctx(nil, 5, 0, 2)), Phase.Intermission, "more than minPlayers")
	end)

	-- Intermission

	it("Intermission stays while time is left and players are enough", function()
		expect.equal(nextPhase(Phase.Intermission, ctx(5, 1, 0, 1)), nil, "5s left")
		expect.equal(nextPhase(Phase.Intermission, ctx(0.01, 1, 0, 1)), nil, "0.01s left")
	end)

	it("Intermission -> Round when time is up", function()
		expect.equal(nextPhase(Phase.Intermission, ctx(0, 1, 0, 1)), Phase.Round, "timeLeft 0")
		expect.equal(nextPhase(Phase.Intermission, ctx(-0.3, 1, 0, 1)), Phase.Round, "timeLeft negative")
	end)

	it("Intermission -> Waiting when players drop below minPlayers", function()
		expect.equal(nextPhase(Phase.Intermission, ctx(5, 0, 0, 1)), Phase.Waiting, "time left")
		expect.equal(nextPhase(Phase.Intermission, ctx(5, 1, 0, 2)), Phase.Waiting, "1 of 2 needed")
		-- Not enough players wins over time up: no round starts with nobody to play.
		expect.equal(nextPhase(Phase.Intermission, ctx(0, 0, 0, 1)), Phase.Waiting, "time up")
	end)

	-- Round

	it("Round stays while time is left and someone is alive", function()
		expect.equal(nextPhase(Phase.Round, ctx(10, 1, 1, 1)), nil, "1 alive")
		expect.equal(nextPhase(Phase.Round, ctx(10, 3, 3, 1)), nil, "3 alive")
	end)

	it("Round -> Results when time is up", function()
		expect.equal(nextPhase(Phase.Round, ctx(0, 1, 1, 1)), Phase.Results, "timeLeft 0")
		expect.equal(nextPhase(Phase.Round, ctx(-1, 1, 2, 1)), Phase.Results, "timeLeft negative")
	end)

	it("Round -> Results when nobody is alive", function()
		expect.equal(nextPhase(Phase.Round, ctx(30, 1, 0, 1)), Phase.Results, "aliveCount 0")
		expect.equal(nextPhase(Phase.Round, ctx(30, 0, 0, 1)), Phase.Results, "aliveCount 0, nobody eligible")
		expect.equal(nextPhase(Phase.Round, ctx(nil, 1, 0, 1)), Phase.Results, "aliveCount 0, untimed")
	end)

	it("Round does NOT end when eligibleCount drops (AFK toggles mid-round)", function()
		expect.equal(nextPhase(Phase.Round, ctx(30, 0, 1, 1)), nil, "eligible 0, 1 alive")
		expect.equal(nextPhase(Phase.Round, ctx(30, 1, 2, 5)), nil, "eligible below minPlayers, 2 alive")
	end)

	-- Results

	it("Results stays while time is left", function()
		expect.equal(nextPhase(Phase.Results, ctx(3, 1, 0, 1)), nil, "players enough")
		expect.equal(nextPhase(Phase.Results, ctx(3, 0, 0, 1)), nil, "players not enough")
	end)

	it("Results -> Intermission when time is up and players are enough", function()
		expect.equal(nextPhase(Phase.Results, ctx(0, 1, 0, 1)), Phase.Intermission, "1 of 1")
		expect.equal(nextPhase(Phase.Results, ctx(-0.5, 3, 1, 2)), Phase.Intermission, "3 of 2")
	end)

	it("Results -> Waiting when time is up and players are not enough", function()
		expect.equal(nextPhase(Phase.Results, ctx(0, 0, 0, 1)), Phase.Waiting, "0 of 1")
		expect.equal(nextPhase(Phase.Results, ctx(0, 1, 1, 2)), Phase.Waiting, "1 of 2")
	end)

	-- Untimed and invalid input

	it("timeLeft nil never counts as time up", function()
		expect.equal(nextPhase(Phase.Intermission, ctx(nil, 1, 0, 1)), nil, "Intermission")
		expect.equal(nextPhase(Phase.Round, ctx(nil, 1, 1, 1)), nil, "Round")
		expect.equal(nextPhase(Phase.Results, ctx(nil, 1, 0, 1)), nil, "Results, players enough")
		expect.equal(nextPhase(Phase.Results, ctx(nil, 0, 0, 1)), nil, "Results, players not enough")
	end)

	it("unknown phase errors", function()
		local err = expect.throws(function()
			nextPhase("Lobby", ctx(0, 1, 1, 1))
		end, "string phase")
		expect.truthy(string.find(tostring(err), "unknown phase", 1, true), "error text: " .. tostring(err))
		expect.throws(function()
			nextPhase(nil, ctx(0, 1, 1, 1))
		end, "nil phase")
	end)

	-- durationFor

	it("durationFor matches Config and Waiting is untimed", function()
		expect.equal(RoundStateMachine.durationFor(Phase.Intermission, Config), Config.INTERMISSION_SECONDS)
		expect.equal(RoundStateMachine.durationFor(Phase.Round, Config), Config.ROUND_SECONDS)
		expect.equal(RoundStateMachine.durationFor(Phase.Results, Config), Config.RESULTS_SECONDS)
		expect.equal(RoundStateMachine.durationFor(Phase.Waiting, Config), nil)
	end)

	it("durationFor reads the config it is given", function()
		local custom = { INTERMISSION_SECONDS = 1, ROUND_SECONDS = 2, RESULTS_SECONDS = 3 }
		expect.equal(RoundStateMachine.durationFor(Phase.Intermission, custom), 1)
		expect.equal(RoundStateMachine.durationFor(Phase.Round, custom), 2)
		expect.equal(RoundStateMachine.durationFor(Phase.Results, custom), 3)
	end)
end
