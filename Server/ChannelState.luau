--!native
--!optimize 2
--[=[
	@module ChannelState
	@within Flite

	ChannelState
	Targeted reactive state. Replicates a value only to specific subscribed players.
	Uses shared PlayerSlotRegistry (0 per-instance PlayerRemoving connections, 0 IsA calls).
]=]

local FrameworkSignal = require(script.Parent.FrameworkSignal)
local PlayerSlotRegistry = require(script.Parent.PlayerSlotRegistry)

local PLAYER_SLOTS = PlayerSlotRegistry.slots

local ChannelState = {}
ChannelState.__index = ChannelState

function ChannelState.new(globalEvent: RemoteEvent, serviceName: string, fieldName: string, default: any)
	PlayerSlotRegistry.ensureInitialized()
	local self = setmetatable({}, ChannelState)

	self.isState = true
	self._replicateToClients = true
	self._dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)

	self._default = default
	self._value = default
	self._subscribers = {} -- { [Player] = true }

	return self
end

function ChannelState:subscribe(player: Player)
	if not self._subscribers[player] then
		self._subscribers[player] = true
		self._dispatcher:fireClient(player, self._value)
	end
end

function ChannelState:unsubscribe(player: Player)
	self._subscribers[player] = nil
end

function ChannelState:getSubscribers(): { Player }
	local list = {}
	for player in self._subscribers do
		if PLAYER_SLOTS[player] ~= nil or player.Parent ~= nil then
			list[#list + 1] = player
		else
			self._subscribers[player] = nil
		end
	end
	return list
end

function ChannelState:set(value: any)
	local oldValue = self._value
	self._value = value

	for player in self._subscribers do
		if PLAYER_SLOTS[player] ~= nil or player.Parent ~= nil then
			self._dispatcher:fireClient(player, value)
		else
			self._subscribers[player] = nil
		end
	end

	if oldValue ~= value then
		self._dispatcher:fire(value, oldValue)
	end
end

function ChannelState:get(player: Player?): any
	if player ~= nil and (PLAYER_SLOTS[player] ~= nil or (typeof(player) == "Instance" and player:IsA("Player"))) then
		if not self._subscribers[player] then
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
	table.clear(self._subscribers)
	self._dispatcher:destroy()
end

return ChannelState
