---
sidebar_position: 3
---

# Services

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Architecture / Server owner</p>
  <p className="lesson-summary">Build one authoritative feature boundary that owns its state, dependencies, client commands, player lifecycle, and teardown.</p>
</div>

A service is a server-only singleton. Its setup callback declares everything
the feature owns; Flite then places that service in the dependency graph,
publishes its network metadata, and runs its lifecycle in a predictable order.

After this chapter, you should be able to decide when a feature deserves a
service, read a service from registration through shutdown, and keep transport
policy separate from gameplay rules.

## The service boundary

Use a service when the server must make the final decision or retain the source
of truth.

| Put this in a service | Put it somewhere else |
|---|---|
| Currency, inventory, rounds, matchmaking, permissions | UI layout and input handling: controller |
| Replicated state and client-callable commands | Deterministic rules shared by both sides: domain |
| DataStore or cross-server coordination | Reusable local event fan-out: Echo |
| Player, character, heartbeat, and shutdown work | Reactive presentation: Weave or WeaveKit |

The setup callback runs when the ModuleScript is required, before
`Flite.start()`. Call registration APIs such as `useMapState`, `useSignal`,
`expose`, and lifecycle hooks there. Capture the returned resources in closures
for runtime work.

## Build a production-shaped service

This quest service has one declared dependency, private server rules,
replicated state, a reliable event, a guarded command, and explicit teardown.

```lua title="ServerScriptService/Services/QuestService.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createService("QuestService", function(self)
    local profiles = self:useDependency("ProfileService")

    local activeQuest = self:useMapState("activeQuest", "")
    local progress = self:useMapState("progress", 0)
    local questCompleted = self:useSignal(
        "questCompleted",
        { "string", "number" }
    )

    local acceptingRequests = false

    local function canAccept(player, questId)
        return acceptingRequests
            and profiles:isReady(player)
            and activeQuest:get(player) == ""
            and string.len(questId) <= 40
    end

    self:expose("acceptQuest", {
        args = { "string" },
        returns = { "boolean" },
        allow = Flite.perm.custom(function(ctx)
            return profiles:isReady(ctx.player), "profile is not ready"
        end),
        rateLimit = { limit = 3, window = 1000 },
        middleware = { "trace" },
    }, function(_service, player, questId, _request)
        if not canAccept(player, questId) then
            return false
        end

        activeQuest:set(player, questId)
        progress:set(player, 0)
        return true
    end)

    function self:addProgress(player, amount)
        local questId = activeQuest:get(player)
        if questId == "" then
            return
        end

        local nextProgress = math.min(progress:get(player) + amount, 100)
        progress:set(player, nextProgress)

        if nextProgress == 100 then
            profiles:addQuestCompletion(player, questId)
            questCompleted:fireClient(player, questId, nextProgress)
            activeQuest:clear(player)
            progress:clear(player)
        end
    end

    self:onInit(function()
        profiles:assertCompatibleVersion(1)
    end)

    self:onStart(function()
        acceptingRequests = true
    end)

    self:onPlayerRemoving(function(player)
        activeQuest:clear(player)
        progress:clear(player)
    end)

    self:onStop(function()
        acceptingRequests = false
    end)
end)
```

The public client command is narrow: the client asks to accept a quest, while
the server checks readiness and writes the state. Server systems can call
`QuestService:addProgress` without crossing a remote. Clients observe
`activeQuest` and `progress` instead of repeatedly requesting snapshots.

## Dependencies determine startup order

```lua
local profiles = self:useDependency("ProfileService")
```

`useDependency` records the name in the service graph and returns a lazy proxy.
The proxy resolves on first member access and binds method calls to the real
service or server domain. At `Flite.start()`, dependencies initialize before
their consumers. Missing names and cycles fail startup instead of leaving a
partially initialized runtime.

Declare a dependency for an architectural requirement, not merely because two
modules happen to call each other. If both services need each other, extract
the shared rule into a domain or move ownership to one side of the boundary.

## Compose capabilities during setup

| Concern | Registration APIs | Result |
|---|---|---|
| State | `useMapState`, `useValueState`, `useChannelState`, `useComputedState`, `useGlobalValue` | Owned state fields published on the service |
| Events | `useSignal`, `useUnreliableSignal`, `useGlobalSignal` | Reliable, lossy, or process-local dispatch |
| Networking | `expose`, `useMiddleware`, `useRateLimit` | Client request boundary and policy |
| Data | `usePersistent`, `onPlayerReady`, `onPlayerSessionEnd` | MapState fields connected to a store session |
| Lifecycle | `onInit`, `onStart`, player and character hooks, heartbeat hooks, `onStop` | Runtime callbacks owned by this service |
| Utilities | `useTransaction`, universal hooks, `AddCleanup` | Guarded updates and owned resources |

State and signals share the service namespace. Duplicate or reserved field
names fail during registration. An exposed method must exist by startup; use
`expose(name, config, callback)`, assign `self[name]` before calling `expose`,
or expose a list of already implemented method names.

## Read the lifecycle in order

1. Module loading calls `createService` and runs setup.
2. Flite validates exposed members and sorts service dependencies.
3. `onInit` runs in dependency order.
4. `onStart` runs after initialization is complete.
5. Heartbeat, player, and character listeners attach. Existing players and
   existing characters are visited as well.
6. `beforeServerShutdown` runs from Roblox `BindToClose`.
7. `Flite.stop()` disconnects framework listeners, calls `onStop`, runs
   `AddCleanup` callbacks, destroys service-owned state, and removes metadata.

Use `onInit` for preparation that must finish before dependents initialize.
Use `onStart` to begin live work. Use `beforeServerShutdown` for the narrow
shutdown path, especially a final persistence flush; do not treat it as the
only cleanup path because explicit `Flite.stop()` is separate.

```lua
local connection

self:onStart(function()
    connection = workspace.DescendantAdded:Connect(indexPart)
end)

self:AddCleanup(function()
    if connection then
        connection:Disconnect()
    end
end)
```

`AddCleanup` is the catch-all ownership boundary for resources Flite did not
create itself. Service cleanup callbacks run even when `onStop` reports an
error, and state destruction follows them.

## Keep commands, state, and events distinct

| Need | Use | Why |
|---|---|---|
| Client asks the server to perform work | Exposed method | Promise result, validation, policy, cancellation |
| Client needs the latest durable runtime value | Replicated state | Initial hydration plus incremental updates |
| Server announces that something happened | Signal | Event semantics without storing a current value |
| Server modules communicate privately | Plain method or local signal | No network cost or client surface |

Avoid exposing a generic `setState(field, value)` endpoint. It gives the client
authority over server storage and makes validation too broad. Expose commands
such as `acceptQuest`, `purchaseItem`, or `setReady`, then let those commands
apply the invariant and update state.

## Common service failures

| Symptom | Likely cause | Correction |
|---|---|---|
| Startup reports a cycle | Two services declare each other | Assign one owner or extract a shared domain |
| Client cannot find a service | No state, signal, or exposed method published metadata, or server startup is late | Confirm the service has a client surface and start the server first |
| Exposed method is "not implemented" | A name was exposed without assigning a callback | Define the method before `Flite.start()` |
| Replicated table appears unchanged | The table was mutated in place without calling `set` | Create the next value and write it through the state API |
| Work continues after stop | A custom task or connection was not owned | Register its cancellation with `AddCleanup` |
| `onStart` sees an unready dependency | Required work was deferred or placed in the dependency's `onStart` | Put required preparation in `onInit` |

## Continue from here

Read [Networking and Contracts](./networking) for the full request pipeline,
[Reactive State](./state) for replication choices, and
[Persistence](./persistence) before storing player data. Then inspect the
[generated Service reference](/flite-rbx/api/Service/) for exact signatures.
The [Crystal Run project](./project-crystal-run) combines these pieces into a
complete round service.
