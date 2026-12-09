--!native
--!optimize 2
--[=[
	@module RequestValidator
	@within Flite

	Compiled RequestValidator:
	- Weak-keyed per-config Plan compilation (1x cost at first call, zero work afterwards).
	- Unrolled arity-specialized 1..4 arg validators with pre-stripped type strings
	  (0 `string.sub`, 0 loops, 0 error string allocs on valid requests).
	- Pointer-keyed rate limits (`rateLimits[player][config]` — 0 string concatenation).
	- Pre-parsed middleware presets (`rateLimit(n,t)` parsed once at compile time;
	  0 regex `string.match` at runtime).
	- Zero-allocation fast path when `allow == allowAll()`/`true` and 0 middlewares
	  (eliminates `permCtx`, `ctx`, `middlewareList`, and arg-repack tables).
	- Exposes `validatePacked` for zero-copy array validation from `NetworkDispatcher`.
]=]

local RequestValidator = {}
local FrameworkError = require(script.Parent.FrameworkError)
local PermissionPolicy = require(script.Parent.PermissionPolicy)

local rateLimits: { [Player]: { [any]: number } } = {}

-- Auto-cleanup for rate limits
game:GetService("Players").PlayerRemoving:Connect(function(player)
	rateLimits[player] = nil
end)

local ALLOW_FAST_TRUE = 1
local ALLOW_FAST_FALSE = 2
local ALLOW_EVAL = 3

local PRESET_AUTH = 1
local PRESET_TRACE = 2
local PRESET_RATELIMIT = 3
local PRESET_NOOP = 4

local V_SCHEMA = 1
local V_FN = 2
local V_TYPE = 3
local V_OPT_TYPE = 4
local V_INVALID = 5

local COMPILED_PLANS: { [any]: any } = setmetatable({} :: any, { __mode = "k" })
local SVC_MIDDLEWARE_CACHE: { [any]: { len: number, entries: { any }? } } = setmetatable({} :: any, { __mode = "k" })
local EMPTY_CONFIG = {}

local function checkRateLimit(player: Player, key: any, interval: number, onSpam: ((Player) -> ())?): boolean
	local t = os.clock()
	local pLimits = rateLimits[player]
	if pLimits == nil then
		pLimits = {}
		rateLimits[player] = pLimits
	end
	local last = pLimits[key]
	if last ~= nil and t - last < interval then
		if type(onSpam) == "function" then
			onSpam(player)
		end
		return false
	end
	pLimits[key] = t
	return true
end

local function compileSingleValidator(argValidator: any): (number, any, string)
	if type(argValidator) == "table" and type(argValidator.validate) == "function" then
		return V_SCHEMA, argValidator.validate, argValidator.name or "unknown"
	elseif type(argValidator) == "function" then
		return V_FN, argValidator, ""
	elseif type(argValidator) == "string" then
		if string.sub(argValidator, -1) == "?" then
			return V_OPT_TYPE, string.sub(argValidator, 1, -2), argValidator
		end
		return V_TYPE, argValidator, argValidator
	end
	return V_INVALID, argValidator, type(argValidator)
end

local function makeFailMsg(kind: number, expected: any, rawName: string, val: any, index: number, prefix: string): string
	if kind == V_SCHEMA then
		return `{prefix} {index} failed schema '{rawName}'`
	elseif kind == V_FN then
		return `{prefix} {index} failed validator`
	elseif kind == V_TYPE or kind == V_OPT_TYPE then
		if val == nil then
			return `{prefix} {index} expected {rawName}, got nil`
		end
		return `{prefix} {index} expected {rawName}, got {typeof(val)}`
	end
	return `{prefix} {index} invalid validator type`
end

local function compileSingleCheckFn(argValidator: any, index: number, prefix: string): (any) -> (boolean, string?)
	local kind, v, rawName = compileSingleValidator(argValidator)
	if kind == V_SCHEMA then
		return function(val: any): (boolean, string?)
			if v(val) then
				return true, nil
			end
			return false, `{prefix} {index} failed schema '{rawName}'`
		end
	elseif kind == V_FN then
		return function(val: any): (boolean, string?)
			local ok, err = v(val)
			if ok then
				return true, nil
			end
			return false, err or "Invalid format"
		end
	elseif kind == V_OPT_TYPE then
		return function(val: any): (boolean, string?)
			if val == nil or typeof(val) == v then
				return true, nil
			end
			return false, `{prefix} {index} expected {rawName}, got {typeof(val)}`
		end
	elseif kind == V_TYPE then
		return function(val: any): (boolean, string?)
			if typeof(val) == v then
				return true, nil
			end
			if val == nil then
				return false, `{prefix} {index} expected {rawName}, got nil`
			end
			return false, `{prefix} {index} expected {rawName}, got {typeof(val)}`
		end
	end
	return function(): (boolean, string?)
		return false, `invalid validator type for {prefix} {index}`
	end
end

local function compileArgListValidator(list: { any }?, prefix: string): ((args: any) -> (boolean, string?))?
	if type(list) ~= "table" then
		return nil
	end
	local count = #list
	if count == 0 then
		return nil
	end

	if count == 1 then
		local k0, v0, r0 = compileSingleValidator(list[1])
		if k0 == V_TYPE then
			return function(args: any): (boolean, string?)
				local a0 = args[1]
				if typeof(a0) == v0 then
					return true, nil
				end
				return false, makeFailMsg(k0, v0, r0, a0, 1, prefix)
			end
		elseif k0 == V_SCHEMA then
			return function(args: any): (boolean, string?)
				if v0(args[1]) then
					return true, nil
				end
				return false, makeFailMsg(k0, v0, r0, args[1], 1, prefix)
			end
		end
		local c0 = compileSingleCheckFn(list[1], 1, prefix)
		return function(args: any): (boolean, string?)
			return c0(args[1])
		end
	elseif count == 2 then
		local k0, v0, r0 = compileSingleValidator(list[1])
		local k1, v1, r1 = compileSingleValidator(list[2])
		if k0 == V_TYPE and k1 == V_TYPE then
			return function(args: any): (boolean, string?)
				local a0, a1 = args[1], args[2]
				if typeof(a0) ~= v0 then
					return false, makeFailMsg(k0, v0, r0, a0, 1, prefix)
				end
				if typeof(a1) ~= v1 then
					return false, makeFailMsg(k1, v1, r1, a1, 2, prefix)
				end
				return true, nil
			end
		end
		local c0 = compileSingleCheckFn(list[1], 1, prefix)
		local c1 = compileSingleCheckFn(list[2], 2, prefix)
		return function(args: any): (boolean, string?)
			local ok0, e0 = c0(args[1])
			if not ok0 then return false, e0 end
			return c1(args[2])
		end
	elseif count == 3 then
		local k0, v0, r0 = compileSingleValidator(list[1])
		local k1, v1, r1 = compileSingleValidator(list[2])
		local k2, v2, r2 = compileSingleValidator(list[3])
		if k0 == V_TYPE and k1 == V_TYPE and k2 == V_TYPE then
			return function(args: any): (boolean, string?)
				local a0, a1, a2 = args[1], args[2], args[3]
				if typeof(a0) ~= v0 then
					return false, makeFailMsg(k0, v0, r0, a0, 1, prefix)
				end
				if typeof(a1) ~= v1 then
					return false, makeFailMsg(k1, v1, r1, a1, 2, prefix)
				end
				if typeof(a2) ~= v2 then
					return false, makeFailMsg(k2, v2, r2, a2, 3, prefix)
				end
				return true, nil
			end
		end
		local c0 = compileSingleCheckFn(list[1], 1, prefix)
		local c1 = compileSingleCheckFn(list[2], 2, prefix)
		local c2 = compileSingleCheckFn(list[3], 3, prefix)
		return function(args: any): (boolean, string?)
			local ok0, e0 = c0(args[1])
			if not ok0 then return false, e0 end
			local ok1, e1 = c1(args[2])
			if not ok1 then return false, e1 end
			return c2(args[3])
		end
	elseif count == 4 then
		local k0, v0, r0 = compileSingleValidator(list[1])
		local k1, v1, r1 = compileSingleValidator(list[2])
		local k2, v2, r2 = compileSingleValidator(list[3])
		local k3, v3, r3 = compileSingleValidator(list[4])
		if k0 == V_TYPE and k1 == V_TYPE and k2 == V_TYPE and k3 == V_TYPE then
			return function(args: any): (boolean, string?)
				local a0, a1, a2, a3 = args[1], args[2], args[3], args[4]
				if typeof(a0) ~= v0 then
					return false, makeFailMsg(k0, v0, r0, a0, 1, prefix)
				end
				if typeof(a1) ~= v1 then
					return false, makeFailMsg(k1, v1, r1, a1, 2, prefix)
				end
				if typeof(a2) ~= v2 then
					return false, makeFailMsg(k2, v2, r2, a2, 3, prefix)
				end
				if typeof(a3) ~= v3 then
					return false, makeFailMsg(k3, v3, r3, a3, 4, prefix)
				end
				return true, nil
			end
		end
		local c0 = compileSingleCheckFn(list[1], 1, prefix)
		local c1 = compileSingleCheckFn(list[2], 2, prefix)
		local c2 = compileSingleCheckFn(list[3], 3, prefix)
		local c3 = compileSingleCheckFn(list[4], 4, prefix)
		return function(args: any): (boolean, string?)
			local ok0, e0 = c0(args[1])
			if not ok0 then return false, e0 end
			local ok1, e1 = c1(args[2])
			if not ok1 then return false, e1 end
			local ok2, e2 = c2(args[3])
			if not ok2 then return false, e2 end
			return c3(args[4])
		end
	end

	-- Generic >4 args with pre-compiled checkers (still supports sparse keys if any)
	local checks = table.create(count)
	for i = 1, count do
		checks[i] = compileSingleCheckFn(list[i], i, prefix)
	end
	return function(args: any): (boolean, string?)
		for i = 1, count do
			local ok, err = checks[i](args[i])
			if not ok then
				return false, err
			end
		end
		return true, nil
	end
end

local function compileMiddlewareEntries(raw: any): { any }?
	if raw == nil then
		return nil
	end
	local entries: { any } = {}
	local function pushEntry(item: any)
		if type(item) == "string" then
			if item == "auth.required" then
				entries[#entries + 1] = { kind = PRESET_AUTH }
			elseif item == "trace" then
				entries[#entries + 1] = { kind = PRESET_TRACE }
			else
				local limitCount, limitWindow = string.match(item, "^rateLimit%(%s*([%d%.]+)%s*,%s*([%d%.]+)%s*%)$")
				if limitCount and limitWindow then
					local interval = tonumber(limitWindow)
					local perCount = tonumber(limitCount)
					if interval and perCount and perCount > 0 then
						entries[#entries + 1] = { kind = PRESET_RATELIMIT, interval = interval / perCount }
						return
					end
				end
				entries[#entries + 1] = { kind = PRESET_NOOP }
			end
		else
			entries[#entries + 1] = item
		end
	end

	if type(raw) == "table" then
		for i = 1, #raw do
			pushEntry(raw[i])
		end
	else
		pushEntry(raw)
	end
	return if #entries > 0 then entries else nil
end

local function getValidationArgs(config: any): any
	if type(config.args) == "table" then
		return config.args
	end
	if type(config.contract) == "table" and type(config.contract.args) == "table" then
		return config.contract.args
	end
	return nil
end

local function getValidationReturns(config: any): any
	if type(config.returns) == "table" then
		return config.returns
	end
	if type(config.contract) == "table" and type(config.contract.returns) == "table" then
		return config.contract.returns
	end
	return nil
end

-- Array-only Plan slot indices (GETTABLEN direct offsets, 0 hash probes per RPC)
local P_RATELIMIT = 1
local P_ONSPAM = 2
local P_ALLOW = 3
local P_ALLOW_MODE = 4
local P_DENY_REASON = 5
local P_MAX_ARGS = 6
local P_VALID_ARGS = 7
local P_VALID_RETURNS = 8
local P_MIDDLEWARE = 9

local function compilePlan(config: any)
	local allow = config.allow
	local allowMode = ALLOW_FAST_TRUE
	local denyReason: string? = nil

	if allow ~= nil then
		if allow == true or (type(allow) == "table" and allow.__alwaysAllow == true) then
			allowMode = ALLOW_FAST_TRUE
		elseif allow == false or (type(allow) == "table" and allow.__alwaysDeny == true) then
			allowMode = ALLOW_FAST_FALSE
			denyReason = if type(allow) == "table" then allow.__denyReason else "permission denied"
		else
			allowMode = ALLOW_EVAL
		end
	end

	local rateLimit = if type(config.rateLimit) == "number" then config.rateLimit else nil
	local onSpam = if type(config.onSpam) == "function" then config.onSpam else nil
	local validationArgs = getValidationArgs(config)

	local plan = table.create(9)
	plan[P_RATELIMIT] = rateLimit
	plan[P_ONSPAM] = onSpam
	plan[P_ALLOW] = allow
	plan[P_ALLOW_MODE] = allowMode
	plan[P_DENY_REASON] = denyReason
	plan[P_MAX_ARGS] = if type(validationArgs) == "table" then #validationArgs else nil
	plan[P_VALID_ARGS] = compileArgListValidator(validationArgs, "arg")
	plan[P_VALID_RETURNS] = compileArgListValidator(getValidationReturns(config), "return")
	plan[P_MIDDLEWARE] = compileMiddlewareEntries(config.middleware)
	return plan
end

local function getPlan(config: any)
	local key = if type(config) == "table" then config else EMPTY_CONFIG
	local plan = COMPILED_PLANS[key]
	if plan == nil then
		plan = compilePlan(key)
		COMPILED_PLANS[key] = plan
	end
	return plan
end

local function runLegacyMiddleware(middlewareFn: any, player: Player, entryName: string, args: any): (boolean, string?)
	local success, result = pcall(middlewareFn, player, entryName, table.unpack(args, 1, args.n))
	if not success then
		return false, tostring(result)
	end
	if result == false then
		return false, "rejected by legacy middleware"
	end
	return true, nil
end

local function NOOP_NEXT(): boolean
	return true
end

local function runCompiledMiddlewareList(entries: { any }, ctx: any, args: any, presetKeyBase: any): (boolean, string?)
	for i = 1, #entries do
		local entry = entries[i]
		if type(entry) == "table" then
			local kind = entry.kind
			if kind == PRESET_AUTH then
				if ctx.player == nil or ctx.player.Parent == nil then
					return false, "rejected by middleware preset"
				end
			elseif kind == PRESET_TRACE then
				ctx.traceId = `{ctx.serviceName}:{ctx.entryName}:{math.floor(os.clock() * 1000)}`
			elseif kind == PRESET_RATELIMIT then
				if not checkRateLimit(ctx.player, entry, entry.interval, nil) then
					return false, "rejected by middleware preset"
				end
			end
		elseif type(entry) == "function" then
			local success, result = pcall(entry, ctx, NOOP_NEXT)
			if success then
				if result == false then
					return false, "rejected by middleware"
				end
			else
				return false, `middleware error: {result}`
			end
		else
			return false, `unsupported middleware entry type: {type(entry)}`
		end
	end
	return true, nil
end

--[=[
	Pre-decode access gate (assertActive + rateLimit + permission policy).
	Called before buffer deserialization so unauthorized/spamming clients cannot burn decode CPU.
]=]
function RequestValidator.checkAccess(
	player: Player,
	serviceName: string,
	service: any,
	entryName: string,
	config: any,
	metadata: any?,
	requestContext: any?
): (boolean, any?)
	if requestContext and type(requestContext.assertActive) == "function" then
		local activeOk, activeErr = requestContext:assertActive()
		if not activeOk then
			return false, activeErr
		end
	end

	local plan = getPlan(config)

	-- 1. Rate Limiting (pointer-keyed by config table: 0 string allocations)
	local rl = plan[P_RATELIMIT]
	if rl ~= nil then
		if not checkRateLimit(player, config, rl, plan[P_ONSPAM]) then
			return false, FrameworkError.new(
				FrameworkError.Codes.RateLimited,
				`{serviceName}.{entryName} is rate limited`
			)
		end
	end

	-- 2. Permissions (skips context allocation on allowAll / true / nil)
	local allowMode = plan[P_ALLOW_MODE]
	if allowMode == ALLOW_FAST_FALSE then
		return false, FrameworkError.new(
			FrameworkError.Codes.PermissionDenied,
			plan[P_DENY_REASON] or `Permission denied for {serviceName}.{entryName}`
		)
	elseif allowMode == ALLOW_EVAL then
		local allowed, reason = PermissionPolicy.evaluate(plan[P_ALLOW], {
			player = player,
			service = service,
			serviceName = serviceName,
			entryName = entryName,
			config = config,
			metadata = metadata,
			requestContext = requestContext,
		})
		if not allowed then
			return false, FrameworkError.new(
				FrameworkError.Codes.PermissionDenied,
				reason or `Permission denied for {serviceName}.{entryName}`
			)
		end
	end

	return true, nil
end

--[=[
	Zero-copy packed argument validation used by NetworkDispatcher.
]=]
function RequestValidator.validatePacked(
	player: Player,
	serviceName: string,
	service: any,
	entryName: string,
	config: any,
	metadata: any?,
	requestContext: any?,
	args: any,
	skipAccessCheck: boolean?
): (boolean, any?)
	if not skipAccessCheck then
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
			return false, accessErr
		end
	end

	local plan = getPlan(config)

	-- 3. Compiled Argument Validation
	local maxArgs = plan[P_MAX_ARGS]
	if maxArgs ~= nil and args.n > maxArgs then
		return false, FrameworkError.new(
			FrameworkError.Codes.ValidationError,
			`{serviceName}.{entryName}: expected at most {maxArgs} arguments, got {args.n}`
		)
	end

	local validateArgs = plan[P_VALID_ARGS]
	if validateArgs ~= nil then
		local ok, err = validateArgs(args)
		if not ok then
			return false, FrameworkError.new(
				FrameworkError.Codes.ValidationError,
				`{serviceName}.{entryName}: {err}`
			)
		end
	end

	-- 4. Middleware chain (skipped completely with 0 allocations when empty)
	local cfgMiddleware = plan[P_MIDDLEWARE]
	local svcMiddleware = if service ~= nil and type(service._middlewares) == "table" and #service._middlewares > 0
		then service._middlewares
		else nil

	if cfgMiddleware ~= nil or svcMiddleware ~= nil then
		local ctx = {
			player = player,
			service = service,
			serviceName = serviceName,
			entryName = entryName,
			args = args,
			config = config,
			metadata = metadata,
		}
		if svcMiddleware ~= nil then
			local cached = SVC_MIDDLEWARE_CACHE[svcMiddleware]
			local svcLen = #svcMiddleware
			local compiledSvc: { any }?
			if cached ~= nil and cached.len == svcLen then
				compiledSvc = cached.entries
			else
				compiledSvc = compileMiddlewareEntries(svcMiddleware)
				SVC_MIDDLEWARE_CACHE[svcMiddleware] = { len = svcLen, entries = compiledSvc }
			end
			if compiledSvc ~= nil then
				local ok, reason = runCompiledMiddlewareList(compiledSvc, ctx, args, svcMiddleware)
				if not ok then
					return false, FrameworkError.new(
						FrameworkError.Codes.RejectedByMiddleware,
						reason or `request to {serviceName}.{entryName} rejected by middleware`
					)
				end
			end
		end
		if cfgMiddleware ~= nil then
			local ok, reason = runCompiledMiddlewareList(cfgMiddleware, ctx, args, cfgMiddleware)
			if not ok then
				return false, FrameworkError.new(
					FrameworkError.Codes.RejectedByMiddleware,
					reason or `request to {serviceName}.{entryName} rejected by middleware`
				)
			end
		end
	end

	return true, nil
end

--[=[
	Validates a client request (varargs entrypoint).
]=]
function RequestValidator.validate(
	player: Player,
	serviceName: string,
	service: any,
	entryName: string,
	config: any,
	metadata: any?,
	requestContext: any?,
	...: any
): (boolean, any?)
	local args = table.pack(...)
	local effectiveMetadata = metadata
	if metadata ~= nil and (type(metadata) ~= "table" or metadata.__frameworkMeta ~= true) then
		args = table.pack(metadata, ...)
		effectiveMetadata = nil
	end
	return RequestValidator.validatePacked(
		player,
		serviceName,
		service,
		entryName,
		config,
		effectiveMetadata,
		requestContext,
		args
	)
end

--[=[
	Validates method return values against configured compiled return schemas.
]=]
-- Zero-copy packed return validation (avoids re-packing results from NetworkDispatcher)
function RequestValidator.validateReturnsPacked(
	serviceName: string,
	entryName: string,
	config: any,
	results: any,
	startIndex: number
): boolean
	local plan = getPlan(config)
	local validateReturns = plan[P_VALID_RETURNS]
	if validateReturns == nil then
		return true
	end

	local count = results.n - startIndex + 1
	local view = table.create(count)
	for i = 1, count do
		view[i] = results[startIndex + i - 1]
	end
	view.n = count
	local ok, err = validateReturns(view)
	if not ok then
		warn(`[Framework] Return validation failed: {serviceName}.{entryName} {err}`)
		return false
	end
	return true
end

function RequestValidator.validateReturns(serviceName: string, entryName: string, config: any, ...: any): boolean
	local plan = getPlan(config)
	local validateReturns = plan[P_VALID_RETURNS]
	if validateReturns == nil then
		return true
	end

	local values = table.pack(...)
	local ok, err = validateReturns(values)
	if not ok then
		warn(`[Framework] Return validation failed: {serviceName}.{entryName} {err}`)
		return false
	end
	return true
end

function RequestValidator.hasReturnValidation(config: any): boolean
	return getPlan(config)[P_VALID_RETURNS] ~= nil
end

return RequestValidator
