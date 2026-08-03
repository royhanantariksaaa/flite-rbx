---
sidebar_position: 9
---

# Hooks and Lifecycle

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
| Timing | `useDelay`, `useInterval`, heartbeat and render scheduling. |
| State | `useOnce`, `useMemo`, `usePrevious`. |
| World | Players, local character, tagged Instances, waitable events. |
| Input | Keyboard and gamepad bindings. |
| Cleanup | `AddCleanup` for callbacks and destroyable resources. |

`useOnce` caches through an identity-safe argument trie. Dependency comparisons
distinguish object identity from structurally similar tables.

## Stop behavior

Stop is idempotent. It disconnects shared schedulers, invokes object stop
callbacks, releases state, destroys domain proxies, and clears framework-owned
registries so a stale handle cannot continue receiving work.
