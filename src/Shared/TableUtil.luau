--[[
	TableUtil

	Table helpers used across the framework: deep copy/freeze/equality,
	template reconciliation for saved data, and a DataStore-safety check
	that rejects values Roblox cannot persist (NaN, Instances, mixed tables).
]]

local TableUtil = {}

--- Recursively copies a table. Non-table values are returned as-is.
--- Metatables are not copied.
function TableUtil.deepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, item in value :: any do
		copy[TableUtil.deepCopy(key)] = TableUtil.deepCopy(item)
	end
	return copy :: any
end

--- Recursively freezes a table (and every nested table) in place.
function TableUtil.deepFreeze<T>(value: T): T
	if type(value) == "table" and not table.isfrozen(value :: any) then
		for _, item in value :: any do
			TableUtil.deepFreeze(item)
		end
		table.freeze(value :: any)
	end
	return value
end

--- Structural equality for plain data.
function TableUtil.deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for key, value in a do
		if not TableUtil.deepEqual(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

--- Fills keys that are missing in `target` with deep copies from
--- `template`, recursing into nested tables. Existing values are never
--- overwritten. Returns `target`.
function TableUtil.reconcile(target: { [any]: any }, template: { [any]: any })
	for key, templateValue in template do
		local current = target[key]
		if current == nil then
			target[key] = TableUtil.deepCopy(templateValue)
		elseif type(current) == "table" and type(templateValue) == "table" then
			TableUtil.reconcile(current, templateValue)
		end
	end
	return target
end

--- Number of keys in a table.
function TableUtil.count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

--- Sorted array of a table's keys (keys are compared as strings).
function TableUtil.keys(t: { [any]: any }): { any }
	local keys = {}
	for key in t do
		table.insert(keys, key)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	return keys
end

--- Shallow merge: returns a new table with `b`'s keys layered over `a`'s.
function TableUtil.merge(a: { [any]: any }, b: { [any]: any }?)
	local result = table.clone(a)
	if b then
		for key, value in b do
			result[key] = value
		end
	end
	return result
end

local MAX_DEPTH = 32

local function isArray(t: { [any]: any }): (boolean, number)
	local count = 0
	for _ in t do
		count += 1
	end
	for index = 1, count do
		if t[index] == nil then
			return false, count
		end
	end
	return true, count
end

local function checkSafe(value: any, path: string, depth: number, seen: { [any]: boolean }): (boolean, string?)
	local kind = type(value)
	if kind == "nil" or kind == "boolean" or kind == "string" then
		return true
	end
	if kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return false, path .. ": number must be finite"
		end
		return true
	end
	if kind ~= "table" then
		return false, string.format("%s: type '%s' cannot be saved", path, typeof(value))
	end
	if depth > MAX_DEPTH then
		return false, path .. ": nesting is too deep"
	end
	if seen[value] then
		return false, path .. ": cyclic reference"
	end
	if getmetatable(value) ~= nil then
		return false, path .. ": tables with metatables cannot be saved"
	end
	seen[value] = true

	local array, count = isArray(value)
	if not array and count > 0 then
		for key in value do
			if type(key) ~= "string" then
				seen[value] = nil
				return false, string.format("%s: mixed or sparse table (key %s); use string keys", path, tostring(key))
			end
		end
	end

	for key, item in value do
		local ok, err = checkSafe(item, path .. "." .. tostring(key), depth + 1, seen)
		if not ok then
			seen[value] = nil
			return false, err
		end
	end
	seen[value] = nil
	return true
end

--- Returns true when `value` can be stored in a Roblox DataStore without
--- being silently altered: finite numbers, strings, booleans, and tables
--- that are either dense arrays or string-keyed dictionaries.
function TableUtil.isDataStoreSafe(value: any, path: string?): (boolean, string?)
	return checkSafe(value, path or "data", 0, {})
end

return TableUtil
