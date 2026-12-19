--[[
	Validate.spec
	Unit tests for ServerScriptService.Server.Validate, the type checks the server runs
	on every remote payload: booleans, finite numbers (NaN and +/-inf rejected), the
	empty RequestSnapshot payload and the one-boolean SetAfk payload, including extra
	arguments, a lone nil and look-alike strings such as "true". Run by RunAll.
]]

local TestKit = require(script.Parent.TestKit)

return function(it, expect)
	local Validate = TestKit.requireModule("ServerScriptService", "Server", "Validate")

	local NAN = 0 / 0
	local INF = math.huge

	it("isBoolean accepts true and false", function()
		expect.equal(Validate.isBoolean(true), true, "true")
		expect.equal(Validate.isBoolean(false), true, "false")
	end)

	it("isBoolean rejects everything else", function()
		expect.equal(Validate.isBoolean(nil), false, "nil")
		expect.equal(Validate.isBoolean(0), false, "0")
		expect.equal(Validate.isBoolean(1), false, "1")
		expect.equal(Validate.isBoolean("true"), false, 'string "true"')
		expect.equal(Validate.isBoolean("false"), false, 'string "false"')
		expect.equal(Validate.isBoolean({}), false, "table")
		expect.equal(Validate.isBoolean(function() end), false, "function")
	end)

	it("isFiniteNumber accepts ordinary numbers", function()
		expect.equal(Validate.isFiniteNumber(0), true, "0")
		expect.equal(Validate.isFiniteNumber(-5), true, "-5")
		expect.equal(Validate.isFiniteNumber(3.25), true, "3.25")
		expect.equal(Validate.isFiniteNumber(1e308), true, "1e308")
	end)

	it("isFiniteNumber rejects NaN and infinities", function()
		expect.equal(Validate.isFiniteNumber(NAN), false, "NaN (0/0)")
		expect.equal(Validate.isFiniteNumber(INF), false, "math.huge")
		expect.equal(Validate.isFiniteNumber(-INF), false, "-math.huge")
	end)

	it("isFiniteNumber rejects non-numbers", function()
		expect.equal(Validate.isFiniteNumber(nil), false, "nil")
		expect.equal(Validate.isFiniteNumber("1"), false, 'string "1"')
		expect.equal(Validate.isFiniteNumber(true), false, "true")
		expect.equal(Validate.isFiniteNumber({}), false, "table")
	end)

	it("isEmptyPayload is true only for zero arguments", function()
		expect.equal(Validate.isEmptyPayload(), true, "no args")
		expect.equal(Validate.isEmptyPayload(nil), false, "one nil arg")
		expect.equal(Validate.isEmptyPayload(nil, nil), false, "two nil args")
		expect.equal(Validate.isEmptyPayload(false), false, "false")
		expect.equal(Validate.isEmptyPayload(1), false, "1")
		expect.equal(Validate.isEmptyPayload("x"), false, '"x"')
		expect.equal(Validate.isEmptyPayload({}), false, "table")
	end)

	it("isSetAfkPayload accepts exactly one boolean", function()
		expect.equal(Validate.isSetAfkPayload(true), true, "true")
		expect.equal(Validate.isSetAfkPayload(false), true, "false")
	end)

	it("isSetAfkPayload rejects missing, wrong-typed and extra arguments", function()
		expect.equal(Validate.isSetAfkPayload(), false, "no args")
		expect.equal(Validate.isSetAfkPayload(nil), false, "nil")
		expect.equal(Validate.isSetAfkPayload("true"), false, 'string "true"')
		expect.equal(Validate.isSetAfkPayload(1), false, "1")
		expect.equal(Validate.isSetAfkPayload(0), false, "0")
		expect.equal(Validate.isSetAfkPayload(NAN), false, "NaN")
		expect.equal(Validate.isSetAfkPayload({}), false, "table")
		expect.equal(Validate.isSetAfkPayload({ true }), false, "table holding true")
		expect.equal(Validate.isSetAfkPayload(true, true), false, "two booleans")
		expect.equal(Validate.isSetAfkPayload(true, "extra"), false, "boolean plus string")
		expect.equal(Validate.isSetAfkPayload(true, nil), false, "boolean plus trailing nil")
		expect.equal(Validate.isSetAfkPayload(nil, true), false, "nil then boolean")
	end)
end
