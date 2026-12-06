--[[
	DataService

	Loads, saves and protects player data.

	* Session locking: each saved record carries the JobId of the server
	  that owns it. Another server can't load the record until the owner
	  releases it (on leave) or the lock goes stale (crashed server). This
	  prevents item-duplication through fast server hopping.
	* Versioned schema with ordered migrations.
	* Template reconciliation: keys added to the template appear in old saves.
	* Retries with linear backoff, autosave, release on leave and save-all on
	  shutdown (BindToClose).
	* Every save is checked with TableUtil.isDataStoreSafe first, so a bug
	  that puts an Instance or NaN into data is reported instead of being
	  silently written.

	Stored record format (per player key):
		{ Data = <player data>, Session = { JobId, Time } | nil, SavedAt = unix }
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local Signal = require(Shared.Signal)
local TableUtil = require(Shared.TableUtil)

local DataService = {}
DataService.__index = DataService

export type Profile = {
	Player: any,
	UserId: number,
	Key: string,
	Data: { [string]: any },
	IsNew: boolean,
	Dirty: boolean,
	Released: boolean,
	LoadedAt: number,
	LastSaved: number,
	LockTime: number,
}

export type DataServiceOptions = {
	Store: any?,
	Config: any, -- the DataStore config section
	Template: { [string]: any }?,
	Version: number?,
	Migrations: { [number]: (data: any) -> any }?,
	Now: () -> number,
	Wait: ((number) -> any)?,
	JobId: string,
	Bus: any?,
	Kick: ((player: any, message: string) -> ())?,
}

function DataService.new(options: DataServiceOptions)
	assert(type(options) == "table", "DataService.new expects options")
	assert(type(options.Now) == "function", "DataService needs a Now function")
	assert(type(options.JobId) == "string", "DataService needs a JobId string")
	return setmetatable({
		_store = options.Store,
		_config = options.Config,
		_template = options.Template or {},
		_version = options.Version or 1,
		_migrations = options.Migrations or {},
		_now = options.Now,
		_wait = options.Wait or task.wait,
		_jobId = options.JobId,
		_bus = options.Bus,
		_kick = options.Kick,
		_profiles = {},
		_loading = {},
		_closing = false,

		ProfileLoaded = Signal.new(), -- (player, profile)
		BeforeSave = Signal.new(), -- (player, profile) handlers must not yield
		ProfileReleased = Signal.new(), -- (player, profile)
		Changed = Signal.new(), -- (player, domain)
		SaveFailed = Signal.new(), -- (player, errorMessage)
		SessionLost = Signal.new(), -- (player)
	}, DataService)
end

function DataService:_emit(name: string, ...)
	if self._bus then
		self._bus:Emit(name, ...)
	end
end

function DataService:SetStore(store)
	self._store = store
end

function DataService:SetTemplate(template: { [string]: any })
	self._template = TableUtil.deepCopy(template)
end

function DataService:GetTemplate()
	return TableUtil.deepCopy(self._template)
end

--- DataStore key for a user id.
function DataService:GetKey(userId: number): string
	return self._config.KeyPrefix .. tostring(userId)
end

-- Loading -------------------------------------------------------------------

function DataService:_tryAcquire(key: string)
	local acquired, lockedBy
	local ok, err = self._store:UpdateAsync(key, function(stored)
		acquired, lockedBy = nil, nil
		local record = if type(stored) == "table" then stored else {}
		local session = record.Session
		local now = self._now()
		if
			type(session) == "table"
			and session.JobId ~= self._jobId
			and now - (tonumber(session.Time) or 0) < self._config.SessionLockTimeout
		then
			lockedBy = session
			return nil
		end
		record.Session = { JobId = self._jobId, Time = now }
		acquired = record
		return record
	end)
	if not ok then
		return nil, Errors.DataError, tostring(err)
	end
	if lockedBy or not acquired then
		return nil, Errors.SessionLocked
	end
	return acquired
end

function DataService:_migrate(data)
	local version = tonumber(data.Version) or 1
	if version > self._version then
		return nil, string.format("saved data version %d is newer than this server (%d)", version, self._version)
	end
	while version < self._version do
		local migrate = self._migrations[version]
		if type(migrate) ~= "function" then
			return nil, string.format("no migration registered for version %d", version)
		end
		local ok, result = pcall(migrate, data)
		if not ok then
			return nil, string.format("migration from version %d failed: %s", version, tostring(result))
		end
		if type(result) == "table" then
			data = result
		end
		version += 1
		data.Version = version
	end
	data.Version = version
	return data
end

function DataService:_releaseLockOnly(key: string)
	self._store:UpdateAsync(key, function(stored)
		if type(stored) ~= "table" or type(stored.Session) ~= "table" or stored.Session.JobId ~= self._jobId then
			return nil
		end
		stored.Session = nil
		return stored
	end)
end

--- Loads (and session-locks) a player's data. Yields. Returns the profile,
--- or nil plus an error code (Errors.SessionLocked or Errors.DataError).
function DataService:LoadProfile(player): (Profile?, string?)
	assert(self._store, "DataService: no store configured")
	local existing = self._profiles[player]
	if existing then
		return existing
	end
	if self._loading[player] then
		return nil, Errors.NotLoaded
	end
	if self._closing then
		return nil, Errors.DataError
	end

	self._loading[player] = true
	local key = self:GetKey(player.UserId)
	local lastError, lastDetail = Errors.DataError, nil

	for attempt = 1, self._config.LoadRetries do
		local record, err, detail = self:_tryAcquire(key)
		if record then
			local isNew = record.Data == nil
			local data = if isNew then TableUtil.deepCopy(self._template) else record.Data
			if isNew then
				data.Version = self._version
			end
			local migrated, migrateError = self:_migrate(data)
			if not migrated then
				warn(string.format("[OpenFarm] could not load data for %s: %s", tostring(player.Name), migrateError))
				self:_releaseLockOnly(key)
				self._loading[player] = nil
				return nil, Errors.DataError
			end
			TableUtil.reconcile(migrated, self._template)

			local now = self._now()
			local profile: Profile = {
				Player = player,
				UserId = player.UserId,
				Key = key,
				Data = migrated,
				IsNew = isNew,
				Dirty = isNew,
				Released = false,
				LoadedAt = now,
				LastSaved = now,
				LockTime = now,
				_saving = false,
				_saveDone = Signal.new(),
				_releasing = false,
				_releaseFinished = false,
				_releaseDone = Signal.new(),
			} :: any
			self._profiles[player] = profile
			self._loading[player] = nil
			self.ProfileLoaded:Fire(player, profile)
			self:_emit("Data.ProfileLoaded", player, profile)
			return profile
		end

		lastError, lastDetail = err, detail
		if attempt < self._config.LoadRetries and not self._closing then
			self._wait(self._config.RetryDelay * attempt)
		end
	end

	self._loading[player] = nil
	if lastDetail then
		warn(string.format("[OpenFarm] DataStore error loading %s: %s", tostring(player.Name), lastDetail))
	end
	return nil, lastError
end

--- The loaded profile of a player, or nil.
function DataService:GetProfile(player): Profile?
	return self._profiles[player]
end

--- Yields until the player's profile is loaded or `timeout` seconds pass.
function DataService:WaitForProfile(player, timeout: number?): Profile?
	local profile = self._profiles[player]
	if profile then
		return profile
	end
	local thread = coroutine.running()
	local finished = false
	local connection
	connection = self.ProfileLoaded:Connect(function(loadedPlayer, loadedProfile)
		if loadedPlayer == player and not finished then
			finished = true
			connection:Disconnect()
			task.spawn(thread, loadedProfile)
		end
	end)
	task.delay(timeout or 30, function()
		if not finished then
			finished = true
			connection:Disconnect()
			task.spawn(thread, nil)
		end
	end)
	return coroutine.yield()
end

--- Iterates loaded profiles: for player, profile in data:GetProfiles() do
function DataService:GetProfiles(): { [any]: Profile }
	return table.clone(self._profiles)
end

--- Flags a profile as changed. `domain` (e.g. "Inventory") tells
--- listeners such as the replication layer what changed.
function DataService:MarkDirty(player, domain: string?)
	local profile = self._profiles[player]
	if not profile then
		return
	end
	profile.Dirty = true
	self.Changed:Fire(player, domain or "Data")
	self:_emit("Data.Changed", player, domain or "Data")
end

-- Saving --------------------------------------------------------------------

function DataService:_onSessionLost(profile)
	local player = profile.Player
	profile.Released = true
	if self._profiles[player] == profile then
		self._profiles[player] = nil
	end
	warn(string.format("[OpenFarm] session lock for %s was taken by another server", tostring(player.Name)))
	self.SessionLost:Fire(player)
	self:_emit("Data.SessionLost", player)
	if self._config.KickOnSessionLost and self._kick then
		self._kick(player, Errors.describe(Errors.SessionLost))
	end
	return false, Errors.SessionLost
end

function DataService:_write(profile, release: boolean): (boolean, string?)
	local player = profile.Player
	self.BeforeSave:Fire(player, profile)

	local safe, reason = TableUtil.isDataStoreSafe(profile.Data)
	if not safe then
		warn(string.format("[OpenFarm] refusing to save unsafe data for %s: %s", tostring(player.Name), reason))
		self.SaveFailed:Fire(player, reason)
		self:_emit("Data.SaveFailed", player, reason)
		if release then
			self:_releaseLockOnly(profile.Key)
		end
		return false, Errors.DataError
	end

	local lastError
	for attempt = 1, self._config.SaveRetries do
		local lostLock = false
		local now = self._now()
		local wasDirty = profile.Dirty
		profile.Dirty = false

		local ok, err = self._store:UpdateAsync(profile.Key, function(stored)
			lostLock = false
			local record = if type(stored) == "table" then stored else {}
			local session = record.Session
			if type(session) ~= "table" or session.JobId ~= self._jobId then
				lostLock = true
				return nil
			end
			record.Data = profile.Data
			record.SavedAt = now
			record.Session = if release then nil else { JobId = self._jobId, Time = now }
			return record
		end)

		if ok then
			if lostLock then
				profile.Dirty = wasDirty
				return self:_onSessionLost(profile)
			end
			profile.LastSaved = now
			profile.LockTime = now
			self:_emit("Data.Saved", player)
			return true
		end

		profile.Dirty = profile.Dirty or wasDirty
		lastError = tostring(err)
		if attempt < self._config.SaveRetries then
			self._wait(self._config.RetryDelay * attempt)
		end
	end

	-- Keep the profile dirty so the next autosave (or release) tries again.
	profile.Dirty = true
	warn(string.format("[OpenFarm] failed to save data for %s: %s", tostring(player.Name), tostring(lastError)))
	self.SaveFailed:Fire(player, lastError)
	self:_emit("Data.SaveFailed", player, lastError)
	return false, Errors.DataError
end

function DataService:_save(profile, release: boolean): (boolean, string?)
	-- Only one save per profile runs at a time; later callers queue up.
	while profile._saving do
		profile._saveDone:Wait()
	end
	-- Once a release has started, ordinary saves stand down: the release
	-- save writes the latest data and frees the lock.
	if profile.Released or (profile._releasing and not release) then
		return false, Errors.NotLoaded
	end
	profile._saving = true
	local ok, success, err = pcall(self._write, self, profile, release)
	profile._saving = false
	profile._saveDone:Fire()
	if not ok then
		warn("[OpenFarm] save error: " .. tostring(success))
		return false, Errors.DataError
	end
	return success, err
end

--- Saves a player's data now (keeps the session lock). Yields.
function DataService:SaveProfile(player): (boolean, string?)
	local profile = self._profiles[player]
	if not profile then
		return false, Errors.NotLoaded
	end
	return self:_save(profile, false)
end

--- Saves a player's data, releases the session lock and forgets the
--- profile. Call when the player leaves. Yields.
function DataService:ReleaseProfile(player): (boolean, string?)
	local profile = self._profiles[player]
	if not profile then
		return true
	end
	if profile._releasing then
		-- Another thread (e.g. PlayerRemoving during shutdown) is already
		-- releasing this profile: wait for it so callers like BindToClose
		-- don't return before the data is written.
		if not profile._releaseFinished then
			profile._releaseDone:Wait()
		end
		return profile._releaseOk, profile._releaseError
	end
	profile._releasing = true

	local ok, err = self:_save(profile, true)
	if not profile.Released then
		profile.Released = true
		if self._profiles[player] == profile then
			self._profiles[player] = nil
		end
		self.ProfileReleased:Fire(player, profile)
		self:_emit("Data.ProfileReleased", player)
	end
	profile._releaseOk, profile._releaseError = ok, err
	profile._releaseFinished = true
	profile._releaseDone:Fire()
	return ok, err
end

--- Saves profiles that changed (or whose session lock needs refreshing).
--- Called periodically by the autosave loop; safe to call manually.
function DataService:AutosaveStep()
	local now = self._now()
	local refreshAfter = self._config.SessionLockTimeout / 3
	for _, profile in table.clone(self._profiles) do
		if profile.Dirty or now - profile.LockTime >= refreshAfter then
			task.spawn(self._save, self, profile, false)
		end
	end
end

--- Saves every profile. With `release = true` (shutdown) also releases
--- every lock. Yields until all saves finish.
function DataService:SaveAll(release: boolean?)
	if release then
		self._closing = true
	end
	local pending = 0
	local done = Signal.new()
	for player, profile in table.clone(self._profiles) do
		pending += 1
		task.spawn(function()
			if release then
				self:ReleaseProfile(player)
			else
				self:_save(profile, false)
			end
			pending -= 1
			if pending == 0 then
				done:Fire()
			end
		end)
	end
	if pending > 0 then
		done:Wait()
	end
	done:Destroy()
end

-- Administration ------------------------------------------------------------

--- Reads the stored record of any user (for admin tools). Yields.
function DataService:PeekData(userId: number)
	local ok, record = self._store:GetAsync(self:GetKey(userId))
	if not ok then
		return nil, tostring(record)
	end
	return if type(record) == "table" then record.Data else nil
end

--- Permanently deletes a user's saved data (e.g. for a data-erasure
--- request). Refuses while the user's profile is loaded on this server.
function DataService:RemoveData(userId: number): (boolean, string?)
	for _, profile in self._profiles do
		if profile.UserId == userId then
			return false, "profile is loaded; remove after the player leaves"
		end
	end
	local ok, err = self._store:RemoveAsync(self:GetKey(userId))
	if not ok then
		return false, tostring(err)
	end
	return true
end

return DataService
