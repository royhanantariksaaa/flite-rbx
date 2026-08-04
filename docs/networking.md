---
sidebar_position: 6
---

# Networking and Contracts

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Networking / Request boundary</p>
  <p className="lesson-summary">Treat every client call as hostile input, then carry it through one observable pipeline from proxy to validated server result.</p>
</div>

Flite publishes service and domain methods through one shared transport. The
client sees Promise-returning proxy methods; the server sees a guarded callback
with the requesting `Player` and a `RequestContext`.

This chapter follows a request end to end. It also separates transport checks
from business rules, because a valid packet is not necessarily a valid game
action.

## Follow the request pipeline

For an exposed method call, Flite performs these stages in order:

1. The client proxy normalizes dot or colon syntax and removes a final
   `CancelToken` from the user arguments.
2. It adds a request id and a 15-second deadline. Pure Flite `t` schema lists
   may be encoded into a cached buffer plan.
3. The server resolves the service or domain and exposed method.
4. `RequestContext:assertActive()` rejects a request that already timed out or
   was canceled.
5. The configured rate limit runs.
6. The permission policy in `allow` runs.
7. Argument validators run in order.
8. Service middleware runs, followed by method middleware.
9. The callback executes.
10. Recognized structured errors bypass success validation; otherwise return
    validators run.
11. Flite checks cancellation and timeout again, encodes eligible returns, and
    resolves or rejects the client Promise.

This order has practical consequences. Rate-limited calls are rejected before
permission or schema work, and they consume the endpoint's quota even when a
later policy would deny them. Permission code should inspect trusted request
identity, not unvalidated user arguments. Method middleware may inspect
`ctx.args` because validation has already completed.

## Expose a complete command

The following endpoint accepts a purchase request, applies global and local
policy, reports progress, checks cancellation, and returns a stable success
shape. A business denial such as insufficient funds is a valid result; a
canceled request is a structured rejection.

```lua title="Inside EconomyService setup"
local purchaseContract = Flite.contract {
    args = { "string", "number" },
    returns = { "boolean", "number" },
}

self:useMiddleware(function(ctx, next)
    if ctx.player.Parent == nil then
        return false
    end
    return next()
end)

self:expose("buy", {
    contract = purchaseContract,
    allow = Flite.perm.custom(function(ctx)
        return ctx.player:GetAttribute("ProfileReady") == true,
            "profile is not ready"
    end),
    rateLimit = { limit = 5, window = 1000 },
    onSpam = function(player)
        warn(`Purchase spam from {player.Name}`)
    end,
    middleware = {
        "trace",
        function(ctx, next)
            if ctx.args[2] > 10 then
                return false
            end
            return next()
        end,
    },
}, function(_service, player, itemId, amount, request)
    local unitPrice = catalog:getPrice(itemId)
    local currentBalance = coins:get(player)

    if not unitPrice then
        return false, currentBalance
    end

    request:pushProgress { stage = "priced", unitPrice = unitPrice }

    local active, activeError = request:assertActive()
    if not active then
        return nil, activeError
    end

    local total = unitPrice * amount
    if currentBalance < total then
        return false, currentBalance
    end

    local nextBalance = currentBalance - total
    coins:set(player, nextBalance)
    inventory:grant(player, itemId, amount)
    return true, nextBalance
end)
```

Keep the invariant in the callback or a server dependency. The schema proves
that `itemId` is a string and `amount` is a number; it does not prove the item
exists, the quantity is sensible for this game, or the player can afford it.

## Choose an exposure form

```lua
-- Callback installed and exposed together.
self:expose("ping", function(_service, player, request)
    return player.UserId
end)

-- Existing service method exposed with policy.
function self:getVersion(_player, _request)
    return 3
end
self:expose("getVersion", { returns = { "number" } })

-- Several already implemented methods share one config.
self:expose({ "equip", "unequip" }, {
    args = { "string" },
    rateLimit = 0.2,
})
```

The list form does not install one callback for every name. Each named member
must already exist by `Flite.start()`.

## Configure the contract

| Field | Server behavior |
|---|---|
| `args` | Validates each configured argument position |
| `returns` | Validates each configured successful return position |
| `contract` | Reuses a marked table containing `args` and/or `returns` |
| `allow` | Evaluates a policy, predicate, or boolean |
| `rateLimit` | Applies a minimum interval or sliding window per player and endpoint |
| `onSpam` | Runs when the endpoint rate limit rejects |
| `middleware` | Adds one function, preset string, or ordered list after service middleware |

`Flite.contract` shallow-clones the definition and marks it as a contract. It
does not freeze nested schema arrays.

### Argument and return validators

Each validator may be:

| Validator | Example | Meaning |
|---|---|---|
| Roblox `typeof` name | `"Vector3"` | Value must have that exact `typeof` |
| Optional type name | `"string?"` | `nil` or the named `typeof` |
| Predicate | `function(value) return value > 0, "must be positive" end` | Custom boolean and optional reason |
| Flite `t` schema | A schema with `validate`, `pack`, and `unpack` | Validation and eligible buffer encoding |

Validation checks configured positions. It does not reject additional
arguments or returns by arity alone. If exact arity matters, enforce
`ctx.args.n` in middleware and keep the public method narrow.

Pure `t` schema lists use cached serializer and deserializer plans. Mixed
primitive, predicate, and schema lists use normal Roblox remote values. Choose
schemas for correctness first; treat buffer encoding as a transport
optimization, not a reason to compress every tiny request.

### Rate limits

```lua
rateLimit = 0.25
```

A number is a minimum interval in seconds between accepted calls.

```lua
rateLimit = { limit = 5, window = 1000 }
```

The table form allows five calls inside a 1000-millisecond sliding window.
`windowMs` is an equivalent explicit key. Buckets are isolated by player and
`serviceName_methodName`, then removed when the player leaves.

### Permission policies

Flite includes `allowAll`, `deny`, `team`, `groupRank`, `userIds`, `custom`,
`all`, `any`, and `negate`. A custom policy receives request identity and
configuration:

```lua
allow = Flite.perm.all(
    Flite.perm.team("Builders"),
    Flite.perm.custom(function(ctx)
        return ctx.player:GetAttribute("CanPlace") == true,
            "placement is locked"
    end)
)
```

Policies run on the server. Client UI may hide an unavailable action for
clarity, but that is not an authorization boundary.

## Do not confuse the two contexts

Middleware and method callbacks receive different objects.

| Middleware context | RequestContext |
|---|---|
| `player`, `service`, `serviceName`, `entryName` | `player`, `scope`, `method` |
| Validated `args` | No argument array |
| `config`, transport `metadata` | `metadata`, `timeoutMs` |
| Presets may add local fields such as `traceId` | Timing, cancellation, errors, and progress methods |

`"trace"` adds `traceId` to the middleware context only. It is not copied into
the trailing `RequestContext`; persist tracing explicitly if the callback needs
it.

Custom context middleware receives `(ctx, next)`. Returning `false` rejects.
Returning `nil` without calling `next` currently allows the request. If a
context-style middleware throws, Flite attempts the legacy
`(player, methodName, ...args)` signature for compatibility; new middleware
should use the context form and return deliberately.

## Cancellation and progress are cooperative

```lua title="Client controller"
local token = Flite.CancelToken.new()

local request = economy:buy("HealthPotion", 2, token)
    :onProgress(function(payload)
        print("Purchase stage", payload.stage)
    end)
    :andThen(function(ok, balance)
        print("Accepted", ok, "Balance", balance)
    end)
    :catch(function(err)
        if type(err) == "table" then
            warn(err.code, err.message)
        else
            warn(err)
        end
    end)

token:cancel("shop closed")
```

The token must be the final call argument. Canceling notifies the server, but it
cannot preempt arbitrary Lua already running. Long callbacks should call
`request:assertActive()` at safe checkpoints. Flite checks again after the
callback, so a request canceled during work will not resolve as a successful
response.

`pushProgress(payload)` uses the request id and does nothing after cancellation
or timeout. Progress is transient; store durable progress in replicated state.

## Handle structured failures

Canonical codes are available under `Flite.Errors`:

```text
ValidationError       PermissionDenied       RateLimited
RejectedByMiddleware  Timeout                Canceled
ServiceNotFound       MethodNotFound         DomainNotFound
ServerError
```

An endpoint may reject deliberately:

```lua
local active, err = request:assertActive()
if not active then
    return nil, err
end

return nil, request:error(
    Flite.Errors.PermissionDenied,
    "round is already active",
    { phase = phase:get() }
)
```

Recognized Flite errors bypass success-return validation and reject the client
Promise. Unexpected callback errors are caught and normalized to `ServerError`.
Use stable codes for control flow and human-readable messages for logs or UI.

## Signals are a different network shape

An exposed method is request/response. A signal is fire/listen.

```lua title="Server service setup"
local notify = self:useSignal("notify", { "string" })
self:expose("notify", { args = { "string" } })

notify:connect(function(player, message)
    print(player.Name, message)
end)
```

Creating a signal allows server-to-client delivery. Explicitly exposing its
name is required before a client may call `signal:fireServer(...)`. The same
validation, rate-limit, and middleware boundary applies to client-originated
signal payloads. Use `useUnreliableSignal` only when a newer update supersedes a
lost packet; never use it for purchases, rewards, or required transitions.

## Ship the boundary deliberately

Before exposing a method, verify:

- The client requests an action; it does not assign authoritative state.
- Every user argument has a validator and gameplay bounds are checked.
- Expensive work has a rate limit and permission policy.
- Business denials have a stable result or structured error contract.
- Long work checks cancellation and reports only useful progress.
- Return values match the published success schema on every branch.
- Multi-client tests cover spam, malformed input, disconnects, and contention.

Continue with [Reactive State](./state) to choose the response channel,
[Testing and Debugging](./testing-and-debugging) to attack this pipeline, and
the [generated Flite reference](/flite-rbx/api/Flite/) for exact root types.
