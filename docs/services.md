---
sidebar_position: 3
---

# Services

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Architecture / Server owner</p>
  <p className="lesson-summary">Compose authoritative state, dependencies, networking, persistence, player hooks, and teardown inside one server-owned service.</p>
</div>

Services are server-owned singletons created during setup and started in
dependency order.

## Create a service

```lua
local InventoryService = Flite.createService("InventoryService", function(self)
    local inventories = self:useMapState("Inventory", {})

    self:expose("getInventory", function(service, player, ctx)
        return inventories:get(player)
    end)

    self:onInit(function()
        -- Resolve dependencies and prepare state.
    end)

    self:onStart(function()
        -- Accept live work after all initialization is complete.
    end)
end)

return InventoryService
```

## Dependencies

```lua
local profiles = self:useDependency("ProfileService")
```

Dependencies participate in topological lifecycle ordering. Circular
dependencies are rejected instead of producing partial startup.

## Setup hooks

| Hook | Purpose |
|---|---|
| `useDependency` | Declares and lazily resolves another service dependency. |
| `useSignal` | Creates an owned local/network signal. |
| `useUnreliableSignal` | Creates a high-frequency signal that may drop packets. |
| `useGlobalSignal` | Creates a process-wide local signal shared by services. |
| `useMapState` | Creates keyed or per-player map state. |
| `useValueState` | Creates globally replicated scalar state. |
| `useChannelState` | Creates subscription-based state. |
| `useComputedState` | Creates derived replicated state. |
| `useGlobalValue` | Creates cross-server MemoryStore/MessagingService state. |
| `usePersistent` | Wires selected MapState fields to a DataStoreWrapper store. |
| `useMiddleware` | Adds a service-wide request gate. |
| `expose` | Publishes a callable client method and its config. |

## Lifecycle

`onInit` runs after registrations exist but before startup. `onStart` runs after
initialization completes. `onStop` releases live work during explicit stop.
`beforeServerShutdown` runs from `BindToClose` for shutdown-specific work.

`AddCleanup` accepts a callback and is valid throughout setup and runtime. Wrap
connections or resources in the callback that releases them.

## In Crystal Run

The [complete game loop](./project-crystal-run) uses one `RoundService` to own
phase, timer, readiness, pickups, scores, signals, persistence, and shutdown.
Read it after this page to see each registration in one lifecycle.
