--[[
	Main (server entry point)
	Starts every server service in dependency order, then the round loop. A failure names
	the step that broke. In Studio playtests it also runs the unit tests from ServerStorage.Tests.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local Server = script.Parent

-- Runs one startup step; on failure stops startup with an error that names the step.
local function startStep(name: string, fn: () -> ())
	local ok, err = xpcall(fn, debug.traceback)
	if not ok then
		error(string.format("[Game001] Server startup failed at step %q:\n%s", name, tostring(err)), 0)
	end
end

local RoundService -- required in its own step below, then started at the end

startStep("Net", function()
	require(Server.Net).init()
end)
startStep("PlayerStatusService", function()
	require(Server.PlayerStatusService).init()
end)
startStep("ArenaService", function()
	require(Server.ArenaService).init()
end)
startStep("Analytics", function()
	require(Server.Analytics).init()
end)
startStep("HazardService", function()
	-- Meteor hits go straight to RoundService.eliminate. Required here (not at the top) so a
	-- broken RoundService is reported under its own step name below.
	require(Server.HazardService).init(function(player, cause)
		RoundService.eliminate(player, cause)
	end)
end)
startStep("RoundService", function()
	RoundService = require(Server.RoundService)
	RoundService.init()
end)
startStep("RoundService.start", function()
	RoundService.start()
end)

if RunService:IsStudio() and Config.RUN_TESTS_IN_STUDIO then
	local tests = ServerStorage:FindFirstChild("Tests")
	local runAll = if tests then tests:FindFirstChild("RunAll") else nil
	if runAll ~= nil and runAll:IsA("ModuleScript") then
		task.spawn(function()
			local ok, result = pcall(function()
				return require(runAll)()
			end)
			if not ok then
				warn("[Game001] Unit tests could not run: " .. tostring(result))
			elseif result == false then
				warn("[Game001] Unit tests reported failures (see the [Game001][tests] lines above)")
			end
		end)
	end
end
