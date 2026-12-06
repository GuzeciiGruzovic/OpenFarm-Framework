--[[
	MemoryStore

	An in-memory store with the same interface as RobloxStore. It is used
	automatically in Studio when API access is disabled, and by the test
	suite. Values are deep-copied on every read and write to mimic real
	DataStore serialization, and writes are checked for DataStore safety.

	Store interface (every method returns ok, valueOrError and never throws):
		:GetAsync(key)
		:SetAsync(key, value)
		:UpdateAsync(key, transform(current) -> new | nil)   nil cancels the write
		:RemoveAsync(key)

	Test helpers: :FailNext(count, message), :Peek(key), :Poke(key, value),
	:GetRequestCount().
]]

local Shared = require(script.Parent.Parent.SharedModules)
local TableUtil = require(Shared.TableUtil)

local MemoryStore = {}
MemoryStore.__index = MemoryStore

function MemoryStore.new()
	return setmetatable({
		_data = {},
		_failures = 0,
		_failMessage = "MemoryStore: simulated failure",
		_requests = 0,
	}, MemoryStore)
end

function MemoryStore:_begin(): (boolean, string?)
	self._requests += 1
	if self._failures > 0 then
		self._failures -= 1
		return false, self._failMessage
	end
	return true
end

function MemoryStore:GetAsync(key: string)
	local ok, err = self:_begin()
	if not ok then
		return false, err
	end
	return true, TableUtil.deepCopy(self._data[key])
end

function MemoryStore:SetAsync(key: string, value: any)
	local ok, err = self:_begin()
	if not ok then
		return false, err
	end
	local safe, reason = TableUtil.isDataStoreSafe(value)
	if not safe then
		return false, reason
	end
	self._data[key] = TableUtil.deepCopy(value)
	return true, nil
end

function MemoryStore:UpdateAsync(key: string, transform: (any) -> any)
	local ok, err = self:_begin()
	if not ok then
		return false, err
	end
	local okTransform, result = pcall(transform, TableUtil.deepCopy(self._data[key]))
	if not okTransform then
		return false, result
	end
	if result == nil then
		return true, TableUtil.deepCopy(self._data[key])
	end
	local safe, reason = TableUtil.isDataStoreSafe(result)
	if not safe then
		return false, reason
	end
	self._data[key] = TableUtil.deepCopy(result)
	return true, TableUtil.deepCopy(result)
end

function MemoryStore:RemoveAsync(key: string)
	local ok, err = self:_begin()
	if not ok then
		return false, err
	end
	local previous = self._data[key]
	self._data[key] = nil
	return true, previous
end

--- Makes the next `count` requests fail (for testing retry logic).
function MemoryStore:FailNext(count: number, message: string?)
	self._failures = count
	if message then
		self._failMessage = message
	end
end

--- Reads a raw stored value without counting a request.
function MemoryStore:Peek(key: string)
	return TableUtil.deepCopy(self._data[key])
end

--- Writes a raw stored value without counting a request.
function MemoryStore:Poke(key: string, value: any)
	self._data[key] = TableUtil.deepCopy(value)
end

function MemoryStore:GetRequestCount(): number
	return self._requests
end

return MemoryStore
