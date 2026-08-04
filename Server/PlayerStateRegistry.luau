--!native
--!optimize 2
--[=[
	@module PlayerStateRegistry
	@within Flite

	Fans the shared player lifecycle out to registered state containers. Weak
	registries avoid retaining abandoned states, while two engine connections
	replace the per-state connections previously owned by MapState and
	ChannelState.
]=]

local Players = game:GetService("Players")

local PlayerStateRegistry = {}

local addedStates = setmetatable({}, { __mode = "k" })
local removingStates = setmetatable({}, { __mode = "k" })

Players.PlayerAdded:Connect(function(player)
	for state in addedStates do
		state:_registerPlayer(player)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	for state in removingStates do
		state:_unregisterPlayer(player)
	end
end)

--[=[
	Registers a state for player removal and optionally player addition events.
	@param state State implementing `_unregisterPlayer` and, when requested, `_registerPlayer`.
	@param includeAdded Whether the state tracks newly joined players.
]=]
function PlayerStateRegistry.register(state: any, includeAdded: boolean)
	removingStates[state] = true
	if includeAdded then
		addedStates[state] = true
		for _, player in Players:GetPlayers() do
			state:_registerPlayer(player)
		end
	end
end

--[=[
	Removes a state from shared player lifecycle dispatch.
	@param state Previously registered state.
]=]
function PlayerStateRegistry.unregister(state: any)
	addedStates[state] = nil
	removingStates[state] = nil
end

return PlayerStateRegistry
