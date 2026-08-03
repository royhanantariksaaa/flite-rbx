---
sidebar_position: 4
---

# Controllers

Controllers are client-owned singletons. They consume service proxies, shared
domains, input, world queries, and Weave UI.

```lua
return Flite.createController("InventoryController", function(self)
    local inventoryService = self:use("InventoryService")

    self:onStart(function()
        inventoryService.Inventory:observe(function(items)
            renderInventory(items)
        end)
    end)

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

## Frame hooks

`onHeartbeat` and `onRenderStepped` share framework schedulers rather than
creating one RunService connection per registration. Remove work through the
returned handle or controller cleanup.

## Input and world hooks

Controller universal hooks cover keys, gamepad buttons, tags, local character,
waitable BindableEvents, delayed work, intervals, memoization, and previous
values. Keyed hooks cache by argument identity so unrelated tables never alias.
