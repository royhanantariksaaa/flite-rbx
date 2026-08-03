---
sidebar_position: 5
---

# Domains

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

Domains can depend on other domains. Services and controllers can consume them
through `use`. Dependency cycles are rejected by the same lifecycle graph used
for top-level framework objects.

## Cleanup

Domain builders expose public cleanup registration. Their proxy `destroy`
surface releases registered resources and is invoked by framework stop.

Use a domain for deterministic shared rules. Use a service when the server must
own state, persistence, permissions, or network endpoints.
