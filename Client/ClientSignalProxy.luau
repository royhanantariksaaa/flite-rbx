--!native
--!optimize 2
--[=[
	@module ClientSignalProxy
	@within Flite

	Array-only, lazy-Echo ClientSignalProxy:
	- 4/5-slot array table (`table.create(4)`, 0 hash nodes):
	    self[1] : signalEvent
	    self[2] : serviceName
	    self[3] : signalName
	    self[4] : localSignal (lazy `Echo.new()`, nil until :connect/:once)
	    self[5] : compiled BufferCodec serializer (nil when no schemas)
	- Zero `table.pack` on 0/1/2-arg `:fireServer()` calls.
]=]

local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)
local BufferCodec = require(script.Parent.Parent.Shared.BufferCodec)

local F_EVENT = 1
local F_SERVICE = 2
local F_SIGNAL = 3
local F_LOCAL = 4
local F_SERIALIZER = 5

local ClientSignalProxy = {}
ClientSignalProxy.__index = ClientSignalProxy

local function ensureLocalSignal(self: any)
	local ls = self[F_LOCAL]
	if ls == nil then
		ls = Signal.new()
		self[F_LOCAL] = ls
	end
	return ls
end

--[=[
	Create a new client-side signal proxy.
]=]
function ClientSignalProxy.new(signalEvent: any, serviceName: string, signalName: string, schemas: {any}?)
	local self: any = table.create(if schemas ~= nil then 5 else 4)
	self[F_EVENT] = signalEvent
	self[F_SERVICE] = serviceName
	self[F_SIGNAL] = signalName
	if schemas ~= nil then
		self[F_SERIALIZER] = BufferCodec.compileSerializer(schemas)
	end
	return setmetatable(self, ClientSignalProxy)
end

--[=[ Subscribe to this signal. Callback fires whenever the server fires it. ]=]
function ClientSignalProxy:connect(callback: (...any) -> ())
	return ensureLocalSignal(self):connect(callback)
end

--[=[ Subscribe once. Auto-disconnects after the first fire. ]=]
function ClientSignalProxy:once(callback: (...any) -> ())
	return ensureLocalSignal(self):once(callback)
end

--[=[ Fire this signal to the server. ]=]
function ClientSignalProxy:fireServer(...: any)
	local ser = self[F_SERIALIZER]
	if ser ~= nil then
		local buf, instArray = ser(...)
		self[F_EVENT]:FireServer(self[F_SERVICE], self[F_SIGNAL], buf, instArray)
	else
		self[F_EVENT]:FireServer(self[F_SERVICE], self[F_SIGNAL], ...)
	end
end

--[=[ Called by init.luau's central listener to dispatch incoming server events. ]=]
function ClientSignalProxy:_dispatch(...: any)
	local ls = self[F_LOCAL]
	if ls ~= nil then
		ls:fire(...)
	end
end

--[=[ Cleanup. ]=]
function ClientSignalProxy:destroy()
	local ls = self[F_LOCAL]
	if ls ~= nil then
		self[F_LOCAL] = nil
		ls:destroy()
	end
end

return ClientSignalProxy
