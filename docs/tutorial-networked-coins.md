---
sidebar_position: 2.5
title: Build a Networked Coin Service
description: Create a validated Flite service, call it from a controller, and keep coin state authoritative on the server.
---

# Tutorial: Build a Networked Coin Service

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Focused tutorial / Chapter 3</p>
  <p className="lesson-summary">Create per-player state on the server, expose one validated method, and call it from a controller while the client remains unable to write the authoritative total.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 60 percent"><span className="lesson-progress__fill lesson-progress__fill--60"></span></div>
</div>

<div className="lesson-goals">
  <strong>What this boundary proves</strong>
  <ul>
    <li>Contracts and gameplay rules reject bad requests before state changes.</li>
    <li>Services own authoritative state while controllers consume Promise results.</li>
    <li>The same request path scales into Crystal Run's ready, round, and persistence systems.</li>
  </ul>
</div>

<figure className="tutorial-demo">
  <img className="tutorial-demo__motion" src="/flite-rbx/tutorials/flite-networked-coins.gif" alt="Flite client and server coin request running in Roblox Studio" />
  <img className="tutorial-demo__still" src="/flite-rbx/tutorials/flite-networked-coins.png" alt="Completed Flite networked coin request in Roblox Studio" />
  <figcaption>A real Flite request crossing the client-server boundary and returning validated state.</figcaption>
</figure>

:::tip Trace requests alongside the tutorial
Open the [Flite Playground](./playground) to compare accepted calls with type,
permission, rate-limit, and gameplay-rule rejections.
:::

## Before you start

Flite, Weave, and their leaf dependencies use sibling absolute requires:

```text
ReplicatedStorage
`- Libraries
   |- Flite
   |- Weave
   |- Echo
   |- Symbol
   |- Trove
   |- Promise
   `- Tween
ServerScriptService
|- Services
|  `- CoinService.luau
`- ServerBootstrap.server.luau
StarterPlayer
`- StarterPlayerScripts
   |- Controllers
   |  `- CoinController.luau
   `- ClientBootstrap.client.luau
```

`WeaveKit` is optional unless client code uses the Flite theme hook.

## 1. Create the server service

```lua title="ServerScriptService/Services/CoinService.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createService("CoinService", function(self)
    local coins = self:useMapState("coins", 0)

    self:expose("addCoins", {
        args = { "number" },
        returns = { "number" },
        allow = Flite.perm.allowAll(),
    }, function(_, player, amount)
        assert(amount > 0 and amount <= 100, "Amount must be between 1 and 100")

        local nextValue = coins:get(player) + amount
        coins:set(player, nextValue)
        return nextValue
    end)
end)
```

The exposure contract rejects non-number arguments before the method body.
The range assertion is an additional gameplay rule. Only the server reads and
writes `MapState`.

## 2. Start the server

```lua title="ServerScriptService/ServerBootstrap.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(ServerScriptService.Services)
Flite.start()
```

`loadModules` requires service modules in deterministic full-name order.
Call `start` only after all server registrations are loaded.

## 3. Create the client controller

```lua title="StarterPlayerScripts/Controllers/CoinController.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createController("CoinController", function(self)
    local coinService = self:useService("CoinService")

    self:onStart(function()
        coinService:addCoins(10)
            :andThen(function(total)
                print(`Server confirmed {total} coins`)
            end)
            :catch(function(err)
                warn("Coin request rejected", err)
            end)
    end)
end)
```

`useService` declares the controller dependency during setup. The method call
returns a Promise because the request crosses the network boundary.

## 4. Start the client

```lua title="StarterPlayerScripts/ClientBootstrap.client.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(script.Parent.Controllers)
Flite.start()
```

Press **Play** with a server and at least one client. The client output prints
`Server confirmed 10 coins`. Repeating the request returns `20`, `30`, and so
on because the state remains on the service.

## Follow the request

1. `createService` registers `CoinService` on the server.
2. `useMapState` allocates one defaulted value per player and arranges
   replication through Flite state.
3. `expose` publishes the method contract and permission policy.
4. The client proxy serializes `addCoins(10)` through the shared dispatcher.
5. The server validates arguments and policy before invoking the callback.
6. The returned number is checked against `returns`, serialized, and resolves
   the client Promise.

## API checkpoints

| API | Role in this tutorial |
|---|---|
| `Flite.createService(name, setup)` | Registers a server-owned singleton. |
| `service:useMapState(name, default)` | Creates keyed or per-player replicated state. |
| `service:expose(name, config, callback)` | Publishes a validated remote method. |
| `Flite.perm.allowAll()` | Supplies the explicit permission policy. |
| `Flite.createController(name, setup)` | Registers a client-owned singleton. |
| `controller:useService(name)` | Declares and returns a client service proxy. |
| `Flite.loadModules(folder)` | Requires registration modules deterministically. |
| `Flite.start()` | Runs networking and dependency-ordered lifecycle hooks. |

## Production checks

- Keep currency writes in the service. Never trust a client-provided total.
- Use a narrow argument contract and enforce gameplay ranges in the callback.
- Replace `allowAll` when the action needs role, ownership, or cooldown checks.
- Handle Promise rejection on every client request that can fail.
- Use `onStop` or `AddCleanup` for long-lived service resources.

## Common mistakes

### Starting before modules are loaded

A service that registers after `Flite.start()` is not part of the startup
graph. Load all registration folders first.

### Using different service names

`useService("CoinService")` must match the name passed to `createService`.
Method names are also case-sensitive.

### Missing a runtime dependency

If startup fails during `require`, verify every item in the sibling library
tree. `Promise` is required for client remote calls, and Weave requires
`Symbol`, `Trove`, `Tween`, and `Echo`.

## Next steps

Continue with [Services](./services), [Networking and Contracts](./networking),
[Reactive State](./state), and [Hooks and Lifecycle](./hooks-and-lifecycle),
then assemble those boundaries into a playable loop.

<div className="chapter-next">
  <p><strong>Continue into the complete game.</strong><br />Build Crystal Run's arena, round service, pickups, ready request, state, persistence, and bootstraps.</p>
  <a href="/flite-rbx/docs/project-crystal-run/">Build the Crystal Run core</a>
</div>
