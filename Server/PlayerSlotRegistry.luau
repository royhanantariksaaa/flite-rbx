--!native
--!optimize 2
--[=[
	@module PlayerSlotRegistry
	@within Flite

	Global 0-based Player -> slot registry shared across all per-player server systems
	(e.g. MapState). Uses 2 Players connections total for the entire server and notifies
	registered listeners on slot growth and O(1) swap-remove on PlayerRemoving.
]=]

local Players = game:GetService("Players")

local INITIAL_CAP = 16

local PlayerSlotRegistry = {}

-- Exposed directly so hot paths (MapState:get / :set) do a single table lookup with 0 call overhead
local PLAYER_SLOTS: { [Player]: number } = {} -- Player -> idx0 (0, 1, 2, ...)
local SLOT_PLAYERS: { Player } = table.create(INITIAL_CAP) -- 1-based: [idx0 + 1] -> Player
local playerCount = 0

local onGrowCallbacks: { (newCount: number) -> () } = {}
local onSwapRemoveCallbacks: { (dstIdx0: number, srcIdx0: number) -> () } = {}
local onPopLastCallbacks: { (lastIdx0: number) -> () } = {}
local initialized = false

PlayerSlotRegistry.slots = PLAYER_SLOTS
PlayerSlotRegistry.players = SLOT_PLAYERS

function PlayerSlotRegistry.count(): number
	return playerCount
end

function PlayerSlotRegistry.register(player: Player): number?
	local existing = PLAYER_SLOTS[player]
	if existing ~= nil then
		return existing
	end
	-- Reject departed players so late async writes cannot permanently leak slots
	if player.Parent ~= Players then
		return nil
	end
	local idx0 = playerCount
	playerCount = idx0 + 1
	PLAYER_SLOTS[player] = idx0
	SLOT_PLAYERS[playerCount] = player

	for i = 1, #onGrowCallbacks do
		onGrowCallbacks[i](playerCount)
	end
	return idx0
end

local function unregisterPlayer(player: Player)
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
		for i = 1, #onSwapRemoveCallbacks do
			onSwapRemoveCallbacks[i](idx0, lastIdx0)
		end
	else
		for i = 1, #onPopLastCallbacks do
			onPopLastCallbacks[i](lastIdx0)
		end
	end

	SLOT_PLAYERS[playerCount] = nil
	playerCount = lastIdx0
end

function PlayerSlotRegistry.ensureInitialized()
	if initialized then
		return
	end
	initialized = true
	for _, player in Players:GetPlayers() do
		PlayerSlotRegistry.register(player)
	end
	Players.PlayerAdded:Connect(PlayerSlotRegistry.register)
	Players.PlayerRemoving:Connect(unregisterPlayer)
end

function PlayerSlotRegistry.onLifecycle(
	onGrow: (newCount: number) -> (),
	onSwapRemove: (dstIdx0: number, srcIdx0: number) -> (),
	onPopLast: (lastIdx0: number) -> ()
)
	onGrowCallbacks[#onGrowCallbacks + 1] = onGrow
	onSwapRemoveCallbacks[#onSwapRemoveCallbacks + 1] = onSwapRemove
	onPopLastCallbacks[#onPopLastCallbacks + 1] = onPopLast
end

return PlayerSlotRegistry
