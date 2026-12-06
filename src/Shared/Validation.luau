--[[
	Validation

	Composable validators for untrusted input (remote payloads) and for
	configuration tables. A validator is a function:

		validator(value, path?) -> (ok: boolean, err: string?)

	Build complex schemas from small pieces:

		local V = Validation
		local PlantPayload = V.object({
			PlotId = V.integer({ min = 1, max = 64 }),
			SeedId = V.identifier(),
		})
		local ok, err = PlantPayload(payload, "payload")
		-- err: "payload.PlotId: expected integer, got string"

	Every number validator rejects NaN and infinity. String validators
	reject invalid UTF-8 and enforce a length limit by default, and object
	validators reject unexpected keys by default (strict).
]]

export type Validator = (value: any, path: string?) -> (boolean, string?)

local Validation = {}

local DEFAULT_MAX_STRING = 200

local function describe(value: any): string
	local kind = typeof(value)
	if kind == "number" then
		if value ~= value then
			return "NaN"
		elseif value == math.huge or value == -math.huge then
			return "infinity"
		end
	end
	return kind
end

local function fail(path: string?, message: string): (boolean, string)
	return false, string.format("%s: %s", path or "value", message)
end

--- True for numbers that are neither NaN nor infinite.
function Validation.isFiniteNumber(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

--- True for finite whole numbers.
function Validation.isInteger(value: any): boolean
	return Validation.isFiniteNumber(value) and math.floor(value) == value
end

export type StringOptions = { minLength: number?, maxLength: number?, pattern: string? }

--- Validates a UTF-8 string. Defaults: maxLength = 200.
function Validation.string(options: StringOptions?): Validator
	local minLength = options and options.minLength or 0
	local maxLength = options and options.maxLength or DEFAULT_MAX_STRING
	local pattern = options and options.pattern
	return function(value, path)
		if type(value) ~= "string" then
			return fail(path, "expected string, got " .. describe(value))
		end
		local length = utf8.len(value)
		if length == nil then
			return fail(path, "string is not valid UTF-8")
		end
		if length < minLength then
			return fail(path, string.format("string shorter than %d characters", minLength))
		end
		if length > maxLength then
			return fail(path, string.format("string longer than %d characters", maxLength))
		end
		if pattern and not string.find(value, pattern) then
			return fail(path, "string has an invalid format")
		end
		return true
	end
end

--- Validates an identifier such as an item or crop id:
--- letters, digits, underscores and dashes, starting with a letter or underscore.
function Validation.identifier(maxLength: number?): Validator
	return Validation.string({ minLength = 1, maxLength = maxLength or 64, pattern = "^[%a_][%w_%-]*$" })
end

export type NumberOptions = { min: number?, max: number? }

local function rangeCheck(value: number, path: string?, options: NumberOptions?): (boolean, string?)
	if options then
		if options.min and value < options.min then
			return fail(path, string.format("must be >= %s", tostring(options.min)))
		end
		if options.max and value > options.max then
			return fail(path, string.format("must be <= %s", tostring(options.max)))
		end
	end
	return true
end

--- Validates a finite number, optionally within [min, max].
function Validation.number(options: NumberOptions?): Validator
	return function(value, path)
		if not Validation.isFiniteNumber(value) then
			return fail(path, "expected finite number, got " .. describe(value))
		end
		return rangeCheck(value, path, options)
	end
end

--- Validates a finite whole number, optionally within [min, max].
function Validation.integer(options: NumberOptions?): Validator
	return function(value, path)
		if not Validation.isInteger(value) then
			return fail(path, "expected integer, got " .. describe(value))
		end
		return rangeCheck(value, path, options)
	end
end

--- Validates a boolean.
function Validation.boolean(): Validator
	return function(value, path)
		if type(value) ~= "boolean" then
			return fail(path, "expected boolean, got " .. describe(value))
		end
		return true
	end
end

--- Accepts exactly `expected`.
function Validation.literal(expected: any): Validator
	return function(value, path)
		if value ~= expected then
			return fail(path, "expected " .. tostring(expected))
		end
		return true
	end
end

--- Accepts one of the listed values.
function Validation.enum(values: { any }): Validator
	local lookup = {}
	for _, value in values do
		lookup[value] = true
	end
	return function(value, path)
		if lookup[value] == nil then
			return fail(path, "value is not one of the allowed options")
		end
		return true
	end
end

--- Accepts nil, otherwise defers to `validator`.
function Validation.optional(validator: Validator): Validator
	return function(value, path)
		if value == nil then
			return true
		end
		return validator(value, path)
	end
end

--- Accepts a value that passes at least one validator.
function Validation.oneOf(...: Validator): Validator
	local validators = { ... }
	return function(value, path)
		local lastError
		for _, validator in validators do
			local ok, err = validator(value, path)
			if ok then
				return true
			end
			lastError = err
		end
		return false, lastError or fail(path, "no validator matched")
	end
end

export type ArrayOptions = { minLength: number?, maxLength: number? }

--- Validates a dense array whose elements pass `itemValidator`.
--- Defaults: maxLength = 100.
function Validation.array(itemValidator: Validator, options: ArrayOptions?): Validator
	local minLength = options and options.minLength or 0
	local maxLength = options and options.maxLength or 100
	return function(value, path)
		if type(value) ~= "table" then
			return fail(path, "expected array, got " .. describe(value))
		end
		local count = 0
		for key in value do
			if type(key) ~= "number" then
				return fail(path, "array has a non-numeric key")
			end
			count += 1
		end
		if count < minLength then
			return fail(path, string.format("array needs at least %d items", minLength))
		end
		if count > maxLength then
			return fail(path, string.format("array has more than %d items", maxLength))
		end
		for index = 1, count do
			local item = value[index]
			if item == nil then
				return fail(path, "array is sparse")
			end
			local ok, err = itemValidator(item, string.format("%s[%d]", path or "value", index))
			if not ok then
				return false, err
			end
		end
		return true
	end
end

export type ObjectOptions = { strict: boolean? }

--- Validates a table with string keys. In strict mode (the default) any
--- key not listed in `shape` is rejected.
function Validation.object(shape: { [string]: Validator }, options: ObjectOptions?): Validator
	local strict = not (options and options.strict == false)
	return function(value, path)
		local base = path or "value"
		if type(value) ~= "table" then
			return fail(path, "expected table, got " .. describe(value))
		end
		if strict then
			for key in value do
				if type(key) ~= "string" or shape[key] == nil then
					return fail(path, "unexpected key " .. tostring(key))
				end
			end
		end
		for key, validator in shape do
			local ok, err = validator(value[key], base .. "." .. key)
			if not ok then
				return false, err
			end
		end
		return true
	end
end

--- Validates a dictionary whose keys and values pass the given validators.
function Validation.map(keyValidator: Validator, valueValidator: Validator, maxEntries: number?): Validator
	local limit = maxEntries or 200
	return function(value, path)
		local base = path or "value"
		if type(value) ~= "table" then
			return fail(path, "expected table, got " .. describe(value))
		end
		local count = 0
		for key, item in value do
			count += 1
			if count > limit then
				return fail(path, string.format("more than %d entries", limit))
			end
			local okKey, keyErr = keyValidator(key, base .. "<key>")
			if not okKey then
				return false, keyErr
			end
			local okValue, valueErr = valueValidator(item, base .. "." .. tostring(key))
			if not okValue then
				return false, valueErr
			end
		end
		return true
	end
end

--- Accepts any value (use sparingly; prefer explicit validators).
function Validation.any(): Validator
	return function()
		return true
	end
end

--- Runs a validator and raises an error on failure. Useful for config.
function Validation.assert(validator: Validator, value: any, path: string?)
	local ok, err = validator(value, path)
	if not ok then
		error(err, 2)
	end
	return value
end

return Validation
