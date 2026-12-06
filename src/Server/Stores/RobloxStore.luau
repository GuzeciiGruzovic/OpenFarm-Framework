--[[
	RobloxStore

	Adapter around a Roblox GlobalDataStore that matches the store
	interface used by DataService (see MemoryStore for the interface).

	* Calls are wrapped in pcall and return ok, valueOrError.
	* Before each request it waits (up to BudgetTimeout seconds) for the
	  DataStore request budget, which avoids throttling during server
	  shutdown when many players save at once.
]]

local RobloxStore = {}
RobloxStore.__index = RobloxStore

export type RobloxStoreOptions = {
	DataStoreService: any?,
	Scope: string?,
	BudgetTimeout: number?,
}

function RobloxStore.new(name: string, options: RobloxStoreOptions?)
	local service = options and options.DataStoreService or game:GetService("DataStoreService")
	local store = service:GetDataStore(name, options and options.Scope)
	return setmetatable({
		_service = service,
		_store = store,
		_budgetTimeout = options and options.BudgetTimeout or 10,
	}, RobloxStore)
end

function RobloxStore:_awaitBudget(requestType)
	local waited = 0
	while waited < self._budgetTimeout do
		local ok, budget = pcall(self._service.GetRequestBudgetForRequestType, self._service, requestType)
		if not ok or budget >= 1 then
			return
		end
		waited += task.wait(0.25)
	end
end

function RobloxStore:GetAsync(key: string)
	self:_awaitBudget(Enum.DataStoreRequestType.GetAsync)
	return pcall(self._store.GetAsync, self._store, key)
end

function RobloxStore:SetAsync(key: string, value: any)
	self:_awaitBudget(Enum.DataStoreRequestType.SetIncrementAsync)
	return pcall(self._store.SetAsync, self._store, key, value)
end

function RobloxStore:UpdateAsync(key: string, transform: (any) -> any)
	self:_awaitBudget(Enum.DataStoreRequestType.UpdateAsync)
	return pcall(self._store.UpdateAsync, self._store, key, function(current)
		return transform(current)
	end)
end

function RobloxStore:RemoveAsync(key: string)
	self:_awaitBudget(Enum.DataStoreRequestType.SetIncrementAsync)
	return pcall(self._store.RemoveAsync, self._store, key)
end

--- Checks whether DataStores are reachable (false in Studio when
--- "Enable Studio Access to API Services" is off). Returns ok, err.
function RobloxStore.probe(name: string, options: RobloxStoreOptions?): (boolean, string?)
	local service = options and options.DataStoreService or game:GetService("DataStoreService")
	local ok, err = pcall(function()
		local store = service:GetDataStore(name)
		store:GetAsync("__openfarm_probe")
	end)
	return ok, if ok then nil else tostring(err)
end

return RobloxStore
