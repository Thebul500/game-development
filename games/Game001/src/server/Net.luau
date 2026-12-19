--[[
	Net
	Owns the game's RemoteEvents. Creates the remotes folder in ReplicatedStorage and
	guards every client request: per-player rate limit first, then a payload validator,
	then the handler inside pcall. Bad or spammy requests are dropped quietly.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local RateLimiter = require(script.Parent.RateLimiter)

local REMOTE_NAMES = {
	Config.Remotes.STATE_CHANGED,
	Config.Remotes.REQUEST_SNAPSHOT,
	Config.Remotes.SET_AFK,
}

local Net = {}

local remotes = {} -- [name] = RemoteEvent
local limiters = {} -- every RateLimiter made by onClientEvent, so leaving players can be forgotten
local initialized = false

local function debugLog(message: string)
	if Config.DEBUG then
		print("[Game001][Net] " .. message)
	end
end

local function getRemote(name: string): RemoteEvent
	local remote = remotes[name]
	if remote == nil then
		error(string.format("[Game001] Net: unknown remote %q (was Net.init called?)", tostring(name)), 3)
	end
	return remote
end

-- Server time is shared by every server script and never jumps backwards in normal play.
local function serverClock(): number
	return Workspace:GetServerTimeNow()
end

function Net.init()
	if initialized then
		return
	end
	initialized = true

	local folder = ReplicatedStorage:FindFirstChild(Config.Remotes.FOLDER_NAME)
	local isNewFolder = folder == nil
	if isNewFolder then
		folder = Instance.new("Folder")
		folder.Name = Config.Remotes.FOLDER_NAME
	end

	for _, name in REMOTE_NAMES do
		local remote = folder:FindFirstChild(name)
		if remote == nil then
			remote = Instance.new("RemoteEvent")
			remote.Name = name
			remote.Parent = folder
		elseif not remote:IsA("RemoteEvent") then
			error(string.format("[Game001] Net: %s.%s exists but is a %s, not a RemoteEvent", folder.Name, name, remote.ClassName))
		end
		remotes[name] = remote
	end

	-- Parent the folder last, so clients never see it without its remotes.
	if isNewFolder then
		folder.Parent = ReplicatedStorage
	end

	Players.PlayerRemoving:Connect(function(player)
		for _, limiter in limiters do
			limiter:forget(player.UserId)
		end
	end)
end

-- Listens to a client -> server remote. `validator(...)` receives the client's arguments
-- (not the player) and must return true; `handler(player, ...)` runs only after that.
function Net.onClientEvent(name: string, validator: (...any) -> boolean, handler: (Player, ...any) -> ())
	local remote = getRemote(name)
	local limits = Config.RateLimits[name]
	if limits == nil then
		error(string.format("[Game001] Net: Config.RateLimits has no entry for %q", name), 2)
	end
	local limiter = RateLimiter.new(limits.capacity, limits.refillPerSecond, serverClock)
	table.insert(limiters, limiter)

	return remote.OnServerEvent:Connect(function(player, ...)
		-- A request that arrives after the player left would leave a bucket behind.
		if player.Parent == nil then
			return
		end
		if not limiter:allow(player.UserId) then
			debugLog(string.format("rate limited %s from %s", name, player.Name))
			return
		end
		local validated, isValid = pcall(validator, ...)
		if not (validated and isValid == true) then
			debugLog(string.format("dropped bad %s payload from %s", name, player.Name))
			return
		end
		local ok, err = pcall(handler, player, ...)
		if not ok then
			warn(string.format("[Game001] Net: %s handler failed for %s: %s", name, player.Name, tostring(err)))
		end
	end)
end

function Net.fireAll(name: string, ...: any)
	getRemote(name):FireAllClients(...)
end

function Net.fireClient(name: string, player: Player, ...: any)
	if player.Parent == nil then
		return -- left already; FireClient would error
	end
	getRemote(name):FireClient(player, ...)
end

return Net
