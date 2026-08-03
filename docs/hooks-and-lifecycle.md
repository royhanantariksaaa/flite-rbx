---
sidebar_position: 9
---

# Hooks and Lifecycle

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--check" aria-hidden="true"></span> Production / Lifecycle</p>
  <p className="lesson-summary">Order registration, initialization, live work, and teardown so every composed hook has one framework owner.</p>
</div>

## Startup sequence

1. Configure startup options.
2. Load and register services, controllers, and domains.
3. Resolve dependencies and reject cycles.
4. Run initialization in dependency order.
5. Attach runtime lifecycle work and run start callbacks.
6. Release all registered resources during `Flite.stop()`.

## Startup options

| Option | Default | Meaning |
|---|---:|---|
| `deferLifecycle` | `false` | Attaches post-init lifecycle in a spawned task. |
| `parallelInit` | `false` | Runs opted-in dependency-free initialization concurrently. |
| `parallelInitMinCount` | `4` | Minimum eligible count before parallel initialization. |
| `manifestOnly` | `false` | Uses compact service manifests instead of legacy attributes. |

Configure `manifestOnly` before creating services.

## Universal hooks

| Area | Examples |
|---|---|
| Timing | `useTimeout`, `useInterval`, heartbeat and render scheduling. |
| State | `useOnce`, `useMemo`, `usePrevious`. |
| World | Players, local character, tagged Instances, waitable events. |
| Input | Keyboard and gamepad bindings. |
| Cleanup | `AddCleanup` for release callbacks. |

`useOnce` records string keys for the owner's lifetime. Memo/effect dependency
comparisons use value equality for primitives and object identity for tables.

## Stop behavior

Stop is idempotent. It disconnects transport listeners, invokes object stop
callbacks, releases registered cleanup, destroys state resources, and resets
startup options.

## In Crystal Run

The [complete game loop](./project-crystal-run) registers state and networking
during setup, starts its round task in `onStart`, and uses `onStop` plus owned
tag observers to end world work without leaving active pickups.
