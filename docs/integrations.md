---
sidebar_position: 11
---

# Integrations

## Echo

Flite uses Echo for local framework signals and state observers. Network signal
methods are composed by Flite around that local signal core.

## Weave

Mount UI from a controller and tie remote state observation to the UI scope:

```lua
return Flite.createController("HudController", function(self)
    self:onStart(function()
        local stats = Flite.getService("StatsService")

        local cleanup = Weave.mount(playerGui, function(scope)
            local score = scope:Value(stats.Score:get())
            local connection = stats.Score:observe(function(value)
                score:Set(value)
            end)

            scope:OnDestroy(function()
                connection:disconnect()
            end)

            return scope:TextLabel {
                Text = scope:Computed(function()
                    return `Score: {score:Get()}`
                end),
            }
        end)

        self:AddCleanup(cleanup)
    end)
end)
```

## WeaveKit

Pass Flite-readable state objects to WeaveKit controls that support a readable
controlled source. Keep writes authoritative by routing callbacks through an
exposed service method.

```text
Echo        local signal dispatch
Weave       reactive UI ownership
WeaveKit    composed UI components
Flite       services, networking, state, and lifecycle
```
