--[=[
	@module RuntimeSmoke
	@within Flite.tests

	Standalone Roblox Studio smoke coverage for Flite's root API, service
	lifecycle, composable policies, cancellation, and compiled buffer codecs.
]=]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Libraries = ReplicatedStorage:WaitForChild("Libraries")
local Flite = require(Libraries:WaitForChild("Flite"))

local checks = 0
local function check(condition: boolean, message: string)
	assert(condition, message)
	checks += 1
end

for _, name in {
	"contract", "error", "configure", "createService", "createController",
	"createDomain", "loadModules", "getService", "getDomain", "start", "stop",
} do
	check(type(Flite[name]) == "function", `Flite.{name} should be exported`)
end
check(type(Flite.CancelToken) == "table", "CancelToken should be exported")
check(type(Flite.Errors) == "table", "Errors should be exported")
check(type(Flite.perm) == "table", "permission policies should be exported")

local definition = { args = { "number" } }
local contract = Flite.contract(definition)
check(contract ~= definition and contract.args == definition.args, "contract should shallow-clone its definition")
check(contract.__frameworkContract == true, "contract should carry its marker")

local frameworkError = Flite.error("ValidationError", "bad input", { field = "amount" })
check(frameworkError.code == "ValidationError", "framework error should preserve its code")
check(frameworkError.message == "bad input", "framework error should preserve its message")
check(frameworkError.details.field == "amount", "framework error should preserve details")

local allowed = Flite.perm.evaluate(Flite.perm.all(
	Flite.perm.allowAll(),
	Flite.perm.negate(Flite.perm.deny())
), {})
check(allowed, "composed permission policies should evaluate")
local denied, reason = Flite.perm.evaluate(Flite.perm.deny("closed"), {})
check(not denied and reason == "closed", "deny policy should preserve its reason")

local token = Flite.CancelToken.new()
local cancellationReason = nil
local disconnect = token:onCancel(function(value)
	cancellationReason = value
end)
check(not token:isCancelled(), "new cancellation token should be active")
token:cancel("done")
check(token:isCancelled(), "cancel should update token state")
check(token:getReason() == "done" and cancellationReason == "done", "cancel should notify listeners")
disconnect()
token:cancel("ignored")
check(token:getReason() == "done", "cancellation should be idempotent")

local lifecycle = {}
local limiter
local scalar
local keyed
local computed
local runOnceA
local runOnceB
local onceCalls = 0
local cachedResolver
local cacheCalls = 0
local previousValue
local exposedCalls = 0
local service = Flite.createService("RuntimeSmokeService", function(self)
	self:onInit(function()
		lifecycle[#lifecycle + 1] = "init"
	end)
	self:onStart(function()
		lifecycle[#lifecycle + 1] = "start"
	end)
	self:onStop(function()
		lifecycle[#lifecycle + 1] = "stop"
	end)

	limiter = self:useRateLimit("action", 2, 1000)
	scalar = self:useValueState("scalar", 2)
	keyed = self:useMapState("keyed", 0)
	computed = self:useComputedState("doubled", { scalar }, function(valueState)
		return valueState:get() * 2
	end)
	runOnceA = self:useOnce("shared-key", function()
		onceCalls += 1
	end)
	runOnceB = self:useOnce("shared-key", function()
		onceCalls += 1
	end)
	cachedResolver = self:useCache(1000, function(...)
		cacheCalls += 1
		return table.pack(...)
	end)
	previousValue = self:usePrevious("initial")
	self:expose("addOne", { args = { "number" }, returns = { "number" } }, function(_, _, value)
		exposedCalls += 1
		return value + 1
	end)
end)

check(service.scalar == scalar and service.keyed == keyed, "service should publish registered state fields")
check(scalar:get() == 2 and computed:get() == 4, "service states should expose initial values")
scalar:set(3)
check(scalar:get() == 3 and computed:get() == 6, "computed state should refresh from its dependency")
keyed:set("player-key", 9)
check(keyed:get("player-key") == 9, "MapState should support custom keys")
keyed:clear("player-key")
check(keyed:get("player-key") == 0, "MapState clear should restore its default")

local fakePlayer = { UserId = 123 }
check(limiter(fakePlayer), "rate limiter should allow its first call")
check(limiter(fakePlayer), "rate limiter should allow calls within the limit")
check(not limiter(fakePlayer), "rate limiter should reject calls over the limit")

runOnceA()
runOnceB()
check(onceCalls == 1, "useOnce should deduplicate callbacks by key within a scope")
local identityKey = {}
local cachedA = cachedResolver(true, identityKey, nil)
local cachedB = cachedResolver(true, identityKey, nil)
check(cachedA == cachedB and cacheCalls == 1,
	"useCache should preserve argument identity and trailing nil values")
check(previousValue("next") == "initial" and previousValue("last") == "next",
	"usePrevious should return a reusable previous-value tracker")
check(type(service.addOne) == "function" and service:addOne(nil, 4) == 5 and exposedCalls == 1,
	"expose(name, config, fn) should install and publish its callback")

local signalValue = nil
local stateConnection = scalar:connect(function(value)
	signalValue = value
end)
scalar:set(7)
check(signalValue == 7, "replicated states should compose local signal methods")
stateConnection:disconnect()

local RequestValidator = require(Libraries.Flite.Shared.RequestValidator)
local rateConfig = { rateLimit = { limit = 2, window = 1000 } }
check(RequestValidator.validate(fakePlayer, "Smoke", service, "limited", rateConfig, nil, nil),
	"window rate limiter should allow its first request")
check(RequestValidator.validate(fakePlayer, "Smoke", service, "limited", rateConfig, nil, nil),
	"window rate limiter should allow requests within its count")
local withinLimit = RequestValidator.validate(fakePlayer, "Smoke", service, "limited", rateConfig, nil, nil)
check(not withinLimit, "window rate limiter should reject requests over its count")

local domainCleanups = 0
Flite.createDomain("RuntimeSmokeDomain", function(self)
	self:useCache(1000, function(value) return value end)
	self:expose("identity", function(_, _, value)
		return value
	end)
	self:AddCleanup(function()
		domainCleanups += 1
	end)
end)

Flite.start()
check(lifecycle[1] == "init" and lifecycle[2] == "start", "start should run service lifecycle in order")
Flite.stop()
check(lifecycle[3] == "stop", "stop should run service cleanup lifecycle")
check(domainCleanups == 1, "stop should run domain-owned hook cleanup")

local schemas = require(Libraries.Flite.Shared.t)
local CodecPlan = require(Libraries.Flite.Shared.CodecPlan)
local schemaList = { schemas.number, schemas.string, schemas.boolean }
local serialize = CodecPlan.getSerializer(schemaList)
local deserialize = CodecPlan.getDeserializer(schemaList)
check(serialize == CodecPlan.getSerializer(schemaList), "serializer plans should be cached by schema identity")
check(deserialize == CodecPlan.getDeserializer(schemaList), "deserializer plans should be cached by schema identity")
local payload, instances = serialize(42.5, "codec", true)
local values = deserialize(payload, instances)
check(values.n == 3, "compiled codec should preserve arity")
check(values[1] == 42.5 and values[2] == "codec" and values[3] == true,
	"compiled codec should round-trip values")

print(`[Flite RuntimeSmoke] PASS ({checks} checks)`)

return true
