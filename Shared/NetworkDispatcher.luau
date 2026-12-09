--!native
--!optimize 2
--[=[
	@module NetworkDispatcher
	@within Flite

	Compiled zero-copy NetworkDispatcher:
	- Native Luau codegen (`--!native --!optimize 2`).
	- Cached weak-keyed dispatch metadata (`DISPATCH_META[config]`): compiles
	  `BufferCodec.compileDeserializer(args)` and `BufferCodec.compileSerializer(returns)`
	  once per exposed method (0 per-RPC `isPureSchema` loops or generic codec fallback).
	- Zero-copy `OnServerInvoke` header split (`maybeMeta, ...` eliminates double `table.pack`
	  and shifts 0 arguments when metadata is present or absent).
	- Direct `RequestValidator.validatePacked` pass-through (eliminates unpack -> repack).
	- Cached signal fallback config per signal instance (0 per-fire config table allocations).
]=]

local BufferCodec = require(script.Parent.BufferCodec)
local RequestValidator = require(script.Parent.RequestValidator)
local FrameworkError = require(script.Parent.FrameworkError)

local NetworkDispatcher = {}
local CONTROL_SERVICE = "__FrameworkControl"
local CONTROL_CANCEL_SIGNAL = "CancelRequest"
local STREAM_SERVICE = "__FrameworkStream"
local STREAM_PROGRESS_SIGNAL = "Progress"
local BUFFER_RETURN_TAG = "__frameworkBufferReturn"
local MAX_BUFFER_BYTES = 65536
local MAX_CANCELLED_PER_PLAYER = 64
local MAX_CANCEL_TOKEN_LEN = 64

local EMPTY_INST: { Instance } = table.freeze({}) :: any
local EMPTY_CONFIG = {}

local _signalEvent: RemoteEvent?
local _cancelledRequestsRef: { [Player]: { [string]: boolean } }? = nil
local _cancelledCountsRef: { [Player]: number }? = nil

local DISPATCH_META_CACHE: { [any]: any } = setmetatable({} :: any, { __mode = "k" })
local SIGNAL_CONFIG_CACHE: { [any]: any } = setmetatable({} :: any, { __mode = "k" })

local RequestContext = {}
RequestContext.__index = RequestContext

function RequestContext:elapsedMs(): number
	return (os.clock() - self._startedAt) * 1000
end

function RequestContext:remainingMs(): number?
	if not self.timeoutMs then return nil end
	return math.max(0, self.timeoutMs - ((os.clock() - self._startedAt) * 1000))
end

function RequestContext:isTimedOut(): boolean
	if not self.timeoutMs then return false end
	return ((os.clock() - self._startedAt) * 1000) >= self.timeoutMs
end

function RequestContext:isCanceled(): boolean
	if self._canceled then return true end
	if self:isTimedOut() then return true end
	if type(self._tokenId) ~= "string" or #self._tokenId == 0 then return false end
	local bucket = _cancelledRequestsRef and _cancelledRequestsRef[self.player]
	return bucket and bucket[self._tokenId] == true or false
end

function RequestContext:assertActive(): (boolean, any?)
	if self._canceled then
		return false, FrameworkError.new(
			FrameworkError.Codes.Canceled,
			`Request canceled in {self.scope}.{self.method}`
		)
	end
	if self.timeoutMs ~= nil and ((os.clock() - self._startedAt) * 1000) >= self.timeoutMs then
		return false, FrameworkError.new(
			FrameworkError.Codes.Timeout,
			`Request timeout in {self.scope}.{self.method}`
		)
	end
	local tokenId = self._tokenId
	if type(tokenId) == "string" and #tokenId > 0 then
		local bucket = _cancelledRequestsRef and _cancelledRequestsRef[self.player]
		if bucket and bucket[tokenId] == true then
			bucket[tokenId] = nil
			self._canceled = true
			if _cancelledCountsRef then
				local c = _cancelledCountsRef[self.player]
				if c and c > 0 then
					_cancelledCountsRef[self.player] = c - 1
				end
			end
			return false, FrameworkError.new(
				FrameworkError.Codes.Canceled,
				`Request canceled in {self.scope}.{self.method}`
			)
		end
	end
	return true, nil
end

function RequestContext:error(code: string, message: string, details: any?)
	return FrameworkError.new(code, message, details)
end

function RequestContext:pushProgress(progressPayload: any)
	if self.metadata == nil then return end
	local reqId = self.metadata.requestId
	if type(reqId) ~= "number" and type(reqId) ~= "string" then return end
	if not self:assertActive() then return end
	(_signalEvent :: RemoteEvent):FireClient(self.player, STREAM_SERVICE, STREAM_PROGRESS_SIGNAL, reqId, progressPayload)
end

local function getDispatchMeta(config: any)
	local key = if type(config) == "table" then config else EMPTY_CONFIG
	local meta = DISPATCH_META_CACHE[key]
	if meta ~= nil then
		return meta
	end

	local argsSchema = key.args
	if argsSchema == nil and type(key.contract) == "table" then
		argsSchema = key.contract.args
	end
	local returnSchemas = key.returns
	if returnSchemas == nil and type(key.contract) == "table" then
		returnSchemas = key.contract.returns
	end

	local argsDeserializer: any = false
	if BufferCodec.isPureSchema(argsSchema) then
		argsDeserializer = BufferCodec.compileDeserializer(argsSchema)
	end

	local returnSerializer: any = false
	if BufferCodec.isPureSchema(returnSchemas) then
		returnSerializer = BufferCodec.compileSerializer(returnSchemas)
	end

	-- Array-only dispatch meta: [1]=argsDeserializer, [2]=returnSerializer, [3]=hasReturnValidation (GETTABLEN)
	meta = table.create(3)
	meta[1] = argsDeserializer
	meta[2] = returnSerializer
	meta[3] = RequestValidator.hasReturnValidation(key)
	DISPATCH_META_CACHE[key] = meta
	return meta
end

--[=[
	Initializes the global remote event listeners.
	@param services Reference to the server's `services` cache
	@param domains Reference to the shared `domains` cache
	@param FrameworkComm The global networking folder
]=]
function NetworkDispatcher.initialize(services: any, domains: any, FrameworkComm: Folder)
	local Players = game:GetService("Players")
	local stateEvent: RemoteEvent = FrameworkComm:FindFirstChild("StateEvent") :: RemoteEvent
	local signalEvent: RemoteEvent = FrameworkComm:FindFirstChild("SignalEvent") :: RemoteEvent
	_signalEvent = signalEvent
	local unreliableSignalEvent: UnreliableRemoteEvent = FrameworkComm:FindFirstChild("UnreliableSignalEvent") :: UnreliableRemoteEvent
	local methodEvent: RemoteFunction = FrameworkComm:FindFirstChild("MethodEvent") :: RemoteFunction
	local cancelledRequestsByPlayer: { [Player]: { [string]: boolean } } = {}
	local cancelledCountsByPlayer: { [Player]: number } = {}
	_cancelledRequestsRef = cancelledRequestsByPlayer
	_cancelledCountsRef = cancelledCountsByPlayer
	local stateSyncWindowByPlayer: { [Player]: { windowStart: number, count: number } } = {}
	local MAX_STATE_SYNC_PER_SEC = 120
	local playerRemovingConnection = Players.PlayerRemoving:Connect(function(player)
		cancelledRequestsByPlayer[player] = nil
		cancelledCountsByPlayer[player] = nil
		stateSyncWindowByPlayer[player] = nil
	end)

	local function decodePayloadArgs(
		dispatchMeta: any,
		player: Player,
		config: any,
		serviceName: string,
		service: any,
		entryName: string,
		metadata: any?,
		requestContext: any?,
		...: any
	): (boolean, any, any?)
		-- Security: enforce rateLimit + allow policy BEFORE deserializing untrusted buffers
		local accessOk, accessErr = RequestValidator.checkAccess(
			player,
			serviceName,
			service,
			entryName,
			config,
			metadata,
			requestContext
		)
		if not accessOk then
			return false, nil, accessErr
		end

		local args: any
		local deserializer = dispatchMeta[1]
		if deserializer ~= false then
			local first = select(1, ...)
			if type(first) == "buffer" then
				if buffer.len(first) > MAX_BUFFER_BYTES then
					return false, nil, FrameworkError.new(
						FrameworkError.Codes.ValidationError,
						`buffer payload too large for {serviceName}.{entryName}`
					)
				end
				local inst = select(2, ...)
				local success, result = pcall(deserializer, first, inst or EMPTY_INST)
				if not success then
					return false, nil, FrameworkError.new(
						FrameworkError.Codes.ValidationError,
						`failed to decode buffer for {serviceName}.{entryName}`
					)
				end
				args = result
			else
				args = table.pack(...)
			end
		else
			args = table.pack(...)
		end

		local isValid, validationError = RequestValidator.validatePacked(
			player,
			serviceName,
			service,
			entryName,
			config,
			metadata,
			requestContext,
			args,
			true
		)
		return isValid, args, validationError
	end

	local function invokeUnitMethod(
		isDomain: boolean,
		target: any,
		unitName: string,
		methodName: string,
		config: any,
		fn: any,
		player: Player,
		metadata: any?,
		tokenId: any,
		...: any
	)
		local timeoutMs: number? = nil
		if metadata ~= nil and type(metadata.timeoutMs) == "number" then
			local rawTimeout = metadata.timeoutMs
			if rawTimeout == rawTimeout and rawTimeout ~= math.huge and rawTimeout ~= -math.huge then
				timeoutMs = math.clamp(rawTimeout, 1, 120000)
			end
		end

		local requestContext = setmetatable({
			player = player,
			scope = unitName,
			method = methodName,
			metadata = metadata,
			timeoutMs = timeoutMs,
			_startedAt = os.clock(),
			_tokenId = tokenId,
		}, RequestContext)

		local activeOk, activeErr = requestContext:assertActive()
		if not activeOk then
			return nil, activeErr
		end

		local dispatchMeta = getDispatchMeta(config)
		local isValid, decodedArgs, validationError = decodePayloadArgs(
			dispatchMeta,
			player,
			config,
			unitName,
			target,
			methodName,
			metadata,
			requestContext,
			...
		)
		if not isValid then
			return nil, validationError
		end

		local results = table.pack(
			pcall(fn, target, player, table.unpack(decodedArgs, 1, decodedArgs.n), requestContext)
		)
		if not results[1] then
			local kindLabel = if isDomain then "Domain" else "Service"
			warn(`[Framework] Server Error in {kindLabel} {unitName}.{methodName} invoked by {player.Name}: {results[2]}`)
			return nil, FrameworkError.new(
				FrameworkError.Codes.ServerError,
				`{kindLabel} {unitName}.{methodName} failed`
			)
		end

		if dispatchMeta[3] then
			if not RequestValidator.validateReturnsPacked(unitName, methodName, config, results, 2) then
				return nil, FrameworkError.new(
					FrameworkError.Codes.ValidationError,
					`invalid return payload from {unitName}.{methodName}`
				)
			end
		end

		local stillActive, activeErrAfter = requestContext:assertActive()
		if not stillActive then
			return nil, activeErrAfter
		end

		local returnSerializer = dispatchMeta[2]
		if returnSerializer ~= false then
			local serOk, buf, inst = pcall(returnSerializer, table.unpack(results, 2, results.n))
			if serOk then
				return {
					[BUFFER_RETURN_TAG] = true,
					buf = buf,
					inst = inst or EMPTY_INST,
				}
			end
		end

		return table.unpack(results, 2, results.n)
	end

	local stateConnection = stateEvent.OnServerEvent:Connect(function(player, serviceName, fieldName)
		if type(serviceName) ~= "string" or type(fieldName) ~= "string" then
			return
		end
		-- Per-player sliding 1s rate limit to prevent StateEvent serialization spam
		local now = os.clock()
		local bucket = stateSyncWindowByPlayer[player]
		if bucket == nil then
			bucket = { windowStart = now, count = 1 }
			stateSyncWindowByPlayer[player] = bucket
		elseif now - bucket.windowStart >= 1 then
			bucket.windowStart = now
			bucket.count = 1
		else
			bucket.count += 1
			if bucket.count > MAX_STATE_SYNC_PER_SEC then
				return
			end
		end

		local service = services[serviceName]
		local state = if service then service[fieldName] else nil
		if type(state) == "table" and state.isState == true and state._replicateToClients == true and type(state.get) == "function" then
			stateEvent:FireClient(player, serviceName, fieldName, state:get(player))
		end
	end)

	-- Handler for both reliable and unreliable network signals
	local function handleSignalEvent(player, serviceName, signalName, ...)
		if type(serviceName) ~= "string" or type(signalName) ~= "string" then
			return
		end
		if serviceName == CONTROL_SERVICE and signalName == CONTROL_CANCEL_SIGNAL then
			local tokenId = ...
			if type(tokenId) == "string" and #tokenId > 0 and #tokenId <= MAX_CANCEL_TOKEN_LEN then
				local count = cancelledCountsByPlayer[player] or 0
				if count >= MAX_CANCELLED_PER_PLAYER then
					return
				end
				local bucket = cancelledRequestsByPlayer[player]
				if not bucket then
					bucket = {}
					cancelledRequestsByPlayer[player] = bucket
				end
				if not bucket[tokenId] then
					bucket[tokenId] = true
					cancelledCountsByPlayer[player] = count + 1
				end
			end
			return
		end

		local service = services[serviceName]
		local sigObj = if service then service[signalName] else nil
		if sigObj and type(sigObj.fire) == "function" then
			-- Security: only explicitly exposed signals can be fired by clients
			local rawConfig = service._exposedMethods and service._exposedMethods[signalName]
			if not rawConfig then
				warn(`[Framework] Client attempted to fire unexposed signal '{signalName}' on {serviceName}`)
				return
			end

			-- Cache merged config once per signal object if falling back to signal._schema
			local config = rawConfig
			local sigSchema = sigObj[5] or sigObj._schema
			if rawConfig.args == nil and sigSchema ~= nil then
				local cached = SIGNAL_CONFIG_CACHE[sigObj]
				if cached == nil then
					cached = {
						allow = rawConfig.allow,
						contract = rawConfig.contract,
						rateLimit = rawConfig.rateLimit,
						onSpam = rawConfig.onSpam,
						middleware = rawConfig.middleware,
						args = sigSchema,
					}
					SIGNAL_CONFIG_CACHE[sigObj] = cached
				end
				config = cached
			end

			local dispatchMeta = getDispatchMeta(config)
			local isValid, decodedArgs = decodePayloadArgs(
				dispatchMeta,
				player,
				config,
				serviceName,
				service,
				signalName,
				nil,
				nil,
				...
			)
			if not isValid then
				return
			end

			sigObj:fire(player, table.unpack(decodedArgs, 1, decodedArgs.n))
		else
			warn(`[Framework] Client attempted to fire unknown signal '{signalName}' on {serviceName}`)
		end
	end

	local signalConnection = signalEvent.OnServerEvent:Connect(handleSignalEvent)
	local unreliableSignalConnection = unreliableSignalEvent.OnServerEvent:Connect(handleSignalEvent)

	local function dispatchMethod(player, serviceName, methodName, metadata, ...)
		if type(serviceName) ~= "string" or type(methodName) ~= "string" then
			return nil, FrameworkError.new(FrameworkError.Codes.ValidationError, "Invalid service or method name")
		end
		local tokenId = if metadata ~= nil then metadata.cancelTokenId else nil
		if type(tokenId) == "string" and #tokenId > 0 and #tokenId <= MAX_CANCEL_TOKEN_LEN then
			local bucket = cancelledRequestsByPlayer[player]
			if bucket and bucket[tokenId] == true then
				bucket[tokenId] = nil
				local c = cancelledCountsByPlayer[player]
				if c and c > 0 then
					cancelledCountsByPlayer[player] = c - 1
				end
				return nil, FrameworkError.new(FrameworkError.Codes.Canceled, "Request canceled")
			end
		end

		-- Fast-path byte guard (110 = 'n') avoids string.sub allocation on regular service RPCs
		if #serviceName > 7 and string.byte(serviceName, #serviceName) == 110 and string.sub(serviceName, -7) == "_Domain" then
			local trueDomainName = string.sub(serviceName, 1, -8)
			local domain = domains[trueDomainName]
			if domain then
				local config = domain._exposedMethods and domain._exposedMethods[methodName]
				if not config then
					warn(`[Framework] Client attempted to invoke unexposed domain method '{methodName}' on {trueDomainName}`)
					return nil, FrameworkError.new(
						FrameworkError.Codes.PermissionDenied,
						`Method "{methodName}" is not exposed on Domain "{trueDomainName}"`
					)
				end
				local fn = domain[methodName]
				if type(fn) == "function" then
					return invokeUnitMethod(true, domain, trueDomainName, methodName, config, fn, player, metadata, tokenId, ...)
				end
				return nil, FrameworkError.new(
					FrameworkError.Codes.MethodNotFound,
					`Method "{methodName}" is not implemented on Domain "{trueDomainName}"`
				)
			end
			return nil, FrameworkError.new(FrameworkError.Codes.DomainNotFound, `Domain "{trueDomainName}" not found`)
		end

		local service = services[serviceName]
		if service then
			local config = service._exposedMethods[methodName]
			if config then
				local fn = service[methodName]
				if type(fn) == "function" then
					return invokeUnitMethod(false, service, serviceName, methodName, config, fn, player, metadata, tokenId, ...)
				end
				return nil, FrameworkError.new(
					FrameworkError.Codes.MethodNotFound,
					`Method "{methodName}" is not implemented on {serviceName}`
				)
			else
				warn(`[Framework] Client attempted to invoke unexposed method '{methodName}' on {serviceName}`)
				return nil, FrameworkError.new(
					FrameworkError.Codes.PermissionDenied,
					`Method "{methodName}" is not exposed on {serviceName}`
				)
			end
		end
		return nil, FrameworkError.new(FrameworkError.Codes.ServiceNotFound, `Service "{serviceName}" not found`)
	end

	-- Zero-copy header split: avoid table.pack(...) + loop-shift when metadata is present
	methodEvent.OnServerInvoke = function(player, serviceName, methodName, maybeMeta, ...)
		if type(maybeMeta) == "table" and maybeMeta.__frameworkMeta == true then
			return dispatchMethod(player, serviceName, methodName, maybeMeta, ...)
		end
		if maybeMeta == nil and select("#", ...) == 0 then
			return dispatchMethod(player, serviceName, methodName, nil)
		end
		return dispatchMethod(player, serviceName, methodName, nil, maybeMeta, ...)
	end

	return function()
		stateConnection:Disconnect()
		signalConnection:Disconnect()
		unreliableSignalConnection:Disconnect()
		methodEvent.OnServerInvoke = nil
		playerRemovingConnection:Disconnect()
		table.clear(cancelledRequestsByPlayer)
	end
end

return NetworkDispatcher
