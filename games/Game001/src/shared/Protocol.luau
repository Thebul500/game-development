--[[
	Protocol
	The contract between server and client: player statuses and the snapshot shape
	sent on the StateChanged remote. Both sides depend on this file, so change it
	first and then update RoundService (server) and RoundHud (client) together.

	Snapshot (server -> client, Config.Remotes.STATE_CHANGED):
	{
		phase: "Waiting" | "Intermission" | "Round" | "Results",
		roundNumber: number,      -- 0 before the first round
		endsAt: number?,          -- workspace:GetServerTimeNow() value when the phase ends; nil if untimed
		aliveCount: number,       -- participants alive this round
		participantCount: number, -- players who started this round
		message: string,          -- short line for the HUD banner
		players: {                -- keyed by tostring(player.UserId)
			[string]: { status: Status, afk: boolean, streak: number },
		},
	}
]]

local Protocol = {}

export type Status = "Waiting" | "Alive" | "Eliminated" | "Survived"

Protocol.Status = table.freeze({
	Waiting = "Waiting" :: Status, -- in the lobby, not in a round
	Alive = "Alive" :: Status, -- in the arena this round
	Eliminated = "Eliminated" :: Status, -- out this round (hit, fell, reset or respawned)
	Survived = "Survived" :: Status, -- lasted until the round timer ended
})

export type PlayerEntry = { status: Status, afk: boolean, streak: number }

export type Snapshot = {
	phase: string,
	roundNumber: number,
	endsAt: number?,
	aliveCount: number,
	participantCount: number,
	message: string,
	players: { [string]: PlayerEntry },
}

-- Light shape check the client runs on every snapshot before using it.
function Protocol.isSnapshot(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	if type(value.phase) ~= "string" or type(value.message) ~= "string" then
		return false
	end
	if type(value.roundNumber) ~= "number" or type(value.aliveCount) ~= "number" then
		return false
	end
	if type(value.participantCount) ~= "number" then
		return false
	end
	if value.endsAt ~= nil and type(value.endsAt) ~= "number" then
		return false
	end
	return type(value.players) == "table"
end

function Protocol.playerKey(player: Player): string
	return tostring(player.UserId)
end

return table.freeze(Protocol)
