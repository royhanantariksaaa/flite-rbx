--!native
--!optimize 2
--[=[
	@module ChannelState
	@within Flite

	Native-C targeted reactive state:
	- Stores subscriber membership as a contiguous `u32` bitset `buffer` indexed
	  by `PlayerSlotRegistry` `idx0` (8 bytes for <=64 players, 0 hash tables, 0 GC edges).
	- Automatically grows and swap-removes bits via `PlayerSlotRegistry.onLifecycle`
	  (0 per-instance PlayerRemoving connections, 0 IsA calls on hot paths).
	- Broadcasts `:set()` by scanning set bits with `bit32.countrz` (trailing-zero count).
]=]

local FrameworkSignal = require(script.Parent.FrameworkSignal)
local PlayerSlotRegistry = require(script.Parent.PlayerSlotRegistry)

local PLAYER_SLOTS = PlayerSlotRegistry.slots
local SLOT_PLAYERS = PlayerSlotRegistry.players

local INITIAL_CAP = 64 -- 8 bytes (2 x u32 words)

local function bitsetBytesForCap(cap: number): number
	return bit32.rshift(cap + 31, 5) * 4
end

local ACTIVE_CHANNELS: { any } = {}
local activeChannelCount = 0

local function growBitset(ch: any, needed: number)
	local newCap = ch._cap * 2
	while newCap < needed do
		newCap *= 2
	end
	local oldBytes = bitsetBytesForCap(ch._cap)
	local newBuf = buffer.create(bitsetBytesForCap(newCap))
	buffer.copy(newBuf, 0, ch._bits, 0, oldBytes)
	ch._bits = newBuf
	ch._cap = newCap
end

PlayerSlotRegistry.onLifecycle(
	function(newCount: number)
		for i = 1, activeChannelCount do
			local ch = ACTIVE_CHANNELS[i]
			if newCount > ch._cap then
				growBitset(ch, newCount)
			end
		end
	end,
	function(idx0: number, lastIdx0: number)
		local dstOff = bit32.rshift(idx0, 5) * 4
		local dstMask = bit32.lshift(1, bit32.band(idx0, 31))
		local srcOff = bit32.rshift(lastIdx0, 5) * 4
		local srcMask = bit32.lshift(1, bit32.band(lastIdx0, 31))
		for i = 1, activeChannelCount do
			local buf: buffer = ACTIVE_CHANNELS[i]._bits
			local srcWord = buffer.readu32(buf, srcOff)
			if bit32.btest(srcWord, srcMask) then
				buffer.writeu32(buf, srcOff, bit32.band(srcWord, bit32.bnot(srcMask)))
				buffer.writeu32(buf, dstOff, bit32.bor(buffer.readu32(buf, dstOff), dstMask))
			else
				buffer.writeu32(buf, dstOff, bit32.band(buffer.readu32(buf, dstOff), bit32.bnot(dstMask)))
			end
		end
	end,
	function(lastIdx0: number)
		local off = bit32.rshift(lastIdx0, 5) * 4
		local mask = bit32.lshift(1, bit32.band(lastIdx0, 31))
		for i = 1, activeChannelCount do
			local buf: buffer = ACTIVE_CHANNELS[i]._bits
			local word = buffer.readu32(buf, off)
			if bit32.btest(word, mask) then
				buffer.writeu32(buf, off, bit32.band(word, bit32.bnot(mask)))
			end
		end
	end
)

local ChannelState = {}
ChannelState.__index = ChannelState
ChannelState.isState = true
ChannelState._replicateToClients = true

function ChannelState.new(globalEvent: RemoteEvent, serviceName: string, fieldName: string, default: any)
	PlayerSlotRegistry.ensureInitialized()
	local cap = INITIAL_CAP
	local curCount = PlayerSlotRegistry.count()
	while cap < curCount do
		cap *= 2
	end

	activeChannelCount += 1
	local self = setmetatable({
		_dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName),
		_default = default,
		_value = default,
		_bits = buffer.create(bitsetBytesForCap(cap)),
		_cap = cap,
		_activeIdx = activeChannelCount,
	}, ChannelState)

	ACTIVE_CHANNELS[activeChannelCount] = self
	return self
end

function ChannelState:subscribe(player: Player)
	local idx0 = PLAYER_SLOTS[player]
	if idx0 == nil then
		idx0 = PlayerSlotRegistry.register(player)
		if idx0 == nil then
			return
		end
	end
	if idx0 >= self._cap then
		growBitset(self, idx0 + 1)
	end
	local off = bit32.rshift(idx0, 5) * 4
	local mask = bit32.lshift(1, bit32.band(idx0, 31))
	local word = buffer.readu32(self._bits, off)
	if not bit32.btest(word, mask) then
		buffer.writeu32(self._bits, off, bit32.bor(word, mask))
		self._dispatcher:fireClient(player, self._value)
	end
end

function ChannelState:unsubscribe(player: Player)
	local idx0 = PLAYER_SLOTS[player]
	if idx0 == nil or idx0 >= self._cap then
		return
	end
	local off = bit32.rshift(idx0, 5) * 4
	local mask = bit32.lshift(1, bit32.band(idx0, 31))
	local word = buffer.readu32(self._bits, off)
	if bit32.btest(word, mask) then
		buffer.writeu32(self._bits, off, bit32.band(word, bit32.bnot(mask)))
	end
end

function ChannelState:getSubscribers(): { Player }
	local list = {}
	local nPlayers = PlayerSlotRegistry.count()
	if nPlayers == 0 then
		return list
	end
	local buf: buffer = self._bits
	local wordCount = bit32.rshift(math.min(nPlayers, self._cap) + 31, 5)
	for w = 0, wordCount - 1 do
		local word = buffer.readu32(buf, w * 4)
		local baseIdx = w * 32
		while word ~= 0 do
			local bit = bit32.countrz(word)
			local plr = SLOT_PLAYERS[baseIdx + bit + 1]
			if plr then
				list[#list + 1] = plr
			end
			word = bit32.band(word, word - 1)
		end
	end
	return list
end

function ChannelState:set(value: any)
	local oldValue = self._value
	self._value = value

	local nPlayers = PlayerSlotRegistry.count()
	if nPlayers > 0 then
		local buf: buffer = self._bits
		local dispatcher = self._dispatcher
		local wordCount = bit32.rshift(math.min(nPlayers, self._cap) + 31, 5)
		for w = 0, wordCount - 1 do
			local word = buffer.readu32(buf, w * 4)
			local baseIdx = w * 32
			while word ~= 0 do
				local bit = bit32.countrz(word)
				local plr = SLOT_PLAYERS[baseIdx + bit + 1]
				if plr then
					dispatcher:fireClient(plr, value)
				end
				word = bit32.band(word, word - 1)
			end
		end
	end

	if oldValue ~= value then
		self._dispatcher:fire(value, oldValue)
	end
end

function ChannelState:get(player: Player?): any
	if player ~= nil then
		local idx0 = PLAYER_SLOTS[player]
		if idx0 ~= nil then
			if idx0 >= self._cap then
				return self._default
			end
			local word = buffer.readu32(self._bits, bit32.rshift(idx0, 5) * 4)
			if not bit32.btest(word, bit32.lshift(1, bit32.band(idx0, 31))) then
				return self._default
			end
		elseif typeof(player) == "Instance" and player:IsA("Player") then
			return self._default
		end
	end
	return self._value
end

function ChannelState:observe(callback: (any, any) -> ())
	task.defer(callback, self._value, nil)
	local connection = self._dispatcher:connect(callback)
	return function()
		connection:disconnect()
	end
end

function ChannelState:destroy()
	local idx = self._activeIdx
	if idx and idx > 0 then
		self._activeIdx = 0
		if idx ~= activeChannelCount then
			local moved = ACTIVE_CHANNELS[activeChannelCount]
			ACTIVE_CHANNELS[idx] = moved
			moved._activeIdx = idx
		end
		ACTIVE_CHANNELS[activeChannelCount] = nil
		activeChannelCount -= 1
	end
	buffer.fill(self._bits, 0, 0)
	self._dispatcher:destroy()
end

return ChannelState
