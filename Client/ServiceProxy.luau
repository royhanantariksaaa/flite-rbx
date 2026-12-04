--!native
--!optimize 2
--[=[
	@module ServiceProxy
	@within Flite

	Native-C-style client-side proxy returned by scope:useServer().
	- Monotonic integer requestId (0 HttpService:GenerateGUID C++ bridge calls).
	- Compiled BufferCodec serializers/deserializers cached once per method.
	- Single Promise per RPC (no `:timeout()` or `:finally()` wrapper Promises).
	- Zero hash-part mutation on Promise nodes (`onProgress` via shared prototype + weak side-table).
	- Lazy `STREAM_PROGRESS_OBSERVERS` (0 observer tables unless `:onProgress()` is called).
]=]

local ClientSignalProxy = require(script.Parent.ClientSignalProxy)
local BufferCodec = require(script.Parent.Parent.Shared.BufferCodec)
local t = require(script.Parent.Parent.Shared.t)
local FrameworkError = require(script.Parent.Parent.Shared.FrameworkError)
local Promise = require(game:GetService("ReplicatedStorage").Libraries.Promise)
local HttpService = game:GetService("HttpService")

local ServiceProxy = {}
local CONTROL_SERVICE = "__FrameworkControl"
local CONTROL_CANCEL_SIGNAL = "CancelRequest"
local STREAM_PROGRESS_OBSERVERS: { [number | string]: { (any) -> () } } = {}
local PROMISE_REQ_ID: { [any]: number } = setmetatable({} :: any, { __mode = "k" })
local DEFAULT_REQUEST_TIMEOUT_SECONDS = 15
local DEFAULT_REQUEST_TIMEOUT_MS = DEFAULT_REQUEST_TIMEOUT_SECONDS * 1000
local BUFFER_RETURN_TAG = "__frameworkBufferReturn"

local nextRequestId = 0

-- Attach shared `onProgress` method ONCE on Promise prototype so RPC Promises
-- stay 100% array-only (0 hash nodes, 0 per-RPC closures, 0 pcall wrappers).
if (Promise :: any).onProgress == nil then
	(Promise :: any).onProgress = function(self: any, callback: (any) -> ())
		if type(callback) == "function" then
			local reqId = PROMISE_REQ_ID[self]
			if reqId ~= nil then
				local observers = STREAM_PROGRESS_OBSERVERS[reqId]
				if observers == nil then
					observers = { callback }
					STREAM_PROGRESS_OBSERVERS[reqId] = observers
				else
					observers[#observers + 1] = callback
				end
			end
		end
		return self
	end
end

local function isBufferReturnPacket(value: any): boolean
	return type(value) == "table"
		and value[BUFFER_RETURN_TAG] == true
		and type(value.buf) == "buffer"
		and type(value.inst) == "table"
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

local function isCancelToken(value: any): boolean
	return type(value) == "table"
		and type(value.id) == "string"
		and type(value.cancel) == "function"
		and type(value.isCancelled) == "function"
end

local function invokeCompiledRemote0(methodEvent: RemoteFunction, serviceName: string, methodName: string, metadata: any, serializer: any)
	if serializer then
		local buf, instArray = serializer()
		return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata))
end

local function invokeCompiledRemote1(methodEvent: RemoteFunction, serviceName: string, methodName: string, metadata: any, serializer: any, a1: any)
	if serializer then
		local buf, instArray = serializer(a1)
		return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, a1))
end

local function invokeCompiledRemote2(methodEvent: RemoteFunction, serviceName: string, methodName: string, metadata: any, serializer: any, a1: any, a2: any)
	if serializer then
		local buf, instArray = serializer(a1, a2)
		return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, a1, a2))
end

local function invokeCompiledRemoteN(
	methodEvent: RemoteFunction,
	serviceName: string,
	methodName: string,
	metadata: any,
	serializer: any,
	args: any
)
	if serializer then
		local buf, instArray = serializer(table.unpack(args, 1, args.n))
		return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(serviceName, methodName, metadata, table.unpack(args, 1, args.n)))
end

-- Module-level timeout handler (0 closure allocation per RPC)
local function onRpcTimeout(state: { any })
	if state[1] == 0 then
		state[1] = 1
		STREAM_PROGRESS_OBSERVERS[state[2]] = nil
		local detach = state[4]
		if detach ~= nil then
			detach()
		end
		state[3]("TimedOut")
	end
end

--[=[
	Dispatches streamed progress payloads to observers for an active request.
	@param requestId requestId: number | string
	@param payload payload: any
]=]
function ServiceProxy._bindPromiseRequestId(promiseObj: any, requestId: number)
	PROMISE_REQ_ID[promiseObj] = requestId
end

function ServiceProxy._clearStreamObservers(requestId: number | string)
	STREAM_PROGRESS_OBSERVERS[requestId] = nil
end

function ServiceProxy.dispatchStreamProgress(requestId: number | string, payload: any)
	local observers = STREAM_PROGRESS_OBSERVERS[requestId]
	if observers == nil then
		return
	end
	for i = 1, #observers do
		observers[i](payload)
	end
end

--[=[
	Registers a progress observer for a streamed request and returns a cleanup callback.
	@param requestId requestId: number | string
	@param callback Receives streamed progress payloads.
	@return () -> ()
]=]
function ServiceProxy.registerStreamObserver(requestId: number | string, callback: (any) -> ())
	local observers = STREAM_PROGRESS_OBSERVERS[requestId]
	if observers == nil then
		observers = { callback }
		STREAM_PROGRESS_OBSERVERS[requestId] = observers
	else
		observers[#observers + 1] = callback
	end

	return function()
		local idx = table.find(observers, callback)
		if idx ~= nil then
			table.remove(observers, idx)
		end
		if #observers == 0 then
			STREAM_PROGRESS_OBSERVERS[requestId] = nil
		end
	end
end

--[=[
	Creates a client service proxy from replicated service metadata.
]=]
function ServiceProxy.new(
	scope: any,
	serviceName: string,
	serviceFolder: Folder,
	fieldDefaults: { [string]: any },
	stateFields: { string },
	signalNames: { string },
	unreliableSignals: { [string]: boolean },
	methodNames: { string },
	stateEvent: RemoteEvent,
	signalEvent: RemoteEvent,
	unreliableSignalEvent: UnreliableRemoteEvent,
	methodEvent: RemoteFunction,
	signalSchemaDefs: { [string]: { any } }?,
	methodSchemaDefs: { [string]: { any } }?,
	methodReturnSchemaDefs: { [string]: { any } }?
)
	local proxy = {}
	local fieldsToRequest = {}

	local seenStateFields = {}
	for _, fieldName in stateFields do
		seenStateFields[fieldName] = true
		proxy[fieldName] = scope.Value(fieldDefaults[fieldName])
		fieldsToRequest[#fieldsToRequest + 1] = fieldName
	end

	for fieldName, defaultValue in fieldDefaults do
		if not seenStateFields[fieldName] then
			proxy[fieldName] = scope.Value(defaultValue)
			fieldsToRequest[#fieldsToRequest + 1] = fieldName
		end
	end

	local signalSchemasMap = {}
	local parsedSignalSchemas = signalSchemaDefs
	if parsedSignalSchemas == nil then
		local encodedSignalSchemas = serviceFolder:GetAttribute("_signalSchemas")
		if encodedSignalSchemas then
			parsedSignalSchemas = HttpService:JSONDecode(encodedSignalSchemas)
		end
	end
	if parsedSignalSchemas then
		for signalName, typeDefs in pairs(parsedSignalSchemas) do
			local reconstructed = hydrateSchemas(typeDefs)
			if reconstructed then
				signalSchemasMap[signalName] = reconstructed
			end
		end
	end

	for _, signalName in signalNames do
		proxy[signalName] = ClientSignalProxy.new(
			unreliableSignals[signalName] and unreliableSignalEvent or signalEvent,
			serviceName,
			signalName,
			signalSchemasMap[signalName]
		)
	end

	local knownMethods = {}
	for _, methodName in methodNames do
		knownMethods[methodName] = true
	end

	local rawMethodSchemas: { [string]: { any } } = {}
	local compiledSerializers: { [string]: any } = {}
	local rawMethodReturnSchemas: { [string]: { any } } = {}
	local compiledDeserializers: { [string]: any } = {}

	local parsedMethodSchemas = methodSchemaDefs
	if parsedMethodSchemas == nil then
		local encodedSchemas = serviceFolder:GetAttribute("_methodSchemas")
		if encodedSchemas then
			parsedMethodSchemas = HttpService:JSONDecode(encodedSchemas)
		end
	end
	if parsedMethodSchemas then
		for methodName, typeDefs in pairs(parsedMethodSchemas) do
			knownMethods[methodName] = true
			rawMethodSchemas[methodName] = typeDefs
		end
	end

	local parsedMethodReturnSchemas = methodReturnSchemaDefs
	if parsedMethodReturnSchemas == nil then
		local encodedReturnSchemas = serviceFolder:GetAttribute("_methodReturnSchemas")
		if encodedReturnSchemas then
			parsedMethodReturnSchemas = HttpService:JSONDecode(encodedReturnSchemas)
		end
	end
	if parsedMethodReturnSchemas then
		for methodName, typeDefs in pairs(parsedMethodReturnSchemas) do
			knownMethods[methodName] = true
			rawMethodReturnSchemas[methodName] = typeDefs
		end
	end

	setmetatable(proxy, {
		__index = function(_, methodName)
			if not knownMethods[methodName] and string.sub(methodName, 1, 1) ~= "_" then
				warn(`[Framework] ServiceProxy "{serviceName}": unknown field "{methodName}" (possible typo)`)
			end

			-- Resolve & compile serializer once per method on first access
			local serializer = compiledSerializers[methodName]
			if serializer == nil then
				local typeDefs = rawMethodSchemas[methodName]
				if typeDefs then
					local hydrated = hydrateSchemas(typeDefs)
					if hydrated then
						serializer = BufferCodec.compileSerializer(hydrated)
					else
						warn(`[Framework] Unknown schema definition for {serviceName}.{methodName}. Falling back to uncompressed packets.`)
						serializer = false
					end
				else
					serializer = false
				end
				compiledSerializers[methodName] = serializer
			end
			local activeSerializer = if serializer ~= false then serializer else nil

			local wrapped = function(...)
				local totalN = select("#", ...)
				local hasSelf = totalN > 0 and select(1, ...) == proxy
				local argCount = if hasSelf then totalN - 1 else totalN

				-- Zero-table fast path for 0, 1, 2 args (95%+ of all RPCs)
				local a1: any = nil
				local a2: any = nil
				local packedArgs: any = nil
				local cancelToken: any = nil

				if argCount == 0 then
					-- nothing to pack
				elseif argCount == 1 then
					a1 = if hasSelf then select(2, ...) else select(1, ...)
					if isCancelToken(a1) then
						cancelToken = a1
						a1 = nil
						argCount = 0
					end
				elseif argCount == 2 then
					if hasSelf then
						a1, a2 = select(2, ...)
					else
						a1, a2 = ...
					end
					if isCancelToken(a2) then
						cancelToken = a2
						a2 = nil
						argCount = 1
					end
				else
					packedArgs = if hasSelf then table.pack(select(2, ...)) else table.pack(...)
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

				nextRequestId += 1
				local requestId = nextRequestId
				local metadata = {
					__frameworkMeta = true,
					requestId = requestId,
					timeoutMs = DEFAULT_REQUEST_TIMEOUT_MS,
					cancelTokenId = if cancelToken then cancelToken.id else nil,
				}

				local detachedCancelListener: (() -> ())? = nil
				if cancelToken then
					detachedCancelListener = cancelToken:onCancel(function()
						signalEvent:FireServer(CONTROL_SERVICE, CONTROL_CANCEL_SIGNAL, cancelToken.id)
					end)
				end

				-- Single Promise: module-level timeout handler (0 timeout closure) + 0-table 0/1/2-arg dispatch
				local promiseObj = Promise.new(function(resolve, reject, onCancel)
					local reqState: { any } = { 0, requestId, reject, detachedCancelListener }
					local timeoutThread = task.delay(DEFAULT_REQUEST_TIMEOUT_SECONDS, onRpcTimeout, reqState)

					onCancel(function()
						if reqState[1] == 0 then
							reqState[1] = 1
							pcall(task.cancel, timeoutThread)
							STREAM_PROGRESS_OBSERVERS[requestId] = nil
							if detachedCancelListener then
								detachedCancelListener()
							end
						end
					end)

					local ok, resultOrError
					if argCount == 0 then
						ok, resultOrError = pcall(invokeCompiledRemote0, methodEvent, serviceName, methodName, metadata, activeSerializer)
					elseif argCount == 1 then
						ok, resultOrError = pcall(invokeCompiledRemote1, methodEvent, serviceName, methodName, metadata, activeSerializer, a1)
					elseif argCount == 2 then
						ok, resultOrError = pcall(invokeCompiledRemote2, methodEvent, serviceName, methodName, metadata, activeSerializer, a1, a2)
					else
						ok, resultOrError = pcall(invokeCompiledRemoteN, methodEvent, serviceName, methodName, metadata, activeSerializer, packedArgs)
					end

					if reqState[1] ~= 0 then
						return
					end
					reqState[1] = 1
					pcall(task.cancel, timeoutThread)
					STREAM_PROGRESS_OBSERVERS[requestId] = nil
					if detachedCancelListener then
						detachedCancelListener()
					end

					if not ok then
						reject(resultOrError)
						return
					end

					local resN = resultOrError.n
					if resN == 1 and FrameworkError.isError(resultOrError[1]) then
						reject(resultOrError[1])
						return
					end
					if resN >= 2 and resultOrError[1] == nil and FrameworkError.isError(resultOrError[2]) then
						reject(resultOrError[2])
						return
					end

					if resN == 1 and isBufferReturnPacket(resultOrError[1]) then
						local deserializer = compiledDeserializers[methodName]
						if deserializer == nil then
							local typeDefs = rawMethodReturnSchemas[methodName]
							if typeDefs then
								local hydrated = hydrateSchemas(typeDefs)
								deserializer = if hydrated then BufferCodec.compileDeserializer(hydrated) else false
							else
								deserializer = false
							end
							compiledDeserializers[methodName] = deserializer
						end

						if deserializer and deserializer ~= false then
							local packet = resultOrError[1]
							local decOk, decoded = pcall(deserializer, packet.buf, packet.inst)
							if decOk then
								resultOrError = decoded
								resN = decoded.n
							else
								reject(FrameworkError.new(
									FrameworkError.Codes.ValidationError,
									`failed to decode return payload for {serviceName}.{methodName}`
								))
								return
							end
						end
					end

					if cancelToken and cancelToken:isCancelled() then
						reject(cancelToken:getReason() or "RequestCanceled")
						return
					end

					resolve(table.unpack(resultOrError, 1, resN))
				end)

				PROMISE_REQ_ID[promiseObj] = requestId
				return promiseObj
			end

			rawset(proxy, methodName, wrapped)
			return wrapped
		end,
	})

	--[=[
		Requests initial replicated state values for this service proxy.
	]=]
	function proxy:_requestInitialValues()
		for i = 1, #fieldsToRequest do
			stateEvent:FireServer(serviceName, fieldsToRequest[i])
		end
		table.clear(fieldsToRequest)
	end

	return proxy
end

return ServiceProxy
