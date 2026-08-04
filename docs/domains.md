---
sidebar_position: 5
---

# Domains

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Architecture / Shared rules</p>
  <p className="lesson-summary">Run one deterministic rule on both sides, predict selected client state immediately, and let the server accept or roll it back.</p>
</div>

A domain packages logic that is useful on both the server and the client. The
server executes the authoritative call; the client can execute the same method
first as an optimistic prediction, then reconcile with the server result.

Domains are powerful because they reduce duplicated rules. They are also easy
to misuse: a domain is not a replacement for service authority, persistence,
or a controller's UI ownership.

## Decide whether the rule is a domain

| Question | If yes |
|---|---|
| Must the server own mutable data or persistence? | Use a service |
| Does the rule only coordinate input, camera, or UI? | Use a controller |
| Is it a pure calculation needed on both sides? | A domain is a good fit |
| Should a client state change appear immediately, then be confirmed? | A domain can provide prediction |
| Does the operation perform irreversible side effects? | Keep that part server-only |

Good domain candidates include loadout rules, movement constraints, combat
formulas, placement validation, and deterministic score calculations. Avoid
putting DataStore access, server-only Instances, purchases, moderation, or UI
mounts in shared domain bodies.

## How one domain call executes

When a controller calls a hydrated domain proxy, Flite performs two executions:

1. The client runs the local domain body immediately with `Players.LocalPlayer`
   and a mock `system` environment.
2. Flite records supported service-state writes made during that prediction.
3. The same arguments are sent to the server with request metadata.
4. The server applies rate limits, permissions, validation, and middleware.
5. The server runs the same body with the authoritative player and real
   services.
6. The client Promise resolves with the server result. If the request rejects,
   times out, is canceled, or prediction throws, recorded state writes roll
   back in reverse order.

The local return value is not the final result. Consumers should use the
Promise returned by the proxy and treat its resolved values as authoritative.

## Place the shared module where Flite can discover it

For client prediction, name and location are part of the contract:

```text
ReplicatedStorage
`- Shared
   `- Domains
      `- LoadoutDomain.luau
```

The server loads that folder during bootstrap. On the client, `useDomain`
hydrates server metadata and then looks for
`ReplicatedStorage.Shared.Domains/<DomainName>` to recover the local method
bodies. If the module is absent, the authoritative request can still run, but
there is no meaningful local prediction.

```lua title="ServerScriptService/ServerBootstrap.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(ReplicatedStorage.Shared.Domains)
Flite.loadModules(ServerScriptService.Services)
Flite.start()
```

Do not separately preload the shared domain folder from the client bootstrap.
Let `getDomain` hydrate the network proxy and require the matching local source.

## Build a predicted loadout rule

Server `MapState` uses lowercase `get(player)` and `set(player, value)`. A
hydrated client field is a Weave state for the local player's value and uses
uppercase `Get()` and `Set(value)`. Small adapters let one shared body operate
on both shapes.

```lua title="ReplicatedStorage/Shared/Domains/LoadoutDomain.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

local ALLOWED = {
    Scout = true,
    Builder = true,
    Medic = true,
}

local function readPlayerState(state, player)
    if type(state.Get) == "function" then
        return state:Get()
    end
    return state:get(player)
end

local function writePlayerState(state, player, value)
    if type(state.Set) == "function" then
        state:Set(value)
    else
        state:set(player, value)
    end
end

return Flite.createDomain("LoadoutDomain", function(self)
    self:expose("select", {
        args = { "string" },
        returns = { "boolean", "string" },
        rateLimit = { limit = 4, window = 1000 },
        allow = Flite.perm.custom(function(ctx)
            return ctx.player:GetAttribute("ProfileReady") == true,
                "profile is not ready"
        end),
    }, function(system, player, loadoutId)
        local selected = system.LoadoutService.selectedLoadout
        local previous = readPlayerState(selected, player)

        if not ALLOWED[loadoutId] then
            return false, previous
        end

        writePlayerState(selected, player, loadoutId)
        return true, loadoutId
    end)
end)
```

The matching controller resolves the service state before calling the domain.
That matters because prediction uses non-yielding service lookup; it will not
pause the UI thread to hydrate a missing proxy.

```lua title="StarterPlayerScripts/Controllers/LoadoutController.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createController("LoadoutController", function(self)
    local loadouts = self:useService("LoadoutService")
    local selected = self:useServiceState(loadouts, "selectedLoadout")
    local rules = self:useDomain("LoadoutDomain")

    function self:select(loadoutId)
        return rules:select(loadoutId)
            :andThen(function(accepted, authoritativeId)
                if not accepted then
                    warn("Loadout rejected", authoritativeId)
                end
                return accepted
            end)
            :catch(function(err)
                -- Flite has already restored recorded predicted state writes.
                warn("Loadout request failed", err)
            end)
    end

    self:onStart(function()
        print("Initial loadout", selected:Get())
    end)
end)
```

The local `selected` value can repaint UI immediately. If the server rejects
the permission check or transport fails, Flite restores its previous value.

## Understand the `system` environment

Every exposed domain body receives `(system, player, ...arguments)`. On the
server, other keys on `system` resolve real services first, then domains. On the
client, they resolve already hydrated service proxies or domain proxies.

```lua
self:expose("awardPreview", function(system, player, amount)
    local economy = system.EconomyService
    -- Server: real service. Client: cached service proxy.
end)
```

`useDependency(name)` is narrower: it declares and lazily resolves another
domain from setup code. Domains do not have `onInit` or `onStart`, so these
dependencies do not create a startup lifecycle order like service and
controller dependencies do. Avoid cyclic domain calls; there is no useful
initialization order that can make recursive business rules safe.

## Prediction rollback has a boundary

Flite snapshots a write only when the prediction reaches a service state with
both a readable method (`get` or `Get`) and a writable method (`set` or `Set`).
It can then restore the captured value when the authoritative request rejects.

Rollback does not undo arbitrary side effects:

| Predicted action | Automatically reversible? |
|---|---:|
| Write through a wrapped service state | Yes |
| Mutate a plain table | No |
| Move or destroy an Instance | No |
| Play a sound or animation | No |
| Emit a domain-local event | No |
| Call an unrelated asynchronous API | No |

Keep prediction limited to reactive presentation state. Perform permanent
world mutation, rewards, inventory writes, and purchases only after server
authority accepts the call. If a visual effect is speculative, give the
controller an explicit cancel or reconcile path.

Permission and schema checks run on the server after local prediction begins.
That is intentional: a rejection exercises rollback. Never assume client
prediction means a request has been authorized.

## Domain-local events stay local

Domains provide a process-local event bus:

```lua
local unsubscribe = rules:on("selectionChanged", function(payload)
    print(payload.loadoutId)
end)

rules:emit("selectionChanged", { loadoutId = "Medic" })
self:AddCleanup(unsubscribe)
```

Inside a domain body, use `system.emit(name, payload)` and
`system.on(name, callback)`. The server bus and each client bus are separate;
an emit is not a network broadcast. Use a service signal when an authoritative
server event must reach clients.

## Cleanup and failure diagnosis

Domain setup supports universal hooks and `AddCleanup`. `Flite.stop()` runs
domain cleanup callbacks in reverse registration order and clears them. A
domain has no start or stop callback of its own.

| Symptom | Likely cause | Correction |
|---|---|---|
| Method reaches the server but has no instant client effect | Shared module is missing or misnamed | Match `Shared/Domains/<DomainName>` exactly |
| Prediction errors while resolving a service | Service proxy was not hydrated | Resolve a field with `useServiceState` before the first domain call |
| Rejection leaves an Instance changed | The side effect is outside state snapshot support | Move it after confirmation or add explicit reconciliation |
| Client and server calculate different values | Body reads non-replicated time, randomness, or world state | Pass deterministic inputs or keep the rule server-only |
| Domain event never reaches another runtime | DomainBus is local | Use a service signal for network delivery |
| A domain dependency appears unresolved | It was accessed before registration or names do not match | Register server domain modules before startup and avoid cycles |

## Continue from here

Read [Networking and Contracts](./networking) because domain calls use the same
server request boundary as service methods. Read [Reactive State](./state) for
the exact server and client state shapes, then use
[Testing and Debugging](./testing-and-debugging) to force both confirmation and
rollback paths. The [generated root API](/flite-rbx/api/Flite/) lists domain
registration and proxy entry points.
