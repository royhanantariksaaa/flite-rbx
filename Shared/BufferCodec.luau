--!native
--!optimize 2
--[=[
	@module BufferCodec
	@within Flite

	Serializes schema-backed values into a Luau buffer payload and Instance
	side-channel table. Callers should wrap serialize/deserialize in pcall
	to handle malformed input — the internal loops are pcall-free for speed.

	Compile-time optimizations:
	- Direct zero-call native `buffer.write*` / `buffer.read*` inlining for
	  primitive schemas (`number`, `boolean`, `string`, `uint8`, `uint16`, `uint32`,
	  `f32`, `Vector3`) — 0 inner Luau CallInfo frames on hot RPCs.
	- Arity-specialized 0..4 arg closures eliminating loops.
	- Recursive `_def` analysis elides `inst = {}` allocation (passes frozen
	  `EMPTY_INST`) when no `t.instance` / `t.instanceOf` appears anywhere.
	- Constant-folding of fixed-size schemas eliminates `getSize` calls.
]=]

local BufferCodec = {}

--[=[
	Returns true if `argsFormat` is a non-empty array of valid `t` schema objects.
]=]
function BufferCodec.isPureSchema(argsFormat: any): boolean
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

local EMPTY_INST: { Instance } = table.freeze({}) :: any
local EMPTY_RETURN = table.freeze({ n = 0 })

local K_CUSTOM = 0
local K_NUMBER = 1
local K_BOOLEAN = 2
local K_STRING = 3
local K_UINT8 = 4
local K_UINT16 = 5
local K_UINT32 = 6
local K_F32 = 7
local K_VECTOR3 = 8

local KIND_BY_NAME: { [string]: number } = {
	number = K_NUMBER,
	boolean = K_BOOLEAN,
	string = K_STRING,
	uint8 = K_UINT8,
	uint16 = K_UINT16,
	uint32 = K_UINT32,
	f32 = K_F32,
	Vector3 = K_VECTOR3,
}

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
	Color3 = 3,
	CFrame = 24,
	quantized_vec3 = 6,
	bitfield = 1,
}

local function defNeedsInstances(def: any): boolean
	if def == nil then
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

local function kindOf(schema: any): number
	if type(schema) == "table" and type(schema.name) == "string" then
		return KIND_BY_NAME[schema.name] or K_CUSTOM
	end
	return K_CUSTOM
end

--[=[
	Serializes schema-backed values into a buffer payload and Instance side table.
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

local function inlineSize(kind: number, g: any, a: any): number
	if kind == K_NUMBER then return 8
	elseif kind == K_BOOLEAN or kind == K_UINT8 then return 1
	elseif kind == K_STRING then return 2 + #a
	elseif kind == K_UINT16 then return 2
	elseif kind == K_UINT32 or kind == K_F32 then return 4
	elseif kind == K_VECTOR3 then return 12
	end
	return g(a)
end

local function inlinePack(kind: number, p: any, buf: buffer, c: number, a: any, inst: { Instance }): number
	if kind == K_NUMBER then
		buffer.writef64(buf, c, a)
		return c + 8
	elseif kind == K_BOOLEAN then
		buffer.writeu8(buf, c, a and 1 or 0)
		return c + 1
	elseif kind == K_STRING then
		local len = #a
		buffer.writeu16(buf, c, len)
		buffer.writestring(buf, c + 2, a, len)
		return c + 2 + len
	elseif kind == K_UINT8 then
		buffer.writeu8(buf, c, a)
		return c + 1
	elseif kind == K_UINT16 then
		buffer.writeu16(buf, c, a)
		return c + 2
	elseif kind == K_UINT32 then
		buffer.writeu32(buf, c, a)
		return c + 4
	elseif kind == K_F32 then
		buffer.writef32(buf, c, a)
		return c + 4
	elseif kind == K_VECTOR3 then
		buffer.writef32(buf, c, a.X)
		buffer.writef32(buf, c + 4, a.Y)
		buffer.writef32(buf, c + 8, a.Z)
		return c + 12
	end
	return p(buf, c, a, inst)
end

local function inlineUnpack(kind: number, u: any, buf: buffer, c: number, inst: { Instance }): (any, number)
	if kind == K_NUMBER then
		return buffer.readf64(buf, c), c + 8
	elseif kind == K_BOOLEAN then
		return buffer.readu8(buf, c) == 1, c + 1
	elseif kind == K_STRING then
		local len = buffer.readu16(buf, c)
		return buffer.readstring(buf, c + 2, len), c + 2 + len
	elseif kind == K_UINT8 then
		return buffer.readu8(buf, c), c + 1
	elseif kind == K_UINT16 then
		return buffer.readu16(buf, c), c + 2
	elseif kind == K_UINT32 then
		return buffer.readu32(buf, c), c + 4
	elseif kind == K_F32 then
		return buffer.readf32(buf, c), c + 4
	elseif kind == K_VECTOR3 then
		return Vector3.new(
			buffer.readf32(buf, c),
			buffer.readf32(buf, c + 4),
			buffer.readf32(buf, c + 8)
		), c + 12
	end
	return u(buf, c, inst)
end

-- Zero-branch, zero-call native fast-paths for 1-arg primitives
local function _ser1(s0, needInst: boolean, fixedTotal: number?)
	local k0 = kindOf(s0)
	if k0 == K_NUMBER then
		return function(a0)
			local buf = buffer.create(8)
			buffer.writef64(buf, 0, a0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_BOOLEAN then
		return function(a0)
			local buf = buffer.create(1)
			buffer.writeu8(buf, 0, a0 and 1 or 0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_STRING then
		return function(a0)
			local len = #a0
			local buf = buffer.create(2 + len)
			buffer.writeu16(buf, 0, len)
			buffer.writestring(buf, 2, a0, len)
			return buf, EMPTY_INST
		end
	elseif k0 == K_UINT8 then
		return function(a0)
			local buf = buffer.create(1)
			buffer.writeu8(buf, 0, a0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_UINT16 then
		return function(a0)
			local buf = buffer.create(2)
			buffer.writeu16(buf, 0, a0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_UINT32 then
		return function(a0)
			local buf = buffer.create(4)
			buffer.writeu32(buf, 0, a0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_F32 then
		return function(a0)
			local buf = buffer.create(4)
			buffer.writef32(buf, 0, a0)
			return buf, EMPTY_INST
		end
	elseif k0 == K_VECTOR3 then
		return function(a0)
			local buf = buffer.create(12)
			buffer.writef32(buf, 0, a0.X)
			buffer.writef32(buf, 4, a0.Y)
			buffer.writef32(buf, 8, a0.Z)
			return buf, EMPTY_INST
		end
	end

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
	local k0, k1 = kindOf(s0), kindOf(s1)
	local p0, p1 = s0.pack, s1.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1)
			local buf = buffer.create(fixedTotal)
			local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
			inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1 = s0.getSize, s1.getSize
	if needInst then
		return function(a0, a1)
			local sz = if fixedTotal ~= nil then fixedTotal else (inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1))
			local buf = buffer.create(sz)
			local inst = {}
			local c1 = inlinePack(k0, p0, buf, 0, a0, inst)
			inlinePack(k1, p1, buf, c1, a1, inst)
			return buf, inst
		end
	end
	return function(a0, a1)
		local buf = buffer.create(inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1))
		local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
		inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _ser3(s0, s1, s2, needInst: boolean, fixedTotal: number?)
	local k0, k1, k2 = kindOf(s0), kindOf(s1), kindOf(s2)
	local p0, p1, p2 = s0.pack, s1.pack, s2.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1, a2)
			local buf = buffer.create(fixedTotal)
			local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
			local c2 = inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
			inlinePack(k2, p2, buf, c2, a2, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1, g2 = s0.getSize, s1.getSize, s2.getSize
	if needInst then
		return function(a0, a1, a2)
			local sz = if fixedTotal ~= nil then fixedTotal else (inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1) + inlineSize(k2, g2, a2))
			local buf = buffer.create(sz)
			local inst = {}
			local c1 = inlinePack(k0, p0, buf, 0, a0, inst)
			local c2 = inlinePack(k1, p1, buf, c1, a1, inst)
			inlinePack(k2, p2, buf, c2, a2, inst)
			return buf, inst
		end
	end
	return function(a0, a1, a2)
		local buf = buffer.create(inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1) + inlineSize(k2, g2, a2))
		local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
		local c2 = inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
		inlinePack(k2, p2, buf, c2, a2, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _ser4(s0, s1, s2, s3, needInst: boolean, fixedTotal: number?)
	local k0, k1, k2, k3 = kindOf(s0), kindOf(s1), kindOf(s2), kindOf(s3)
	local p0, p1, p2, p3 = s0.pack, s1.pack, s2.pack, s3.pack
	if fixedTotal ~= nil and not needInst then
		return function(a0, a1, a2, a3)
			local buf = buffer.create(fixedTotal)
			local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
			local c2 = inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
			local c3 = inlinePack(k2, p2, buf, c2, a2, EMPTY_INST)
			inlinePack(k3, p3, buf, c3, a3, EMPTY_INST)
			return buf, EMPTY_INST
		end
	end
	local g0, g1, g2, g3 = s0.getSize, s1.getSize, s2.getSize, s3.getSize
	if needInst then
		return function(a0, a1, a2, a3)
			local sz = if fixedTotal ~= nil then fixedTotal else (inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1) + inlineSize(k2, g2, a2) + inlineSize(k3, g3, a3))
			local buf = buffer.create(sz)
			local inst = {}
			local c1 = inlinePack(k0, p0, buf, 0, a0, inst)
			local c2 = inlinePack(k1, p1, buf, c1, a1, inst)
			local c3 = inlinePack(k2, p2, buf, c2, a2, inst)
			inlinePack(k3, p3, buf, c3, a3, inst)
			return buf, inst
		end
	end
	return function(a0, a1, a2, a3)
		local buf = buffer.create(inlineSize(k0, g0, a0) + inlineSize(k1, g1, a1) + inlineSize(k2, g2, a2) + inlineSize(k3, g3, a3))
		local c1 = inlinePack(k0, p0, buf, 0, a0, EMPTY_INST)
		local c2 = inlinePack(k1, p1, buf, c1, a1, EMPTY_INST)
		local c3 = inlinePack(k2, p2, buf, c2, a2, EMPTY_INST)
		inlinePack(k3, p3, buf, c3, a3, EMPTY_INST)
		return buf, EMPTY_INST
	end
end

local function _des1(s0)
	local k0 = kindOf(s0)
	if k0 == K_NUMBER then
		return function(buf)
			return { buffer.readf64(buf, 0), n = 1 }
		end
	elseif k0 == K_BOOLEAN then
		return function(buf)
			return { buffer.readu8(buf, 0) == 1, n = 1 }
		end
	elseif k0 == K_STRING then
		return function(buf)
			local len = buffer.readu16(buf, 0)
			return { buffer.readstring(buf, 2, len), n = 1 }
		end
	elseif k0 == K_UINT8 then
		return function(buf)
			return { buffer.readu8(buf, 0), n = 1 }
		end
	elseif k0 == K_UINT16 then
		return function(buf)
			return { buffer.readu16(buf, 0), n = 1 }
		end
	elseif k0 == K_UINT32 then
		return function(buf)
			return { buffer.readu32(buf, 0), n = 1 }
		end
	elseif k0 == K_F32 then
		return function(buf)
			return { buffer.readf32(buf, 0), n = 1 }
		end
	elseif k0 == K_VECTOR3 then
		return function(buf)
			return { Vector3.new(buffer.readf32(buf, 0), buffer.readf32(buf, 4), buffer.readf32(buf, 8)), n = 1 }
		end
	end

	local u0 = s0.unpack
	return function(buf, inst)
		local r = table.create(1)
		r[1] = u0(buf, 0, inst or EMPTY_INST)
		r.n = 1
		return r
	end
end

local function _des2(s0, s1)
	local k0, k1 = kindOf(s0), kindOf(s1)
	local u0, u1 = s0.unpack, s1.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(2)
		local v0, c1 = inlineUnpack(k0, u0, buf, 0, ia)
		r[1] = v0
		r[2] = inlineUnpack(k1, u1, buf, c1, ia)
		r.n = 2
		return r
	end
end

local function _des3(s0, s1, s2)
	local k0, k1, k2 = kindOf(s0), kindOf(s1), kindOf(s2)
	local u0, u1, u2 = s0.unpack, s1.unpack, s2.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(3)
		local v0, c1 = inlineUnpack(k0, u0, buf, 0, ia)
		r[1] = v0
		local v1, c2 = inlineUnpack(k1, u1, buf, c1, ia)
		r[2] = v1
		r[3] = inlineUnpack(k2, u2, buf, c2, ia)
		r.n = 3
		return r
	end
end

local function _des4(s0, s1, s2, s3)
	local k0, k1, k2, k3 = kindOf(s0), kindOf(s1), kindOf(s2), kindOf(s3)
	local u0, u1, u2, u3 = s0.unpack, s1.unpack, s2.unpack, s3.unpack
	return function(buf, inst)
		local ia = inst or EMPTY_INST
		local r = table.create(4)
		local v0, c1 = inlineUnpack(k0, u0, buf, 0, ia)
		r[1] = v0
		local v1, c2 = inlineUnpack(k1, u1, buf, c1, ia)
		r[2] = v1
		local v2, c3 = inlineUnpack(k2, u2, buf, c2, ia)
		r[3] = v2
		r[4] = inlineUnpack(k3, u3, buf, c3, ia)
		r.n = 4
		return r
	end
end

-- stylua: ignore end

--[=[
	Compiles a set of schemas into an arity-specialized serializer function.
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
