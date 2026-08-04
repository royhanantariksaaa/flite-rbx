---
sidebar_position: 4
---

# Controllers

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--play" aria-hidden="true"></span> Architecture / Client owner</p>
  <p className="lesson-summary">Turn authoritative service state into one client feature: input, presentation state, UI mounts, effects, requests, and cleanup.</p>
</div>

A controller is a client-only singleton backed by a Weave scope. It coordinates
one client feature, but it does not become the authority for currency,
inventory, damage, progression, or any other value the server must protect.

After this chapter, you should be able to divide a client into focused
controllers, declare the dependencies that really affect startup, bind service
state without copying it, and prove that every client resource has one owner.

## The controller boundary

| A controller should own | A controller should not own |
|---|---|
| Input and interaction intent | Trusted gameplay outcomes |
| Weave state used only by the client | Persistent player data |
| UI mounting and screen transitions | Direct DataStore access |
| Service and domain requests | Validation that exists only on the client |
| Camera, sound, character, and render effects | Unrelated feature controllers in one large file |

Prefer one controller per feature boundary, such as `RoundController`,
`InventoryController`, or `SettingsController`. A controller may expose a small
local API for another controller, but the server remains the owner of shared
game state.

## Build a complete round HUD controller

This controller hydrates two service fields, derives presentation text, mounts
one Weave root, binds a keyboard action, listens for a server event, and cancels
an in-flight request during teardown.

```lua title="StarterPlayerScripts/Controllers/RoundHudController.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)
local Weave = require(ReplicatedStorage.Libraries.Weave)

return Flite.createController("RoundHudController", function(self)
    local rounds = self:useService("RoundService")
    local phase = self:useServiceState(rounds, "phase")
    local timeRemaining = self:useServiceState(rounds, "timeRemaining")

    local readyRequest = nil

    local statusText = self:Computed(function()
        if phase:Get() == "Playing" then
            return `Collect crystals: {timeRemaining:Get()}s`
        end
        return `Round status: {phase:Get()}`
    end)

    function self:setReady(nextReady)
        if readyRequest then
            readyRequest:cancel("superseded")
        end

        readyRequest = Flite.CancelToken.new()
        return rounds:setReady(nextReady, readyRequest)
            :catch(function(err)
                if type(err) == "table" and err.code == Flite.Errors.Canceled then
                    return
                end
                warn("setReady failed", err)
            end)
    end

    self:useKey(Enum.KeyCode.R, function()
        self:setReady(true)
    end)

    self:onStart(function()
        local playerGui = self:getPlayerGui(10)
        assert(playerGui, "PlayerGui was not available")

        local unmount = Weave.mount(playerGui, {
            Name = "RoundHud",
            ResetOnSpawn = false,
        }, function(scope)
            return scope:TextLabel {
                AnchorPoint = Vector2.new(0.5, 0),
                Position = UDim2.fromScale(0.5, 0.04),
                Size = UDim2.fromOffset(360, 48),
                BackgroundTransparency = 0.2,
                Text = statusText,
                TextSize = 20,
            }
        end)

        local ended = rounds.roundEnded:connect(function(score)
            print(`Round complete with {score} crystals`)
        end)

        self:AddCleanup(unmount)
        self:AddCleanup(function()
            ended:disconnect()
        end)
    end)

    self:onStop(function()
        if readyRequest then
            readyRequest:cancel("controller stopped")
        end
    end)
end)
```

The UI reads the service-proxy states directly. There is no second `phase`
value to synchronize and no polling loop. The controller owns presentation;
`RoundService:setReady` still decides whether the request is valid.

## Three dependency APIs, three meanings

| API | What it resolves | Affects controller startup order? |
|---|---|---:|
| `useController(name)` | Another client controller | Yes |
| `useService(name)` | A server service proxy | No |
| `useDomain(name)` | A shared domain proxy | No |

Only `useController` contributes to the client dependency graph. Service and
domain lifecycles are separate; resolving their proxies does not imply that
another controller must initialize first.

```lua
local notifications = self:useController("NotificationController")

self:onStart(function()
    notifications:show("Inventory ready")
end)
```

The dependency proxy resolves lazily. Still, register every controller before
`Flite.start()` so the sorter can validate names and cycles. If two controllers
depend on each other, move shared local state into a smaller owner or let both
observe the same service state.

## Service proxies are not server objects

An object returned by `useService` or `Flite.getService` is reconstructed from
server-published metadata.

| Proxy member | Client shape |
|---|---|
| Exposed method | Promise-returning function |
| Replicated state field | Weave state with `Get`, `Peek`, and reactive bindings |
| Signal | Client signal proxy with `connect`, `once`, and possibly `fireServer` |

Both `service.method(value)` and `service:method(value)` are supported. Flite
normalizes the bound call before transport, so colon syntax does not send the
proxy as a user argument.

Use `useServiceState` during controller setup when you want validation and an
optional owned observer:

```lua
local coins = self:useServiceState("EconomyService", "coins", function(value)
    print("Coins changed to", value)
end)
```

The callback observes through the controller scope and is released with that
scope. When no callback is needed, keep the returned service state as the
single source for computed UI.

## Setup first, runtime second

The callback passed to `createController` is the composition phase. Flite
removes `useController`, `useService`, `useServiceState`, and `useDomain` from
the scope after setup, so do not call them later from `onStart` or an input
handler. Resolve and capture dependencies first; use them inside runtime
closures afterward.

| Phase | Appropriate work |
|---|---|
| Setup | Resolve proxies, create Weave state, register hooks, define local methods |
| `onInit` | Finish required preparation before dependent controllers initialize |
| `onStart` | Mount UI and begin work that requires the live client |
| Frame hooks | Advance camera, presentation, or simulation adapters |
| `onStop` | Cancel active requests and perform explicit final actions |
| Scope destruction | Run `AddCleanup`, disconnect observers/input, and destroy scoped state |

At `Flite.stop()`, controller `onStop` runs first, then Flite destroys the
controller's Weave scope. That releases `AddCleanup` callbacks, Weave effects,
input registrations, character listeners, and other scope-owned resources.

## Input, player, and world hooks

Controller-specific helpers include:

| Need | Hook |
|---|---|
| Keyboard or gamepad | `useKey`, `useButton` |
| Character lifetime | `useCharacter`, `useLocalCharacter` |
| Current player list | `usePlayers` |
| PlayerGui access | `getPlayerGui(timeout?)` |
| Shared theme preset | `useTheme` |
| Startup coordination | `useWaitFor` |
| Owned sound | `useSound` |

Input is routed through shared `UserInputService` connections. Processed input
is ignored, press and release callbacks are tracked separately, and destroying
the last binding disconnects the shared listener. Universal cast, tag, timing,
memoization, cache, and rollback hooks are available as well; see
[Hooks and Lifecycle](./hooks-and-lifecycle).

## Frame work without connection sprawl

```lua
self:onRenderStepped(function(dt)
    cameraRig:update(dt)
end)

self:onHeartbeatFixed(1 / 20, function(step)
    localPredictor:step(step)
end)
```

Flite uses one framework connection per frame channel, then dispatches to
registered controllers. Fixed-step hooks accumulate elapsed time and execute at
most eight catch-up steps per rendered frame. Use render stepping for visual
work and heartbeat for non-render client simulation. Do not perform yielding
network or asset work inside either callback.

## Common controller failures

| Symptom | Likely cause | Correction |
|---|---|---|
| Controller never starts | Its module was not loaded before `Flite.start()` | Load the controller folder in the client bootstrap |
| Dependency name fails at startup | `useController` names a missing controller | Register both controllers or remove the dependency |
| Service lookup times out | Server metadata has not replicated or the service has no client surface | Start the server first and confirm the service exposes state, signals, or methods |
| UI shows stale data | A service state was copied into unrelated local state | Bind or compute from the proxy field directly |
| Server accepts an impossible action | The controller was treated as trusted | Repeat every invariant in the service or domain contract |
| Input fires after a screen closes | The binding belongs to a longer-lived controller | Give the screen a child Weave scope or gate the action with screen state |
| Cleanup does not run during a manual test | The test destroys UI without stopping its owner | Call the mount cleanup or `Flite.stop()` in the test owner |

## Continue from here

Read [Domains](./domains) for shared prediction, [Networking and Contracts](./networking)
for request behavior, and [Hooks and Lifecycle](./hooks-and-lifecycle) for every
owned helper. The [generated Controller reference](/flite-rbx/api/Controller/)
is the exact signature map. The [Crystal Run project](./project-crystal-run)
shows a thin gameplay controller before Echo, Weave, and WeaveKit add their
specialized layers.
