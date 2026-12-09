--!native
--!optimize 2
--[=[
	@module CancelToken
	@within Flite

	VM-optimized cooperative cancellation token:
	- Array-only hot layout (`self[1..4]` GETTABLEN) + `id` field.
	- Packed `0x` bitflags in `self[1]`:
	    0x01 : FLAG_CANCELLED
	    0x02 : FLAG_INLINE_LISTENER (single callback stored directly in self[3], 0 table alloc)
	- Lazy listener array (0 eager `_listeners = {}` table allocation).
]=]

local FLAG_CANCELLED = 0x01
local FLAG_INLINE_LISTENER = 0x02

local F_FLAGS = 1
local F_REASON = 2
local F_LISTENERS = 3

local function NOOP() end

local CancelToken = {}
CancelToken.__index = CancelToken
local nextTokenId = 0

function CancelToken.new()
	nextTokenId += 1
	local self: any = table.create(3)
	self[F_FLAGS] = 0
	self.id = "ct_" .. tostring(nextTokenId)
	return setmetatable(self, CancelToken)
end

function CancelToken:isCancelled(): boolean
	return bit32.btest(self[F_FLAGS], FLAG_CANCELLED)
end

function CancelToken:getReason()
	return self[F_REASON]
end

function CancelToken:onCancel(callback: (any?) -> ())
	local flags = self[F_FLAGS]
	if bit32.btest(flags, FLAG_CANCELLED) then
		callback(self[F_REASON])
		return NOOP
	end

	local listeners = self[F_LISTENERS]
	if listeners == nil then
		self[F_FLAGS] = bit32.bor(flags, FLAG_INLINE_LISTENER)
		self[F_LISTENERS] = callback
		return function()
			if bit32.btest(self[F_FLAGS], FLAG_INLINE_LISTENER) and self[F_LISTENERS] == callback then
				self[F_FLAGS] = bit32.band(self[F_FLAGS], bit32.bnot(FLAG_INLINE_LISTENER))
				self[F_LISTENERS] = nil
			end
		end
	elseif bit32.btest(flags, FLAG_INLINE_LISTENER) then
		local list = { listeners, callback }
		self[F_FLAGS] = bit32.band(flags, bit32.bnot(FLAG_INLINE_LISTENER))
		self[F_LISTENERS] = list
		return function()
			if list[2] == callback then
				list[2] = false
			end
		end
	else
		local idx = #listeners + 1
		listeners[idx] = callback
		return function()
			if listeners[idx] == callback then
				listeners[idx] = false
			end
		end
	end
end

function CancelToken:cancel(reason: any?)
	local flags = self[F_FLAGS]
	if bit32.btest(flags, FLAG_CANCELLED) then
		return
	end

	self[F_FLAGS] = bit32.bor(flags, FLAG_CANCELLED)
	self[F_REASON] = reason

	local listeners = self[F_LISTENERS]
	self[F_LISTENERS] = nil
	if listeners ~= nil then
		if bit32.btest(flags, FLAG_INLINE_LISTENER) then
			listeners(reason)
		else
			for i = 1, #listeners do
				local fn = listeners[i]
				if type(fn) == "function" then
					fn(reason)
				end
			end
			table.clear(listeners)
		end
	end
end

return CancelToken
