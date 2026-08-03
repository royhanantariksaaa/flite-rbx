--!native
--!optimize 2
--[=[
	@module ComputedState
	@within Flite

	ComputedState
	Derives a reactive value from one or more dependencies (ValueState or MapState).
	It observes all dependencies and reruns the compute function when any change.

	Server API:
		local totalLevel = ComputedState.new({ PlayerLevelMap, ServerMultiplier }, function(levelMap, mult)
			return function(player)
				local l = levelMap:get(player) or 1
				return l * mult:get()
			end
		end)
		
		totalLevel:get(player)
		totalLevel:observe(player, fn)
]=]

local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)
local FrameworkSignal = require(script.Parent.FrameworkSignal)

local NIL_VALUE = newproxy(false)
local NIL_KEY = newproxy(false)

local ComputedState = {}
ComputedState.__index = ComputedState

--[=[
	Constructs a new ComputedState.
	@param globalEvent  (Not strictly needed since computed state doesn't replicate directly, but kept for signature)
	@param serviceName
	@param fieldName
	@param dependencies Array of state objects (ValueState, MapState, or other ComputedState)
	@param computeFn    A function receiving all dependencies, returning either a scalar value OR a generator mapping `function(key) ... end`
]=]
function ComputedState.new(
	globalEvent: RemoteEvent,
	serviceName: string,
	fieldName: string,
	dependencies: { any },
	computeFn: (...any) -> any,
	options: { replicate: boolean? }?
)
	local self = setmetatable({}, ComputedState)

	self.isState = true
	-- Computed state doesn't replicate directly across the network, just fires locally
	self._localSignal = Signal.new()

	self._dependencies = dependencies
	self._computeFn = computeFn
	self._replicateToClients = options ~= nil and options.replicate == true
	self._hasComputation = false
	self._computed = nil
	self._valueCache = setmetatable({}, { __mode = "k" })

	self._connections = {}

	if self._replicateToClients then
		self._dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)
		self._default = self:_resolveGenerator(nil)
	end
	
	local function dependencyChanged(_: any, _: any, changedKey: any)
		self:_recalculate(changedKey)
	end

	-- Observe dependencies to trigger recalculations.
	for _, dep in dependencies do
		if type(dep.observe) == "function" then
			if dep._localSignal then
				table.insert(self._connections, dep._localSignal:connect(dependencyChanged))
			elseif dep._dispatcher then
				table.insert(self._connections, dep._dispatcher:connect(dependencyChanged))
			end
		end
	end

	return self
end

function ComputedState:_refreshComputation()
	self._computed = self._computeFn(table.unpack(self._dependencies))
	self._hasComputation = true
	table.clear(self._valueCache)
end

local function decodeCached(value: any): any
	return if value == NIL_VALUE then nil else value
end

function ComputedState:_peekCached(key: any): (boolean, any)
	if not self._hasComputation then
		return false, nil
	end
	if type(self._computed) ~= "function" then
		return true, self._computed
	end

	local cacheKey = if key == nil then NIL_KEY else key
	local cached = self._valueCache[cacheKey]
	return cached ~= nil, decodeCached(cached)
end

--[=[ Resolves and caches scalar values or contextual map values. ]=]
function ComputedState:_resolveGenerator(key: any)
	if not self._hasComputation then
		self:_refreshComputation()
	end

	local computed = self._computed
	if type(computed) ~= "function" then
		return computed
	end

	local cacheKey = if key == nil then NIL_KEY else key
	local cached = self._valueCache[cacheKey]
	if cached ~= nil then
		return decodeCached(cached)
	end

	local value = computed(key)
	self._valueCache[cacheKey] = if value == nil then NIL_VALUE else value
	return value
end

--[=[ Force recalculation and fire update signals ]=]
function ComputedState:_recalculate(changedKey: any)
	local _, oldValue = self:_peekCached(changedKey)
	self:_refreshComputation()
	local current = self:_resolveGenerator(changedKey)
	if self._dispatcher then
		if typeof(changedKey) == "Instance" and changedKey:IsA("Player") then
			self._dispatcher:fireClient(changedKey, current)
		else
			self._dispatcher:fireAllClients(current)
		end
	end
	self._localSignal:fire(current, oldValue, changedKey)
end

--[=[ Get the current computed value for a key (or nil if global scalar) ]=]
function ComputedState:get(key: any?): any
	return self:_resolveGenerator(key)
end

--[=[ Observe computed changes for a specific key (or global scalar) ]=]
function ComputedState:observe(key: any?, callback: (any, any) -> ())
	local lastValue = self:get(key)
	task.defer(callback, lastValue, nil)

	local connection = self._localSignal:connect(function(changedValue: any, _ : any, changedKey: any)
		if changedKey == nil or changedKey == key then
			local currentValue = if changedKey == key then changedValue else self:get(key)
			if currentValue ~= lastValue then
				local prev = lastValue
				lastValue = currentValue
				callback(currentValue, prev)
			end
		end
	end)

	return function()
		connection:disconnect()
	end
end

--[=[
	Disconnects computed-state subscriptions and releases local signal resources.
]=]
function ComputedState:destroy()
	for _, conn in self._connections do
		conn:disconnect()
	end
	table.clear(self._connections)
	if self._dispatcher then
		self._dispatcher:destroy()
		self._dispatcher = nil
	end
	table.clear(self._valueCache)
	self._computed = nil
	self._hasComputation = false
	self._localSignal:destroy()
end

return ComputedState
