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

local Players = game:GetService("Players")
local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)
local FrameworkSignal = require(script.Parent.FrameworkSignal)
local PlayerSlotRegistry = require(script.Parent.PlayerSlotRegistry)

local PLAYER_SLOTS = PlayerSlotRegistry.slots
local SLOT_PLAYERS = PlayerSlotRegistry.players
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
	PlayerSlotRegistry.ensureInitialized()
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
			local targetSig = if type(dep._getSignal) == "function"
				then dep:_getSignal()
				else (dep._localSignal or dep._dispatcher)
			if targetSig then
				table.insert(self._connections, targetSig:connect(function(_val, _old, changedKey)
					self:_recalculate(changedKey)
				end))
			end
		end
	end

	table.insert(self._connections, Players.PlayerRemoving:Connect(function(player)
		self._cache[player] = nil
	end))

	return self
end

function ComputedState:_getSignal()
	if self._localSignal == nil then
		self._localSignal = Signal.new()
	end
	return self._localSignal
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
		local rawPrev = self._cache[cacheKey]
		local hasPrev = rawPrev ~= nil
		local prevVal = if rawPrev == UNSET then nil else rawPrev
		local current = self:_resolveGenerator(changedKey)
		if hasPrev and prevVal == current then
			return
		end
		self._cache[cacheKey] = if current == nil then UNSET else current
		if self._dispatcher then
			if PLAYER_SLOTS[changedKey] ~= nil or (typeof(changedKey) == "Instance" and changedKey:IsA("Player")) then
				self._dispatcher:fireClient(changedKey, current)
			else
				self._dispatcher:fireAllClients(current)
			end
		end
		if self._localSignal ~= nil then
			self._localSignal:fire(current, prevVal, changedKey)
		end
		return
	end

	local rawResult = self._computeFn(table.unpack(self._dependencies))
	if type(rawResult) == "function" then
		-- Per-player generator: recompute and replicate per online player instead of broadcasting nil-key
		if self._dispatcher then
			local count = PlayerSlotRegistry.count()
			for i = 1, count do
				local plr = SLOT_PLAYERS[i]
				if plr then
					local val = rawResult(plr)
					self._cache[plr] = if val == nil then UNSET else val
					self._dispatcher:fireClient(plr, val)
				end
			end
		end
		if self._localSignal ~= nil then
			self._localSignal:fire(nil, nil, nil)
		end
		return
	end

	self._cache[SCALAR_KEY] = if rawResult == nil then UNSET else rawResult
	if self._dispatcher then
		self._dispatcher:fireAllClients(rawResult)
	end
	if self._localSignal ~= nil then
		self._localSignal:fire(rawResult, nil, nil)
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

function ComputedState:observe(key: any?, callback: ((any, any) -> ())?)
	if type(key) == "function" and callback == nil then
		callback = key
		key = nil
	end
	local cb = callback :: (any, any) -> ()
	local lastValue = self:get(key)
	local hasLiveUpdate = false
	local alive = true
	task.defer(function()
		if alive and not hasLiveUpdate then
			cb(lastValue, nil)
		end
	end)

	local sig = self:_getSignal()
	local connection = sig:connect(function(_: any, _: any, changedKey: any)
		if changedKey == nil or changedKey == key then
			local currentValue = self:get(key)
			if currentValue ~= lastValue then
				hasLiveUpdate = true
				local prev = lastValue
				lastValue = currentValue
				cb(currentValue, prev)
			end
		end
	end)

	return function()
		alive = false
		connection:disconnect()
	end
end

function ComputedState:destroy()
	for _, conn in self._connections do
		if type(conn) == "table" and type(conn.disconnect) == "function" then
			conn:disconnect()
		else
			conn:Disconnect()
		end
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
