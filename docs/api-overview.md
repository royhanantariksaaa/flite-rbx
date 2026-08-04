---
title: API Map
description: Navigate Flite's root, Service, Controller, State, networking, lifecycle, and persistence APIs by environment and responsibility.
---

# Flite API Map

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Reference / Start here</p>
  <p className="lesson-summary">Choose the environment and owner before choosing a hook. Flite's API is broad because services and controllers compose state, networking, lifecycle, world, and utility capabilities.</p>
</div>

## Choose a surface

<div className="reference-switchboard">
  <a href="/flite-rbx/api/Flite/"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span><span><strong>Flite</strong><br/><small>Register modules, configure startup, build contracts, and control runtime.</small></span><span>Root module</span></a>
  <a href="/flite-rbx/api/Service/"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span><span><strong>Service</strong><br/><small>Own server state, methods, signals, persistence, players, and world hooks.</small></span><span>Server</span></a>
  <a href="/flite-rbx/api/Controller/"><span className="streamline-icon streamline-icon--play" aria-hidden="true"></span><span><strong>Controller</strong><br/><small>Own client state adapters, UI, input, sound, and render lifecycle.</small></span><span>Client</span></a>
  <a href="/flite-rbx/api/MapState/"><span className="streamline-icon streamline-icon--check" aria-hidden="true"></span><span><strong>State families</strong><br/><small>Read each concrete server state API and its replication contract.</small></span><span>Server</span></a>
</div>

## Root registration and runtime

| API | Environment | Purpose |
|---|---|---|
| `createService(name, setup)` | server | Register one server-owned singleton. |
| `createController(name, setup)` | client | Register one client-owned singleton. |
| `createDomain(name, setup)` | both | Register shared domain logic. |
| `loadModules(folder)` | both | Require descendant modules in full-name order. |
| `getService(name)` | client | Resolve or hydrate a service proxy. |
| `getDomain(name)` | client | Resolve or hydrate a domain proxy. |
| `configure(options)` | both | Store startup options before `start`. |
| `start(options?)` | both | Attach transport and run dependency-ordered lifecycle. |
| `stop()` | both | Run teardown once and reset runtime options. |

`StartOptions` supports `deferLifecycle`, `parallelInit`, `manifestOnly`, and
`parallelInitMinCount`.

## Contracts, errors, and permissions

| API | Purpose |
|---|---|
| `contract(definition)` | Mark a reusable contract definition. |
| `error(code, message, details?)` | Create a serializable structured framework error. |
| `CancelToken` | Create client request cancellation tokens. |
| `Errors` | Access canonical framework error codes. |
| `perm.allowAll()` / `deny()` | Build explicit unconditional policies. |
| `perm.team()` / `groupRank()` / `userIds()` | Build identity policies. |
| `perm.custom()` / `any()` / `all()` / `negate()` | Compose policy logic. |

An exposed method config accepts `args`, `returns`, `contract`, `rateLimit`,
`onSpam`, `allow`, and `middleware`. The callback receives service, player,
method arguments, then a trailing `RequestContext`.

## Service capability map

| Responsibility | APIs |
|---|---|
| State | `useMapState`, `useValueState`, `useChannelState`, `useComputedState`, `useGlobalValue` |
| Signals | `useSignal`, `useUnreliableSignal`, `useGlobalSignal` |
| Networking | `expose`, `useMiddleware`, `useRateLimit` |
| Dependencies | `useDependency` |
| Persistence | `usePersistent`, `onPlayerReady`, `onPlayerSessionEnd` |
| Lifecycle | `onInit`, `onStart`, `onStop`, `beforeServerShutdown`, `AddCleanup` |
| Players | `onPlayerAdded`, `onPlayerRemoving`, `onPlayerSpawned`, `onPlayerDespawned` |
| Frames | `onHeartbeat`, `onHeartbeatFixed` |
| World | `observeTag`, `useTagged`, `getTagged`, `hasTag`, `useRaycast`, `useBlockcast`, `useShapecast`, `useSpherecast`, `useBoxcast`, `useTouched` |
| Utilities | `useTimeout`, `useInterval`, `useTween`, `useDebounce`, `useThrottle`, `useRef`, `useMemo`, `useEffect`, `useBatch`, `useRollback`, `useSpring`, `useCache`, `useOnce`, `usePrevious`, `useTransaction` |

## Controller capability map

| Responsibility | APIs |
|---|---|
| Dependencies | `useController`, `useService`, `useDomain` |
| Replicated state | `useServiceState` |
| Lifecycle | `onInit`, `onStart`, `onStop`, `AddCleanup`, `getPlayerGui` |
| Frames | `onHeartbeat`, `onHeartbeatFixed`, `onRenderStepped`, `onRenderSteppedFixed` |
| Input | `useKey`, `useButton` |
| Players | `usePlayers`, `useCharacter`, `useLocalCharacter` |
| World | `observeTag`, `useTagged`, `getTagged`, `hasTag`, `useRaycast`, `useBlockcast`, `useShapecast`, `useSpherecast`, `useBoxcast`, `useTouched` |
| Client integrations | `useTheme`, `useWaitFor`, `useSound` |
| Utilities | `useTimeout`, `useInterval`, `useTween`, `useDebounce`, `useThrottle`, `useRef`, `useMemo`, `useEffect`, `useBatch`, `useRollback`, `useSpring`, `useCache`, `useOnce`, `usePrevious` |

Controller contexts are Weave scopes with Flite extensions. Their state,
effects, Instances, and registered cleanup share one lifetime.

## State families

| Family | Owner and replication |
|---|---|
| [`MapState`](/flite-rbx/api/MapState/) | Server keyed state, optimized for per-player values and replicated to each affected client. |
| [`ValueState`](/flite-rbx/api/ValueState/) | One server scalar replicated to every client. |
| [`ChannelState`](/flite-rbx/api/ChannelState/) | Server state replicated only to subscribed players. |
| [`ComputedState`](/flite-rbx/api/ComputedState/) | Server derived state with optional replication. |
| [`GlobalValueState`](/flite-rbx/api/GlobalValueState/) | Cross-server value coordinated through MemoryStore and MessagingService. |
| Client proxy state | Weave state hydrated from replicated service metadata. |

Server states compose local `fire`, `connect`, and lifecycle behavior through
the state signal facade. Client proxy state exposes Weave `Get`, `Peek`, and
tracked rendering behavior.

## Request context

The trailing `RequestContext` exposes `player`, `scope`, `method`, metadata,
timeout data, `elapsedMs`, `remainingMs`, `isTimedOut`, `isCanceled`,
`assertActive`, `error`, and `pushProgress`.

Use it for work that can be canceled, timed out, or streamed. Keep ordinary
fast request handlers simple.

## Advanced server modules

The Flite ModuleScript includes server modules such as
`Flite.Server.DataStoreWrapper`. `usePersistent` accepts a compatible store and
wires selected `MapState` fields into player sessions. These modules are
documented in [Persistence](./persistence) because they are server
infrastructure, not root registration APIs.

## Learn the behavior behind the signatures

- [Services](./services), [Controllers](./controllers), and [Domains](./domains) for ownership.
- [Networking and Contracts](./networking) for validation order and request context.
- [Reactive State](./state) for server and client state semantics.
- [Persistence](./persistence) for store creation and session wiring.
- [Hooks and Lifecycle](./hooks-and-lifecycle) for startup and teardown.
- [Crystal Run](./project-crystal-run) for the complete authoritative game loop.
