--!native
--!optimize 2
--[=[
	@module ComputedState
	@within Flite

	Memoized ComputedState:
	- Caches computed values per key (0 redundant recomputations on repeated :get()).
	- Skips network replication & local signal firing when computed value is unchanged.
	- Lazy `Echo.new()` local signal (only created when observed).
]=]

local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)
local FrameworkSignal = require(script.Parent.FrameworkSignal)
local PlayerSlotRegistry = require(script.Parent.PlayerSlotRegistry)

local PLAYER_SLOTS = PlayerSlotRegistry.slots
local SCALAR_KEY = newproxy(false)
local UNSET = newproxy(false)

local ComputedState = {}
ComputedState.__index = ComputedState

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
	self._localSignal = nil :: any
	self._dependencies = dependencies
	self._computeFn = computeFn
	self._replicateToClients = options ~= nil and options.replicate == true
	self._connections = {}
	self._cache = {} :: { [any]: any }

	if self._replicateToClients then
		self._dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)
		self._default = self:get(nil)
	end

	for _, dep in dependencies do
		if type(dep.observe) == "function" then
			local targetSig = dep._localSignal or dep._dispatcher
			if targetSig then
				table.insert(self._connections, targetSig:connect(function(_val, _old, changedKey)
					self:_recalculate(changedKey)
				end))
			end
		end
	end

	return self
end

function ComputedState:_resolveGenerator(key: any)
	local result = self._computeFn(table.unpack(self._dependencies))
	if type(result) == "function" then
		return result(key)
	end
	return result
end

function ComputedState:_recalculate(changedKey: any)
	if changedKey == nil then
		table.clear(self._cache)
	else
		local cacheKey = changedKey
		local prev = self._cache[cacheKey]
		local current = self:_resolveGenerator(changedKey)
		if prev ~= UNSET and prev == current then
			return
		end
		self._cache[cacheKey] = current
		if self._dispatcher then
			if PLAYER_SLOTS[changedKey] ~= nil or (typeof(changedKey) == "Instance" and changedKey:IsA("Player")) then
				self._dispatcher:fireClient(changedKey, current)
			else
				self._dispatcher:fireAllClients(current)
			end
		end
		if self._localSignal ~= nil then
			self._localSignal:fire(current, prev, changedKey)
		end
		return
	end

	local current = self:_resolveGenerator(nil)
	self._cache[SCALAR_KEY] = current
	if self._dispatcher then
		self._dispatcher:fireAllClients(current)
	end
	if self._localSignal ~= nil then
		self._localSignal:fire(current, nil, nil)
	end
end

function ComputedState:get(key: any?): any
	local cacheKey = if key == nil then SCALAR_KEY else key
	local cached = self._cache[cacheKey]
	if cached ~= nil then
		return if cached == UNSET then nil else cached
	end
	local val = self:_resolveGenerator(key)
	self._cache[cacheKey] = if val == nil then UNSET else val
	return val
end

function ComputedState:observe(key: any?, callback: (any, any) -> ())
	local lastValue = self:get(key)
	task.defer(callback, lastValue, nil)

	if self._localSignal == nil then
		self._localSignal = Signal.new()
	end
	local connection = self._localSignal:connect(function(_: any, _: any, changedKey: any)
		if changedKey == nil or changedKey == key then
			local currentValue = self:get(key)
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

function ComputedState:destroy()
	for _, conn in self._connections do
		conn:disconnect()
	end
	table.clear(self._connections)
	table.clear(self._cache)
	if self._dispatcher then
		self._dispatcher:destroy()
		self._dispatcher = nil
	end
	if self._localSignal ~= nil then
		self._localSignal:destroy()
		self._localSignal = nil
	end
end

return ComputedState
