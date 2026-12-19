--[[
	ClientNet
	Finds the RemoteEvents the server creates at runtime in
	ReplicatedStorage[Config.Remotes.FOLDER_NAME]. Because they are made by a server
	script (not synced by Rojo), the client must wait for them; every wait has a
	timeout so a missing server script produces a clear [Game001] warning instead of
	Roblox's generic "Infinite yield possible" message.

	ClientNet.waitForRemotes() -> { stateChanged, requestSnapshot, setAfk }? (nil if missing)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ClientNet = {}

-- First wait: long enough for a slow server start; after this we warn but keep waiting.
local FIRST_WARNING_SECONDS = 15
-- Second wait: after this we give up and the HUD tells the player to rejoin.
local GIVE_UP_SECONDS = 60

-- Waits for parent[childName], warning once if it is slow and again if it never appears.
local function waitForChildPatiently(parent: Instance, childName: string): Instance?
	local child = parent:WaitForChild(childName, FIRST_WARNING_SECONDS)
	if child ~= nil then
		return child
	end

	warn(
		string.format(
			"[Game001] Still waiting for %s.%s after %d s. Is the server script running?",
			parent:GetFullName(),
			childName,
			FIRST_WARNING_SECONDS
		)
	)

	child = parent:WaitForChild(childName, GIVE_UP_SECONDS)
	if child == nil then
		warn(
			string.format(
				"[Game001] Gave up waiting for %s.%s. The HUD will not update.",
				parent:GetFullName(),
				childName
			)
		)
	end
	return child
end

local function findRemoteEvent(folder: Instance, remoteName: string): RemoteEvent?
	local remote = waitForChildPatiently(folder, remoteName)
	if remote == nil then
		return nil
	end
	if not remote:IsA("RemoteEvent") then
		warn(
			string.format(
				"[Game001] %s is a %s, expected a RemoteEvent.",
				remote:GetFullName(),
				remote.ClassName
			)
		)
		return nil
	end
	return remote :: RemoteEvent
end

-- Yields until all three remotes exist. Returns nil (after warning) if any is missing.
function ClientNet.waitForRemotes()
	local remoteNames = Config.Remotes

	local folder = waitForChildPatiently(ReplicatedStorage, remoteNames.FOLDER_NAME)
	if folder == nil then
		return nil
	end

	local stateChanged = findRemoteEvent(folder, remoteNames.STATE_CHANGED)
	local requestSnapshot = findRemoteEvent(folder, remoteNames.REQUEST_SNAPSHOT)
	local setAfk = findRemoteEvent(folder, remoteNames.SET_AFK)
	if stateChanged == nil or requestSnapshot == nil or setAfk == nil then
		return nil
	end

	return {
		stateChanged = stateChanged,
		requestSnapshot = requestSnapshot,
		setAfk = setAfk,
	}
end

return ClientNet
