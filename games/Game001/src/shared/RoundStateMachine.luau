--[[
	RoundStateMachine
	Pure round lifecycle rules: no Roblox services, so it can be unit tested anywhere.

	Phases: Waiting -> Intermission -> Round -> Results -> Intermission ...
	The server's RoundService asks nextPhase() every tick and acts on the answer.
]]

local RoundStateMachine = {}

export type Phase = "Waiting" | "Intermission" | "Round" | "Results"

RoundStateMachine.Phase = table.freeze({
	Waiting = "Waiting" :: Phase,
	Intermission = "Intermission" :: Phase,
	Round = "Round" :: Phase,
	Results = "Results" :: Phase,
})

local Phase = RoundStateMachine.Phase

export type Context = {
	timeLeft: number?, -- seconds left in the current phase, nil when the phase is untimed
	eligibleCount: number, -- players who could join a round right now (present, not AFK, alive)
	aliveCount: number, -- participants still alive in the current round
	minPlayers: number,
}

-- Seconds the given phase lasts, or nil for an untimed phase (Waiting).
function RoundStateMachine.durationFor(phase: Phase, config: any): number?
	if phase == Phase.Intermission then
		return config.INTERMISSION_SECONDS
	elseif phase == Phase.Round then
		return config.ROUND_SECONDS
	elseif phase == Phase.Results then
		return config.RESULTS_SECONDS
	end
	return nil
end

-- Returns the phase to move to, or nil to stay in the current one.
function RoundStateMachine.nextPhase(phase: Phase, ctx: Context): Phase?
	local enoughPlayers = ctx.eligibleCount >= ctx.minPlayers
	local timeUp = ctx.timeLeft ~= nil and ctx.timeLeft <= 0

	if phase == Phase.Waiting then
		return if enoughPlayers then Phase.Intermission else nil
	elseif phase == Phase.Intermission then
		if not enoughPlayers then
			return Phase.Waiting
		end
		return if timeUp then Phase.Round else nil
	elseif phase == Phase.Round then
		-- Eligibility does not matter mid-round: toggling AFK must not end a round.
		if timeUp or ctx.aliveCount <= 0 then
			return Phase.Results
		end
		return nil
	elseif phase == Phase.Results then
		if not timeUp then
			return nil
		end
		return if enoughPlayers then Phase.Intermission else Phase.Waiting
	end

	error(string.format("RoundStateMachine: unknown phase %q", tostring(phase)))
end

return RoundStateMachine
