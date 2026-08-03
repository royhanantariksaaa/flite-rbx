---
title: Persistence
description: Create a Flite DataStoreWrapper store, wire MapState fields into player sessions, migrate records, and test save ownership safely.
---

# Persistence

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Production / Player data</p>
  <p className="lesson-summary">Flite persistence has two explicit parts: `DataStoreWrapper` creates and operates the store, while `service:usePersistent` maps selected per-player state fields into that store's lifecycle.</p>
</div>

<div className="lesson-goals">
  <strong>In this guide</strong>
  <ul>
    <li>Create a versioned store with defaults and migrations.</li>
    <li>Hydrate and write back selected `MapState` fields.</li>
    <li>Use ready and session-end callbacks at the correct boundary.</li>
    <li>Understand retries, flushes, Studio fallback, and locking limits.</li>
  </ul>
</div>

## Create the store

`DataStoreWrapper` is a server module beneath the Flite ModuleScript:

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)
local DataStoreWrapper = require(Flite.Server.DataStoreWrapper)

local profileStore = DataStoreWrapper.createStore({
    Name = "PlayerProfiles_v2",
    Scope = "production",
    Schema = {
        Initial = {
            coins = 0,
            level = 1,
        },
        Migrations = {
            function(v0)
                v0.level = v0.level or 1
                return v0
            end,
        },
    },
    FlushInterval = 60,
})
```

| Option | Required | Behavior |
|---|---:|---|
| `Name` | yes | Roblox DataStore name. |
| `Scope` | no | Optional Roblox DataStore scope. |
| `Schema.Initial` | yes | Deep-cloned for a new record or migration failure. |
| `Schema.Migrations` | yes | Ordered transforms; array length is the current version. |
| `FlushInterval` | no | Dirty-session auto-flush period in seconds; defaults to 60. |

Existing records are not automatically reconciled against `Initial`. Add new
fields in a migration so every historical shape reaches the current schema.

## Wire service state

Persistence is designed around per-player `MapState`. Create the fields first,
then pass the store and exact field names to `usePersistent`.

```lua
return Flite.createService("ProfileService", function(self)
    local coins = self:useMapState("coins", 0)
    local level = self:useMapState("level", 1)
    local roundScore = self:useMapState("roundScore", 0)

    self:usePersistent(profileStore, { "coins", "level" })

    self:onPlayerReady(function(service, player, data)
        print(`Loaded {player.Name} at level {data.level}`)
    end)

    self:onPlayerSessionEnd(function(service, player, data, reason)
        print(`Closing {player.Name}: {reason or "PlayerRemoving"}`)
    end)
end)
```

`roundScore` remains session-only because it is not in the field list. If the
list is omitted or empty, Flite selects every registered MapState field.

## Session sequence

For each player, the persistence bridge performs this sequence:

1. Start or reuse the local store session under `tostring(player.UserId)`.
2. Read the stored payload or deep-clone `Schema.Initial`.
3. Run every migration after the record's `_version`.
4. Set each selected MapState field, which also replicates to the client.
5. Attach field observers that write later state changes into the cached data.
6. Invoke `onPlayerReady` after hydration.
7. On player removal or explicit framework teardown, invoke
   `onPlayerSessionEnd`, disconnect observers, flush dirty data, and remove the
   local session.

If a player leaves while the initial read is in flight, the bridge closes the
session without initializing player state.

## Direct wrapper API

Most game code should use `usePersistent`. Infrastructure code can operate the
wrapper directly:

| API | Purpose |
|---|---|
| `createStore(options)` | Create a store and its periodic flush loop. |
| `startSession(store, key)` | Load, migrate, cache, and return mutable data. |
| `getSessionData(store, key)` | Read cached data for an active local session. |
| `update(store, key, transform)` | Clone and replace cached data; mark it dirty. |
| `observe(store, key, callback)` | Observe direct wrapper updates. |
| `flush(store, key)` | Save dirty data without ending the session. |
| `stopSession(store, key)` | Flush dirty data and clear the local session. |

The wrapper makes one initial DataStore attempt and one retry. It writes a
record containing `_version` and `data` through `UpdateAsync`.

Its `BindToClose` handler also starts teardown for remaining sessions. Treat
shutdown saving as budgeted best-effort work and monitor write failures rather
than assuming every spawned flush completes.

## Important production limit

`DataStoreWrapper` owns a per-server cache and save lifecycle. It does not
implement a cross-server profile lock or lease. For experiences where the same
player record can be opened concurrently across teleports or rapid server
handoffs, add a locking strategy or use a profile system with equivalent
session guarantees after validating its adapter boundary.

:::caution Keep write transforms idempotent
Roblox may retry `UpdateAsync` transforms. Persist final state shapes and avoid
external side effects inside DataStore transforms.
:::

## Studio behavior

When Studio can access DataStoreService, the wrapper uses the real store. When
that access check fails, it uses an in-memory fallback implementing
`GetAsync`, `SetAsync`, `UpdateAsync`, and `RemoveAsync` for the current run.

Use the fallback for game-loop tests, but enable **Game Settings -> Security ->
Enable Studio Access to API Services** for real rejoin and migration tests.

## Verification checklist

<ul className="project-checklist">
  <li>A new player receives a deep-cloned `Initial` payload.</li>
  <li>Every historical version reaches the current shape through migrations.</li>
  <li>Only selected MapState fields write back to the store.</li>
  <li>State hydration occurs before `onPlayerReady` runs.</li>
  <li>Interval and player-removal flushes are exercised with failure handling.</li>
  <li>Shutdown teardown is tested within Roblox's close budget.</li>
  <li>A failed migration falls back deliberately and emits a warning.</li>
  <li>Production architecture accounts for cross-server session locking.</li>
</ul>

See [Crystal Run](./project-crystal-run) for a complete service that persists
lifetime crystal totals while keeping round scores session-only.
