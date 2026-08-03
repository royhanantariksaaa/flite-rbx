---
sidebar_position: 5
---

# Domains

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Architecture / Shared rules</p>
  <p className="lesson-summary">Package deterministic business rules for both runtime sides without turning them into network authority or UI ownership.</p>
</div>

Domains package shared business logic that can run on both server and client.
They use the same dependency and cleanup composition as services and
controllers without becoming network services themselves.

```lua
local MathDomain = Flite.createDomain("MathDomain", function(self)
    function self.clampScore(score)
        return math.clamp(score, 0, 999999)
    end

    self:AddCleanup(function()
        -- Release domain-owned resources.
    end)
end)

return MathDomain
```

## Server authority

On the server, `createDomain` returns the authoritative domain proxy. On the
client, the local definition is available during registration and hydrates
against server metadata after startup.

## Dependencies

Domains depend on other domains through `useDependency`. Controllers consume
them through `useDomain`; services use their own dependency resolver. Cycles
are rejected by the same lifecycle graph used for top-level framework objects.

## Cleanup

Domain builders expose public cleanup registration. Their proxy `destroy`
surface releases registered resources and is invoked by framework stop.

Use a domain for deterministic shared rules. Use a service when the server must
own state, persistence, permissions, or network endpoints.

## Extend Crystal Run

The [complete game loop](./project-crystal-run) deliberately keeps its first
rules in one service. Extract scoring or map-selection math into a domain when
both server validation and client prediction need the same deterministic rule.
