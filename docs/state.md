---
sidebar_position: 7
---

# Reactive State

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Data / Replication</p>
  <p className="lesson-summary">Choose state by ownership and audience, then keep lowercase server APIs distinct from the Weave state hydrated on clients.</p>
</div>

Flite state types compose a common signal facade while retaining distinct
storage and replication behavior.

## State types

| Type | Storage and replication |
|---|---|
| `MapState` | Per-player or keyed values, with dense Player slots. |
| `ValueState` | One scalar replicated to all clients. |
| `ChannelState` | Values replicated only to subscribers. |
| `ComputedState` | Derived state recomputed from dependencies. |
| `GlobalValueState` | Cross-server scalar through MemoryStore and MessagingService. |

## MapState

```lua
local coins = self:useMapState("Coins", 0)

coins:set(player, 25)
coins:set(player, coins:get(player) + 5)

print(coins:get(player))
```

Player keys use dense slots and swap removal. Non-Player keys remain in a hash
map so generic state use does not inherit Player lifecycle assumptions.

## Shared value

```lua
local roundState = self:useValueState("Round", "Waiting")

roundState:set("Active")
roundState:observe(function(value, oldValue)
    print(oldValue, "->", value)
end)
```

`observe` immediately receives current state, then subsequent changes.

## Computed state

```lua
local roundMessage = self:useComputedState(
    "RoundMessage",
    { roundState },
    function(state)
        return `Round is {state:get()}`
    end,
    { replicate = true }
)
```

Computed state caches its last value and only emits when the equality policy
observes a change.

## Client state

Client proxies hydrate replicated fields as Weave state. Read with `Get`, bind
the state directly to Weave props, or call `controller:useServiceState` with an
owned callback. Writable server methods remain the authority for
client-requested changes.

## In Crystal Run

The [complete game loop](./project-crystal-run) uses shared `ValueState` for
phase and time, per-player `MapState` for ready and scores, then reads every
replicated client field through Weave's `Get` contract.
