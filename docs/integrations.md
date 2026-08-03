---
sidebar_position: 11
---

# Integrations

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Production / Library stack</p>
  <p className="lesson-summary">Keep Flite responsible for authority and lifecycle while Echo, Weave, and WeaveKit handle local fan-out, reactive rendering, and component composition.</p>
</div>

## Echo

Flite uses Echo for local framework signals and state observers. Network signal
methods are composed by Flite around that local signal core.

## Weave

Mount UI from a controller and tie remote state observation to the UI scope:

```lua
return Flite.createController("HudController", function(self)
    local stats = self:useService("StatsService")

    self:onStart(function()
        local cleanup = Weave.mount(playerGui, function(scope)
            return scope:TextLabel {
                Text = scope:Computed(function()
                    return `Score: {stats.Score:Get()}`
                end),
            }
        end)

        self:AddCleanup(cleanup)
    end)
end)
```

Service-proxy fields are already Weave state. An adapter copy is only needed
when the UI intentionally transforms or buffers the replicated value.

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

## In Crystal Run

Start with Flite's [authoritative loop](./project-crystal-run), then follow the
cross-library project map through Echo events, the Weave HUD, and WeaveKit
surfaces. Each layer consumes a public contract instead of reaching into an
upstream implementation.
