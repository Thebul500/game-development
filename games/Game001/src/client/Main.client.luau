--[[
	Main (LocalScript)
	Client entry point for Game001. Builds the HUD, finds the server's remotes,
	shows every valid snapshot the server sends, and forwards the sit-out toggle.

	The client is display only: it never decides game state. It sends just two
	requests, both checked and rate limited on the server:
	  RequestSnapshot()       -- no arguments
	  SetAfk(isAfk: boolean)  -- exactly one boolean
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Protocol = require(Shared:WaitForChild("Protocol"))

local ClientNet = require(script.Parent:WaitForChild("ClientNet"))
local RoundHud = require(script.Parent:WaitForChild("RoundHud"))

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

-- Filled in once the server's remotes exist; the HUD ignores the toggle until the
-- first snapshot arrives, which can only happen after this is set.
local remotes = nil

local function requestSnapshot()
	if remotes ~= nil then
		-- No arguments: the server rejects anything else.
		remotes.requestSnapshot:FireServer()
	end
end

-- Build the HUD first so the player sees "Connecting..." while we wait for the server.
local hud = RoundHud.new(playerGui, Protocol.playerKey(localPlayer), {
	-- desiredAfk is `not` the afk value from the latest snapshot (computed in RoundHud).
	onAfkToggleRequested = function(desiredAfk: boolean)
		if remotes ~= nil and type(desiredAfk) == "boolean" then
			remotes.setAfk:FireServer(desiredAfk)
		end
	end,
	-- No confirming snapshot came back in time: ask for a fresh one to resync.
	onAfkPendingTimedOut = requestSnapshot,
})

remotes = ClientNet.waitForRemotes()
if remotes == nil then
	-- ClientNet has already warned with the missing remote's name.
	hud:showConnectionMessage("Can't reach the game server. Try rejoining.")
	return
end

local stateChangedConnection = remotes.stateChanged.OnClientEvent:Connect(function(snapshot)
	-- Drop anything that is not a well-formed snapshot (quietly unless debugging).
	if not Protocol.isSnapshot(snapshot) then
		if Config.DEBUG then
			warn("[Game001] Ignored a malformed snapshot from StateChanged.")
		end
		return
	end
	-- pcall so a HUD bug shows a warning instead of breaking all future updates.
	local ok, err = pcall(hud.applySnapshot, hud, snapshot)
	if not ok then
		warn("[Game001] HUD failed to apply snapshot: " .. tostring(err))
	end
end)

-- If the HUD is ever destroyed, stop listening so nothing holds on to it.
hud:onDestroyed(function()
	stateChangedConnection:Disconnect()
end)

-- Ask for the current state once, now that we are listening for the answer.
local ok, err = pcall(requestSnapshot)
if not ok then
	warn("[Game001] Could not request the first snapshot: " .. tostring(err))
end
