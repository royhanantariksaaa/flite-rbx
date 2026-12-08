--!native
--!optimize 2
--[=[
	@module HookRegistration
	@within Flite

	HookRegistration
	Shared universal hooks available on Controllers, Services, and Domains.
	All hooks are implemented ONCE here and bound to all scopes automatically.

	VM optimizations:
	- Pooled runner coroutine (`spawnPooled`) for `observeTag` / `useTagged` / `useTouched`.
	- Shared per-tag `CollectionService` hub (`TAG_HUBS[tag]`): 1 Added + 1 Removed
	  connection per tag across the entire VM regardless of listener count, plus
	  automatic per-instance cleanup-function return support in `useTagged`.
	- Lazy `Heartbeat` + reused double-buffered hit sets in `useTouched`.
	- Shared auto-sleeping `Heartbeat` pool in `useSpring` (0 Hz when idle).
	- Fixed `useTween` (`Tween.to` / `.cancel`), `useShapecast` (3-arg Roblox API),
	  `useCache` (type-safe keys + TTL eviction), and `useDebounce` (`1, args.n`).
]=]

local HookRegistration = {}

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Tween = require(ReplicatedStorage.Libraries.Tween)

-- === POOLED COROUTINE RUNNER (0 lua_State allocs for non-yielding tag/touch callbacks) ===
local freeThread: thread? = nil

local function callPooled(fn: (...any) -> (), ...: any)
	local acquired = freeThread
	freeThread = nil
	fn(...)
	freeThread = acquired
end

local function threadRunner()
	while true do
		callPooled(coroutine.yield())
	end
end

local function spawnPooled(fn: (...any) -> (), ...: any)
	if freeThread == nil then
		freeThread = coroutine.create(threadRunner)
		coroutine.resume(freeThread :: thread)
	end
	task.spawn(freeThread :: thread, fn, ...)
end

-- === SHARED PER-TAG COLLECTIONSERVICE HUB ===
type TagHub = {
	tag: string,
	instances: { [Instance]: boolean },
	listeners: { (Instance, boolean) -> () },
	addedConn: RBXScriptConnection,
	removedConn: RBXScriptConnection,
}

local TAG_HUBS: { [string]: TagHub } = {}

local function getOrCreateTagHub(tag: string): TagHub
	local existing = TAG_HUBS[tag]
	if existing ~= nil then
		return existing
	end

	local instances: { [Instance]: boolean } = {}
	local listeners: { (Instance, boolean) -> () } = {}

	local hub: TagHub = {
		tag = tag,
		instances = instances,
		listeners = listeners,
		addedConn = nil :: any,
		removedConn = nil :: any,
	}

	for _, inst in CollectionService:GetTagged(tag) do
		instances[inst] = true
	end

	hub.addedConn = CollectionService:GetInstanceAddedSignal(tag):Connect(function(inst: Instance)
		if instances[inst] then
			return
		end
		instances[inst] = true
		for i = #listeners, 1, -1 do
			local listener = listeners[i]
			if listener ~= nil then
				spawnPooled(listener, inst, true)
			end
		end
	end)

	hub.removedConn = CollectionService:GetInstanceRemovedSignal(tag):Connect(function(inst: Instance)
		if not instances[inst] then
			return
		end
		instances[inst] = nil
		for i = #listeners, 1, -1 do
			local listener = listeners[i]
			if listener ~= nil then
				spawnPooled(listener, inst, false)
			end
		end
	end)

	TAG_HUBS[tag] = hub
	return hub
end

local function releaseTagListener(hub: TagHub, listener: (Instance, boolean) -> ())
	local listeners = hub.listeners
	local idx = table.find(listeners, listener)
	if idx ~= nil then
		local n = #listeners
		if idx ~= n then
			listeners[idx] = listeners[n]
		end
		listeners[n] = nil
	end
	if #listeners == 0 then
		hub.addedConn:Disconnect()
		hub.removedConn:Disconnect()
		table.clear(hub.instances)
		TAG_HUBS[hub.tag] = nil
	end
end

-- === SHARED AUTO-SLEEPING SPRING POOL FOR useSpring ===
local activeSprings: { any } = {}
local activeSpringCount = 0
local springHeartbeat: RBXScriptConnection? = nil

local function stepSprings(dt: number)
	local clampedDt = math.min(dt, 0.1)
	for i = activeSpringCount, 1, -1 do
		local s = activeSprings[i]
		local goal = s[1]
		local cur = s[2]
		local vel = s[3]
		local force = s[4] * (goal - cur)
		vel = (vel + force * clampedDt) * math.clamp(1 - s[5] * clampedDt, 0, 1)
		cur += vel * clampedDt

		if math.abs(goal - cur) < 1e-4 and math.abs(vel) < 1e-4 then
			s[2] = goal
			s[3] = 0
			s[6] = 0 -- sleep
			local n = activeSpringCount
			if i ~= n then
				local moved = activeSprings[n]
				activeSprings[i] = moved
				moved[6] = i
			end
			activeSprings[n] = nil
			activeSpringCount = n - 1
		else
			s[2] = cur
			s[3] = vel
		end
	end

	if activeSpringCount == 0 and springHeartbeat ~= nil then
		springHeartbeat:Disconnect()
		springHeartbeat = nil
	end
end

local function wakeSpring(s: any)
	if s[6] == 0 then
		activeSpringCount += 1
		s[6] = activeSpringCount
		activeSprings[activeSpringCount] = s
		if springHeartbeat == nil then
			springHeartbeat = RunService.Heartbeat:Connect(stepSprings)
		end
	end
end

local function sleepSpring(s: any)
	local idx = s[6]
	if idx ~= 0 then
		s[6] = 0
		local n = activeSpringCount
		if idx ~= n then
			local moved = activeSprings[n]
			activeSprings[idx] = moved
			moved[6] = idx
		end
		activeSprings[n] = nil
		activeSpringCount = n - 1
		if activeSpringCount == 0 and springHeartbeat ~= nil then
			springHeartbeat:Disconnect()
			springHeartbeat = nil
		end
	end
end

-- === SHARED HELPERS ===
local function trackCharacters(rp: any, players: { Player })
	local tracked = {}
	local connections = {}

	local function refreshFilter()
		rp.FilterDescendantsInstances = table.clone(tracked)
	end

	for _, player in players do
		if player.Character then
			table.insert(tracked, player.Character)
		end
		table.insert(connections, player.CharacterAdded:Connect(function(char)
			table.insert(tracked, char)
			refreshFilter()
		end))
		table.insert(connections, player.CharacterRemoving:Connect(function(char)
			local idx = table.find(tracked, char)
			if idx then
				table.remove(tracked, idx)
			end
			refreshFilter()
		end))
	end

	refreshFilter()
	return connections
end

local function depsEqual(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end

local function buildSafeCacheKey(n: number, ...: any): any
	if n == 0 then
		return "__ZERO_ARGS__"
	elseif n == 1 then
		local v = ...
		return if v == nil then "__NIL_ARG__" else v
	end
	local parts = table.create(n)
	for i = 1, n do
		local v = select(i, ...)
		parts[i] = typeof(v) .. ":" .. tostring(v)
	end
	return table.concat(parts, "\0")
end

--[=[
	Installs cleanup and observer helper methods on a builder scope.
	@param scope scope: any
	@param addCleanup Stores a cleanup callback on the owning builder.
]=]
function HookRegistration.bind(scope: any, addCleanup: (() -> ()) -> ())
	-- === UNIVERSAL HOOKS ===
	function scope:useTimeout(fn: () -> (), delayMs: number)
		local connection = task.delay(delayMs / 1000, fn)
		addCleanup(function()
			pcall(task.cancel, connection)
		end)
		return connection
	end

	function scope:useInterval(fn: () -> (), intervalMs: number)
		local sec = intervalMs / 1000
		local connection = task.spawn(function()
			while true do
				task.wait(sec)
				fn()
			end
		end)
		addCleanup(function()
			pcall(task.cancel, connection)
		end)
		return connection
	end

	function scope:useTween(target: any, info: TweenInfo, goals: { [string]: any }, callback: (() -> ())?)
		local tween = Tween.to(target, info, goals, callback)
		addCleanup(function()
			tween.cancel()
		end)
		return tween
	end

	function scope:useDebounce(fn: (...any) -> (), delayMs: number)
		local pending: thread? = nil
		local delaySec = delayMs / 1000
		local pendingN = 0
		local pendingA1: any = nil
		local pendingPacked: any = nil
		local function fireDebounced()
			pending = nil
			local n = pendingN
			if n == 0 then
				fn()
			elseif n == 1 then
				local a1 = pendingA1
				pendingA1 = nil
				fn(a1)
			else
				local packed = pendingPacked
				pendingPacked = nil
				fn(table.unpack(packed, 1, n))
			end
		end

		addCleanup(function()
			if pending ~= nil then
				pcall(task.cancel, pending)
				pending = nil
			end
			pendingA1 = nil
			pendingPacked = nil
		end)
		return function(...)
			if pending ~= nil then
				pcall(task.cancel, pending)
			end
			local n = select("#", ...)
			pendingN = n
			if n == 0 then
				pendingA1 = nil
				pendingPacked = nil
			elseif n == 1 then
				pendingA1 = ...
				pendingPacked = nil
			else
				pendingA1 = nil
				pendingPacked = table.pack(...)
			end
			-- 0 closures allocated per debounced call
			pending = task.delay(delaySec, fireDebounced)
		end
	end

	function scope:useThrottle(fn: (...any) -> (), intervalMs: number)
		local lastCall = 0
		local intervalSec = intervalMs / 1000
		return function(...)
			local now = os.clock()
			if now - lastCall >= intervalSec then
				lastCall = now
				fn(...)
			end
		end
	end

	function scope:useRef(initialValue: any?)
		return { current = initialValue }
	end

	function scope:useMemo(fn: () -> any, dependencies: { any })
		local value = nil
		local lastDeps = nil
		return function()
			if not lastDeps or not depsEqual(lastDeps, dependencies) then
				lastDeps = table.clone(dependencies)
				value = fn()
			end
			return value
		end
	end

	function scope:useEffect(fn: () -> (() -> ())?, dependencies: { any })
		local cleanupFn: (() -> ())? = nil
		local lastDeps = nil
		local function run()
			if not lastDeps or not depsEqual(lastDeps, dependencies) then
				if cleanupFn then
					cleanupFn()
				end
				lastDeps = table.clone(dependencies)
				cleanupFn = fn()
			end
		end
		addCleanup(function()
			if cleanupFn then
				cleanupFn()
			end
		end)
		return run
	end

	-- === ADVANCED HOOKS ===
	function scope:useBatch(waitMs: number)
		local pending = {}
		local scheduled: thread? = nil
		local waitSec = waitMs / 1000
		local function flush()
			scheduled = nil
			for i = 1, #pending do
				pending[i]()
			end
			table.clear(pending)
		end
		addCleanup(function()
			if scheduled ~= nil then
				pcall(task.cancel, scheduled)
				scheduled = nil
			end
		end)
		return function(fn: () -> ())
			pending[#pending + 1] = fn
			if scheduled == nil then
				scheduled = task.delay(waitSec, flush)
			end
		end
	end

	function scope:useRollback(state: any, restoreValue: any)
		local original = state:Get()
		addCleanup(function()
			state:Set(original)
		end)
		return function()
			state:Set(restoreValue)
		end
	end

	function scope:useSpring(initialValue: number, stiffness: number?, damping: number?)
		-- [1]=goal, [2]=current, [3]=vel, [4]=stiffness, [5]=damping, [6]=poolIndex (0=asleep)
		local s = { initialValue, initialValue, 0, stiffness or 180, damping or 26, 0 }
		addCleanup(function()
			sleepSpring(s)
		end)
		return {
			set = function(v: number)
				s[1] = v
				wakeSpring(s)
			end,
			get = function(): number
				return s[2]
			end,
			immediate = function(v: number)
				s[1] = v
				s[2] = v
				s[3] = 0
				sleepSpring(s)
			end,
		}
	end

	function scope:useCache(ttlMs: number, resolver: (...any) -> any, maxEntries: number?)
		-- Parallel maps (0 per-entry struct table allocations)
		local cacheValues: { [any]: any } = {}
		local cacheExpires: { [any]: number } = {}
		local ttlSec = ttlMs / 1000
		local limit = maxEntries or 512
		local size = 0

		addCleanup(function()
			table.clear(cacheValues)
			table.clear(cacheExpires)
			size = 0
		end)

		return function(...)
			local key = buildSafeCacheKey(select("#", ...), ...)
			local now = os.clock()
			local exp = cacheExpires[key]
			if exp ~= nil then
				if now < exp then
					return cacheValues[key]
				end
				cacheValues[key] = nil
				cacheExpires[key] = nil
				size -= 1
			end
			-- Evict expired entries when hitting cap to prevent unbounded memory growth
			if size >= limit then
				for k, vExp in cacheExpires do
					if now >= vExp then
						cacheValues[k] = nil
						cacheExpires[k] = nil
						size -= 1
					end
				end
				if size >= limit then
					table.clear(cacheValues)
					table.clear(cacheExpires)
					size = 0
				end
			end
			local value = resolver(...)
			if cacheExpires[key] == nil then
				size += 1
			end
			cacheValues[key] = value
			cacheExpires[key] = now + ttlSec
			return value
		end
	end

	function scope:useOnce(_key: string, fn: () -> ())
		local ran = false
		return function()
			if not ran then
				ran = true
				fn()
			end
		end
	end

	function scope:usePrevious(value: any)
		local ref = self:useRef(nil)
		local prev = ref.current
		ref.current = value
		return prev
	end

	-- === WORLD QUERY HOOKS ===
	function scope:useRaycast(params: RaycastParams?, trackPlayers: { Player }?)
		local rp = params or RaycastParams.new()
		rp.RespectCanCollide = true

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		return function(origin: Vector3, direction: Vector3, maxDistance: number?): RaycastResult?
			return workspace:Raycast(origin, direction.Unit * (maxDistance or 1000), rp)
		end
	end

	function scope:useBlockcast(params: RaycastParams?, trackPlayers: { Player }?)
		local rp = params or RaycastParams.new()

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		return function(size: Vector3, origin: Vector3, direction: Vector3, maxDistance: number?): RaycastResult?
			return workspace:Blockcast(CFrame.new(origin), size, direction.Unit * (maxDistance or 1000), rp)
		end
	end

	function scope:useShapecast(shape: any, params: RaycastParams?, trackPlayers: { Player }?)
		local rp = params or RaycastParams.new()

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		local isPart = typeof(shape) == "Instance" and shape:IsA("BasePart")
		if isPart then
			return function(_cframe: CFrame, direction: Vector3, maxDistance: number?): RaycastResult?
				return workspace:Shapecast(shape, direction.Unit * (maxDistance or 1000), rp)
			end
		end
		return function(cframe: CFrame, direction: Vector3, maxDistance: number?): RaycastResult?
			return workspace:Spherecast(cframe.Position, shape, direction.Unit * (maxDistance or 1000), rp)
		end
	end

	function scope:useSpherecast(radius: number, params: RaycastParams?, trackPlayers: { Player }?)
		local rp = params or RaycastParams.new()

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		return function(origin: Vector3, direction: Vector3, maxDistance: number?): RaycastResult?
			return workspace:Spherecast(origin, radius, direction.Unit * (maxDistance or 1000), rp)
		end
	end

	function scope:useBoxcast(size: Vector3, params: RaycastParams?, trackPlayers: { Player }?)
		local rp = params or RaycastParams.new()

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		return function(cframe: CFrame, direction: Vector3, maxDistance: number?): RaycastResult?
			return workspace:Blockcast(cframe, size, direction.Unit * (maxDistance or 1000), rp)
		end
	end

	function scope:useTouched(target: Instance | () -> CFrame, radius: number?, params: OverlapParams?, trackPlayers: { Player }?)
		local rp = params or OverlapParams.new()
		rp.RespectCanCollide = false
		local callbacks: { (Instance, boolean) -> () } = {}
		local lastHits: { [Instance]: boolean } = {}
		local currentHits: { [Instance]: boolean } = {}

		if trackPlayers then
			local conns = trackCharacters(rp, trackPlayers)
			addCleanup(function()
				for _, conn in conns do
					conn:Disconnect()
				end
			end)
		end

		local getCFrame: () -> CFrame
		if typeof(target) == "Instance" then
			getCFrame = function()
				return (target :: any).CFrame
			end
		elseif type(target) == "function" then
			getCFrame = target
		else
			error("useTouched target must be an Instance or function that returns CFrame")
		end

		local detectionRadius = radius or 0.5
		local conn: RBXScriptConnection? = nil

		local function stepTouched()
			local cf = getCFrame()
			local parts = workspace:GetPartBoundsInRadius(cf.Position, detectionRadius, rp)
			table.clear(currentHits)

			for i = 1, #parts do
				local part = parts[i]
				currentHits[part] = true
				if not lastHits[part] then
					for j = #callbacks, 1, -1 do
						local cb = callbacks[j]
						if cb ~= nil then
							spawnPooled(cb, part, true)
						end
					end
				end
			end

			for part in lastHits do
				if not currentHits[part] then
					for j = #callbacks, 1, -1 do
						local cb = callbacks[j]
						if cb ~= nil then
							spawnPooled(cb, part, false)
						end
					end
				end
			end

			lastHits, currentHits = currentHits, lastHits
		end

		local function ensurePolling()
			if conn == nil and #callbacks > 0 then
				conn = RunService.Heartbeat:Connect(stepTouched)
			elseif conn ~= nil and #callbacks == 0 then
				conn:Disconnect()
				conn = nil
				table.clear(lastHits)
			end
		end

		addCleanup(function()
			if conn ~= nil then
				conn:Disconnect()
				conn = nil
			end
			table.clear(callbacks)
			table.clear(lastHits)
			table.clear(currentHits)
		end)

		return {
			Connect = function(_, callback: (otherPart: Instance, isEntering: boolean) -> ())
				callbacks[#callbacks + 1] = callback
				ensurePolling()
				return {
					Disconnect = function()
						local idx = table.find(callbacks, callback)
						if idx ~= nil then
							table.remove(callbacks, idx)
							ensurePolling()
						end
					end,
				}
			end,
			Once = function(selfRef, callback: (otherPart: Instance, isEntering: boolean) -> ())
				local connection
				connection = selfRef:Connect(function(part, isEntering)
					connection:Disconnect()
					callback(part, isEntering)
				end)
				return connection
			end,
			DisconnectAll = function()
				table.clear(callbacks)
				ensurePolling()
			end,
		}
	end

	function scope:observeTag(tag: string, callback: (Instance, boolean) -> ())
		local hub = getOrCreateTagHub(tag)
		hub.listeners[#hub.listeners + 1] = callback

		for inst in hub.instances do
			spawnPooled(callback, inst, true)
		end

		addCleanup(function()
			releaseTagListener(hub, callback)
		end)
	end

	function scope:useTagged(tag: string, onAdded: (Instance) -> any, onRemoved: ((Instance) -> ())?)
		local hub = getOrCreateTagHub(tag)
		local perInstanceCleanups: { [Instance]: () -> () }? = nil
		local alive = true

		local function listener(inst: Instance, isTagged: boolean)
			if isTagged then
				local cleanup = onAdded(inst)
				if type(cleanup) == "function" then
					if not alive or not hub.instances[inst] then
						-- Instance was untagged or scope destroyed while onAdded yielded
						cleanup()
						return
					end
					if perInstanceCleanups == nil then
						perInstanceCleanups = {}
					end
					perInstanceCleanups[inst] = cleanup
				end
			else
				if perInstanceCleanups ~= nil then
					local cleanup = perInstanceCleanups[inst]
					if cleanup ~= nil then
						perInstanceCleanups[inst] = nil
						cleanup()
					end
				end
				if onRemoved ~= nil then
					onRemoved(inst)
				end
			end
		end

		hub.listeners[#hub.listeners + 1] = listener
		for inst in hub.instances do
			spawnPooled(listener, inst, true)
		end

		addCleanup(function()
			alive = false
			releaseTagListener(hub, listener)
			if perInstanceCleanups ~= nil then
				for _, cleanup in perInstanceCleanups do
					cleanup()
				end
				table.clear(perInstanceCleanups)
			end
		end)
	end

	function scope:getTagged(tag: string): { Instance }
		return CollectionService:GetTagged(tag)
	end

	function scope:hasTag(instance: Instance, tag: string): boolean
		return CollectionService:HasTag(instance, tag)
	end
end

return HookRegistration
