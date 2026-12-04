--!native
--!optimize 2
--[=[
	@module MapState
	@within Flite

	Native-C-style per-player reactive state:
	- Single global shared Player slot registry across ALL MapState instances
	  (2 Players connections total for the entire server instead of 2 per MapState).
	- Numeric fast path (`type(default) == "number"`): raw `buffer` (`f64` array, 8B/player)
	  + `u32` presence bitset (1 bit/player, 0 GC scanning, compiles to native MOVSD).
	  Seamlessly promotes to a dense Luau array if a non-number or `nil` is ever stored.
	- Lazy `_customKeys` hash table (0 bytes allocated for pure per-player states).
	- Zero C++ `IsA("Player")` bridge calls on registered players (`PLAYER_SLOTS[key]`).
	- Zero redundant `self:get(key)` calls inside `:set()` and `:clear()`.
]=]

local Players = game:GetService("Players")
local FrameworkSignal = require(script.Parent.FrameworkSignal)

local NONE = newproxy(false)
local INITIAL_BUF_CAP = 64

-- === GLOBAL SHARED PLAYER SLOT REGISTRY (shared across ALL MapState instances) ===
local PLAYER_SLOTS: { [Player]: number } = {}
local SLOT_PLAYERS: { Player } = table.create(INITIAL_BUF_CAP)
local playerCount = 0

local ACTIVE_STATES: { any } = {}
local activeStateCount = 0
local registryInitialized = false

local function growNumericBuffers(state: any, minCap: number)
	local newCap = state._bufCap
	while newCap < minCap do
		newCap *= 2
	end
	local newNumBuf = buffer.create(newCap * 8)
	buffer.copy(newNumBuf, 0, state._numBuf, 0, state._bufCap * 8)
	local oldBitBytes = bit32.rshift(state._bufCap + 31, 5) * 4
	local newBitBytes = bit32.rshift(newCap + 31, 5) * 4
	local newSetBits = buffer.create(newBitBytes)
	buffer.copy(newSetBits, 0, state._setBits, 0, oldBitBytes)
	state._numBuf = newNumBuf
	state._setBits = newSetBits
	state._bufCap = newCap
end

local function promoteToTable(state: any)
	local values = table.create(math.max(playerCount, 16))
	local numBuf = state._numBuf
	local setBits = state._setBits
	for slot = 1, playerCount do
		local idx0 = slot - 1
		local word = buffer.readu32(setBits, bit32.rshift(idx0, 5) * 4)
		if bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
			values[slot] = buffer.readf64(numBuf, idx0 * 8)
		end
	end
	state._isNumeric = false
	state._numBuf = nil
	state._setBits = nil
	state._bufCap = 0
	state._playerValues = values
end

local function registerGlobalPlayer(player: Player): number
	local existing = PLAYER_SLOTS[player]
	if existing ~= nil then
		return existing
	end
	local slot = playerCount + 1
	playerCount = slot
	PLAYER_SLOTS[player] = slot
	SLOT_PLAYERS[slot] = player

	-- Ensure any numeric MapState buffers can hold `slot`
	for i = 1, activeStateCount do
		local st = ACTIVE_STATES[i]
		if st._isNumeric and slot > st._bufCap then
			growNumericBuffers(st, slot)
		end
	end
	return slot
end

local function unregisterGlobalPlayer(player: Player)
	local slot = PLAYER_SLOTS[player]
	if slot == nil then
		return
	end
	PLAYER_SLOTS[player] = nil
	local lastSlot = playerCount

	if slot ~= lastSlot then
		local lastPlayer = SLOT_PLAYERS[lastSlot]
		PLAYER_SLOTS[lastPlayer] = slot
		SLOT_PLAYERS[slot] = lastPlayer

		local dstIdx0 = slot - 1
		local srcIdx0 = lastSlot - 1
		local dstWordOff = bit32.rshift(dstIdx0, 5) * 4
		local dstMask = bit32.lshift(1, bit32.band(dstIdx0, 31))
		local srcWordOff = bit32.rshift(srcIdx0, 5) * 4
		local srcMask = bit32.lshift(1, bit32.band(srcIdx0, 31))

		for i = 1, activeStateCount do
			local st = ACTIVE_STATES[i]
			if st._isNumeric then
				local setBits = st._setBits
				local srcWord = buffer.readu32(setBits, srcWordOff)
				local srcHas = bit32.btest(srcWord, srcMask)
				-- Clear source bit
				if srcHas then
					buffer.writeu32(setBits, srcWordOff, bit32.band(srcWord, bit32.bnot(srcMask)))
					buffer.writef64(st._numBuf, dstIdx0 * 8, buffer.readf64(st._numBuf, srcIdx0 * 8))
					local dstWord = buffer.readu32(setBits, dstWordOff)
					buffer.writeu32(setBits, dstWordOff, bit32.bor(dstWord, dstMask))
				else
					local dstWord = buffer.readu32(setBits, dstWordOff)
					if bit32.btest(dstWord, dstMask) then
						buffer.writeu32(setBits, dstWordOff, bit32.band(dstWord, bit32.bnot(dstMask)))
					end
				end
			else
				local pv = st._playerValues
				pv[slot] = pv[lastSlot]
				pv[lastSlot] = nil
			end
		end
	else
		local idx0 = lastSlot - 1
		local wordOff = bit32.rshift(idx0, 5) * 4
		local mask = bit32.lshift(1, bit32.band(idx0, 31))
		for i = 1, activeStateCount do
			local st = ACTIVE_STATES[i]
			if st._isNumeric then
				local setBits = st._setBits
				local word = buffer.readu32(setBits, wordOff)
				if bit32.btest(word, mask) then
					buffer.writeu32(setBits, wordOff, bit32.band(word, bit32.bnot(mask)))
				end
			else
				st._playerValues[lastSlot] = nil
			end
		end
	end

	SLOT_PLAYERS[lastSlot] = nil
	playerCount = lastSlot - 1
end

local function ensureRegistry()
	if registryInitialized then
		return
	end
	registryInitialized = true
	for _, player in Players:GetPlayers() do
		registerGlobalPlayer(player)
	end
	Players.PlayerAdded:Connect(registerGlobalPlayer)
	Players.PlayerRemoving:Connect(unregisterGlobalPlayer)
end

local MapState = {}
MapState.__index = MapState
local warnedAliases = {}

local function isPlayer(key: any): boolean
	return typeof(key) == "Instance" and key:IsA("Player")
end

--[=[
	Constructs a new MapState.
	@param globalEvent The shared RemoteEvent
	@param serviceName Owning service name (routing key)
	@param fieldName Field name (routing key, also used as signal name)
	@param default Default/initial value for all players
]=]
function MapState.new(globalEvent: RemoteEvent, serviceName: string, fieldName: string, default: any)
	ensureRegistry()

	local isNum = type(default) == "number"
	local bufCap = 0
	local numBuf: buffer? = nil
	local setBits: buffer? = nil
	local playerValues: { any }? = nil

	if isNum then
		bufCap = INITIAL_BUF_CAP
		while bufCap < playerCount do
			bufCap *= 2
		end
		numBuf = buffer.create(bufCap * 8)
		setBits = buffer.create(bit32.rshift(bufCap + 31, 5) * 4)
	else
		playerValues = {}
	end

	activeStateCount += 1
	local self = setmetatable({
		isState = true,
		_replicateToClients = true,
		_dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName),
		_default = default,
		_value = default,
		_isNumeric = isNum,
		_bufCap = bufCap,
		_numBuf = numBuf,
		_setBits = setBits,
		_playerValues = playerValues,
		_customKeys = nil :: { [any]: any }?,
		_activeIdx = activeStateCount,
	}, MapState)

	ACTIVE_STATES[activeStateCount] = self
	return self
end

-- Setters
--[=[ Set the fallback value for ALL unassigned keys. ]=]
function MapState:setDefault(value: any)
	local oldValue = self._value
	self._value = value

	if self._isNumeric then
		local setBits = self._setBits
		for slot = 1, playerCount do
			local idx0 = slot - 1
			local word = buffer.readu32(setBits, bit32.rshift(idx0, 5) * 4)
			if not bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
				self._dispatcher:fireClient(SLOT_PLAYERS[slot], value)
			end
		end
	else
		local playerValues = self._playerValues
		for slot = 1, playerCount do
			if playerValues[slot] == nil then
				self._dispatcher:fireClient(SLOT_PLAYERS[slot], value)
			end
		end
	end

	if oldValue ~= value then
		self._dispatcher:fire(value, oldValue, nil)
	end
end

--[=[ Set a custom value for a specific key (e.g. Player). ]=]
function MapState:set(key: any, value: any)
	local slot = PLAYER_SLOTS[key]
	if slot == nil and isPlayer(key) then
		slot = registerGlobalPlayer(key)
	end

	if slot ~= nil then
		local oldValue: any
		if self._isNumeric then
			if type(value) == "number" then
				local idx0 = slot - 1
				local wordOff = bit32.rshift(idx0, 5) * 4
				local mask = bit32.lshift(1, bit32.band(idx0, 31))
				local setBits = self._setBits
				local numBuf = self._numBuf
				local word = buffer.readu32(setBits, wordOff)
				if bit32.btest(word, mask) then
					oldValue = buffer.readf64(numBuf, idx0 * 8)
				else
					oldValue = self._value
					buffer.writeu32(setBits, wordOff, bit32.bor(word, mask))
				end
				buffer.writef64(numBuf, idx0 * 8, value)
				self._dispatcher:fireClient(key, value)
				if oldValue ~= value then
					self._dispatcher:fire(value, oldValue, key)
				end
				return
			else
				promoteToTable(self)
			end
		end

		local pv = self._playerValues
		local rawOld = pv[slot]
		oldValue = if rawOld == nil then self._value elseif rawOld == NONE then nil else rawOld
		pv[slot] = if value == nil then NONE else value
		self._dispatcher:fireClient(key, value)
		if oldValue ~= value then
			self._dispatcher:fire(value, oldValue, key)
		end
		return
	end

	local customKeys = self._customKeys
	if customKeys == nil then
		customKeys = {}
		self._customKeys = customKeys
	end
	local rawOld = customKeys[key]
	local oldValue = if rawOld == nil then self._value elseif rawOld == NONE then nil else rawOld
	customKeys[key] = if value == nil then NONE else value
	if oldValue ~= value then
		self._dispatcher:fire(value, oldValue, key)
	end
end

local function warnDeprecated(aliasName: string)
	if warnedAliases[aliasName] then
		return
	end
	warnedAliases[aliasName] = true
	warn(`[Framework] MapState:{aliasName} is deprecated. Use MapState:set/get/clear instead.`)
end

function MapState:setFor(key: any, value: any)
	warnDeprecated("setFor")
	self:set(key, value)
end

--[=[ Set a value for keys matching a predicate function. ]=]
function MapState:setFilter(predicate: (any, any) -> boolean, value: any)
	for key, val in self:getEach() do
		if predicate(key, val) then
			self:set(key, value)
		end
	end
end

-- Clearing
--[=[ Clear a specific key. It reverts to the fallback default. ]=]
function MapState:clear(key: any)
	local slot = PLAYER_SLOTS[key]
	if slot ~= nil then
		if self._isNumeric then
			local idx0 = slot - 1
			local wordOff = bit32.rshift(idx0, 5) * 4
			local mask = bit32.lshift(1, bit32.band(idx0, 31))
			local setBits = self._setBits
			local word = buffer.readu32(setBits, wordOff)
			if not bit32.btest(word, mask) then
				return
			end
			local oldValue = buffer.readf64(self._numBuf, idx0 * 8)
			buffer.writeu32(setBits, wordOff, bit32.band(word, bit32.bnot(mask)))
			self._dispatcher:fireClient(key, self._value)
			if oldValue ~= self._value then
				self._dispatcher:fire(self._value, oldValue, key)
			end
			return
		end

		local pv = self._playerValues
		local rawOld = pv[slot]
		if rawOld == nil then
			return
		end
		local oldValue = if rawOld == NONE then nil else rawOld
		pv[slot] = nil
		self._dispatcher:fireClient(key, self._value)
		if oldValue ~= self._value then
			self._dispatcher:fire(self._value, oldValue, key)
		end
		return
	end

	local customKeys = self._customKeys
	if customKeys == nil then
		return
	end
	local rawOld = customKeys[key]
	if rawOld == nil then
		return
	end
	local oldValue = if rawOld == NONE then nil else rawOld
	customKeys[key] = nil
	if oldValue ~= self._value then
		self._dispatcher:fire(self._value, oldValue, key)
	end
end

function MapState:clearFor(key: any)
	warnDeprecated("clearFor")
	self:clear(key)
end

--[=[ Clear ALL keys. Everything reverts to the fallback default. ]=]
function MapState:clearAll()
	local customKeys = self._customKeys
	local hadKeys = playerCount > 0 or (customKeys ~= nil and next(customKeys) ~= nil)
	if self._isNumeric then
		buffer.fill(self._setBits, 0, 0)
	else
		table.clear(self._playerValues)
	end
	if customKeys ~= nil then
		table.clear(customKeys)
	end
	self._dispatcher:fireAllClients(self._value)
	if hadKeys then
		self._dispatcher:fire(self._value, nil, nil)
	end
end

-- Getters
--[=[ Get the current value for a key. Returns the specific key value if set, else the fallback default. ]=]
function MapState:get(key: any): any
	local slot = PLAYER_SLOTS[key]
	if slot ~= nil then
		if self._isNumeric then
			local idx0 = slot - 1
			local word = buffer.readu32(self._setBits, bit32.rshift(idx0, 5) * 4)
			if bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
				return buffer.readf64(self._numBuf, idx0 * 8)
			end
			return self._value
		end
		local val = self._playerValues[slot]
		if val == nil then
			return self._value
		end
		if val == NONE then
			return nil
		end
		return val
	end

	local customKeys = self._customKeys
	if customKeys == nil then
		return self._value
	end
	local val = customKeys[key]
	if val == nil then
		return self._value
	end
	if val == NONE then
		return nil
	end
	return val
end

function MapState:getFor(key: any): any
	warnDeprecated("getFor")
	return self:get(key)
end

-- Iteration & Observation
--[=[ Returns an iterator over all keys with explicit overrides and their values. ]=]
function MapState:getEach()
	local slot = 0
	local count = playerCount
	local isNum = self._isNumeric
	local numBuf = self._numBuf
	local setBits = self._setBits
	local playerValues = self._playerValues
	local customKeys = self._customKeys
	local customKey = nil
	local doingCustom = false

	return function()
		if not doingCustom then
			if isNum then
				while slot < count do
					slot += 1
					local idx0 = slot - 1
					local word = buffer.readu32(setBits, bit32.rshift(idx0, 5) * 4)
					if bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
						return SLOT_PLAYERS[slot], buffer.readf64(numBuf, idx0 * 8)
					end
				end
			else
				while slot < count do
					slot += 1
					local val = playerValues[slot]
					if val ~= nil then
						if val == NONE then
							val = nil
						end
						return SLOT_PLAYERS[slot], val
					end
				end
			end
			doingCustom = true
		end
		if customKeys ~= nil then
			local key, rawVal = next(customKeys, customKey)
			if key ~= nil then
				customKey = key
				return key, if rawVal == NONE then nil else rawVal
			end
		end
		return nil
	end
end

--[=[ Observe a specific key's value. Fires immediately, then on changes.
      Returns a cleanup function. ]=]
function MapState:observe(key: any, callback: (any, any) -> ())
	local lastValue = self:get(key)
	task.defer(callback, lastValue, nil)

	local connection = self._dispatcher:connect(function(_: any, _: any, changedKey: any)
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

-- Cleanup
--[=[ Destroy the MapState. Unregisters from the global slot registry and cleans up signal. ]=]
function MapState:destroy()
	local idx = self._activeIdx
	if idx ~= nil then
		self._activeIdx = nil
		if idx ~= activeStateCount then
			local last = ACTIVE_STATES[activeStateCount]
			ACTIVE_STATES[idx] = last
			last._activeIdx = idx
		end
		ACTIVE_STATES[activeStateCount] = nil
		activeStateCount -= 1
	end
	if self._playerValues ~= nil then
		table.clear(self._playerValues)
	end
	if self._customKeys ~= nil then
		table.clear(self._customKeys)
	end
	self._numBuf = nil
	self._setBits = nil
	self._dispatcher:destroy()
end

return MapState
