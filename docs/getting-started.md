---
sidebar_position: 2
title: Getting Started
description: Install Flite's complete runtime stack, start both Roblox environments, and trace a validated request from controller to service and back.
---

# Getting Started

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--book" aria-hidden="true"></span> Core lesson / Chapter 2</p>
  <p className="lesson-summary">Assemble Flite's runtime dependencies, register both sides before startup, then send one validated Promise request across a real Studio client-server boundary.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 40 percent"><span className="lesson-progress__fill lesson-progress__fill--40"></span></div>
</div>

<div className="lesson-goals">
  <strong>You will build</strong>
  <ul>
    <li>A verified Flite package tree shared by server and client.</li>
    <li>A server-owned GreetingService with argument and return contracts.</li>
    <li>A controller request that resolves or rejects through a Promise.</li>
  </ul>
</div>

## Before you start

Flite spans two Roblox environments. Services register and start on the
server; controllers register and start independently on every client. Both
sides require the shared package tree below:

```text
ReplicatedStorage
`- Libraries
   |- Echo          ModuleScript package
   |- Flite         ModuleScript package
   |- Promise       ModuleScript
   |- Symbol        ModuleScript
   |- Trove         ModuleScript
   |- Tween         ModuleScript
   `- Weave         ModuleScript package
ServerScriptService
|- Services
|  `- GreetingService.luau
`- ServerBootstrap.server.luau
StarterPlayer
`- StarterPlayerScripts
   |- Controllers
   |  `- GreetingController.luau
   `- ClientBootstrap.client.luau
```

| Dependency | Flite responsibility that uses it |
|---|---|
| `Promise` | Client service calls, cancellation, and global async operations. |
| `Echo` | Framework signals, local state notifications, and domain events. |
| `Weave` | Controller scopes, client reactive state, UI, and hook ownership. |
| `Tween` | Shared lifecycle utility and animation hooks. |
| `Symbol`, `Trove` | Transitive Weave dependencies required at runtime. |
| `WeaveKit` | Optional; add it only when a controller uses `useTheme`. |

The package names are runtime contracts because Flite and its dependencies use
absolute requires beneath `ReplicatedStorage.Libraries`.

## Install the runtime stack

From a game repository where `src/Shared` maps to `ReplicatedStorage`, add the
library repositories:

```sh
git submodule add https://github.com/royhanantariksaaa/echo-rbx.git src/Shared/Libraries/Echo
git submodule add https://github.com/royhanantariksaaa/weave-rbx.git src/Shared/Libraries/Weave
git submodule add https://github.com/royhanantariksaaa/flite-rbx.git src/Shared/Libraries/Flite
git submodule update --init --recursive
```

Provide `Promise.luau`, `Symbol.luau`, `Trove.luau`, and `Tween.luau` at the
sibling paths shown above. Add WeaveKit only for features that use it. Sync the
complete game project with Rojo; Flite's standalone project maps the Flite
package itself but cannot supply your chosen external dependencies.

## Verify the package tree

Before creating services, run a temporary server probe:

```lua title="ServerScriptService/FliteSetupCheck.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local libraries = ReplicatedStorage:WaitForChild("Libraries")
local required = {
    "Echo",
    "Flite",
    "Promise",
    "Symbol",
    "Trove",
    "Tween",
    "Weave",
}

for _, name in required do
    assert(libraries:FindFirstChild(name), `Missing ReplicatedStorage.Libraries.{name}`)
end

local loaded, Flite = pcall(require, libraries.Flite)
assert(loaded, `Flite failed to load: {Flite}`)
assert(type(Flite.createService) == "function", "Flite.createService is missing")
assert(type(Flite.start) == "function", "Flite.start is missing")

print("[Flite setup] ready")
```

Press **Play** and confirm the probe prints `[Flite setup] ready` with no
require errors. Remove it before adding the real bootstraps.

## 1. Create the service

The service owns the implementation and validates the network boundary before
the callback runs:

```lua title="ServerScriptService/Services/GreetingService.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createService("GreetingService", function(self)
    self:expose("hello", {
        args = { "string" },
        returns = { "string" },
        allow = Flite.perm.allowAll(),
    }, function(_, player, name)
        local trimmed = string.sub(name, 1, 24)
        return `Hello {trimmed}, requested by {player.Name}`
    end)
end)
```

The `args` contract rejects non-string payloads. The callback still owns
game-specific rules, so it bounds the accepted display length. The `returns`
contract checks the result before Flite sends it back.

## 2. Start the server

Register every service before calling `start`:

```lua title="ServerScriptService/ServerBootstrap.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Flite = require(ReplicatedStorage.Libraries.Flite)

local loaded = Flite.loadModules(ServerScriptService.Services)
print(`[Flite server] registered {loaded} module(s)`)

Flite.start()
```

`loadModules` requires descendant ModuleScripts in deterministic full-name
order. `start` then creates the transport metadata and runs dependency-ordered
lifecycle hooks.

## 3. Create the controller

The controller declares its service dependency during setup and makes the
request only after client startup:

```lua title="StarterPlayerScripts/Controllers/GreetingController.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createController("GreetingController", function(self)
    local greetingService = self:useService("GreetingService")

    self:onStart(function()
        greetingService:hello("Studio")
            :andThen(function(message)
                print(`[GreetingController] {message}`)
            end)
            :catch(function(err)
                warn("[GreetingController] request rejected", err)
            end)
    end)
end)
```

Client service methods return Promises. Handle rejection even in a quickstart;
transport, validation, permissions, gameplay rules, timeout, and cancellation
can all reject a real request.

## 4. Start the client

Register controllers before the client calls `start`:

```lua title="StarterPlayerScripts/ClientBootstrap.client.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

local loaded = Flite.loadModules(script.Parent.Controllers)
print(`[Flite client] registered {loaded} module(s)`)

Flite.start()
```

Start a one-server, one-client Studio test. Output should include:

```text
[Flite server] registered 1 module(s)
[Flite client] registered 1 module(s)
[GreetingController] Hello Studio, requested by <player name>
```

Server and client Output can interleave. The required invariant is that both
registration counts are one and the Promise resolves once.

## Follow the request

| Stage | Owner | What happens |
|---|---|---|
| Registration | Server bootstrap | `GreetingService` is required and added to Flite's service registry. |
| Publication | Server `start` | Flite creates transport metadata for the exposed method and schemas. |
| Hydration | Client `start` | `useService` resolves a proxy with a Promise-returning `hello` method. |
| Serialization | Client proxy | `"Studio"` is encoded using the published argument schema. |
| Validation | Server dispatcher | Schema, permission, rate limit, and middleware gates run before gameplay code. |
| Execution | GreetingService | The server receives the trusted `Player` separately from client arguments. |
| Resolution | Client Promise | The checked string result resolves `andThen`; an error follows `catch`. |

The client never chooses the `Player` argument. Roblox's transport identifies
the caller, and Flite supplies that player to the server callback.

## Preserve startup invariants

- Register all services on the server before server `start`.
- Register all controllers on the client before client `start`.
- Call `start` once per runtime side from one bootstrap owner.
- Declare dependencies during service or controller setup, not from arbitrary
  delayed tasks.
- Keep authoritative writes in services. A controller may request a change,
  but it does not commit server state.
- Handle every remote Promise outcome that affects user-visible state.
- Use `onStop` or `AddCleanup` for long-lived resources created by an owner.

## Diagnose common setup failures

| Symptom | Likely cause | Fix |
|---|---|---|
| A dependency is not a valid member of `Libraries` | Only Flite was mapped, or a dependency was nested beneath it. | Reproduce the exact Explorer tree before editing framework code. |
| Client waits for `FrameworkComm` and times out | Server bootstrap did not run, failed before `start`, or the test launched client-only. | Inspect server Output and run a server-plus-client test. |
| `Unknown service GreetingService` | The service module was not beneath the folder passed to `loadModules`, or client startup raced ahead of a failed server. | Confirm both registration counts and module return values. |
| The controller never starts | It was placed outside the loaded Controllers folder or `Flite.start()` was omitted on the client. | Match the file tree and client bootstrap exactly. |
| The Promise rejects with a validation error | Client arguments do not match `args` or the server result does not match `returns`. | Compare the call and return values with the exposure contract. |
| Startup or lifecycle work runs twice | More than one bootstrap owns `start`, or a registration module was required manually and through `loadModules`. | Keep one bootstrap per side and one registration path per module. |

## Check your result

- The setup probe resolves every required sibling package.
- The server and client each register exactly one module before startup.
- The client receives a server-generated greeting through a resolved Promise.
- A rejected request has an explicit `catch` path.
- You can identify which code owns transport, validation, gameplay rules, and UI response.

<div className="chapter-next">
  <p><strong>Next: build one boundary completely.</strong><br />Replace the greeting with authoritative per-player state, range validation, replication, repeatable requests, and a recorded Studio trace.</p>
  <a href="/flite-rbx/docs/tutorial-networked-coins/">Build the coin service</a>
</div>
