--[[
	Analytics
	Safe server-side wrappers over AnalyticsService: the onboarding funnel (each step once
	per player per server) and custom events for eliminations and survivals.
	Every engine call runs inside pcall and nothing here ever errors, so analytics can never
	break play. Turn it all off with Config.ANALYTICS_ENABLED = false.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

-- Onboarding funnel steps, numbered in the order a new player should reach them.
local FunnelStep = table.freeze({
	Joined = 1,
	FirstRoundStarted = 2,
	FirstRoundEnded = 3,
	SecondRoundStarted = 4,
	FirstSurvive = 5,
})

local Analytics = {}

local service: AnalyticsService? = nil
-- [Player] = { steps: { [number]: true }, roundsStarted: number, roundsEnded: number }
local progress = {}
local initialized = false

local function isEnabled(): boolean
	return Config.ANALYTICS_ENABLED == true and service ~= nil
end

-- Runs fn inside pcall; failures are only logged in DEBUG so a broken service can't spam Output.
local function safely(label: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok and Config.DEBUG then
		warn(string.format("[Game001] Analytics: %s failed: %s", label, tostring(err)))
	end
end

-- Custom fields for round events. Keys are the Enum.AnalyticsCustomFieldKeys names
-- ("CustomField01"...): 01 = elimination cause, 02 = round modifier id.
local function roundFields(cause: string?, modifierId: string?): { [string]: string }
	local fields = {}
	if cause ~= nil then
		fields[Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = tostring(cause)
	end
	if type(modifierId) == "string" then
		fields[Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = modifierId
	end
	return fields
end

local function logFunnelStep(player: Player, stepName: string)
	local record = progress[player]
	local step = FunnelStep[stepName]
	if record == nil or record.steps[step] then
		return
	end
	record.steps[step] = true
	safely(stepName, function()
		service:LogOnboardingFunnelStepEvent(player, step, stepName)
	end)
end

local function onPlayerAdded(player: Player)
	if progress[player] ~= nil then
		return
	end
	progress[player] = { steps = {}, roundsStarted = 0, roundsEnded = 0 }
	logFunnelStep(player, "Joined")
end

function Analytics.init()
	if initialized then
		return
	end
	initialized = true
	if not Config.ANALYTICS_ENABLED then
		return
	end
	local ok, result = pcall(function()
		return game:GetService("AnalyticsService")
	end)
	if not ok then
		warn("[Game001] Analytics: AnalyticsService unavailable; analytics disabled")
		return
	end
	service = result

	Players.PlayerAdded:Connect(function(player)
		safely("PlayerAdded", function()
			onPlayerAdded(player)
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		progress[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		safely("PlayerAdded", function()
			onPlayerAdded(player)
		end)
	end
end

-- Call when a player is placed in the arena at the start of a round.
function Analytics.roundStarted(player: Player)
	if not isEnabled() then
		return
	end
	safely("roundStarted", function()
		local record = progress[player]
		if record == nil then
			return
		end
		record.roundsStarted += 1
		if record.roundsStarted == 1 then
			logFunnelStep(player, "FirstRoundStarted")
		elseif record.roundsStarted == 2 then
			logFunnelStep(player, "SecondRoundStarted")
		end
	end)
end

-- Call for every participant still in the server when a round ends. `modifierId` is the
-- round's modifier (recorded as a custom field on RoundSurvived).
function Analytics.roundEnded(player: Player, survived: boolean, modifierId: string?)
	if not isEnabled() then
		return
	end
	safely("roundEnded", function()
		local record = progress[player]
		if record == nil then
			return
		end
		record.roundsEnded += 1
		if record.roundsEnded == 1 then
			logFunnelStep(player, "FirstRoundEnded")
		end
		if survived then
			logFunnelStep(player, "FirstSurvive")
			service:LogCustomEvent(player, "RoundSurvived", 1, roundFields(nil, modifierId))
		end
	end)
end

-- cause: "meteor", "fell", "reset", "respawned" or "left". The event's value is the
-- seconds the player lasted in the round (1 when unknown). `modifierId` is the round's modifier.
function Analytics.eliminated(player: Player, cause: string, secondsSurvived: number?, modifierId: string?)
	if not isEnabled() then
		return
	end
	safely("eliminated", function()
		local value = if type(secondsSurvived) == "number" and secondsSurvived >= 0
			then math.round(secondsSurvived)
			else 1
		-- Verify in Studio that cause and modifier show as breakdowns in the Analytics dashboard.
		service:LogCustomEvent(player, "Eliminated", value, roundFields(cause, modifierId))
	end)
end

return Analytics
