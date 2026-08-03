---
sidebar_position: 7
---

# Reactive State

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Data / Replication</p>
  <p className="lesson-summary">Choose state by authority, key shape, audience, and lifetime, then consume its client-side Weave projection without creating a second source of truth.</p>
</div>

Flite state is declared inside a service and written on the server. Replicated
fields are projected onto each client as Weave state, so server authority and
reactive presentation meet without a polling endpoint.

The five state families are not interchangeable. The right choice depends on
who receives the value, whether it is keyed, and whether it must cross server
boundaries.

## Choose the smallest replication audience

| Type | Server storage | Client audience | Typical use |
|---|---|---|---|
| `MapState` | One fallback plus explicit keyed overrides | A Player key replicates only to that player | Coins, readiness, selected loadout |
| `ValueState` | One scalar | Every client | Round phase, shared timer, world modifier |
| `ChannelState` | One scalar plus a subscriber set | Subscribed players only | Zone weather, team briefing, spectator feed |
| `ComputedState` | Derived scalar or keyed generator | Local by default; optional replication | Labels, totals, permission summaries |
| `GlobalValueState` | Cached scalar backed by MemoryStore | Every client in each participating server | Global event counter, temporary cross-server switch |

Start with the narrowest audience. Broadcasting a private inventory with
`ValueState` is both wasteful and incorrect. Using `MapState` for a truly shared
round timer creates unnecessary per-player storage.

## One service, several state shapes

```lua title="Inside RoundService setup"
local phase = self:useValueState("phase", "Waiting")
local score = self:useMapState("score", 0)
local spectatorMessage = self:useChannelState(
    "spectatorMessage",
    "Waiting for the next round"
)

local phaseLabel = self:useComputedState(
    "phaseLabel",
    { phase },
    function(phaseState)
        return `Round: {phaseState:get()}`
    end,
    { replicate = true }
)

self:onPlayerAdded(function(player)
    score:set(player, 0)
end)

function self:addScore(player, amount)
    score:set(player, score:get(player) + amount)
end
```

Every registration publishes the state on the finalized service under its
field name. Names share a namespace with service signals and cannot collide
with builder APIs or existing fields.

## MapState: keyed authority

`MapState` is optimized for Player keys. It stores players in dense slots,
supports constant-time lookup, and uses swap removal when a player leaves.
Other key types use a normal hash table.

```lua
local coins = self:useMapState("coins", 0)

coins:set(player, 25)
coins:set(player, coins:get(player) + 5)
print(coins:get(player)) -- 30

coins:clear(player)
print(coins:get(player)) -- fallback 0
```

The fallback and an explicit override are different states:

| Operation | Result |
|---|---|
| `setDefault(value)` | Changes the fallback for every unassigned key |
| `set(key, value)` | Stores an explicit override |
| `set(key, nil)` | Stores an explicit `nil` override |
| `clear(key)` | Removes the override and reveals the current fallback |
| `clearAll()` | Removes all overrides and broadcasts the fallback |

This distinction matters when `nil` means "known to be absent" while the
fallback means "not assigned yet."

```lua
for playerOrKey, value in coins:getEach() do
    print(playerOrKey, value)
end
```

`getEach()` iterates explicit overrides only. It does not enumerate every
registered player who still uses the fallback. `setFilter(predicate, value)`
uses that same explicit-override iterator.

Player-key writes replicate to that player. Non-Player keys remain server-only;
they are useful for local keyed storage but do not appear as a full map on any
client. When a Player leaves, the shared player registry removes its dense
slot.

### Observe one key or all changes

```lua
local stopObservingPlayer = coins:observe(player, function(value, previous)
    print("Player coins", previous, "->", value)
end)

local connection = coins:connect(function(value, previous, changedKey)
    print("Any explicit change", changedKey, previous, value)
end)

self:AddCleanup(stopObservingPlayer)
self:AddCleanup(function()
    connection:disconnect()
end)
```

`observe(key, callback)` defers one initial callback with the current value,
then emits only when that key's resolved value changes. `connect` listens to
the underlying state signal and does not perform the initial callback.

## ValueState: one value for everyone

```lua
local phase = self:useValueState("phase", "Waiting")

phase:set("Countdown")
print(phase:get())

local disconnect = phase:observe(function(value, previous)
    print(previous, "->", value)
end)
```

`set` sends the value to all clients. Local server listeners fire when Lua
inequality reports that the value changed. `observe` schedules the current
value first and returns an idempotent cleanup function.

For tables, do not mutate the current object in place and expect reactive
consumers to discover it. Construct a new value and call `set`:

```lua
local current = table.clone(settings:get())
current.music = false
settings:set(current)
```

## ChannelState: one value for an opt-in audience

`ChannelState` is one shared scalar, not one value per subscriber.

```lua
local zoneWeather = self:useChannelState("zoneWeather", "Clear")

zoneWeather:subscribe(player) -- immediately sends the current value
zoneWeather:set("Rain")       -- sends only to current subscribers
zoneWeather:unsubscribe(player)
```

An unsubscribed player's initial state request receives the channel default.
After subscription, that client receives the current value and future writes.
Unsubscribing stops future replication; it does not send a reset packet.

```lua
for _, subscriber in zoneWeather:getSubscribers() do
    print(subscriber.Name)
end
```

Dead Player references are pruned during subscriber reads and writes, and the
shared player registry removes subscribers when they leave.

Use separate channels when audiences need different scalar values. If each
player needs an independent value, use `MapState` instead.

## ComputedState: derive instead of synchronize

A computed state reruns its compute function when an observed dependency
changes. The compute function may return a scalar or return a generator that
accepts a key.

```lua
local score = self:useMapState("score", 0)
local multiplier = self:useValueState("multiplier", 1)

local finalScore = self:useComputedState(
    "finalScore",
    { score, multiplier },
    function(scoreState, multiplierState)
        return function(player)
            return scoreState:get(player) * multiplierState:get()
        end
    end,
    { replicate = true }
)

print(finalScore:get(player))

local disconnect = finalScore:observe(player, function(value, previous)
    print("Derived score", previous, value)
end)
```

Generator results are cached by key until a dependency invalidates the
computation. Scalar results are cached once. `observe(key, callback)` sends the
current result first and returns cleanup.

Computed state is local-only unless `{ replicate = true }` is supplied. Use
local computed state for server rules that do not need a client field. Replicate
when clients genuinely need the derived result and cannot cheaply or safely
derive it from already replicated inputs.

Computed state is read-only by design. Change its dependencies, not its cache.

## GlobalValueState: temporary cross-server coordination

```lua
local globalBoost = self:useGlobalValue("globalBoost", 1)

globalBoost:update(function(current)
    return math.min(current + 1, 5)
end):andThen(function(value)
    print("Global boost is now", value)
end):catch(warn)
```

`get()` returns the current server cache. Construction starts an asynchronous
MemoryStore read, so the default may be visible for a few frames before the
backend value arrives. `set(value)` delegates to `update(transform)`; both
return a Promise for the final value.

Writes use a MemoryStore sorted map with a 24-hour expiration refreshed on
each update. MessagingService publishes the result for fast delivery to other
servers, and each server broadcasts applied changes to its clients.

This is not durable player persistence:

- MemoryStore values expire.
- MessagingService delivery can fail independently of the successful update.
- The initial load is asynchronous.
- Service availability and platform budgets still apply.

Use [Persistence](./persistence) and DataStore-backed sessions for durable
player data.

## Server state also has signal methods

`MapState`, `ValueState`, and `ChannelState` compose the service signal facade:

```text
fire                 fireClient              fireAllClients
fireClientAndLocal   fireAll                 connect
once                 wait
```

Normal state setters already emit the appropriate replication and local
change notifications. Use these lower-level signal methods only when you
intentionally need an event separate from a state write; manual firing does not
change the stored value.

## Understand the client projection

```lua title="Inside a client controller"
local rounds = self:useService("RoundService")
local phase = self:useServiceState(rounds, "phase")
local score = self:useServiceState(rounds, "score")

print(phase:Get())
print(score:Get()) -- only this local player's MapState value

local label = self:Computed(function()
    return `{phase:Get()} | Score {score:Get()}`
end)
```

Server methods use lowercase state APIs such as `get`, `set`, and `observe`.
Client proxy fields are Weave state and use `Get`, `Peek`, `Set`, and reactive
bindings. A client `MapState` field is not the server map; it is the value routed
for the local player.

The proxy starts from published defaults, registers itself for routing, then
requests current values. UI should tolerate the default during initial
hydration. Writing the Weave state with `Set` changes only the local projection;
it does not authorize or update the server. Route real commands through an
exposed service or domain method.

## Failure diagnosis

| Symptom | Likely cause | Correction |
|---|---|---|
| Every player sees private data | `ValueState` was used for per-player storage | Use `MapState` with Player keys |
| A channel subscriber sees the default | It has not subscribed yet or was unsubscribed | Subscribe on the server before expecting updates |
| `getEach()` omits players | They have no explicit override | Iterate Players and call `get(player)` when defaults count |
| Clearing a `nil` value changes it | Explicit `nil` and fallback are different | Use `clear` only when reverting to the fallback is intended |
| Computed value never reaches clients | Replication is disabled by default | Add `{ replicate = true }` or derive on the client |
| Global value starts at the default | Initial MemoryStore read has not completed | Design a loading state or wait for an observed backend value |
| Client mutation disappears | Local Weave state is not authority | Send a validated command to the server |
| Table consumers do not react | Existing table was mutated in place | Clone and write a new table through `set` |

## Continue from here

Read [Services](./services) for state ownership, [Networking and Contracts](./networking)
for authoritative writes, and [Persistence](./persistence) before saving
MapState fields. Start with the generated
[MapState](/flite-rbx/api/MapState/) and
[ValueState](/flite-rbx/api/ValueState/) references, then open the concrete
family you use for exact signatures. The
[Crystal Run project](./project-crystal-run) shows shared round state and
private player state working together.
