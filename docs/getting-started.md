---
sidebar_position: 2
---

# Getting Started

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

Continue with [Build a Networked Coin Service](./tutorial-networked-coins) for
a complete service, controller, validation contract, state, and bootstrap flow.
