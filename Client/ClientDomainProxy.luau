--!native
--!optimize 2
--[=[
	@module ClientDomainProxy
	@within Flite

	Native-C-style client wrapper for shared Domain methods with optimistic local prediction:
	- Monotonic negative integer requestId (0 HttpService:GenerateGUID calls).
	- Compiled BufferCodec serializers/deserializers cached once per method.
	- Single Promise per RPC (replaces Promise.try + timeout + finally + andThen + catch).
	- Zero hash-part mutation on Promise nodes (shares ServiceProxy's Promise.onProgress).
	- Zero-pack 0/1/2-arg dispatch + module-level timeout handler.
]=]

local Players = game:GetService("Players")
local Promise = require(game:GetService("ReplicatedStorage").Libraries.Promise)
local BufferCodec = require(script.Parent.Parent.Shared.BufferCodec)
local FrameworkError = require(script.Parent.Parent.Shared.FrameworkError)
local t = require(script.Parent.Parent.Shared.t)
local ServiceProxy = require(script.Parent.ServiceProxy)
local DomainBus = require(script.Parent.Parent.Shared.DomainBus)

local ClientDomainProxy = {}
local CONTROL_SERVICE = "__FrameworkControl"
local CONTROL_CANCEL_SIGNAL = "CancelRequest"
local DEFAULT_REQUEST_TIMEOUT_SECONDS = 15
local DEFAULT_REQUEST_TIMEOUT_MS = DEFAULT_REQUEST_TIMEOUT_SECONDS * 1000
local BUFFER_RETURN_TAG = "__frameworkBufferReturn"

local nextDomainRequestId = 0

local function isBufferReturnPacket(value: any): boolean
	return type(value) == "table"
		and value[BUFFER_RETURN_TAG] == true
		and type(value.buf) == "buffer"
		and type(value.inst) == "table"
end

local function isPureSchema(argsFormat: any): boolean
	if type(argsFormat) ~= "table" or #argsFormat == 0 then
		return false
	end
	for i = 1, #argsFormat do
		local v = argsFormat[i]
		if type(v) ~= "table" or type(v.validate) ~= "function" or not v.unpack or not v.pack or not v.getSize then
			return false
		end
	end
	return true
end

local function hydrateSchemas(typeDefs: { any }): { any }?
	local reconstructed = table.create(#typeDefs)
	for i, def in ipairs(typeDefs) do
		local schema = t.load(def)
		if not schema then
			return nil
		end
		reconstructed[i] = schema
	end
	return reconstructed
end

local function readStateValue(value: any)
	if type(value) ~= "table" then
		return nil
	end
	if type(value.get) == "function" then
		return function()
			return value:get()
		end
	end
	if type(value.Get) == "function" then
		return function()
			return value:Get()
		end
	end
	return nil
end

local function writeStateValue(value: any)
	if type(value) ~= "table" then
		return nil
	end
	if type(value.set) == "function" then
		return function(newValue)
			value:set(newValue)
		end
	end
	if type(value.Set) == "function" then
		return function(newValue)
			value:Set(newValue)
		end
	end
	return nil
end

local function isCancelToken(value: any): boolean
	return type(value) == "table"
		and type(value.id) == "string"
		and type(value.cancel) == "function"
		and type(value.isCancelled) == "function"
end

local function invokeDomainRemote0(methodEvent: RemoteFunction, remoteTarget: string, methodName: string, metadata: any, serializer: any)
	if serializer then
		local buf, instArray = serializer()
		return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata))
end

local function invokeDomainRemote1(methodEvent: RemoteFunction, remoteTarget: string, methodName: string, metadata: any, serializer: any, a1: any)
	if serializer then
		local buf, instArray = serializer(a1)
		return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, a1))
end

local function invokeDomainRemote2(methodEvent: RemoteFunction, remoteTarget: string, methodName: string, metadata: any, serializer: any, a1: any, a2: any)
	if serializer then
		local buf, instArray = serializer(a1, a2)
		return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, a1, a2))
end

local function invokeDomainRemoteN(methodEvent: RemoteFunction, remoteTarget: string, methodName: string, metadata: any, serializer: any, args: any)
	if serializer then
		local buf, instArray = serializer(table.unpack(args, 1, args.n))
		return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(remoteTarget, methodName, metadata, table.unpack(args, 1, args.n)))
end

local function rollbackSnapshots(rollbacks: { any }?, setRollingBack: (boolean) -> ())
	if rollbacks == nil or #rollbacks == 0 then
		return
	end
	setRollingBack(true)
	for i = #rollbacks, 1, -1 do
		local snapshot = rollbacks[i]
		local writeValue = writeStateValue(snapshot.state)
		if writeValue then
			writeValue(snapshot.original)
		end
	end
	setRollingBack(false)
end

-- Module-level timeout handler (0 closures per RPC)
local function onDomainTimeout(state: { any })
	if state[1] == 0 then
		state[1] = 1
		ServiceProxy._clearStreamObservers(state[2])
		local detach = state[4]
		if detach ~= nil then
			detach()
		end
		if state[5] ~= nil then
			rollbackSnapshots(state[5], state[6])
		end
		state[3]("TimedOut")
	end
end

--[=[
	Creates a client domain proxy that can call server methods and run local
	prediction against shared domain definitions.
]=]
function ClientDomainProxy.new(
	domainName: string,
	domainDef: any,
	methodEvent: RemoteFunction,
	signalEvent: RemoteEvent?,
	getLocalService: (string) -> any,
	getLocalDomain: (string) -> any
)
	local proxy = {}
	local isRollingBack = false
	local remoteTarget = domainName .. "_Domain"

	local function setRollingBack(v: boolean)
		isRollingBack = v
	end

	local function makeMockSystem(rollbacksBox: { { any }? })
		local mockSystem = {}
		setmetatable(mockSystem, {
			__index = function(_, dependencyName)
				if dependencyName == "emit" then
					return function(eventName: string, payload: any?)
						DomainBus.emit(domainName, eventName, payload)
					end
				end
				if dependencyName == "on" then
					return function(eventName: string, callback: (any?) -> ())
						return DomainBus.on(domainName, eventName, callback)
					end
				end

				local localSvc = getLocalService(dependencyName)
				if localSvc then
					local wrappedSvc = {}
					setmetatable(wrappedSvc, {
						__index = function(_, key)
							local value = localSvc[key]
							local readValue = readStateValue(value)
							local writeValue = writeStateValue(value)
							if readValue and writeValue then
								local wrappedValue = {}
								wrappedValue.set = function(_, newValue)
									local list = rollbacksBox[1]
									if list == nil then
										list = {}
										rollbacksBox[1] = list
									end
									list[#list + 1] = {
										state = value,
										original = readValue(),
									}
									writeValue(newValue)
								end
								wrappedValue.get = function()
									return readValue()
								end
								wrappedValue.Set = wrappedValue.set
								wrappedValue.Get = wrappedValue.get
								setmetatable(wrappedValue, {
									__index = value,
									__newindex = value,
								})
								return wrappedValue
							end
							return value
						end,
					})
					return wrappedSvc
				end

				local localDomain = getLocalDomain(dependencyName)
				if localDomain then
					return localDomain
				end

				error(
					`[Framework] Domain "{domainName}" tried to resolve "{dependencyName}" on client, but it was unavailable.`
				)
			end,
		})
		return mockSystem
	end

	function proxy:emit(eventName: string, payload: any?)
		DomainBus.emit(domainName, eventName, payload)
	end

	function proxy:on(eventName: string, callback: (any?) -> ())
		return DomainBus.on(domainName, eventName, callback)
	end

	for methodName, data in domainDef._exposedMethods do
		-- Compile arg serializer + return deserializer once per exposed method
		local argSerializer: any = nil
		local returnDeserializer: any = nil
		local cfg = data.config
		if type(cfg) == "table" then
			if type(cfg.args) == "table" and isPureSchema(cfg.args) then
				argSerializer = BufferCodec.compileSerializer(cfg.args)
			end
			if type(cfg.returns) == "table" then
				local retSchemas = if isPureSchema(cfg.returns) then cfg.returns else hydrateSchemas(cfg.returns)
				if retSchemas and isPureSchema(retSchemas) then
					returnDeserializer = BufferCodec.compileDeserializer(retSchemas)
				end
			end
		end

		proxy[methodName] = function(_, ...)
			if isRollingBack then
				return Promise.resolve(nil)
			end

			local argCount = select("#", ...)
			local a1: any = nil
			local a2: any = nil
			local packedArgs: any = nil
			local cancelToken: any = nil

			if argCount == 0 then
				-- 0 args
			elseif argCount == 1 then
				a1 = ...
				if isCancelToken(a1) then
					cancelToken = a1
					a1 = nil
					argCount = 0
				end
			elseif argCount == 2 then
				a1, a2 = ...
				if isCancelToken(a2) then
					cancelToken = a2
					a2 = nil
					argCount = 1
				end
			else
				packedArgs = table.pack(...)
				if isCancelToken(packedArgs[argCount]) then
					cancelToken = packedArgs[argCount]
					packedArgs[argCount] = nil
					argCount -= 1
					packedArgs.n = argCount
				end
			end

			if cancelToken and cancelToken:isCancelled() then
				return Promise.reject(cancelToken:getReason() or "RequestCanceled")
			end

			local localPlayer = Players.LocalPlayer
			local rollbacksBox: { { any }? } = { nil }

			-- Optimistic local prediction
			local predictionSuccess, predictionResult
			if argCount == 0 then
				predictionSuccess, predictionResult = pcall(data.fn, makeMockSystem(rollbacksBox), localPlayer)
			elseif argCount == 1 then
				predictionSuccess, predictionResult = pcall(data.fn, makeMockSystem(rollbacksBox), localPlayer, a1)
			elseif argCount == 2 then
				predictionSuccess, predictionResult = pcall(data.fn, makeMockSystem(rollbacksBox), localPlayer, a1, a2)
			else
				predictionSuccess, predictionResult = pcall(data.fn, makeMockSystem(rollbacksBox), localPlayer, table.unpack(packedArgs, 1, argCount))
			end
			local _ = predictionResult

			if not predictionSuccess then
				rollbackSnapshots(rollbacksBox[1], setRollingBack)
				return Promise.reject(
					`[Framework] Domain prediction failed for {domainName}.{methodName}: {predictionResult}`
				)
			end

			nextDomainRequestId -= 1
			local requestId = nextDomainRequestId
			local metadata = {
				__frameworkMeta = true,
				requestId = requestId,
				timeoutMs = DEFAULT_REQUEST_TIMEOUT_MS,
				cancelTokenId = if cancelToken then cancelToken.id else nil,
			}

			local detachedCancelListener: (() -> ())? = nil
			if cancelToken then
				detachedCancelListener = cancelToken:onCancel(function()
					if signalEvent then
						signalEvent:FireServer(CONTROL_SERVICE, CONTROL_CANCEL_SIGNAL, cancelToken.id)
					end
				end)
			end

			local promiseObj = Promise.new(function(resolve, reject, onCancel)
				local reqState: { any } = { 0, requestId, reject, detachedCancelListener, rollbacksBox[1], setRollingBack }
				local timeoutThread = task.delay(DEFAULT_REQUEST_TIMEOUT_SECONDS, onDomainTimeout, reqState)

				onCancel(function()
					if reqState[1] == 0 then
						reqState[1] = 1
						pcall(task.cancel, timeoutThread)
						ServiceProxy._clearStreamObservers(requestId)
						if detachedCancelListener then
							detachedCancelListener()
						end
						rollbackSnapshots(rollbacksBox[1], setRollingBack)
					end
				end)

				local ok, resultOrError
				if argCount == 0 then
					ok, resultOrError = pcall(invokeDomainRemote0, methodEvent, remoteTarget, methodName, metadata, argSerializer)
				elseif argCount == 1 then
					ok, resultOrError = pcall(invokeDomainRemote1, methodEvent, remoteTarget, methodName, metadata, argSerializer, a1)
				elseif argCount == 2 then
					ok, resultOrError = pcall(invokeDomainRemote2, methodEvent, remoteTarget, methodName, metadata, argSerializer, a1, a2)
				else
					ok, resultOrError = pcall(invokeDomainRemoteN, methodEvent, remoteTarget, methodName, metadata, argSerializer, packedArgs)
				end

				if reqState[1] ~= 0 then
					return
				end
				reqState[1] = 1
				pcall(task.cancel, timeoutThread)
				ServiceProxy._clearStreamObservers(requestId)
				if detachedCancelListener then
					detachedCancelListener()
				end

				if not ok then
					rollbackSnapshots(rollbacksBox[1], setRollingBack)
					reject(resultOrError)
					return
				end

				local resN = resultOrError.n
				if resN == 1 and FrameworkError.isError(resultOrError[1]) then
					rollbackSnapshots(rollbacksBox[1], setRollingBack)
					reject(resultOrError[1])
					return
				end
				if resN >= 2 and resultOrError[1] == nil and FrameworkError.isError(resultOrError[2]) then
					rollbackSnapshots(rollbacksBox[1], setRollingBack)
					reject(resultOrError[2])
					return
				end

				if resN == 1 and isBufferReturnPacket(resultOrError[1]) and returnDeserializer ~= nil then
					local packet = resultOrError[1]
					local decOk, decoded = pcall(returnDeserializer, packet.buf, packet.inst)
					if decOk then
						resultOrError = decoded
						resN = decoded.n
					else
						rollbackSnapshots(rollbacksBox[1], setRollingBack)
						reject(FrameworkError.new(
							FrameworkError.Codes.ValidationError,
							`failed to decode return payload for {domainName}.{methodName}`
						))
						return
					end
				end

				if cancelToken and cancelToken:isCancelled() then
					rollbackSnapshots(rollbacksBox[1], setRollingBack)
					reject(cancelToken:getReason() or "RequestCanceled")
					return
				end

				resolve(table.unpack(resultOrError, 1, resN))
			end)

			ServiceProxy._bindPromiseRequestId(promiseObj, requestId)
			return promiseObj
		end
	end

	return proxy
end

return ClientDomainProxy
