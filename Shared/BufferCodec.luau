--!native
--!optimize 2
--[=[
	@module BufferCodec
	@within Flite

	Serializes schema-backed values into a Luau buffer payload and Instance
	side-channel table. Callers should wrap serialize/deserialize in pcall
	to handle malformed input — the internal loops are pcall-free for speed.

	Compile-time optimizations:
	- Arity-specialized 0..4 arg closures eliminating loops.
	- Recursive `_def` analysis elides `inst = {}` allocation (passes frozen
	  `EMPTY_INST`) when no `t.instance` / `t.instanceOf` appears anywhere in the schema.
	- Constant-folding of fixed-size schemas (number, f32, uint*, Vector2/3, Color3, CFrame)
	  eliminates `getSize` calls on every serialize.
]=]

local BufferCodec = {}

local EMPTY_INST: { Instance } = table.freeze({}) :: any
local EMPTY_RETURN = table.freeze({ n = 0 })

local FIXED_SIZES: { [string]: number } = {
	number = 8,
	boolean = 1,
	uint8 = 1,
	int8 = 1,
	uint16 = 2,
	uint32 = 4,
	f32 = 4,
	Vector2 = 8,
	Vector3 = 12,
	Color3 = 12,
	CFrame = 24,
	quantized_vec3 = 6,
	bitfield = 1,
}

local function defNeedsInstances(def: any): boolean
	if def == nil then
		-- Unknown custom schema: defensively allocate inst array
		return true
	end
	if type(def) == "string" then
		return def == "instance"
	end
	if type(def) == "table" then
		local kind = def.type
		if kind == "instanceOf" or kind == "instance" then
			return true
		elseif kind == "optional" or kind == "array" then
			return defNeedsInstances(def.inner)
		elseif kind == "map" then
			return defNeedsInstances(def.key) or defNeedsInstances(def.value)
		elseif kind == "struct" and type(def.template) == "table" then
			for _, subDef in pairs(def.template) do
				if defNeedsInstances(subDef) then
					return true
				end
			end
			return false
		elseif kind == "bitfield" or kind == "quantizedVector3" or kind == "intern" or kind == "quantized_vec3" then
			return false
		end
	end
	return true
end

local function schemaNeedsInstances(schema: any): boolean
	if type(schema) ~= "table" then
		return true
	end
	if schema._def ~= nil then
		return defNeedsInstances(schema._def)
	end
	return true
end

local function staticSizeOf(schema: any): number?
	if type(schema) == "table" and type(schema.name) == "string" then
		return FIXED_SIZES[schema.name]
	end
	return nil
end

--[=[
	Serializes schema-backed values into a buffer payload and Instance side table.

	@param schemas { any } -- ordered `t` schemas matching the argument list
	@param ... any -- values to serialize
	@return buffer -- packed binary payload
	@return { Instance } -- side-channel instance references
]=]
function BufferCodec.serialize(schemas: {any}, ...: any): (buffer, {Instance})
	local args = table.pack(...)
	local count = #schemas
	local totalSize = 0

	for i = 1, count do
		totalSize += schemas[i].getSize(args[i])
	end

	local buf = buffer.create(totalSize)
	local inst_array = {}
	local cursor = 0

	for i = 1, count do
		cursor = schemas[i].pack(buf, cursor, args[i], inst_array)
	end

	return buf, inst_array
end

--[=[
	Deserializes a buffer payload and Instance side table into Luau values.

	@param schemas { any } -- ordered `t` schemas used to unpack the payload
	@param buf buffer -- packed binary payload
	@param inst_array { Instance } -- side-channel instance references
	@return { any } -- reconstructed arguments with `n` set to schema count
]=]
function BufferCodec.deserialize(schemas: {any}, buf: buffer, inst_array: {Instance}): {any}
	local count = #schemas
	local results = table.create(count)
	local cursor = 0

	for i = 1, count do
		local val, nextCursor = schemas[i].unpack(buf, cursor, inst_array)
		results[i] = val
		cursor = nextCursor
	end

	results.n = count
	return results
end

-- stylua: ignore start

local function _ser1(s0, needInst: boolean, fixedTotal: number?)
	local p0 = s0.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0)
			local buf = buffer.create(fixedTotal)
			p0(buf, 0, a0, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0 = s0.getSize
	if needInst then
		return function(a0)
			local buf = buffer.create(if fixedTotal ~= nil then fixedTotal else g0(a0))
			local inst = {}
			p0(buf, 0, a0, inst)
			return buf, inst
		end
	end
	return function(a0)
		local buf = buffer.create(g0(a0))
		p0(buf, 0, a0, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _ser2(s0, s1, needInst: boolean, fixedTotal: number?)
	local p0, p1 = s0.pack, s1.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1)
			local buf = buffer.create(fixedTotal)
			p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1 = s0.getSize, s1.getSize
	if needInst then
		return function(a0, a1)
			local buf = buffer.create(if fixedTotal ~= nil then fixedTotal else (g0(a0) + g1(a1)))
			local inst = {}
			p1(buf, p0(buf, 0, a0, inst), a1, inst)
			return buf, inst
		end
	end
	return function(a0, a1)
		local buf = buffer.create(g0(a0) + g1(a1))
		p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _ser3(s0, s1, s2, needInst: boolean, fixedTotal: number?)
	local p0, p1, p2 = s0.pack, s1.pack, s2.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1, a2)
			local buf = buffer.create(fixedTotal)
			p2(buf, p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST), a2, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1, g2 = s0.getSize, s1.getSize, s2.getSize
	if needInst then
		return function(a0, a1, a2)
			local buf = buffer.create(if fixedTotal ~= nil then fixedTotal else (g0(a0) + g1(a1) + g2(a2)))
			local inst = {}
			p2(buf, p1(buf, p0(buf, 0, a0, inst), a1, inst), a2, inst)
			return buf, inst
		end
	end
	return function(a0, a1, a2)
		local buf = buffer.create(g0(a0) + g1(a1) + g2(a2))
		p2(buf, p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST), a2, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _ser4(s0, s1, s2, s3, needInst: boolean, fixedTotal: number?)
	local p0, p1, p2, p3 = s0.pack, s1.pack, s2.pack, s3.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1, a2, a3)
			local buf = buffer.create(fixedTotal)
			p3(buf, p2(buf, p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST), a2, EMPTY_INST), a3, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1, g2, g3 = s0.getSize, s1.getSize, s2.getSize, s3.getSize
	if needInst then
		return function(a0, a1, a2, a3)
			local buf = buffer.create(if fixedTotal ~= nil then fixedTotal else (g0(a0) + g1(a1) + g2(a2) + g3(a3)))
			local inst = {}
			p3(buf, p2(buf, p1(buf, p0(buf, 0, a0, inst), a1, inst), a2, inst), a3, inst)
			return buf, inst
		end
	end
	return function(a0, a1, a2, a3)
		local buf = buffer.create(g0(a0) + g1(a1) + g2(a2) + g3(a3))
		p3(buf, p2(buf, p1(buf, p0(buf, 0, a0, EMPTY_INST), a1, EMPTY_INST), a2, EMPTY_INST), a3, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _des1(s0)
	local u0 = s0.unpack
	return function(buf, inst)
		local r = table.create(1)
		r[1] = u0(buf, 0, inst or EMPTY_INST)
		r.n = 1
		return r
	end
end

local function _des2(s0, s1)
	local u0, u1 = s0.unpack, s1.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(2)
		local v0, c1 = u0(buf, 0, ia)
		r[1] = v0
		r[2] = u1(buf, c1, ia)
		r.n = 2
		return r
	end
end

local function _des3(s0, s1, s2)
	local u0, u1, u2 = s0.unpack, s1.unpack, s2.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(3)
		local v0, c1 = u0(buf, 0, ia)
		r[1] = v0
		local v1, c2 = u1(buf, c1, ia)
		r[2] = v1
		r[3] = u2(buf, c2, ia)
		r.n = 3
		return r
	end
end

local function _des4(s0, s1, s2, s3)
	local u0, u1, u2, u3 = s0.unpack, s1.unpack, s2.unpack, s3.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(4)
		local v0, c1 = u0(buf, 0, ia)
		r[1] = v0
		local v1, c2 = u1(buf, c1, ia)
		r[2] = v1
		local v2, c3 = u2(buf, c2, ia)
		r[3] = v2
		r[4] = u3(buf, c3, ia)
		r.n = 4
		return r
	end
end

-- stylua: ignore end

--[=[
	Compiles a set of schemas into an arity-specialized serializer function.
	Captures each schema's getSize/pack (and folds fixed sizes + elides `inst`
	allocation when no Instances appear in the schema).
]=]
function BufferCodec.compileSerializer(schemas: {any}): (...any) -> (buffer, {Instance})
	local count = #schemas
	if count == 0 then
		local zeroBuf = buffer.create(0)
		return function()
			return zeroBuf, EMPTY_INST
		end
	end

	local needInst = false
	local fixedTotal: number? = 0
	for i = 1, count do
		local s = schemas[i]
		if not needInst and schemaNeedsInstances(s) then
			needInst = true
		end
		if fixedTotal ~= nil then
			local sz = staticSizeOf(s)
			if sz ~= nil then
				fixedTotal += sz
			else
				fixedTotal = nil
			end
		end
	end

	if count == 1 then
		return _ser1(schemas[1], needInst, fixedTotal)
	elseif count == 2 then
		return _ser2(schemas[1], schemas[2], needInst, fixedTotal)
	elseif count == 3 then
		return _ser3(schemas[1], schemas[2], schemas[3], needInst, fixedTotal)
	elseif count == 4 then
		return _ser4(schemas[1], schemas[2], schemas[3], schemas[4], needInst, fixedTotal)
	end
	return function(...)
		return BufferCodec.serialize(schemas, ...)
	end
end

--[=[
	Compiles a set of schemas into an arity-specialized deserializer function.
]=]
function BufferCodec.compileDeserializer(schemas: {any}): (buffer, {Instance}) -> {any}
	local count = #schemas
	if count == 0 then
		return function(_, _)
			return EMPTY_RETURN
		end
	elseif count == 1 then
		return _des1(schemas[1])
	elseif count == 2 then
		return _des2(schemas[1], schemas[2])
	elseif count == 3 then
		return _des3(schemas[1], schemas[2], schemas[3])
	elseif count == 4 then
		return _des4(schemas[1], schemas[2], schemas[3], schemas[4])
	end
	return function(buf, inst)
		return BufferCodec.deserialize(schemas, buf, inst)
	end
end

return BufferCodec
