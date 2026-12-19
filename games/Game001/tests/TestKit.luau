--[[
	TestKit
	A tiny, dependency-free assertion library for Game001's unit tests, plus a helper
	that finds the module under test in the DataModel. Lives in ServerStorage.Tests.

	Every failed assertion raises an error whose message shows both values, e.g.
		ServerStorage.Tests.RoundStateMachine.spec:42: 1 of 1: expected "Intermission", got nil
	Strings are quoted, so the string "true" and the boolean true read differently.
]]

local TestKit = {}

-- How long to wait for an instance that Rojo has not created yet. Bounded, so a
-- missing module fails its spec instead of hanging the test run.
local FIND_TIMEOUT_SECONDS = 3

-- Formats a value for an error message.
local function show(value: any): string
	if type(value) == "string" then
		return string.format("%q", value)
	end
	return tostring(value)
end

-- Raises an assertion failure. Level 3 points the error at the spec line that
-- called the expect function (1 = here, 2 = the expect function, 3 = its caller).
local function fail(message: string, userMessage: any)
	if userMessage ~= nil then
		message = tostring(userMessage) .. ": " .. message
	end
	error(message, 3)
end

local expect = {}

-- Passes when actual == expected (plain Luau equality; NaN never equals itself).
function expect.equal(actual: any, expected: any, message: string?)
	if actual ~= expected then
		fail(string.format("expected %s, got %s", show(expected), show(actual)), message)
	end
end

-- Passes when actual ~= unexpected.
function expect.notEqual(actual: any, unexpected: any, message: string?)
	if actual == unexpected then
		fail(string.format("expected a value other than %s, got %s", show(unexpected), show(actual)), message)
	end
end

-- Passes for any value except nil and false.
function expect.truthy(value: any, message: string?)
	if not value then
		fail(string.format("expected a truthy value, got %s", show(value)), message)
	end
end

-- Passes only for nil and false.
function expect.falsy(value: any, message: string?)
	if value then
		fail(string.format("expected a falsy value, got %s", show(value)), message)
	end
end

-- Passes when both are numbers within epsilon (default 1e-6) of each other. NaN never passes.
function expect.near(actual: any, expected: any, epsilon: number?, message: string?)
	local eps = if epsilon ~= nil then epsilon else 1e-6
	if type(actual) ~= "number" or type(expected) ~= "number" then
		fail(string.format("expected two numbers, got %s and %s", show(actual), show(expected)), message)
	end
	if not (math.abs(actual - expected) <= eps) then
		fail(string.format("expected %s (+/- %s), got %s", show(expected), show(eps), show(actual)), message)
	end
end

-- Passes when fn raises an error. Returns the error value so a spec can inspect it.
function expect.throws(fn: any, message: string?): any
	if type(fn) ~= "function" then
		fail(string.format("expect.throws needs a function, got %s", show(fn)), message)
	end
	local ok, err = pcall(fn)
	if ok then
		fail("expected the function to throw, but it returned normally", message)
	end
	return err
end

TestKit.expect = table.freeze(expect)

--[[
	Finds a ModuleScript by service and child path, waiting at most
	FIND_TIMEOUT_SECONDS per missing step, e.g.
		TestKit.findModule("ReplicatedStorage", "Shared", "Config")
	Errors with the full path when something is missing.
]]
function TestKit.findModule(serviceName: string, ...: string): ModuleScript
	local current: Instance = game:GetService(serviceName)
	local path = serviceName
	for _, name in { ... } do
		path ..= "." .. name
		local child = current:FindFirstChild(name) or current:WaitForChild(name, FIND_TIMEOUT_SECONDS)
		if child == nil then
			error(string.format("TestKit: %s not found (has Rojo synced the project?)", path), 0)
		end
		current = child
	end
	if not current:IsA("ModuleScript") then
		error(string.format("TestKit: %s is a %s, not a ModuleScript", path, current.ClassName), 0)
	end
	return current :: ModuleScript
end

-- Finds a module with findModule and requires it.
function TestKit.requireModule(serviceName: string, ...: string): any
	return require(TestKit.findModule(serviceName, ...)) :: any
end

return table.freeze(TestKit)
