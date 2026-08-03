---
sidebar_position: 7
---

# Reactive State

Flite state types compose a common signal facade while retaining distinct
storage and replication behavior.

## State types

| Type | Storage and replication |
|---|---|
| `MapState` | Per-player or keyed values, with dense Player slots. |
| `ValueState` | One scalar replicated to all clients. |
| `ChannelState` | Values replicated only to subscribers. |
| `ComputedState` | Derived state recomputed from dependencies. |
| `GlobalValueState` | Cross-server scalar through MessagingService. |

## MapState

```lua
local coins = self:usePlayerState("Coins", 0)

coins:set(player, 25)
coins:update(player, function(value)
    return value + 5
end)

print(coins:get(player))
```

Player keys use dense slots and swap removal. Non-Player keys remain in a hash
map so generic state use does not inherit Player lifecycle assumptions.

## Shared value

```lua
local roundState = self:useSharedState("Round", "Waiting")

roundState:set("Active")
roundState:observe(function(value, oldValue)
    print(oldValue, "->", value)
end)
```

`observe` immediately receives current state, then subsequent changes.

## Computed state

```lua
local aliveCount = self:useComputedState("AliveCount", function()
    return countAlivePlayers()
end)
```

Computed state caches its last value and only emits when the equality policy
observes a change.

## Client state

Client proxies expose readable state and observation. Writable server methods
remain the authority for client-requested changes.
