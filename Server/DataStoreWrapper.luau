--!optimize 2
--[=[
	@module DataStoreWrapper
	@within Flite

	DataStoreWrapper
	Lean session-based DataStore wrapper for Flite persistence.

	Replaces drop for Flite's use case. Collapses the 3-call pattern
	(StartSession + WaitForSession + View) into a single `startSession`
	that returns data directly.

	Usage:
		local DB = require(Flite.Server.DataStoreWrapper)

		local store = DB.createStore({
			Name = "PlayerData",
			Schema = {
				Initial = { Coins = 0, Gems = 0 },
				Migrations = {
					function(v1) return { Coins = v1.Coins, Gems = 0, Level = 1 } end,
				},
			},
		})

		local data = DB.startSession(store, "12345")
		data.Coins = 100
		DB.update(store, "12345", function(d) d.Coins = 200; return d end)
		DB.stopSession(store, "12345")
]=]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")

local SESSION_SERVER_ID = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false)
local LOCK_TTL_SEC = 600 -- 10 minutes stale-lock auto-expiry after hard server crash
local LOCK_ACQUIRE_ATTEMPTS = 4

local DataStoreWrapper = {}

-- Studio mock fallback
local function getRealDataStore(name: string, scope: string?): DataStore
	return DataStoreService:GetDataStore(name, scope)
end

local function getMockDataStore(name: string, scope: string?): DataStore
	local mock = {}
	local store = {}

--[=[
	Reads a value from the in-memory DataStore fallback.
	@param key key
	@return any
]=]
	function mock:GetAsync(key)
		return store[key]
	end

--[=[
	Writes a value to the in-memory DataStore fallback.
	@param key key
	@param value value
]=]
	function mock:SetAsync(key, value)
		store[key] = value
	end

--[=[
	Updates a value in the in-memory DataStore fallback with a transform callback.
	@param key key
	@param transformFn transformFn
	@return any
]=]
	function mock:UpdateAsync(key, transformFn)
		local current = store[key]
		local new = transformFn(current, nil)
		if new == nil then
			return nil
		end
		store[key] = new
		return new
	end

--[=[
	Removes a value from the in-memory DataStore fallback.
	@param key key
]=]
	function mock:RemoveAsync(key)
		local val = store[key]
		store[key] = nil
		return val
	end

	return mock :: any
end

local getDataStore: (name: string, scope: string?) -> DataStore

if RunService:IsStudio() then
	local success = pcall(function()
		DataStoreService:GetDataStore("_")
	end)
	getDataStore = if success then getRealDataStore else getMockDataStore
else
	getDataStore = getRealDataStore
end

-- DataStore helpers with jittered backoff retry
local function dsGetAsync(datastore: DataStore, key: string): (boolean, any)
	local success, result = pcall(datastore.GetAsync, datastore, key)
	if success then
		return true, result
	end

	task.wait(0.5 + math.random() * 0.5)
	local success2, result2 = pcall(datastore.GetAsync, datastore, key)
	if success2 then
		return true, result2
	end

	return false, result2
end

local function dsUpdateAsync(datastore: DataStore, key: string, transformFn: (any, any) -> any?): (boolean, any, any)
	local success, result, info = pcall(datastore.UpdateAsync, datastore, key, transformFn)
	if success then
		return true, result, info
	end

	task.wait(0.5 + math.random() * 0.5)
	local success2, result2, info2 = pcall(datastore.UpdateAsync, datastore, key, transformFn)
	if success2 then
		return true, result2, info2
	end

	return false, nil, nil
end

-- Schema migrations
local function migrateData(schema: { Initial: any, Migrations: { (any) -> any } }, data: any, currentVersion: number): any?
	if data == nil then
		return nil
	end

	for i = currentVersion + 1, #schema.Migrations do
		local ok, migrated = pcall(schema.Migrations[i], data)
		if not ok then
			warn(`[Flite.DataStoreWrapper] Migration {i} failed: {migrated}`)
			return nil
		end
		data = migrated
	end

	return data
end

-- Deep equality (for dirty tracking)
local function deepEqual(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return false
	end

	for k, v in pairs(a) do
		if not deepEqual(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end

	return true
end

local function deepClone(t: any): any
	if type(t) ~= "table" then
		return t
	end
	local clone = {}
	for k, v in pairs(t) do
		clone[k] = deepClone(v)
	end
	return clone
end

-- Store type
export type Store = {
	Source: DataStore,
	Schema: { Initial: any, Migrations: { (any) -> any } },

	-- Per-key session state
	_sessions: { [string]: {
		data: any,
		dirty: boolean,
		originalData: any?,
		observers: { (newData: any, oldData: any) -> () },
	} },

	-- Periodic auto-flush
	_flushInterval: number,
	_flushLoop: thread?,
	_flushAlive: boolean,
}

-- Public API
--[=[
	Create a store with schema and optional migrations.

	@param opts { Name: string, Scope: string?, Schema: any, FlushInterval: number? } -- store configuration
	@return Store -- session-aware DataStore wrapper
]=]
function DataStoreWrapper.createStore(opts: {
	Name: string,
	Scope: string?,
	Schema: { Initial: any, Migrations: { (any) -> any } },
	FlushInterval: number?,
	UseMock: boolean?,
}): Store
	local store: Store = {
		Source = if opts.UseMock then getMockDataStore(opts.Name, opts.Scope) else getDataStore(opts.Name, opts.Scope),
		Schema = opts.Schema,
		_sessions = {},
		_flushInterval = opts.FlushInterval or 60,
		_flushLoop = nil,
		_flushAlive = true,
	}

	-- Start periodic auto-flush loop
	store._flushLoop = task.spawn(function()
		while store._flushAlive do
			task.wait(store._flushInterval)
			if not store._flushAlive then
				break
			end
			for key in store._sessions do
				task.spawn(function()
					DataStoreWrapper.flush(store, key)
				end)
			end
		end
	end)

	-- Auto-flush all sessions in parallel and wait for completion on server shutdown
	game:BindToClose(function()
		store._flushAlive = false
		local keys = {}
		for key in store._sessions do
			table.insert(keys, key)
		end
		local remaining = #keys
		if remaining == 0 then
			return
		end
		local done = Instance.new("BindableEvent")
		for _, key in keys do
			task.spawn(function()
				local sess = store._sessions[key]
				if sess and sess.closing then
					-- Wait for an already-started stopSession flush to finish before shutdown returns
					while sess.flushing do
						local ev = sess.flushEvent
						if not ev then
							ev = Instance.new("BindableEvent")
							sess.flushEvent = ev
						end
						ev.Event:Wait()
					end
				else
					local ok, err = pcall(DataStoreWrapper.stopSession, store, key)
					if not ok then
						warn(`[DataStoreWrapper] BindToClose stopSession failed for "{key}": {err}`)
					end
				end
				remaining -= 1
				if remaining <= 0 then
					done:Fire()
				end
			end)
		end
		if remaining > 0 then
			done.Event:Wait()
		end
		done:Destroy()
	end)

	return store
end

--[=[
	Load data from DataStore, apply migrations, cache it, and return it directly.
	Returns the cached data table. If the key has no data, returns a clone of
	Schema.Initial.

	This replaces: drop.StartSession + drop.WaitForSession + drop.View

	@param store Store -- store returned by `createStore`
	@param key string -- session key
	@return { [string]: any } -- cached mutable session data
]=]
--[=[
	Starts or resumes a simple session payload for a DataStore key.
	@param store store: Store
	@param key key: string
	@return { [string]: any }
]=]
function DataStoreWrapper.startSession(store: Store, key: string): { [string]: any }
	-- Wait if a previous session for the same key is currently closing (rapid rejoin)
	local existing = store._sessions[key]
	while existing and existing.closing do
		if existing.flushing then
			local ev = existing.flushEvent
			if not ev then
				ev = Instance.new("BindableEvent")
				existing.flushEvent = ev
			end
			ev.Event:Wait()
		else
			task.wait(0.03)
		end
		existing = store._sessions[key]
	end
	if existing then
		return existing.data
	end

	-- Serialize concurrent startSession calls for the same key
	local starting = (store :: any)._starting
	if starting == nil then
		starting = {}
		(store :: any)._starting = starting
	end
	while starting[key] do
		task.wait(0.03)
		if store._sessions[key] and not store._sessions[key].closing then
			return store._sessions[key].data
		end
	end
	starting[key] = true

	local session: any = {
		data = nil,
		dirty = false,
		dirtyVersion = 0,
		loadFailed = false,
		flushing = false,
		closing = false,
		flushEvent = nil,
		originalData = nil,
		observers = {},
	}

	-- Atomically read + acquire cross-server session lock via UpdateAsync
	local success = false
	local record: any = nil
	local lockContended = false

	for attempt = 1, LOCK_ACQUIRE_ATTEMPTS do
		lockContended = false
		record = nil
		local now = os.time()
		local ok = dsUpdateAsync(store.Source, key, function(current: any)
			if type(current) == "table" and type(current._lock) == "table" then
				local lockJob = current._lock.jobId
				local lockAt = current._lock.updatedAt or 0
				if lockJob ~= nil and lockJob ~= SESSION_SERVER_ID and (now - lockAt) < LOCK_TTL_SEC then
					lockContended = true
					return nil -- abort write; another live server owns this session
				end
			end

			if current == nil then
				record = nil
				return {
					_version = #store.Schema.Migrations,
					data = deepClone(store.Schema.Initial),
					_lock = { jobId = SESSION_SERVER_ID, updatedAt = now },
				}
			end

			record = current
			if type(current) == "table" then
				current._lock = { jobId = SESSION_SERVER_ID, updatedAt = now }
				return current
			end
			return {
				_version = 0,
				data = current,
				_lock = { jobId = SESSION_SERVER_ID, updatedAt = now },
			}
		end)

		if ok and not lockContended then
			success = true
			break
		end
		if lockContended and attempt < LOCK_ACQUIRE_ATTEMPTS then
			task.wait(0.5 * attempt)
		elseif not lockContended then
			break
		end
	end

	if not success or lockContended then
		-- Outage or active lock held by another server: serve defaults read-only so we NEVER wipe or dupe data
		session.loadFailed = true
		session.data = deepClone(store.Schema.Initial)
		warn(
			`[Flite.DataStoreWrapper] {if lockContended then "Session lock held by another server" else "Load failed"} for "{key}"; opened read-only fallback`
		)
	elseif record ~= nil then
		local version = if type(record) == "table" then (record._version or 0) else 0
		local rawPayload: any
		if type(record) == "table" and record.data ~= nil then
			rawPayload = record.data
		elseif type(record) == "table" then
			rawPayload = deepClone(record)
			rawPayload._lock = nil
		else
			rawPayload = record
		end
		local migrated = migrateData(store.Schema, rawPayload, version)
		if migrated ~= nil then
			session.data = migrated
		else
			-- Migration failed: serve defaults read-only so we NEVER overwrite unmigrated data
			session.loadFailed = true
			session.data = deepClone(store.Schema.Initial)
			warn(`[Flite.DataStoreWrapper] Migration failed for "{key}"; session opened in read-only fallback mode to prevent data wipe`)
		end
	else
		-- Truly new player / no data yet
		session.data = deepClone(store.Schema.Initial)
	end

	session.originalData = deepClone(session.data)
	store._sessions[key] = session
	starting[key] = nil

	return session.data
end

--[=[
	Get the current cached session data. Returns nil if no active session.

	@param store Store -- store returned by `createStore`
	@param key string -- session key
	@return { [string]: any }? -- cached session data, if active
]=]
function DataStoreWrapper.getSessionData(store: Store, key: string): { [string]: any }?
	local session = store._sessions[key]
	if session then
		return session.data
	end
	return nil
end

--[=[
	Update cached data with a transform function. Marks the session as dirty.
	Calls observers after the update.

	@param store Store -- store returned by `createStore`
	@param key string -- session key
	@param transformFn (any) -> any? -- receives cloned data and returns replacement data
]=]
function DataStoreWrapper.update(store: Store, key: string, transformFn: (any) -> any?)
	local session = store._sessions[key]
	if not session then
		error(`[Flite.DataStoreWrapper] No active session for key "{key}"`)
	end

	local oldData = session.data
	local newData = transformFn(deepClone(session.data))

	if newData == nil then
		return
	end

	session.data = newData
	session.dirty = true
	session.dirtyVersion += 1

	-- Notify observers
	for _, observer in session.observers do
		task.defer(observer, newData, oldData)
	end
end

--[=[
	Observe changes to session data. Callback fires on each update.

	@param store Store -- store returned by `createStore`
	@param key string -- session key
	@param callback (any, any) -> () -- receives new and old data
	@return () -> () -- disconnect function
]=]
function DataStoreWrapper.observe(store: Store, key: string, callback: (newData: any, oldData: any) -> ()): () -> ()
	local session = store._sessions[key]
	if not session then
		error(`[Flite.DataStoreWrapper] No active session for key "{key}"`)
	end

	table.insert(session.observers, callback)

	return function()
		for i, obs in ipairs(session.observers) do
			if obs == callback then
				table.remove(session.observers, i)
				break
			end
		end
	end
end

--[=[
	Flush dirty data to DataStore. Does not end the session.
	Returns true if flushed or no changes, false if write failed.

	@param store Store -- store returned by `createStore`
	@param key string -- session key
	@return boolean -- true when data is clean or saved successfully
]=]
function DataStoreWrapper.flush(store: Store, key: string, releaseLock: boolean?): boolean
	local session = store._sessions[key]
	if not session then
		return true
	end

	if session.loadFailed then
		-- Refuse to overwrite real DataStore records with fallback defaults
		return false
	end

	-- Serialize concurrent flushes for the same session
	while session.flushing do
		local ev = session.flushEvent
		if not ev then
			ev = Instance.new("BindableEvent")
			session.flushEvent = ev
		end
		ev.Event:Wait()
	end

	-- Re-check state after waking from flush wait so stale auto-flushes cannot overwrite or re-lock
	if session.loadFailed or store._sessions[key] ~= session or (not releaseLock and session.closing) then
		return false
	end

	if not session.dirty and not releaseLock then
		return true
	end

	session.flushing = true
	local targetVersion = session.dirtyVersion
	local dataSnapshot = deepClone(session.data)
	local now = os.time()
	local dataToSave: any = {
		_version = #store.Schema.Migrations,
		data = dataSnapshot,
		_lock = if releaseLock then nil else { jobId = SESSION_SERVER_ID, updatedAt = now },
	}

	local lockLost = false
	local success = dsUpdateAsync(store.Source, key, function(current: any)
		if type(current) == "table" and type(current._lock) == "table" then
			local lockJob = current._lock.jobId
			local lockAt = current._lock.updatedAt or 0
			if lockJob ~= nil and lockJob ~= SESSION_SERVER_ID and (now - lockAt) < LOCK_TTL_SEC then
				lockLost = true
				return nil -- refuse to overwrite another server's active session
			end
		end
		return dataToSave
	end)

	if lockLost then
		session.loadFailed = true
		success = false
		warn(`[Flite.DataStoreWrapper] Session lock lost for "{key}"; aborting write to prevent rollback`)
	elseif success then
		if session.dirtyVersion == targetVersion then
			session.dirty = false
		end
		session.originalData = dataSnapshot
	end

	session.flushing = false
	local ev = session.flushEvent
	if ev then
		session.flushEvent = nil
		ev:Fire()
		ev:Destroy()
	end

	return success
end

--[=[
	Flush dirty data, release cross-server session lock, and end the session.

	@param store Store -- store returned by `createStore`
	@param key string -- session key
]=]
function DataStoreWrapper.stopSession(store: Store, key: string)
	local session = store._sessions[key]
	if not session or session.closing then
		return
	end
	session.closing = true

	-- Flush & release cross-server session lock (re-check if an update arrived mid-flush)
	if not session.loadFailed then
		DataStoreWrapper.flush(store, key, true)
		if session.dirty and not session.loadFailed then
			DataStoreWrapper.flush(store, key, true)
		end
	end

	-- Clear session only if it hasn't been replaced by a rapid rejoin
	session.observers = {}
	if store._sessions[key] == session then
		store._sessions[key] = nil
	end
end

return DataStoreWrapper
