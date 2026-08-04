--!native
--!optimize 2
--!strict
--[=[
	@module FrameScheduler
	@within Flite

	Runs lightweight internal heartbeat jobs through one shared connection. Jobs
	are stored in dense parallel arrays and removed with swap-delete outside a
	frame, keeping iteration compact as hooks are created and destroyed.
]=]

local RunService = game:GetService("RunService")

local FrameScheduler = {}

type Callback = (deltaTime: number) -> ()
type HandleImpl = {
	_index: number,
	_connected: boolean,
	Disconnect: (self: HandleImpl) -> (),
}

export type Handle = HandleImpl

local callbacks = {} :: { Callback }
local handles = {} :: { HandleImpl }
local count = 0
local heartbeatConnection: RBXScriptConnection? = nil
local stepping = false
local needsCompaction = false

local Handle = {}
Handle.__index = Handle

local function stopIfIdle()
	if count == 0 and heartbeatConnection then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
end

local function removeAt(index: number)
	local removedHandle = handles[index]
	local lastHandle = handles[count]

	if index ~= count then
		callbacks[index] = callbacks[count]
		handles[index] = lastHandle
		lastHandle._index = index
	end

	callbacks[count] = nil :: any
	handles[count] = nil :: any
	count -= 1
	removedHandle._index = 0
	stopIfIdle()
end

function Handle:Disconnect()
	local handle = self :: HandleImpl
	if not handle._connected then
		return
	end

	handle._connected = false
	if stepping then
		needsCompaction = true
		return
	end

	removeAt(handle._index)
end

local function compact()
	local writeIndex = 1
	for readIndex = 1, count do
		local handle = handles[readIndex]
		if handle._connected then
			if writeIndex ~= readIndex then
				callbacks[writeIndex] = callbacks[readIndex]
				handles[writeIndex] = handle
			end
			handle._index = writeIndex
			writeIndex += 1
		else
			handle._index = 0
		end
	end

	for index = writeIndex, count do
		callbacks[index] = nil :: any
		handles[index] = nil :: any
	end

	count = writeIndex - 1
	needsCompaction = false
	stopIfIdle()
end

local function step(deltaTime: number)
	local frameCount = count
	stepping = true

	for index = 1, frameCount do
		local handle = handles[index]
		if handle._connected then
			local ok, err = pcall(callbacks[index], deltaTime)
			if not ok then
				warn(`[Flite] Internal frame job failed: {err}`)
			end
		end
	end

	stepping = false
	if needsCompaction then
		compact()
	end
end

local function ensureRunning()
	if not heartbeatConnection then
		heartbeatConnection = RunService.Heartbeat:Connect(step)
	end
end

--[=[
	Registers a lightweight job on the shared Heartbeat scheduler.
	@param callback Called once per Heartbeat with `deltaTime`.
	@return Handle with an idempotent `Disconnect` method.
]=]
function FrameScheduler.register(callback: Callback): Handle
	assert(type(callback) == "function", "FrameScheduler.register callback must be a function")

	count += 1
	local handle = setmetatable({
		_index = count,
		_connected = true,
	}, Handle) :: any
	callbacks[count] = callback
	handles[count] = handle
	ensureRunning()
	return handle
end

return FrameScheduler
