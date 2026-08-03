---
sidebar_position: 12
title: Testing and Debugging
description: Verify Flite service contracts, lifecycle, transport, structured failures, request traces, and multiplayer authority in Studio.
---

# Testing and Debugging

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--check" aria-hidden="true"></span> Production / Verification</p>
  <p className="lesson-summary">Prove Flite from both sides of the boundary: test service logic directly, run the runtime contract suite, trace middleware and request timing, then attack validation, permissions, rate limits, cancellation, and multiplayer contention.</p>
</div>

<div className="lesson-goals">
  <strong>You will verify</strong>
  <ul>
    <li>Root APIs, service lifecycle, policies, hooks, state, cancellation, and codecs.</li>
    <li>Direct gameplay rules separately from remote transport and validation.</li>
    <li>Structured Promise rejections, request identity, server authority, and cleanup.</li>
  </ul>
</div>

## Use a two-sided verification ladder

Flite runs independently on server and client. A green server-only test cannot
prove client hydration, and one successful Promise cannot prove rejection or
multiplayer authority.

| Layer | Test environment | Proves |
|---|---|---|
| Package probe | Server | Dependencies and root exports load. |
| Runtime smoke | Isolated server | Framework contracts and lifecycle internals. |
| Direct service test | Isolated server | Gameplay state and method logic. |
| Transport test | One server, one client | Publication, hydration, serialization, and Promise outcome. |
| Authority test | One server, two or more clients | Player identity, contention, fan-out, and isolation. |
| External-service test | Published test place | DataStore/API behavior and retry policy. |

Keep direct and transport tests separate. Calling an exposed method directly
does not run its argument schema, return schema, permission policy, rate limit,
middleware, codec, RemoteFunction, or client Promise.

## Run the 48-check Studio smoke suite

Sync the complete dependency tree from [Getting Started](./getting-started).
Run `tests/RuntimeSmoke.luau` through Studio's server-side RunScript facility,
or use its contents as a temporary server Script in a disposable place:

```text
ReplicatedStorage
`- Libraries
   |- Echo
   |- Flite
   |- Promise
   |- Symbol
   |- Trove
   |- Tween
   `- Weave
ServerScriptService
`- RuntimeSmoke         Script using tests/RuntimeSmoke.luau
```

Do not `require` the smoke file as a ModuleScript; it has no return value. Run
it before your normal game bootstrap because it registers fixed service and
domain names and calls `Flite.start()` and `Flite.stop()` itself. Start a fresh
test session before rerunning it because stopping Flite cleans runtime work but
does not erase registrations from the already-required module.

Expected Output:

```text
[Flite RuntimeSmoke] PASS (48 checks)
```

### What the suite proves

| Area | Contracts exercised |
|---|---|
| Root surface | Factories, lookup, configuration, loading, start, stop, errors, cancellation, and permission exports. |
| Contract shape | Definitions clone, retain schemas, and carry the framework marker. |
| Structured errors | Code, message, and details remain available. |
| Policies and cancellation | Composed allow/deny behavior and idempotent cancel notification. |
| Service lifecycle | Init, start, stop, rate limiting, state, computed state, caching, previous values, and exposed callbacks. |
| State facade | Local signal methods compose with replicated state. |
| Request validation | Sliding-window limits reject calls beyond the configured count. |
| Domain ownership | Stop invokes domain-owned cleanup. |
| Codec plans | Serializer and deserializer plans cache by schema identity and preserve value arity. |

The suite does not cross a real client-server transport, create multiple
players, access DataStoreService, or prove your game-specific authorization.

## Test service logic directly

Use a disposable server session and a unique service name. This harness tests
gameplay state without introducing remote transport:

```lua title="ServerScriptService/WalletService.spec.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Flite = require(ReplicatedStorage.Libraries.Flite)

local coins
local stopped = false

local service = Flite.createService("WalletContractSpec", function(self)
    coins = self:useMapState("coins", 0)

    self:expose("award", {
        args = { "number" },
        returns = { "number" },
    }, function(_, player, amount)
        local nextValue = coins:get(player) + amount
        coins:set(player, nextValue)
        return nextValue
    end)

    self:onStop(function()
        stopped = true
    end)
end)

local actor = { UserId = 9001 }
assert(service:award(actor, 5) == 5, "first award is wrong")
assert(service:award(actor, 7) == 12, "state did not persist between calls")
assert(coins:get(actor) == 12, "MapState disagrees with the method result")

Flite.start()
Flite.stop()
assert(stopped, "service onStop did not run")

print("[WalletService spec] PASS")
```

The table actor intentionally exercises MapState's non-Player key path. A
transport test must use real Player Instances and must separately prove the
configured `args` and `returns` contracts.

## Trace one remote request

Add the `trace` middleware preset before a temporary middleware observer. The
preset writes `traceId` onto the middleware context, so the next entry can log
the same identity with the validated argument list:

```lua title="ServerScriptService/Services/InventoryService.luau"
self:expose("equip", {
    args = { "string" },
    middleware = {
        "trace",
        function(ctx)
            print(
                `[Flite trace] {ctx.traceId} `
                .. `{ctx.serviceName}.{ctx.entryName} `
                .. `player={ctx.player.UserId}`
            )
        end,
    },
}, function(_, player, itemId, request)
    print(
        `[Flite request] equip {itemId} `
        .. `elapsed={math.round(request:elapsedMs())}ms`
    )

    local active, err = request:assertActive()
    if not active then
        return nil, err
    end

    return equipAuthoritatively(player, itemId)
end)
```

The trace ID belongs to middleware context. The callback's trailing
`RequestContext` is a different object and provides `elapsedMs`, `remainingMs`,
`isTimedOut`, `isCanceled`, `assertActive`, `error`, and `pushProgress`.

Keep payloads out of production logs when they contain private or high-volume
data. A useful request line needs the trace ID, service and method, server-known
player ID, outcome code, and elapsed time.

## Preserve structured client failures

Client methods return Promises. Report framework errors by shape and retain a
fallback for raw errors:

```lua title="StarterPlayerScripts/RequestErrors.luau"
local function reportRequestError(label: string, err: any)
    if type(err) == "table" and type(err.code) == "string" then
        warn(
            `[Flite reject] {label} code={err.code} message={err.message}`,
            err.details
        )
        return
    end

    warn(`[Flite reject] {label}`, err)
end

inventoryService:equip("Sword")
    :andThen(function(result)
        print("[Flite resolve] equip", result)
    end)
    :catch(function(err)
        reportRequestError("InventoryService.equip", err)
    end)
```

Exercise each rejection intentionally:

| Code | How to provoke it safely | Boundary under test |
|---|---|---|
| `ValidationError` | Send the wrong type in a test client. | Argument or return schema. |
| `PermissionDenied` | Use a player missing the required role/state. | Permission policy. |
| `RateLimited` | Exceed the configured test window. | Server request limiter. |
| `RejectedByMiddleware` | Make test middleware return false. | Middleware chain. |
| `Timeout` | Use a short test timeout around controlled delayed work. | Request deadline. |
| `Canceled` | Cancel a token before controlled work commits. | Client cancellation and server activity check. |
| `ServiceNotFound` or `MethodNotFound` | Request a test-only unknown target. | Client metadata and server routing. |
| `ServerError` | Throw deliberately inside a disposable test method. | Exception normalization and Output diagnostics. |

Do not leave destructive failure triggers exposed in a production service.

## Run the transport matrix

Use Studio server tests and inspect server and client Output separately:

| Scenario | Action | Required invariant |
|---|---|---|
| One server, one client | Make one valid request. | Service publishes, proxy hydrates, Promise resolves once. |
| Invalid payload | Bypass the normal UI with a test call. | Callback does not run; Promise rejects `ValidationError`. |
| Unauthorized player | Request a protected method. | Callback does not run; rejection is `PermissionDenied`. |
| Rate-limit burst | Send beyond the configured count. | Accepted calls run; excess calls reject without mutation. |
| One server, two clients | Award or claim the same resource. | Server commits one authoritative outcome and isolates per-player state. |
| Disconnect mid-request | Leave during controlled delayed work. | Cleanup runs and no later commit targets the absent player. |
| Stop runtime | Call `Flite.stop()` in the test owner. | Service, controller, domain, hook, and network cleanup paths run once. |

Treat `ReplicatedStorage.FrameworkComm` as a transport health signal. Its
absence means server startup failed or never ran. Inspect it when diagnosing,
but do not rename, replace, or manually fire its remotes.

## Diagnose by symptom

| Symptom | Inspect first | Likely correction |
|---|---|---|
| Client waits for `FrameworkComm` | Server Output and bootstrap count. | Fix server registration/startup before editing the controller. |
| Unknown service or method | Loaded module count and published metadata. | Register every module before one owned `start` call. |
| Promise never handles failure | The call site's `catch` path. | Handle every user-visible request rejection. |
| Direct test passes, remote call fails | Contract, policy, middleware, codec, or transport. | Move outward through the ladder instead of rewriting service logic. |
| Two players overwrite each other | State key and server authority. | Key per-player state by the server-supplied Player. |
| Lifecycle runs twice | Duplicate bootstrap or duplicate module registration. | Keep one registration path and one start owner per runtime side. |
| Server reports invalid return payload | Callback result versus `returns`. | Make success arity and types match the declared contract. |
| Work commits after cancel/timeout | Missing late `assertActive`. | Check the request before irreversible work and after long yields. |

External persistence and API tests require a published test place and should
use isolated keys. Follow the [persistence chapter](./persistence) for session
ownership and the [performance chapter](./performance) for end-to-end request
measurement.

<div className="chapter-next">
  <p><strong>Attack a complete networked game loop.</strong><br />Verify Crystal Run readiness, pickups, timer state, contention, rejection paths, disconnect cleanup, and persistence with multiple clients.</p>
  <a href="/flite-rbx/docs/project-crystal-run/">Test the Crystal Run service layer</a>
</div>
