--!native
--!optimize 2
--[=[
	@module MapState
	@within Flite

	Native-C-style per-player reactive state:
	- Single global shared Player slot registry across ALL MapState instances
	  (0-based `idx0`, 2 Players connections total for the entire server).
	- Array-only hot layout (`self[1..6]` -> Luau `GETTABLEN` direct offset, 0 hash probes on hot paths):
	    self[1] : packed u32 header -> bit 0 (0x01): FLAG_NUMERIC | bits 8..23: bufCap
	    self[2] : current default value
	    self[3] : storage (single unified `buffer` when numeric, else dense `_playerValues` array)
	    self[4] : dispatcher (FrameworkSignal)
	    self[5] : lazy `_customKeys` hash table (nil until non-Player key used)
	    self[6] : active registry index
	- Single unified `buffer` memory layout (L1 cache-line co-located):
	    bytes [0 .. bitsetBytes-1] : u32 presence bitset (1 bit per player; 8B for <=64 players)
	    bytes [bitsetBytes .. end] : f64 player values (8B per player; compiles to native MOVSD)
	  Initial capacity = 16 players (136 bytes total; auto-grows geometrically).
	  Seamlessly promotes to dense Luau array if a non-number or `nil` is written.
]=]

local Players = game:GetService("Players")
local FrameworkSignal = require(script.Parent.FrameworkSignal)

local NONE = newproxy(false)
local INITIAL_BUF_CAP = 16

-- Packed header bitmasks in self[1]
local FLAG_NUMERIC = 0x01
local CAP_SHIFT = 8

-- Hot array slot indices (GETTABLEN)
local F_HEADER = 1
local F_DEFAULT = 2
local F_STORAGE = 3
local F_DISPATCHER = 4
local F_CUSTOM = 5
local F_ACTIVE_IDX = 6

-- === GLOBAL SHARED PLAYER SLOT REGISTRY (0-based idx0 for zero subtraction) ===
local PLAYER_SLOTS: { [Player]: number } = {} -- Player -> idx0 (0, 1, 2, ...)
local SLOT_PLAYERS: { Player } = table.create(INITIAL_BUF_CAP) -- 1-based: [idx0 + 1] -> Player
local playerCount = 0

local ACTIVE_STATES: { any } = {}
local activeStateCount = 0
local registryInitialized = false

-- Header layout helper: bitset bytes rounded to 8-byte alignment so f64 values stay 8-byte aligned!
local function bitsetBytesForCap(cap: number): number
	-- ceil(cap / 64) * 8 bytes (e.g. cap <= 64 -> 8 bytes; cap 65..128 -> 16 bytes)
	return bit32.rshift(cap + 63, 6) * 8
end

local function growUnifiedBuffer(state: any, minCap: number)
	local header = state[F_HEADER]
	local oldCap = bit32.rshift(header, CAP_SHIFT)
	local newCap = oldCap
	while newCap < minCap do
		newCap *= 2
	end
	local oldBitBytes = bitsetBytesForCap(oldCap)
	local newBitBytes = bitsetBytesForCap(newCap)
	local oldBuf: buffer = state[F_STORAGE]
	local newBuf = buffer.create(newBitBytes + newCap * 8)
	-- Copy presence bitset
	buffer.copy(newBuf, 0, oldBuf, 0, oldBitBytes)
	-- Copy f64 values
	buffer.copy(newBuf, newBitBytes, oldBuf, oldBitBytes, oldCap * 8)
	state[F_STORAGE] = newBuf
	state[F_HEADER] = bit32.bor(bit32.lshift(newCap, CAP_SHIFT), FLAG_NUMERIC)
end

local function promoteToTable(state: any)
	local cap = bit32.rshift(state[F_HEADER], CAP_SHIFT)
	local bitBytes = bitsetBytesForCap(cap)
	local buf: buffer = state[F_STORAGE]
	local values = table.create(math.max(playerCount, 16))
	for idx0 = 0, playerCount - 1 do
		local word = buffer.readu32(buf, bit32.rshift(idx0, 5) * 4)
		if bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
			values[idx0 + 1] = buffer.readf64(buf, bitBytes + idx0 * 8)
		end
	end
	state[F_HEADER] = 0
	state[F_STORAGE] = values
end

local function registerGlobalPlayer(player: Player): number
	local existing = PLAYER_SLOTS[player]
	if existing ~= nil then
		return existing
	end
	local idx0 = playerCount
	playerCount = idx0 + 1
	PLAYER_SLOTS[player] = idx0
	SLOT_PLAYERS[playerCount] = player

	for i = 1, activeStateCount do
		local st = ACTIVE_STATES[i]
		local h = st[F_HEADER]
		if bit32.btest(h, FLAG_NUMERIC) and playerCount > bit32.rshift(h, CAP_SHIFT) then
			growUnifiedBuffer(st, playerCount)
		end
	end
	return idx0
end

local function unregisterGlobalPlayer(player: Player)
	local idx0 = PLAYER_SLOTS[player]
	if idx0 == nil then
		return
	end
	PLAYER_SLOTS[player] = nil
	local lastIdx0 = playerCount - 1

	if idx0 ~= lastIdx0 then
		local lastPlayer = SLOT_PLAYERS[playerCount]
		PLAYER_SLOTS[lastPlayer] = idx0
		SLOT_PLAYERS[idx0 + 1] = lastPlayer

		local dstWordOff = bit32.rshift(idx0, 5) * 4
		local dstMask = bit32.lshift(1, bit32.band(idx0, 31))
		local srcWordOff = bit32.rshift(lastIdx0, 5) * 4
		local srcMask = bit32.lshift(1, bit32.band(lastIdx0, 31))

		for i = 1, activeStateCount do
			local st = ACTIVE_STATES[i]
			local h = st[F_HEADER]
			if bit32.btest(h, FLAG_NUMERIC) then
				local buf: buffer = st[F_STORAGE]
				local bitBytes = bitsetBytesForCap(bit32.rshift(h, CAP_SHIFT))
				local srcWord = buffer.readu32(buf, srcWordOff)
				if bit32.btest(srcWord, srcMask) then
					buffer.writeu32(buf, srcWordOff, bit32.band(srcWord, bit32.bnot(srcMask)))
					buffer.writef64(buf, bitBytes + idx0 * 8, buffer.readf64(buf, bitBytes + lastIdx0 * 8))
					local dstWord = buffer.readu32(buf, dstWordOff)
					buffer.writeu32(buf, dstWordOff, bit32.bor(dstWord, dstMask))
				else
					local dstWord = buffer.readu32(buf, dstWordOff)
					if bit32.btest(dstWord, dstMask) then
						buffer.writeu32(buf, dstWordOff, bit32.band(dstWord, bit32.bnot(dstMask)))
					end
				end
			else
				local pv = st[F_STORAGE]
				pv[idx0 + 1] = pv[lastIdx0 + 1]
				pv[lastIdx0 + 1] = nil
			end
		end
	else
		local wordOff = bit32.rshift(lastIdx0, 5) * 4
		local mask = bit32.lshift(1, bit32.band(lastIdx0, 31))
		for i = 1, activeStateCount do
			local st = ACTIVE_STATES[i]
			local h = st[F_HEADER]
			if bit32.btest(h, FLAG_NUMERIC) then
				local buf: buffer = st[F_STORAGE]
				local word = buffer.readu32(buf, wordOff)
				if bit32.btest(word, mask) then
					buffer.writeu32(buf, wordOff, bit32.band(word, bit32.bnot(mask)))
				end
			else
				st[F_STORAGE][lastIdx0 + 1] = nil
			end
		end
	end

	SLOT_PLAYERS[playerCount] = nil
	playerCount = lastIdx0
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
MapState.isState = true
MapState._replicateToClients = true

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

	local dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)
	local self: any = table.create(6)
	self[F_DEFAULT] = default
	self[F_DISPATCHER] = dispatcher

	if type(default) == "number" then
		local cap = INITIAL_BUF_CAP
		while cap < playerCount do
			cap *= 2
		end
		local bitBytes = bitsetBytesForCap(cap)
		self[F_HEADER] = bit32.bor(bit32.lshift(cap, CAP_SHIFT), FLAG_NUMERIC)
		self[F_STORAGE] = buffer.create(bitBytes + cap * 8)
	else
		self[F_HEADER] = 0
		self[F_STORAGE] = {}
	end

	activeStateCount += 1
	self[F_ACTIVE_IDX] = activeStateCount
	-- Minimal compatibility fields read by MetadataPublisher / ComputedState (2 hash nodes only)
	self._default = default
	self._dispatcher = dispatcher

	setmetatable(self, MapState)
	ACTIVE_STATES[activeStateCount] = self
	return self
end

-- Setters
--[=[ Set the fallback value for ALL unassigned keys. ]=]
function MapState:setDefault(value: any)
	local oldValue = self[F_DEFAULT]
	self[F_DEFAULT] = value
	local dispatcher = self[F_DISPATCHER]
	local h = self[F_HEADER]

	if bit32.btest(h, FLAG_NUMERIC) then
		local buf: buffer = self[F_STORAGE]
		for idx0 = 0, playerCount - 1 do
			local word = buffer.readu32(buf, bit32.rshift(idx0, 5) * 4)
			if not bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
				dispatcher:fireClient(SLOT_PLAYERS[idx0 + 1], value)
			end
		end
	else
		local pv = self[F_STORAGE]
		for slot = 1, playerCount do
			if pv[slot] == nil then
				dispatcher:fireClient(SLOT_PLAYERS[slot], value)
			end
		end
	end

	if oldValue ~= value then
		dispatcher:fire(value, oldValue, nil)
	end
end

--[=[ Set a custom value for a specific key (e.g. Player). ]=]
function MapState:set(key: any, value: any)
	local idx0 = PLAYER_SLOTS[key]
	if idx0 == nil and isPlayer(key) then
		idx0 = registerGlobalPlayer(key)
	end

	local dispatcher = self[F_DISPATCHER]

	if idx0 ~= nil then
		local h = self[F_HEADER]
		if bit32.btest(h, FLAG_NUMERIC) then
			if type(value) == "number" then
				local buf: buffer = self[F_STORAGE]
				local cap = bit32.rshift(h, CAP_SHIFT)
				local bitBytes = if cap <= 64 then 8 else bitsetBytesForCap(cap)
				local wordOff = bit32.rshift(idx0, 5) * 4
				local mask = bit32.lshift(1, bit32.band(idx0, 31))
				local valOff = bitBytes + idx0 * 8
				local word = buffer.readu32(buf, wordOff)
				local oldValue: any
				if bit32.btest(word, mask) then
					oldValue = buffer.readf64(buf, valOff)
				else
					oldValue = self[F_DEFAULT]
					buffer.writeu32(buf, wordOff, bit32.bor(word, mask))
				end
				buffer.writef64(buf, valOff, value)
				dispatcher:fireClient(key, value)
				if oldValue ~= value then
					dispatcher:fire(value, oldValue, key)
				end
				return
			else
				promoteToTable(self)
			end
		end

		local pv = self[F_STORAGE]
		local slot = idx0 + 1
		local rawOld = pv[slot]
		local oldValue = if rawOld == nil then self[F_DEFAULT] elseif rawOld == NONE then nil else rawOld
		pv[slot] = if value == nil then NONE else value
		dispatcher:fireClient(key, value)
		if oldValue ~= value then
			dispatcher:fire(value, oldValue, key)
		end
		return
	end

	local customKeys = self[F_CUSTOM]
	if customKeys == nil then
		customKeys = {}
		self[F_CUSTOM] = customKeys
	end
	local rawOld = customKeys[key]
	local oldValue = if rawOld == nil then self[F_DEFAULT] elseif rawOld == NONE then nil else rawOld
	customKeys[key] = if value == nil then NONE else value
	if oldValue ~= value then
		dispatcher:fire(value, oldValue, key)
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
	local idx0 = PLAYER_SLOTS[key]
	local dispatcher = self[F_DISPATCHER]
	local defVal = self[F_DEFAULT]

	if idx0 ~= nil then
		local h = self[F_HEADER]
		if bit32.btest(h, FLAG_NUMERIC) then
			local buf: buffer = self[F_STORAGE]
			local wordOff = bit32.rshift(idx0, 5) * 4
			local mask = bit32.lshift(1, bit32.band(idx0, 31))
			local word = buffer.readu32(buf, wordOff)
			if not bit32.btest(word, mask) then
				return
			end
			local cap = bit32.rshift(h, CAP_SHIFT)
			local bitBytes = if cap <= 64 then 8 else bitsetBytesForCap(cap)
			local oldValue = buffer.readf64(buf, bitBytes + idx0 * 8)
			buffer.writeu32(buf, wordOff, bit32.band(word, bit32.bnot(mask)))
			dispatcher:fireClient(key, defVal)
			if oldValue ~= defVal then
				dispatcher:fire(defVal, oldValue, key)
			end
			return
		end

		local pv = self[F_STORAGE]
		local slot = idx0 + 1
		local rawOld = pv[slot]
		if rawOld == nil then
			return
		end
		local oldValue = if rawOld == NONE then nil else rawOld
		pv[slot] = nil
		dispatcher:fireClient(key, defVal)
		if oldValue ~= defVal then
			dispatcher:fire(defVal, oldValue, key)
		end
		return
	end

	local customKeys = self[F_CUSTOM]
	if customKeys == nil then
		return
	end
	local rawOld = customKeys[key]
	if rawOld == nil then
		return
	end
	local oldValue = if rawOld == NONE then nil else rawOld
	customKeys[key] = nil
	if oldValue ~= defVal then
		dispatcher:fire(defVal, oldValue, key)
	end
end

function MapState:clearFor(key: any)
	warnDeprecated("clearFor")
	self:clear(key)
end

--[=[ Clear ALL keys. Everything reverts to the fallback default. ]=]
function MapState:clearAll()
	local customKeys = self[F_CUSTOM]
	local hadKeys = playerCount > 0 or (customKeys ~= nil and next(customKeys) ~= nil)
	local h = self[F_HEADER]
	if bit32.btest(h, FLAG_NUMERIC) then
		local bitBytes = bitsetBytesForCap(bit32.rshift(h, CAP_SHIFT))
		buffer.fill(self[F_STORAGE], 0, 0, bitBytes)
	else
		table.clear(self[F_STORAGE])
	end
	if customKeys ~= nil then
		table.clear(customKeys)
	end
	local dispatcher = self[F_DISPATCHER]
	local defVal = self[F_DEFAULT]
	dispatcher:fireAllClients(defVal)
	if hadKeys then
		dispatcher:fire(defVal, nil, nil)
	end
end

-- Getters
--[=[ Get the current value for a key. Returns the specific key value if set, else the fallback default. ]=]
function MapState:get(key: any): any
	local idx0 = PLAYER_SLOTS[key]
	if idx0 ~= nil then
		local h = self[F_HEADER]
		if bit32.btest(h, FLAG_NUMERIC) then
			local buf: buffer = self[F_STORAGE]
			if bit32.btest(buffer.readu32(buf, bit32.rshift(idx0, 5) * 4), bit32.lshift(1, bit32.band(idx0, 31))) then
				local cap = bit32.rshift(h, CAP_SHIFT)
				local bitBytes = if cap <= 64 then 8 else bitsetBytesForCap(cap)
				return buffer.readf64(buf, bitBytes + idx0 * 8)
			end
			return self[F_DEFAULT]
		end
		local val = self[F_STORAGE][idx0 + 1]
		if val == nil then
			return self[F_DEFAULT]
		end
		if val == NONE then
			return nil
		end
		return val
	end

	local customKeys = self[F_CUSTOM]
	if customKeys == nil then
		return self[F_DEFAULT]
	end
	local val = customKeys[key]
	if val == nil then
		return self[F_DEFAULT]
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
	local idx0 = -1
	local count = playerCount
	local h = self[F_HEADER]
	local isNum = bit32.btest(h, FLAG_NUMERIC)
	local storage = self[F_STORAGE]
	local bitBytes = if isNum then bitsetBytesForCap(bit32.rshift(h, CAP_SHIFT)) else 0
	local customKeys = self[F_CUSTOM]
	local customKey = nil
	local doingCustom = false

	return function()
		if not doingCustom then
			if isNum then
				while idx0 + 1 < count do
					idx0 += 1
					local word = buffer.readu32(storage, bit32.rshift(idx0, 5) * 4)
					if bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
						return SLOT_PLAYERS[idx0 + 1], buffer.readf64(storage, bitBytes + idx0 * 8)
					end
				end
			else
				while idx0 + 1 < count do
					idx0 += 1
					local val = storage[idx0 + 1]
					if val ~= nil then
						if val == NONE then
							val = nil
						end
						return SLOT_PLAYERS[idx0 + 1], val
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

	local connection = self[F_DISPATCHER]:connect(function(_: any, _: any, changedKey: any)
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
	local idx = self[F_ACTIVE_IDX]
	if idx ~= nil then
		self[F_ACTIVE_IDX] = nil
		if idx ~= activeStateCount then
			local last = ACTIVE_STATES[activeStateCount]
			ACTIVE_STATES[idx] = last
			last[F_ACTIVE_IDX] = idx
		end
		ACTIVE_STATES[activeStateCount] = nil
		activeStateCount -= 1
	end
	if not bit32.btest(self[F_HEADER], FLAG_NUMERIC) and self[F_STORAGE] ~= nil then
		table.clear(self[F_STORAGE])
	end
	if self[F_CUSTOM] ~= nil then
		table.clear(self[F_CUSTOM])
	end
	self[F_STORAGE] = nil
	self[F_DISPATCHER]:destroy()
end

return MapState
