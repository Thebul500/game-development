--[[
	RunAll
	Runs every "*.spec" ModuleScript in this folder (ServerStorage.Tests), in name order.

	Studio command bar (Edit or Play mode):
		require(game.ServerStorage.Tests.RunAll)()
	Main.server.luau also calls it at the start of a Studio playtest.

	Each spec module returns function(it, expect) and registers cases with it(name, fn).
	A spec that fails to load or set up counts as one failure, and the run keeps going.
	Only failures are printed (with the error and a traceback), then one summary line:
		[Game001][tests] N passed, M failed
	Returns ok, passed, failed.

	Nothing here waits without a limit: the only yields are TestKit's bounded
	WaitForChild calls while a spec looks for the module it tests.
]]

local PREFIX = "[Game001][tests]"
local SPEC_SUFFIX = ".spec"

-- Error handler for xpcall: keeps the message and adds where it happened.
local function withTraceback(err: any): string
	return debug.traceback(tostring(err), 2)
end

-- The spec ModuleScripts directly inside folder, sorted by name.
local function findSpecs(folder: Instance): { ModuleScript }
	local specs = {}
	for _, child in folder:GetChildren() do
		if child:IsA("ModuleScript") and string.sub(child.Name, -#SPEC_SUFFIX) == SPEC_SUFFIX then
			table.insert(specs, child)
		end
	end
	table.sort(specs, function(a, b)
		return a.Name < b.Name
	end)
	return specs
end

return function(folder: Instance?): (boolean, number, number)
	local root: Instance = folder or script.Parent
	local passed, failed = 0, 0

	local function reportFailure(specName: string, caseName: string, err: any)
		failed += 1
		warn(string.format("%s FAIL %s > %s\n%s", PREFIX, specName, caseName, tostring(err)))
	end

	local function finish(): (boolean, number, number)
		local summary = string.format("%s %d passed, %d failed", PREFIX, passed, failed)
		if failed > 0 then
			warn(summary)
		else
			print(summary)
		end
		return failed == 0, passed, failed
	end

	-- The assertion library every spec receives.
	local kitModule = root:FindFirstChild("TestKit")
	if kitModule == nil or not kitModule:IsA("ModuleScript") then
		reportFailure("TestKit", "(load)", "no TestKit ModuleScript in " .. root:GetFullName())
		return finish()
	end
	local kitOk, kit = pcall(require, kitModule)
	if not kitOk or type(kit) ~= "table" or type(kit.expect) ~= "table" then
		reportFailure("TestKit", "(load)", if kitOk then "TestKit did not return an expect table" else kit)
		return finish()
	end

	local specs = findSpecs(root)
	if #specs == 0 then
		reportFailure("RunAll", "(discover)", "no *" .. SPEC_SUFFIX .. " ModuleScripts in " .. root:GetFullName())
		return finish()
	end

	for _, module in specs do
		local specName = string.sub(module.Name, 1, -#SPEC_SUFFIX - 1)

		local loadOk, specFn = pcall(require, module)
		if not loadOk then
			reportFailure(specName, "(load)", specFn)
		elseif type(specFn) ~= "function" then
			reportFailure(specName, "(load)", "spec must return function(it, expect), got " .. typeof(specFn))
		else
			local cases = {}
			local function it(name: string, fn: () -> ())
				if type(name) ~= "string" or type(fn) ~= "function" then
					error("it(name, fn) needs a string name and a function", 2)
				end
				table.insert(cases, { name = name, fn = fn })
			end

			-- Setup errors (for example the module under test is missing) fail the spec once;
			-- any cases registered before the error still run.
			local setupOk, setupErr = xpcall(specFn, withTraceback, it, kit.expect)
			if not setupOk then
				reportFailure(specName, "(setup)", setupErr)
			elseif #cases == 0 then
				reportFailure(specName, "(setup)", "spec registered no cases")
			end

			for _, testCase in cases do
				local caseOk, caseErr = xpcall(testCase.fn, withTraceback)
				if caseOk then
					passed += 1
				else
					reportFailure(specName, testCase.name, caseErr)
				end
			end
		end
	end

	return finish()
end
