---
sidebar_position: 9
---

# Hooks and Lifecycle

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--check" aria-hidden="true"></span> Production / Lifecycle</p>
  <p className="lesson-summary">Know exactly when composition runs, when the runtime becomes live, and which owner releases every task, connection, state, and effect.</p>
</div>

Flite's hook vocabulary is broad, but the ownership rule is simple: register a
resource while composing a service, controller, or domain, and release it with
that same owner.

This chapter separates lifecycle callbacks from hook factories, follows both
server and client startup, and documents the behavior that matters during
shutdown and tests.

## Registration is not startup

Requiring a module that calls `createService`, `createController`, or
`createDomain` immediately runs its setup callback. That is the composition
phase. It creates state, captures dependencies, registers callbacks, and may
create hook-owned work.

`Flite.start()` is the runtime phase. It validates graphs, attaches network
listeners, initializes owners, and begins live lifecycle dispatch.

```lua
return Flite.createService("ClockService", function(self)
    -- Composition: runs when this module is required.
    local tick = self:useSignal("tick")

    self:onInit(function()
        -- Startup: required preparation.
    end)

    self:onStart(function()
        -- Startup: live work may begin.
    end)

    self:onStop(function()
        -- Shutdown: explicit final action before owned cleanup.
    end)
end)
```

Do not place important side effects directly in setup unless the hook is
designed to begin there. `useTimeout` and `useInterval`, for example, schedule
work immediately during composition; `onStart` waits for the runtime boundary.

## Server startup, step by step

1. Load every domain and service module.
2. `Flite.start()` attaches server network routing.
3. Flite validates exposed members and sorts services by declared service
   dependencies.
4. Eligible `onInit` callbacks run according to the initialization policy.
5. `onStart` runs in sorted service order.
6. Heartbeat handlers attach.
7. Existing players receive `onPlayerAdded`; existing characters receive
   `onPlayerSpawned`.
8. Future player and character events continue through the same sorted list.

`onInit` should finish everything a dependent requires. `onStart` is for loops,
listeners, or feature activation after initialization. If Service B depends on
Service A, B may rely on A's completed `onInit`; it should not rely on A's
`onStart` having produced asynchronous work.

### Server lifecycle callbacks

| Callback | When it runs |
|---|---|
| `onInit(fn)` | During dependency-ordered initialization |
| `onStart(fn)` | After initialization, before player listeners attach |
| `onPlayerAdded(fn)` | Once for existing players, then on joins |
| `onPlayerRemoving(fn)` | Before Flite removes that player's lifecycle bindings |
| `onPlayerSpawned(fn)` | Once for an existing character, then on CharacterAdded |
| `onPlayerDespawned(fn)` | On CharacterRemoving |
| `onHeartbeat(fn)` | Every Heartbeat with variable `dt` |
| `onHeartbeatFixed(step, fn)` | Fixed steps accumulated from Heartbeat |
| `beforeServerShutdown(fn)` | From Roblox `BindToClose` with `"ServerShutdown"` |
| `onStop(fn)` | During explicit `Flite.stop()` service cleanup |

`beforeServerShutdown` and `onStop` are different paths. Put a final
shutdown-specific data flush in `beforeServerShutdown`; put ordinary resource
release in owned cleanup so explicit stop and tests exercise it too.

## Client startup, step by step

1. Load every controller module.
2. `Flite.start()` attaches client state and signal routing.
3. Flite sorts controllers by `useController` dependencies.
4. Eligible controller `onInit` callbacks run.
5. Controller `onStart` callbacks run in sorted order.
6. Heartbeat and RenderStepped handlers attach.

`useService` and `useDomain` resolve other runtime surfaces but do not affect
controller ordering. Only `useController` declares a controller dependency.

### Client lifecycle callbacks

| Callback | When it runs |
|---|---|
| `onInit(fn)` | During dependency-ordered controller initialization |
| `onStart(fn)` | After controller initialization |
| `onHeartbeat(fn)` | Variable client Heartbeat |
| `onHeartbeatFixed(step, fn)` | Fixed client Heartbeat steps |
| `onRenderStepped(fn)` | Variable render-frame work |
| `onRenderSteppedFixed(step, fn)` | Fixed steps accumulated from RenderStepped |
| `onStop(fn)` | Before the controller's Weave scope is destroyed |

Destroying the controller scope runs `AddCleanup`, Weave effect cleanup, input
unregistration, player and character listener cleanup, and scoped state
destruction.

## Configure startup deliberately

```lua title="Before creating services or controllers"
Flite.configure {
    deferLifecycle = false,
    parallelInit = false,
    parallelInitMinCount = 4,
    manifestOnly = true,
}
```

| Option | Default | Behavior |
|---|---:|---|
| `deferLifecycle` | `false` | Spawns post-init start and listener attachment instead of completing it inline |
| `parallelInit` | `false` | Enables concurrent initialization for explicitly eligible owners |
| `parallelInitMinCount` | `4` | Minimum eligible group size; values below 2 are clamped to 2 |
| `manifestOnly` | `false` | Requires compact service manifests and omits legacy per-field metadata |

Configure `manifestOnly` before creating services because metadata is published
during service registration. Passing options to `start` is useful for runtime
policy, but it cannot retroactively change metadata already published.

### Parallel initialization is opt-in

An owner is eligible only when it:

- has an `onInit` callback;
- sets `self.canParallelInit = true` during setup;
- declares no dependencies; and
- belongs to a group meeting `parallelInitMinCount`.

Use this for isolated cache warming or independent asset preparation. Do not
mark an owner parallel when another owner relies on its completed initialization;
keep dependency-critical initialization sequential. Errors are collected and
the first failure aborts startup after the group finishes.

### Deferred lifecycle changes the return boundary

With `deferLifecycle = true`, `Flite.start()` can return before `onStart`, frame
hooks, and player listeners attach. That can reduce a blocking startup path,
but code immediately after `start()` must not assume the live phase has begun.
Keep the default unless the bootstrap has an explicit readiness boundary.

## Fixed-step frame hooks

```lua
self:onHeartbeatFixed(1 / 20, function(step)
    simulation:step(step)
end)
```

Flite accumulates variable frame time and invokes the callback once per whole
fixed step. Catch-up is capped at eight steps per frame so a stall cannot create
an unbounded loop. Excess accumulated time remains for later frames.

Use fixed stepping for deterministic adapters that can tolerate catch-up. Use
the variable callback for camera and presentation work. Never yield inside a
frame callback, and avoid allocating new tables every frame on hot paths.

## Universal hooks are owned factories

Universal hooks are composed onto services, controllers, and domains. Most
return a function or object that you call later; they are not React hooks and
do not rerun a setup callback automatically.

### Timing and rate control

| Hook | Returned behavior |
|---|---|
| `useTimeout(fn, delayMs)` | Schedules once now; owner cleanup cancels it |
| `useInterval(fn, intervalMs)` | Starts a repeating task now; cleanup cancels it |
| `useTween(target, info, goals, callback?)` | Starts an owned Tween wrapper |
| `useDebounce(fn, delayMs)` | Returns a caller that resets pending delayed work |
| `useThrottle(fn, intervalMs)` | Returns a caller that ignores early calls |
| `useBatch(waitMs)` | Returns a queue function that flushes callbacks together |

```lua
local saveSoon = self:useDebounce(saveDraft, 250)

function self:markDirty()
    saveSoon()
end
```

### Local memory and effects

| Hook | Important contract |
|---|---|
| `useRef(initial)` | Returns `{ current = initial }` |
| `useMemo(fn, deps)` | Returns a reader; recomputes when entries in the captured deps table differ |
| `useEffect(fn, deps)` | Returns a runner; invokes prior cleanup before rerunning |
| `useOnce(key, fn)` | Returns a caller; keys are shared within that owner |
| `usePrevious(initial)` | Returns a tracker that yields the previous input |
| `useCache(ttlMs, resolver)` | Returns an argument-identity cache with lazy expiration |
| `useRollback(state, value)` | Returns an apply function; owner cleanup restores the setup-time value |
| `useSpring(initial, stiffness?, damping?)` | Returns `set`, `get`, and `immediate` methods |

`useMemo` and `useEffect` capture the dependency table passed during setup.
Mutate its entries before calling the returned reader or runner; replacing your
local variable with a different table does not change the captured table.

```lua
local deps = { nil }
local runEffect = self:useEffect(function()
    local player = deps[1]
    if not player then
        return
    end

    local connection = player:GetAttributeChangedSignal("Ready"):Connect(refresh)
    return function()
        connection:Disconnect()
    end
end, deps)

function self:observePlayer(player)
    deps[1] = player
    runEffect()
end
```

The effect does not run until `runEffect()` is called. Its final cleanup is
registered with the owner.

### World and collection hooks

| Hook family | Purpose |
|---|---|
| `useRaycast`, `useBlockcast`, `useShapecast`, `useSpherecast`, `useBoxcast` | Return reusable cast functions with optional character tracking |
| `useTouched` | Poll overlap through the shared frame scheduler and emit enter/leave transitions |
| `observeTag`, `useTagged` | Visit existing tagged Instances and track additions/removals |
| `getTagged`, `hasTag` | Read CollectionService directly |

Tracked player filters update when those players spawn or despawn. All helper
connections and shared scheduler jobs are added to owner cleanup.

## AddCleanup closes the ownership gap

Use `AddCleanup` for anything created outside a Flite hook:

```lua
local worker = task.spawn(runWorker)
local connection = workspace.DescendantAdded:Connect(indexDescendant)

self:AddCleanup(function()
    task.cancel(worker)
    connection:Disconnect()
end)
```

Cleanup callbacks should be idempotent and independent. Do not rely on callback
ordering across owner types. If resource B must close before resource A, own
that order inside one cleanup function.

## What `Flite.stop()` guarantees

Repeated `start()` calls while running and repeated `stop()` calls while
stopped are no-ops.

On the server, stop:

1. disconnects framework heartbeat, player, and character listeners;
2. calls each service `onStop`;
3. runs service cleanup callbacks and destroys service-owned state;
4. disconnects network routing; and
5. runs domain cleanup callbacks.

On the client, stop:

1. calls each controller `onStop`;
2. destroys each controller scope and its owned resources;
3. disconnects framework frame and network listeners; and
4. runs domain cleanup callbacks.

Startup options reset after stop. Registrations remain in their runtime
registries, while service state and controller scopes have been destroyed.
Treat stop as terminal teardown for that loaded runtime, not as a hot-reload
mechanism that recreates every registered object.

## Lifecycle failure diagnosis

| Symptom | Likely cause | Correction |
|---|---|---|
| A dependency is unready in `onInit` | Required preparation lives in `onStart` | Move prerequisite work to the dependency's `onInit` |
| Work starts before bootstrap code expects it | A setup-time hook schedules immediately | Register the live action from `onStart` instead |
| Code after `start()` races UI or players | `deferLifecycle` is enabled | Add an explicit readiness boundary or disable deferral |
| Parallel init breaks a consumer | An opted-in owner is not truly independent | Remove `canParallelInit` and declare the dependency |
| Fixed callback spirals after a stall | Callback work itself is too expensive | Reduce work per step; Flite caps dispatch but cannot make it cheap |
| Effect never runs | `useEffect` returns a runner | Call the runner after setting dependency entries |
| Cleanup leaks in Studio tests | Test exits without stopping the owner | Call mount cleanup or `Flite.stop()` in the test teardown |
| Restart uses destroyed state | Stop was treated as hot reload | Reload a fresh runtime instead of reusing registrations |

Continue with [Testing and Debugging](./testing-and-debugging) to assert this
order, [Services](./services) and [Controllers](./controllers) for owner-specific
examples, and the [API Map](./api-overview) for the complete hook inventory.
