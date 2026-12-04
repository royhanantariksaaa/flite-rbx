--!native
--!optimize 2
--[=[
	@module FrameworkSignal
	@within Flite

	Array-only, lazy-Echo FrameworkSignal:
	- 4-slot array table (`table.create(4)`, 0 hash nodes on the hot instance):
	    self[1] : globalEvent (RemoteEvent | UnreliableRemoteEvent)
	    self[2] : serviceName
	    self[3] : signalName
	    self[4] : localSignal (lazy `Echo.new()`, nil until first :connect/:once/:wait)
	- Optional self[5] (_schema) stored only when schemas are attached.
	- `:fire(...)` with 0 server subscribers is a single nil-branch check (0 calls to Echo).
]=]

local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)

local F_EVENT = 1
local F_SERVICE = 2
local F_SIGNAL = 3
local F_LOCAL = 4
local F_SCHEMA = 5

local FrameworkSignal = {}
FrameworkSignal.__index = FrameworkSignal

local function ensureLocalSignal(self: any)
	local ls = self[F_LOCAL]
	if ls == nil then
		ls = Signal.new()
		self[F_LOCAL] = ls
	end
	return ls
end

--[=[
	Constructs a new FrameworkSignal.
	@param globalEvent   The single shared RemoteEvent OR UnreliableRemoteEvent for signal traffic
	@param serviceName   Name of the owning service (routing key)
	@param signalName    Name of this signal (routing key)
]=]
function FrameworkSignal.new(globalEvent: RemoteEvent | UnreliableRemoteEvent, serviceName: string, signalName: string)
	local self: any = table.create(4)
	self[F_EVENT] = globalEvent
	self[F_SERVICE] = serviceName
	self[F_SIGNAL] = signalName
	return setmetatable(self, FrameworkSignal)
end

-- Firing
--[=[ Fire to local server listeners only. Does NOT cross the network. ]=]
function FrameworkSignal:fire(...)
	local ls = self[F_LOCAL]
	if ls ~= nil then
		ls:fire(...)
	end
end

--[=[ Fires the signal for one client. Does NOT fire local server listeners. ]=]
function FrameworkSignal:fireClient(player: Player, ...)
	self[F_EVENT]:FireClient(player, self[F_SERVICE], self[F_SIGNAL], ...)
end

--[=[ Fires the signal for all clients. Does NOT fire local server listeners. ]=]
function FrameworkSignal:fireAllClients(...)
	self[F_EVENT]:FireAllClients(self[F_SERVICE], self[F_SIGNAL], ...)
end

--[=[ Fire to one client AND local server listeners. ]=]
function FrameworkSignal:fireClientAndLocal(player: Player, ...)
	self[F_EVENT]:FireClient(player, self[F_SERVICE], self[F_SIGNAL], ...)
	local ls = self[F_LOCAL]
	if ls ~= nil then
		ls:fire(...)
	end
end

--[=[ Broadcast to ALL clients AND local server listeners. ]=]
function FrameworkSignal:fireAll(...)
	self[F_EVENT]:FireAllClients(self[F_SERVICE], self[F_SIGNAL], ...)
	local ls = self[F_LOCAL]
	if ls ~= nil then
		ls:fire(...)
	end
end

-- Subscribing
--[=[ Subscribe to this signal (server-side). Returns a connection. ]=]
function FrameworkSignal:connect(callback: (...any) -> ())
	return ensureLocalSignal(self):connect(callback)
end

--[=[ Subscribe once. Auto-disconnects after the first fire. ]=]
function FrameworkSignal:once(callback: (...any) -> ())
	return ensureLocalSignal(self):once(callback)
end

--[=[ Yield the calling thread until this signal fires. Returns the fired args. ]=]
function FrameworkSignal:wait()
	return ensureLocalSignal(self):wait()
end

-- Schema accessor (kept in array slot 5 so signal stays hash-free)
function FrameworkSignal:setSchema(schemas: { any }?)
	self[F_SCHEMA] = schemas
end

-- Cleanup
--[=[ Destroy the signal and disconnect all listeners. ]=]
function FrameworkSignal:destroy()
	local ls = self[F_LOCAL]
	if ls ~= nil then
		self[F_LOCAL] = nil
		ls:destroy()
	end
end

return FrameworkSignal
