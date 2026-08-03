---
sidebar_position: 2
---

# Getting Started

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--book" aria-hidden="true"></span> Core lesson / Chapter 2</p>
  <p className="lesson-summary">Start Flite on both runtime sides, register one server service, and call it through a Promise-returning client proxy.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 40 percent"><span className="lesson-progress__fill lesson-progress__fill--40"></span></div>
</div>

<div className="lesson-goals">
  <strong>You will build</strong>
  <ul>
    <li>Deterministic server and client bootstraps.</li>
    <li>A service method and a controller-owned client call.</li>
    <li>The request path used by Crystal Run's ready and round systems.</li>
  </ul>
</div>

## Installation

Map Flite and its dependencies beneath `ReplicatedStorage.Libraries`. Start the
framework once on the server and once on each client after loading your modules.

```lua title="ServerScriptService/Server.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(ServerScriptService.Services)
Flite.start()
```

```lua title="StarterPlayerScripts/Client.client.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(script.Parent.Controllers)
Flite.start()
```

## First service

```lua
local Flite = require(game.ReplicatedStorage.Libraries.Flite)

return Flite.createService("GreetingService", function(self)
    self:expose("hello", function(service, player, name, ctx)
        return `Hello, {name}`
    end)
end)
```

## Call from a controller

```lua
return Flite.createController("GreetingController", function(self)
    self:onStart(function()
        Flite.getService("GreetingService")
            :hello("Builderman")
            :andThen(print)
            :catch(warn)
    end)
end)
```

Client service calls return Promises and accept both dot and colon invocation.

<div className="chapter-next">
  <p><strong>Next: build one boundary completely.</strong><br />Add validation, authoritative state, a controller, and both bootstraps.</p>
  <a href="./tutorial-networked-coins">Build the coin service</a>
</div>
