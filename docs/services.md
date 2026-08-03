---
sidebar_position: 3
---

# Services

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
local profiles = self:use("ProfileService")
```

Dependencies participate in topological lifecycle ordering. Circular
dependencies are rejected instead of producing partial startup.

## Setup hooks

| Hook | Purpose |
|---|---|
| `use` | Resolves a service or domain dependency. |
| `useSignal` | Creates an owned local/network signal. |
| `useMapState` | Creates keyed or per-player map state. |
| `useValueState` | Creates globally replicated scalar state. |
| `useChannelState` | Creates subscription-based state. |
| `useComputedState` | Creates derived replicated state. |
| `useGlobalValue` | Creates cross-server MessagingService state. |
| `useDataStore` | Creates an owned DataStore wrapper. |
| `useInbox` | Creates a cross-server message inbox. |

## Lifecycle

`onInit` runs after registrations exist but before startup. `onStart` runs after
initialization completes. `onStop` releases live work during explicit stop.
`beforeServerShutdown` runs from `BindToClose` for shutdown-specific work.

`AddCleanup` accepts a callback or supported destroyable resource and is valid
throughout setup and runtime.
