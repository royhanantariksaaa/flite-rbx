--!native
--!optimize 2
--[=[
	@module ClientRpcCore
	@within Flite

	Shared zero-allocation client RPC utilities used by ServiceProxy and ClientDomainProxy.
	Centralizes request IDs, schema hydration, CancelToken detection, 0/1/2/N remote invocation,
	and FrameworkError / BufferReturnPacket result decoding.
]=]

local BufferCodec = require(script.Parent.Parent.Shared.BufferCodec)
local FrameworkError = require(script.Parent.Parent.Shared.FrameworkError)
local t = require(script.Parent.Parent.Shared.t)

local ClientRpcCore = {}

ClientRpcCore.CONTROL_SERVICE = "__FrameworkControl"
ClientRpcCore.CONTROL_CANCEL_SIGNAL = "CancelRequest"
ClientRpcCore.DEFAULT_REQUEST_TIMEOUT_SECONDS = 15
ClientRpcCore.DEFAULT_REQUEST_TIMEOUT_MS = 15000

local BUFFER_RETURN_TAG = "__frameworkBufferReturn"
local nextRequestId = 0

function ClientRpcCore.nextRequestId(): number
	nextRequestId += 1
	return nextRequestId
end

function ClientRpcCore.isBufferReturnPacket(value: any): boolean
	return type(value) == "table"
		and value[BUFFER_RETURN_TAG] == true
		and type(value.buf) == "buffer"
		and type(value.inst) == "table"
end

function ClientRpcCore.hydrateSchemas(typeDefs: { any }): { any }?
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

function ClientRpcCore.isCancelToken(value: any): boolean
	return type(value) == "table"
		and type(value.id) == "string"
		and type(value.cancel) == "function"
		and type(value.isCancelled) == "function"
end

function ClientRpcCore.invoke0(methodEvent: RemoteFunction, target: string, methodName: string, metadata: any, serializer: any)
	if serializer then
		local buf, instArray = serializer()
		return table.pack(methodEvent:InvokeServer(target, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(target, methodName, metadata))
end

function ClientRpcCore.invoke1(methodEvent: RemoteFunction, target: string, methodName: string, metadata: any, serializer: any, a1: any)
	if serializer then
		local buf, instArray = serializer(a1)
		return table.pack(methodEvent:InvokeServer(target, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(target, methodName, metadata, a1))
end

function ClientRpcCore.invoke2(methodEvent: RemoteFunction, target: string, methodName: string, metadata: any, serializer: any, a1: any, a2: any)
	if serializer then
		local buf, instArray = serializer(a1, a2)
		return table.pack(methodEvent:InvokeServer(target, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(target, methodName, metadata, a1, a2))
end

function ClientRpcCore.invokeN(methodEvent: RemoteFunction, target: string, methodName: string, metadata: any, serializer: any, args: any)
	if serializer then
		local buf, instArray = serializer(table.unpack(args, 1, args.n))
		return table.pack(methodEvent:InvokeServer(target, methodName, metadata, buf, instArray))
	end
	return table.pack(methodEvent:InvokeServer(target, methodName, metadata, table.unpack(args, 1, args.n)))
end

--[=[
	Validates a packed RemoteFunction result for FrameworkError or BufferReturnPacket.
	Returns `(ok, decodedTableOrError, resN)`.
]=]
function ClientRpcCore.decodeResult(
	resultOrError: any,
	deserializer: any?,
	scopeName: string,
	methodName: string
): (boolean, any, number)
	local resN = resultOrError.n
	if resN == 1 and FrameworkError.isError(resultOrError[1]) then
		return false, resultOrError[1], 0
	end
	if resN >= 2 and resultOrError[1] == nil and FrameworkError.isError(resultOrError[2]) then
		return false, resultOrError[2], 0
	end

	if resN == 1 and ClientRpcCore.isBufferReturnPacket(resultOrError[1]) and deserializer ~= nil and deserializer ~= false then
		local packet = resultOrError[1]
		local decOk, decoded = pcall(deserializer, packet.buf, packet.inst)
		if decOk then
			return true, decoded, decoded.n
		end
		return false,
			FrameworkError.new(
				FrameworkError.Codes.ValidationError,
				`failed to decode return payload for {scopeName}.{methodName}`
			),
			0
	end

	return true, resultOrError, resN
end

function ClientRpcCore.createMetadata(requestId: number, cancelToken: any?): { [string]: any }
	return {
		__frameworkMeta = true,
		requestId = requestId,
		timeoutMs = ClientRpcCore.DEFAULT_REQUEST_TIMEOUT_MS,
		cancelTokenId = if cancelToken then cancelToken.id else nil,
	}
end

function ClientRpcCore.attachCancelListener(signalEvent: RemoteEvent?, cancelToken: any?): (() -> ())?
	if cancelToken == nil then
		return nil
	end
	return cancelToken:onCancel(function()
		if signalEvent then
			signalEvent:FireServer(ClientRpcCore.CONTROL_SERVICE, ClientRpcCore.CONTROL_CANCEL_SIGNAL, cancelToken.id)
		end
	end)
end

function ClientRpcCore.invokeByArity(
	methodEvent: RemoteFunction,
	target: string,
	methodName: string,
	metadata: any,
	serializer: any,
	argCount: number,
	a1: any,
	a2: any,
	packedArgs: any
): (boolean, any)
	if argCount == 0 then
		return pcall(ClientRpcCore.invoke0, methodEvent, target, methodName, metadata, serializer)
	elseif argCount == 1 then
		return pcall(ClientRpcCore.invoke1, methodEvent, target, methodName, metadata, serializer, a1)
	elseif argCount == 2 then
		return pcall(ClientRpcCore.invoke2, methodEvent, target, methodName, metadata, serializer, a1, a2)
	end
	return pcall(ClientRpcCore.invokeN, methodEvent, target, methodName, metadata, serializer, packedArgs)
end

ClientRpcCore.isPureSchema = BufferCodec.isPureSchema

return ClientRpcCore
