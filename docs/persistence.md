---
sidebar_position: 8
---

# Persistence

## Service persistence hook

```lua
local profiles = self:useDataStore("Profiles", {
    default = {
        Coins = 0,
        Inventory = {},
    },
})
```

Keep persistence ownership inside the service that owns the corresponding
business state. Register migrations in ascending order and make each migration
safe to run against the previous schema shape.

## DataStore wrapper

The wrapper centralizes protected calls, retries, default reconciliation,
migrations, and shutdown ownership. Failures return structured results or warn
at the framework boundary instead of silently mutating cached data.

## Cross-server inbox

`useInbox` stores durable envelopes and dispatches registered handlers when a
server receives work for a key. It is appropriate for gifts, offline actions,
and delayed cross-server commands where MessagingService alone is insufficient.

```lua
local inbox = self:useInbox("PlayerInbox")

inbox:on("Gift", function(envelope)
    grantGift(envelope.Target, envelope.Payload)
end)
```

## Global values

Use `GlobalValueState` for lightweight cross-server state changes. Do not use
it as a replacement for authoritative persistent records; MessagingService
delivery and DataStore durability solve different problems.

:::caution
Roblox DataStore budgets and shutdown deadlines remain external constraints.
Design retries and idempotency around the complete experience workload.
:::
