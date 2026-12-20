--[[
	Headless unit test runner (Lune, no Studio needed). Use tools/check.sh, or:
		rojo build -o build/Game001.rbxl && lune run tools/headless/unit build/Game001.rbxl
	Loads the built place and runs ServerStorage.Tests.RunAll from it, so the same specs
	run here and in Studio. Exits 1 if any test fails.
	Only the DataModel APIs the specs and pure modules use are provided.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local placePath = process.args[1]
if placePath == nil then
	print("usage: lune run tools/headless/unit <place.rbxl>")
	process.exit(1)
end

local game = roblox.deserializePlace(fs.readFile(placePath))

-- Everything is already in the built place, so waiting can't find anything new.
roblox.implementMethod("Instance", "WaitForChild", function(self, name)
	return self:FindFirstChild(name)
end)

local loaded = {} -- [full name] = { value = any }; Lune makes a new object per lookup, so key by path

local function requireModule(module)
	assert(typeof(module) == "Instance" and module:IsA("ModuleScript"), "require needs a ModuleScript")
	local path = module:GetFullName()
	local entry = loaded[path]
	if entry == nil then
		local chunk = luau.load(luau.compile(module.Source), {
			debugName = path,
			environment = {
				game = game,
				script = module,
				require = requireModule,
				typeof = typeof,
				warn = print,
				Vector3 = roblox.Vector3,
				CFrame = roblox.CFrame,
				Color3 = roblox.Color3,
				Enum = roblox.Enum,
			},
		})
		entry = { value = chunk() }
		loaded[path] = entry
	end
	return entry.value
end

local tests = game:GetService("ServerStorage"):FindFirstChild("Tests")
local ok = requireModule(tests:FindFirstChild("RunAll"))()
process.exit(if ok then 0 else 1)
