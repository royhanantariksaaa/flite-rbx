--!optimize 2
--[=[
	@module SignalRegistration
	@within Flite

	Binds reliable and unreliable signal constructors onto service contexts.
]=]

local FrameworkSignal = require(script.Parent.Parent.FrameworkSignal)
local MessagingService = game:GetService("MessagingService")
local Echo = require(game:GetService("ReplicatedStorage").Libraries.Echo)

local SignalRegistration = {}

--[=[
	Installs signal registration methods on a service builder context.
	@param context context: any
	@param config config: any
]=]
function SignalRegistration.bind(context: any, config: any)
	local function registerSignal(selfRef: any, eventRef: any, nameOrTable: string | { string }, schemas: { any }?)
		if type(nameOrTable) == "table" then
			local result = {}
			for _, signalName in nameOrTable do
				config.validateFieldName(signalName)
				local sig = FrameworkSignal.new(eventRef, config.serviceName, signalName)
				sig[5] = schemas
				selfRef._signals[signalName] = sig
				selfRef[signalName] = sig
				result[signalName] = sig
			end
			return result
		end

		local signalName = nameOrTable :: string
		config.validateFieldName(signalName)
		local sig = FrameworkSignal.new(eventRef, config.serviceName, signalName)
		sig[5] = schemas
		selfRef._signals[signalName] = sig
		selfRef[signalName] = sig
		return sig
	end

	function context:useSignal(nameOrTable: string | { string }, schemas: { any }?)
		return registerSignal(self, config.globalSignalEvent, nameOrTable, schemas)
	end

	function context:useUnreliableSignal(nameOrTable: string | { string }, schemas: { any }?)
		return registerSignal(self, config.globalUnreliableSignalEvent, nameOrTable, schemas)
	end

	function context:useGlobalSignal(nameStr: string)
		config.validateFieldName(nameStr)
		local globalKey = config.serviceName .. "_" .. nameStr
		local localSignal = Echo.new()

		local subOk, subscription = pcall(function()
			return MessagingService:SubscribeAsync(globalKey, function(message)
				local payload = message.Data
				if type(payload) == "table" and type(payload.items) == "table" then
					localSignal:fire(table.unpack(payload.items, 1, payload.n or #payload.items))
				elseif type(payload) == "table" then
					localSignal:fire(table.unpack(payload))
				else
					localSignal:fire(payload)
				end
			end)
		end)
		if not subOk then
			warn(`[Flite.SignalRegistration] useGlobalSignal SubscribeAsync failed for "{globalKey}": {subscription}`)
			subscription = nil
		end
		table.insert(self._cleanupCallbacks, function()
			if subscription then
				subscription:Disconnect()
			end
			localSignal:destroy()
		end)

		local signal = {
			fire = function(_, ...)
				local n = select("#", ...)
				local items = table.create(n)
				for i = 1, n do
					items[i] = select(i, ...)
				end
				pcall(function()
					MessagingService:PublishAsync(globalKey, { n = n, items = items })
				end)
			end,
			connect = function(_, fn: (...any) -> ())
				return localSignal:connect(fn)
			end,
		}

		-- Server-only cross-server signal: do NOT register in self._signals (not client-replicated)
		self[nameStr] = signal
		return signal
	end
end

return SignalRegistration
