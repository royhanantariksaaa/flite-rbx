--!native
--!optimize 2
--!strict
--[=[
	@module CodecPlan
	@within Flite

	Caches arity-specialized serializers and deserializers by schema-table
	identity. Schema tables are immutable framework metadata, so one compiled
	plan can be shared by every request using that contract.
]=]

local BufferCodec = require(script.Parent.BufferCodec)

local CodecPlan = {}

local serializers = setmetatable({}, { __mode = "k" }) :: { [any]: (...any) -> (buffer, { Instance }) }
local deserializers = setmetatable({}, { __mode = "k" }) :: { [any]: (buffer, { Instance }) -> { any } }

--[=[
	Returns the cached serializer for an ordered schema table.
	@param schemas Ordered schemas matching the payload arguments.
	@return (...any) -> (buffer, { Instance })
]=]
function CodecPlan.getSerializer(schemas: { any }): (...any) -> (buffer, { Instance })
	local serializer = serializers[schemas]
	if not serializer then
		serializer = BufferCodec.compileSerializer(schemas)
		serializers[schemas] = serializer
	end
	return serializer
end

--[=[
	Returns the cached deserializer for an ordered schema table.
	@param schemas Ordered schemas matching the payload arguments.
	@return (buffer, { Instance }) -> { any }
]=]
function CodecPlan.getDeserializer(schemas: { any }): (buffer, { Instance }) -> { any }
	local deserializer = deserializers[schemas]
	if not deserializer then
		deserializer = BufferCodec.compileDeserializer(schemas)
		deserializers[schemas] = deserializer
	end
	return deserializer
end

--[=[
	Drops cached plans for a schema table. Primarily useful for hot-reload tools.
	@param schemas Schema table whose cached plans should be discarded.
]=]
function CodecPlan.invalidate(schemas: { any })
	serializers[schemas] = nil
	deserializers[schemas] = nil
end

return CodecPlan
