---
sidebar_position: 4
---

# Controllers

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--play" aria-hidden="true"></span> Architecture / Client owner</p>
  <p className="lesson-summary">Compose service proxies, domains, Weave state, input, world hooks, UI mounts, and teardown inside one client-owned controller.</p>
</div>

Controllers are client-owned singletons. They consume service proxies, shared
domains, input, world queries, and Weave UI.

```lua
return Flite.createController("InventoryController", function(self)
    local inventoryService = self:useService("InventoryService")

    local inventory = self:useServiceState(
        inventoryService,
        "Inventory",
        function(items)
            renderInventory(items)
        end
    )

    self.inventory = inventory

    self:onStop(function()
        closeInventory()
    end)
end)
```

## Client service proxies

```lua
local inventory = Flite.getService("InventoryService")

inventory:getInventory()
    :andThen(renderInventory)
    :catch(warn)
```

Methods accept both `proxy.method(...)` and `proxy:method(...)`. User arguments
are normalized before transport, so colon syntax never leaks the proxy as an
extra request argument.

Replicated fields are Weave state objects. Read with `Get`, bind them directly
to Weave props, or use `self:useServiceState` to register an owned observer.

## Frame hooks

`onHeartbeat` and `onRenderStepped` share framework schedulers rather than
creating one RunService connection per registration. The framework removes
registered work during controller cleanup.

## Input and world hooks

Controller universal hooks cover keys, gamepad buttons, tags, local character,
waitable BindableEvents, delayed work, intervals, memoization, and previous
values. Keyed hooks cache by argument identity so unrelated tables never alias.

## In Crystal Run

The [complete game loop](./project-crystal-run) starts with a thin
`RoundController`; the Echo, Weave, and WeaveKit chapters then add controllers
whose dependencies make client startup order explicit.
