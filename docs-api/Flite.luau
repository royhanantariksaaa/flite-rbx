--!strict

-- This file is a documentation facade. GitHub Actions passes `--code docs-api`
-- to Moonwave so generated signatures stay explicit without adding stubs to
-- the shipped runtime.

--[=[
	@class Flite

	Root registration, runtime, validation, permission, error, and cancellation
	API. Require this module from `ReplicatedStorage.Libraries.Flite`.
]=]
local Flite = {}

--[=[
	@class Service

	Server-owned singleton composed during `Flite.createService`. Service setup
	owns authority, replicated state, network endpoints, persistence, lifecycle,
	world queries, and cleanup.
]=]
local Service = {}

--[=[
	@class Controller

	Client-owned singleton backed by a Weave scope. The methods below are Flite's
	controller extensions; ordinary Weave scope methods are available as well.
]=]
local Controller = {}

--[=[
	@class Domain

	Shared deterministic rule surface. Setup methods register prediction and
	authoritative execution; hydrated proxies also expose local domain events.
]=]
local Domain = {}

--[=[
	@class RequestContext

	Trailing server callback context for request identity, deadline,
	cancellation, structured errors, and streamed progress.
]=]
local RequestContext = {}

--[=[
	@class CancelToken

	Client-owned cooperative cancellation token accepted as the final argument
	of an exposed service or domain call.
]=]
local CancelToken = {}

--[=[
	@class Signal

	Reliable or unreliable service event. Server signals own local listeners and
	network delivery; client proxies expose subscription and `fireServer`.
]=]
local Signal = {}

--[=[
	@class MapState

	Keyed server state with a fallback value. Player keys use dense slots and
	replicate only to the affected player; non-Player keys remain server-local.
]=]
local MapState = {}

--[=[
	@class ValueState

	One server scalar replicated to every client.
]=]
local ValueState = {}

--[=[
	@class ChannelState

	One server scalar replicated only to subscribed players.
]=]
local ChannelState = {}

--[=[
	@class ComputedState

	Read-only scalar or keyed value derived from explicit state dependencies.
	Replication is opt-in.
]=]
local ComputedState = {}

--[=[
	@class GlobalValueState

	Cross-server scalar coordinated through MemoryStoreService and
	MessagingService, with a local cache and optional client replication.
]=]
local GlobalValueState = {}

-- Root API

--[=[
	@prop CancelToken table
	@within Flite
	@readonly

	Cancellation token constructor table. Call `Flite.CancelToken.new()`.
]=]
Flite.CancelToken = CancelToken

--[=[
	@prop Errors table
	@within Flite
	@readonly

	Canonical structured error codes including validation, permission, rate
	limit, timeout, cancellation, lookup, and server failures.
]=]
Flite.Errors = {}

--[=[
	@prop perm table
	@within Flite
	@readonly

	Permission builders: `allowAll`, `deny`, `team`, `groupRank`, `userIds`,
	`custom`, `any`, `all`, and `negate`.
]=]
Flite.perm = {}

--[=[
	Registers a server service and runs its setup callback immediately.
]=]
function Flite.createService(name: string, setup: (Service) -> ()): Service return Service end

--[=[
	Registers a client controller and runs its setup callback immediately.
]=]
function Flite.createController(name: string, setup: (Controller) -> ()): Controller return Controller end

--[=[
	Registers shared domain logic on the current runtime side.
]=]
function Flite.createDomain(name: string, setup: (Domain) -> ()): Domain return Domain end

--[=[
	Requires descendant ModuleScripts in deterministic full-name order.
]=]
function Flite.loadModules(folder: Instance?): number return 0 end

--[=[
	Returns or hydrates a client service proxy from replicated metadata.
]=]
function Flite.getService(name: string): any return nil end

--[=[
	Returns or hydrates a client domain proxy and its optional prediction body.
]=]
function Flite.getDomain(name: string): Domain return Domain end

--[=[
	Merges startup options before `start`; configure manifest mode before service registration.
]=]
function Flite.configure(options: { [string]: any }) end

--[=[
	Attaches transport and runs dependency-ordered service or controller lifecycle.
]=]
function Flite.start(options: { [string]: any }?) end

--[=[
	Performs terminal teardown for the loaded runtime. Repeated calls are no-ops.
]=]
function Flite.stop() end

--[=[
	Shallow-clones and marks an args/returns definition as a reusable contract.
]=]
function Flite.contract(definition: { [string]: any }): { [string]: any } return definition end

--[=[
	Creates a serializable structured framework error.
]=]
function Flite.error(code: string, message: string, details: any?): any return nil end

-- RequestContext

--[=[
	@prop player Player
	@within RequestContext
	@readonly
	Requesting player.
]=]
RequestContext.player = nil :: any
--[=[
	@prop scope string
	@within RequestContext
	@readonly
	Service or domain name.
]=]
RequestContext.scope = ""
--[=[
	@prop method string
	@within RequestContext
	@readonly
	Exposed method name.
]=]
RequestContext.method = ""
--[=[
	@prop metadata any
	@within RequestContext
	@readonly
	Framework request metadata.
]=]
RequestContext.metadata = nil :: any
--[=[
	@prop timeoutMs number?
	@within RequestContext
	@readonly
	Server deadline in milliseconds.
]=]
RequestContext.timeoutMs = nil :: number?

--[=[
	Returns elapsed request time in milliseconds.
]=]
function RequestContext:elapsedMs(): number return 0 end
--[=[
	Returns milliseconds until the deadline, or nil when no deadline exists.
]=]
function RequestContext:remainingMs(): number? return nil end
--[=[
	Reports whether the deadline has elapsed.
]=]
function RequestContext:isTimedOut(): boolean return false end
--[=[
	Reports cancellation or timeout state.
]=]
function RequestContext:isCanceled(): boolean return false end
--[=[
	Returns true while active, or false plus a structured timeout/cancellation error.
]=]
function RequestContext:assertActive(): (boolean, any?) return true, nil end
--[=[
	Creates a structured framework error without throwing.
]=]
function RequestContext:error(code: string, message: string, details: any?): any return nil end
--[=[
	Streams one transient progress payload to client observers.
]=]
function RequestContext:pushProgress(payload: any) end

-- CancelToken

--[=[
	@prop id string
	@within CancelToken
	@readonly
	Unique transport token id.
]=]
CancelToken.id = ""

--[=[
	Creates an active cancellation token.
]=]
function CancelToken.new(): CancelToken return CancelToken end
--[=[
	Returns whether cancellation has occurred.
]=]
function CancelToken:isCancelled(): boolean return false end
--[=[
	Returns the first cancellation reason.
]=]
function CancelToken:getReason(): any return nil end
--[=[
	Subscribes once to cancellation and returns an unsubscribe function.
]=]
function CancelToken:onCancel(callback: (any?) -> ()): () -> () return function() end end
--[=[
	Cancels once and retains the first reason.
]=]
function CancelToken:cancel(reason: any?) end

-- Service composition

--[=[
	@prop Name string
	@within Service
	@readonly
	Registered service name.
]=]
Service.Name = ""

--[=[
	Owns an arbitrary cleanup callback.
]=]
function Service:AddCleanup(callback: () -> ()) end

--[=[
	Creates one keyed MapState or a dictionary of MapStates.
]=]
function Service:useMapState(nameOrDefaults: string | { [string]: any }, defaultValue: any?): any return MapState end
--[=[
	Creates one replicated scalar ValueState or a dictionary of ValueStates.
]=]
function Service:useValueState(nameOrDefaults: string | { [string]: any }, defaultValue: any?): any return ValueState end
--[=[
	Creates one subscriber-scoped ChannelState or a dictionary of ChannelStates.
]=]
function Service:useChannelState(nameOrDefaults: string | { [string]: any }, defaultValue: any?): any return ChannelState end
--[=[
	Creates read-only state derived from explicit dependencies.
]=]
function Service:useComputedState(name: string, dependencies: { any }, compute: (...any) -> any, options: { replicate: boolean? }?): ComputedState return ComputedState end
--[=[
	Creates a MemoryStore and MessagingService coordinated scalar.
]=]
function Service:useGlobalValue(name: string, defaultValue: any?): GlobalValueState return GlobalValueState end

--[=[
	Creates one reliable service signal or a dictionary of reliable signals.
]=]
function Service:useSignal(nameOrNames: string | { string }, schema: { any }?): any return Signal end
--[=[
	Creates one unreliable service signal or a dictionary of unreliable signals.
]=]
function Service:useUnreliableSignal(nameOrNames: string | { string }, schema: { any }?): any return Signal end
--[=[
	Creates a process-local signal shared by service registrations.
]=]
function Service:useGlobalSignal(name: string): Signal return Signal end

--[=[
	Declares a service or server-domain dependency and returns a lazy bound proxy.
]=]
function Service:useDependency(name: string): any return nil end
--[=[
	Installs service-wide request middleware.
]=]
function Service:useMiddleware(middleware: any) end
--[=[
	Exposes an implemented method, signal, or callback to clients with optional policy.
]=]
function Service:expose(nameOrNames: string | { string }, configOrCallback: any?, callback: any?) end
--[=[
	Creates a reusable per-player sliding-window predicate.
]=]
function Service:useRateLimit(key: string, limit: number, windowMs: number): (Player) -> boolean return function() return true end end
--[=[
	Creates a guarded read-transform-write helper for keyed state.
]=]
function Service:useTransaction(state: any): (Player, (any) -> any?) -> () return function() end end

--[=[
	Connects selected MapState fields to a compatible persistent store.
]=]
function Service:usePersistent(store: any, fields: { string }?) end
--[=[
	Registers a callback after a player persistence session is ready.
]=]
function Service:onPlayerReady(callback: (profile: any, player: Player, data: { [string]: any }) -> ()) end
--[=[
	Registers a callback before a player persistence session ends.
]=]
function Service:onPlayerSessionEnd(callback: (profile: any, player: Player, data: { [string]: any }, reason: string?) -> ()) end

--[=[
	Registers dependency-ordered initialization.
]=]
function Service:onInit(callback: () -> ()) end
--[=[
	Registers work after initialization completes.
]=]
function Service:onStart(callback: () -> ()) end
--[=[
	Registers explicit runtime teardown.
]=]
function Service:onStop(callback: () -> ()) end
--[=[
	Registers Roblox BindToClose work.
]=]
function Service:beforeServerShutdown(callback: (reason: string?) -> ()) end
--[=[
	Registers player join handling and visits existing players after startup.
]=]
function Service:onPlayerAdded(callback: (player: Player) -> ()) end
--[=[
	Registers player removal handling.
]=]
function Service:onPlayerRemoving(callback: (player: Player) -> ()) end
--[=[
	Registers character spawn handling and visits existing characters after startup.
]=]
function Service:onPlayerSpawned(callback: (player: Player, character: Model) -> ()) end
--[=[
	Registers character removal handling.
]=]
function Service:onPlayerDespawned(callback: (player: Player, character: Model) -> ()) end
--[=[
	Registers variable-step server Heartbeat work.
]=]
function Service:onHeartbeat(callback: (deltaTime: number) -> ()) end
--[=[
	Registers fixed-step server Heartbeat work with eight-step catch-up protection.
]=]
function Service:onHeartbeatFixed(fixedDeltaTime: number, callback: (deltaTime: number) -> ()) end

-- Controller composition

--[=[
	@prop Name string
	@within Controller
	@readonly
	Registered controller name.
]=]
Controller.Name = ""
--[=[
	@prop playerGui PlayerGui?
	@within Controller
	Cached local PlayerGui when available.
]=]
Controller.playerGui = nil :: any

--[=[
	Owns an arbitrary callback through the controller's Weave scope.
]=]
function Controller:AddCleanup(callback: () -> ()) end
--[=[
	Resolves and caches Players.LocalPlayer.PlayerGui, optionally waiting.
]=]
function Controller:getPlayerGui(timeout: number?): PlayerGui? return nil end
--[=[
	Declares another controller dependency for client startup ordering.
]=]
function Controller:useController(name: string): Controller return Controller end
--[=[
	Returns a lazy client proxy to a server service.
]=]
function Controller:useService(name: string): any return nil end
--[=[
	Validates and returns one replicated Weave state, optionally observing it.
]=]
function Controller:useServiceState(target: string | any, field: string, callback: ((any, any) -> ())?): any return nil end
--[=[
	Returns a lazy hydrated domain proxy.
]=]
function Controller:useDomain(name: string): Domain return Domain end

--[=[
	Registers dependency-ordered controller initialization.
]=]
function Controller:onInit(callback: () -> ()) end
--[=[
	Registers work after controller initialization.
]=]
function Controller:onStart(callback: () -> ()) end
--[=[
	Registers explicit work before the controller scope is destroyed.
]=]
function Controller:onStop(callback: () -> ()) end
--[=[
	Registers variable-step client Heartbeat work.
]=]
function Controller:onHeartbeat(callback: (deltaTime: number) -> ()) end
--[=[
	Registers fixed-step client Heartbeat work.
]=]
function Controller:onHeartbeatFixed(fixedDeltaTime: number, callback: (deltaTime: number) -> ()) end
--[=[
	Registers variable-step RenderStepped work.
]=]
function Controller:onRenderStepped(callback: (deltaTime: number) -> ()) end
--[=[
	Registers fixed-step RenderStepped work.
]=]
function Controller:onRenderSteppedFixed(fixedDeltaTime: number, callback: (deltaTime: number) -> ()) end

--[=[
	Binds a keyboard key until controller scope destruction.
]=]
function Controller:useKey(key: Enum.KeyCode, onPressed: (() -> ())?, onReleased: (() -> ())?) end
--[=[
	Binds a gamepad button until controller scope destruction.
]=]
function Controller:useButton(button: Enum.KeyCode, onPressed: (() -> ())?, onReleased: (() -> ())?) end
--[=[
	Observes one Player character, including its existing character.
]=]
function Controller:useCharacter(player: Player, onAdded: (Model, Player) -> (), onRemoving: ((Model, Player) -> ())?) end
--[=[
	Observes the local player's character.
]=]
function Controller:useLocalCharacter(onAdded: (Model, Player) -> (), onRemoving: ((Model, Player) -> ())?) end
--[=[
	Invokes a callback now and whenever the Players list changes.
]=]
function Controller:usePlayers(callback: () -> ()) end
--[=[
	Applies a WeaveKit theme preset.
]=]
function Controller:useTheme(preset: { [string]: any }) end
--[=[
	Waits for a named ReplicatedStorage BindableEvent.
]=]
function Controller:useWaitFor(name: string, timeout: number?) end
--[=[
	Creates an owned Sound under workspace.CurrentCamera.
]=]
function Controller:useSound(soundId: string, props: { [string]: any }?): any return nil end

-- Domain composition and proxy events

--[=[
	@prop Name string
	@within Domain
	@readonly
	Registered domain name.
]=]
Domain.Name = ""

--[=[
	Owns a domain cleanup callback run by `Flite.stop()`.
]=]
function Domain:AddCleanup(callback: () -> ()) end
--[=[
	Declares and lazily resolves another domain.
]=]
function Domain:useDependency(name: string): Domain return Domain end
--[=[
	Registers a shared predicted and authoritative method with optional request policy.
]=]
function Domain:expose(name: string, configOrCallback: any, callback: any?) end
--[=[
	Emits a process-local domain event from a hydrated proxy.
]=]
function Domain:emit(name: string, payload: any?) end
--[=[
	Subscribes to a process-local domain event and returns unsubscribe.
]=]
function Domain:on(name: string, callback: (any?) -> ()): () -> () return function() end end

-- Universal owner hooks. These signatures are repeated on each owner because
-- they are composed onto Service, Controller, and Domain setup contexts.

--[=[
	Schedules one owned delayed callback immediately.
]=]
function Service:useTimeout(callback: () -> (), delayMs: number): thread return task.spawn(function() end) end
--[=[
	Starts one owned interval immediately.
]=]
function Service:useInterval(callback: () -> (), intervalMs: number): thread return task.spawn(function() end) end
--[=[
	Starts an owned tween wrapper.
]=]
function Service:useTween(target: any, info: TweenInfo, goals: { [string]: any }, callback: (() -> ())?): any return nil end
--[=[
	Returns a debounced caller.
]=]
function Service:useDebounce(callback: (...any) -> (), delayMs: number): (...any) -> () return function() end end
--[=[
	Returns a throttled caller.
]=]
function Service:useThrottle(callback: (...any) -> (), intervalMs: number): (...any) -> () return function() end end
--[=[
	Returns a mutable `{ current }` reference.
]=]
function Service:useRef(initialValue: any?): { current: any? } return { current = initialValue } end
--[=[
	Returns a dependency-compared memo reader.
]=]
function Service:useMemo(resolver: () -> any, dependencies: { any }): () -> any return resolver end
--[=[
	Returns an effect runner and owns its final cleanup.
]=]
function Service:useEffect(effect: () -> (() -> ())?, dependencies: { any }): () -> () return function() end end
--[=[
	Returns a callback queue that flushes after the wait window.
]=]
function Service:useBatch(waitMs: number): ((() -> ()) -> ()) return function() end end
--[=[
	Returns an apply function and restores the setup-time value on cleanup.
]=]
function Service:useRollback(state: any, restoreValue: any): () -> () return function() end end
--[=[
	Returns a frame-scheduled numeric spring control.
]=]
function Service:useSpring(initialValue: number, stiffness: number?, damping: number?): any return nil end
--[=[
	Returns an argument-identity cache with lazy TTL expiration.
]=]
function Service:useCache(ttlMs: number, resolver: (...any) -> any): (...any) -> any return resolver end
--[=[
	Returns a caller that runs once per string key for this owner.
]=]
function Service:useOnce(key: string, callback: () -> ()): () -> () return callback end
--[=[
	Returns a reusable previous-value tracker.
]=]
function Service:usePrevious(initialValue: any): (any) -> any return function() return nil end end
--[=[
	Returns a reusable workspace raycast function.
]=]
function Service:useRaycast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable workspace blockcast function.
]=]
function Service:useBlockcast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable shape or sphere cast function.
]=]
function Service:useShapecast(shape: any, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable spherecast function.
]=]
function Service:useSpherecast(radius: number, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable boxcast function.
]=]
function Service:useBoxcast(size: Vector3, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns shared-scheduler overlap enter/leave events.
]=]
function Service:useTouched(target: Instance | (() -> CFrame), radius: number?, params: OverlapParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Visits existing tagged Instances and observes add/remove transitions.
]=]
function Service:observeTag(tag: string, callback: (Instance, boolean) -> ()) end
--[=[
	Splits tagged Instance transitions into add and optional remove callbacks.
]=]
function Service:useTagged(tag: string, onAdded: (Instance) -> (), onRemoved: ((Instance) -> ())?) end
--[=[
	Returns CollectionService instances for a tag.
]=]
function Service:getTagged(tag: string): { Instance } return {} end
--[=[
	Checks CollectionService membership.
]=]
function Service:hasTag(instance: Instance, tag: string): boolean return false end

--[=[
	Schedules one owned delayed callback immediately.
]=]
function Controller:useTimeout(callback: () -> (), delayMs: number): thread return task.spawn(function() end) end
--[=[
	Starts one owned interval immediately.
]=]
function Controller:useInterval(callback: () -> (), intervalMs: number): thread return task.spawn(function() end) end
--[=[
	Starts an owned tween wrapper.
]=]
function Controller:useTween(target: any, info: TweenInfo, goals: { [string]: any }, callback: (() -> ())?): any return nil end
--[=[
	Returns a debounced caller.
]=]
function Controller:useDebounce(callback: (...any) -> (), delayMs: number): (...any) -> () return function() end end
--[=[
	Returns a throttled caller.
]=]
function Controller:useThrottle(callback: (...any) -> (), intervalMs: number): (...any) -> () return function() end end
--[=[
	Returns a mutable `{ current }` reference.
]=]
function Controller:useRef(initialValue: any?): { current: any? } return { current = initialValue } end
--[=[
	Returns a dependency-compared memo reader.
]=]
function Controller:useMemo(resolver: () -> any, dependencies: { any }): () -> any return resolver end
--[=[
	Returns an effect runner and owns its final cleanup.
]=]
function Controller:useEffect(effect: () -> (() -> ())?, dependencies: { any }): () -> () return function() end end
--[=[
	Returns a callback queue that flushes after the wait window.
]=]
function Controller:useBatch(waitMs: number): ((() -> ()) -> ()) return function() end end
--[=[
	Returns an apply function and restores the setup-time value on cleanup.
]=]
function Controller:useRollback(state: any, restoreValue: any): () -> () return function() end end
--[=[
	Returns a frame-scheduled numeric spring control.
]=]
function Controller:useSpring(initialValue: number, stiffness: number?, damping: number?): any return nil end
--[=[
	Returns an argument-identity cache with lazy TTL expiration.
]=]
function Controller:useCache(ttlMs: number, resolver: (...any) -> any): (...any) -> any return resolver end
--[=[
	Returns a caller that runs once per string key for this owner.
]=]
function Controller:useOnce(key: string, callback: () -> ()): () -> () return callback end
--[=[
	Returns a reusable previous-value tracker.
]=]
function Controller:usePrevious(initialValue: any): (any) -> any return function() return nil end end
--[=[
	Returns a reusable workspace raycast function.
]=]
function Controller:useRaycast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable workspace blockcast function.
]=]
function Controller:useBlockcast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable shape or sphere cast function.
]=]
function Controller:useShapecast(shape: any, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable spherecast function.
]=]
function Controller:useSpherecast(radius: number, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable boxcast function.
]=]
function Controller:useBoxcast(size: Vector3, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns shared-scheduler overlap enter/leave events.
]=]
function Controller:useTouched(target: Instance | (() -> CFrame), radius: number?, params: OverlapParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Visits existing tagged Instances and observes add/remove transitions.
]=]
function Controller:observeTag(tag: string, callback: (Instance, boolean) -> ()) end
--[=[
	Splits tagged Instance transitions into add and optional remove callbacks.
]=]
function Controller:useTagged(tag: string, onAdded: (Instance) -> (), onRemoved: ((Instance) -> ())?) end
--[=[
	Returns CollectionService instances for a tag.
]=]
function Controller:getTagged(tag: string): { Instance } return {} end
--[=[
	Checks CollectionService membership.
]=]
function Controller:hasTag(instance: Instance, tag: string): boolean return false end

--[=[
	Schedules one owned delayed callback immediately.
]=]
function Domain:useTimeout(callback: () -> (), delayMs: number): thread return task.spawn(function() end) end
--[=[
	Starts one owned interval immediately.
]=]
function Domain:useInterval(callback: () -> (), intervalMs: number): thread return task.spawn(function() end) end
--[=[
	Starts an owned tween wrapper.
]=]
function Domain:useTween(target: any, info: TweenInfo, goals: { [string]: any }, callback: (() -> ())?): any return nil end
--[=[
	Returns a debounced caller.
]=]
function Domain:useDebounce(callback: (...any) -> (), delayMs: number): (...any) -> () return function() end end
--[=[
	Returns a throttled caller.
]=]
function Domain:useThrottle(callback: (...any) -> (), intervalMs: number): (...any) -> () return function() end end
--[=[
	Returns a mutable `{ current }` reference.
]=]
function Domain:useRef(initialValue: any?): { current: any? } return { current = initialValue } end
--[=[
	Returns a dependency-compared memo reader.
]=]
function Domain:useMemo(resolver: () -> any, dependencies: { any }): () -> any return resolver end
--[=[
	Returns an effect runner and owns its final cleanup.
]=]
function Domain:useEffect(effect: () -> (() -> ())?, dependencies: { any }): () -> () return function() end end
--[=[
	Returns a callback queue that flushes after the wait window.
]=]
function Domain:useBatch(waitMs: number): ((() -> ()) -> ()) return function() end end
--[=[
	Returns an apply function and restores the setup-time value on cleanup.
]=]
function Domain:useRollback(state: any, restoreValue: any): () -> () return function() end end
--[=[
	Returns a frame-scheduled numeric spring control.
]=]
function Domain:useSpring(initialValue: number, stiffness: number?, damping: number?): any return nil end
--[=[
	Returns an argument-identity cache with lazy TTL expiration.
]=]
function Domain:useCache(ttlMs: number, resolver: (...any) -> any): (...any) -> any return resolver end
--[=[
	Returns a caller that runs once per string key for this owner.
]=]
function Domain:useOnce(key: string, callback: () -> ()): () -> () return callback end
--[=[
	Returns a reusable previous-value tracker.
]=]
function Domain:usePrevious(initialValue: any): (any) -> any return function() return nil end end
--[=[
	Returns a reusable workspace raycast function.
]=]
function Domain:useRaycast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable workspace blockcast function.
]=]
function Domain:useBlockcast(params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable shape or sphere cast function.
]=]
function Domain:useShapecast(shape: any, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable spherecast function.
]=]
function Domain:useSpherecast(radius: number, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns a reusable boxcast function.
]=]
function Domain:useBoxcast(size: Vector3, params: RaycastParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Returns shared-scheduler overlap enter/leave events.
]=]
function Domain:useTouched(target: Instance | (() -> CFrame), radius: number?, params: OverlapParams?, trackPlayers: { Player }?): any return nil end
--[=[
	Visits existing tagged Instances and observes add/remove transitions.
]=]
function Domain:observeTag(tag: string, callback: (Instance, boolean) -> ()) end
--[=[
	Splits tagged Instance transitions into add and optional remove callbacks.
]=]
function Domain:useTagged(tag: string, onAdded: (Instance) -> (), onRemoved: ((Instance) -> ())?) end
--[=[
	Returns CollectionService instances for a tag.
]=]
function Domain:getTagged(tag: string): { Instance } return {} end
--[=[
	Checks CollectionService membership.
]=]
function Domain:hasTag(instance: Instance, tag: string): boolean return false end

-- Signal

--[=[
	Fires local server listeners only.
]=]
function Signal:fire(...: any) end
--[=[
	Fires one client only.
]=]
function Signal:fireClient(player: Player, ...: any) end
--[=[
	Fires every client only.
]=]
function Signal:fireAllClients(...: any) end
--[=[
	Fires one client and local server listeners.
]=]
function Signal:fireClientAndLocal(player: Player, ...: any) end
--[=[
	Fires every client and local server listeners.
]=]
function Signal:fireAll(...: any) end
--[=[
	Subscribes a persistent local listener.
]=]
function Signal:connect(callback: (...any) -> ()): any return nil end
--[=[
	Subscribes a listener that disconnects before its first dispatch.
]=]
function Signal:once(callback: (...any) -> ()): any return nil end
--[=[
	Yields for the next local dispatch and returns its arguments.
]=]
function Signal:wait(): ...any return end
--[=[
	Fires an explicitly exposed signal from a client proxy to the server.
]=]
function Signal:fireServer(...: any) end
--[=[
	Releases local signal resources.
]=]
function Signal:destroy() end

-- MapState

--[=[
	@prop isState boolean
	@within MapState
	@readonly
	State marker used by Flite metadata.
]=]
MapState.isState = true
--[=[
	Changes the fallback for every unassigned key.
]=]
function MapState:setDefault(value: any) end
--[=[
	Stores an explicit override for one key.
]=]
function MapState:set(key: any, value: any) end
--[=[
	Deprecated alias of `set`.
]=]
function MapState:setFor(key: any, value: any) end
--[=[
	Writes one value to every explicit override matching the predicate.
]=]
function MapState:setFilter(predicate: (any, any) -> boolean, value: any) end
--[=[
	Returns an explicit override or the current fallback.
]=]
function MapState:get(key: any): any return nil end
--[=[
	Deprecated alias of `get`.
]=]
function MapState:getFor(key: any): any return nil end
--[=[
	Returns an iterator over explicit overrides only.
]=]
function MapState:getEach(): any return nil end
--[=[
	Removes one override and reveals the fallback.
]=]
function MapState:clear(key: any) end
--[=[
	Deprecated alias of `clear`.
]=]
function MapState:clearFor(key: any) end
--[=[
	Removes every override and broadcasts the fallback.
]=]
function MapState:clearAll() end
--[=[
	Defers the current key value, then observes changes; returns cleanup.
]=]
function MapState:observe(key: any, callback: (any, any) -> ()): () -> () return function() end end
--[=[
	Subscribes to subsequent changes across all keys.
]=]
function MapState:connect(callback: (any, any, any?) -> ()): any return nil end
--[=[
	Subscribes to one subsequent change.
]=]
function MapState:once(callback: (any, any, any?) -> ()): any return nil end
--[=[
	Yields for the next change.
]=]
function MapState:wait(): ...any return end
--[=[
	Fires local listeners without changing storage.
]=]
function MapState:fire(...: any) end
--[=[
	Fires one client without changing storage.
]=]
function MapState:fireClient(player: Player, ...: any) end
--[=[
	Fires all clients without changing storage.
]=]
function MapState:fireAllClients(...: any) end
--[=[
	Fires one client and local listeners without changing storage.
]=]
function MapState:fireClientAndLocal(player: Player, ...: any) end
--[=[
	Fires all clients and local listeners without changing storage.
]=]
function MapState:fireAll(...: any) end
--[=[
	Releases slots, observers, registry membership, and signal resources.
]=]
function MapState:destroy() end

-- ValueState

--[=[
	@prop isState boolean
	@within ValueState
	@readonly
	State marker used by Flite metadata.
]=]
ValueState.isState = true
--[=[
	Writes and broadcasts the scalar.
]=]
function ValueState:set(value: any) end
--[=[
	Returns the current scalar.
]=]
function ValueState:get(): any return nil end
--[=[
	Defers the current value, then observes changes; returns cleanup.
]=]
function ValueState:observe(callback: (any, any) -> ()): () -> () return function() end end
--[=[
	Subscribes to subsequent changes.
]=]
function ValueState:connect(callback: (any, any) -> ()): any return nil end
--[=[
	Subscribes to one subsequent change.
]=]
function ValueState:once(callback: (any, any) -> ()): any return nil end
--[=[
	Yields for the next change.
]=]
function ValueState:wait(): ...any return end
--[=[
	Fires local listeners without changing storage.
]=]
function ValueState:fire(...: any) end
--[=[
	Fires one client without changing storage.
]=]
function ValueState:fireClient(player: Player, ...: any) end
--[=[
	Fires all clients without changing storage.
]=]
function ValueState:fireAllClients(...: any) end
--[=[
	Fires one client and local listeners without changing storage.
]=]
function ValueState:fireClientAndLocal(player: Player, ...: any) end
--[=[
	Fires all clients and local listeners without changing storage.
]=]
function ValueState:fireAll(...: any) end
--[=[
	Releases signal resources.
]=]
function ValueState:destroy() end

-- ChannelState

--[=[
	@prop isState boolean
	@within ChannelState
	@readonly
	State marker used by Flite metadata.
]=]
ChannelState.isState = true
--[=[
	Subscribes a player and immediately sends the current scalar.
]=]
function ChannelState:subscribe(player: Player) end
--[=[
	Removes a player from future replication.
]=]
function ChannelState:unsubscribe(player: Player) end
--[=[
	Returns live subscribers and prunes dead Player references.
]=]
function ChannelState:getSubscribers(): { Player } return {} end
--[=[
	Writes the scalar and sends it only to current subscribers.
]=]
function ChannelState:set(value: any) end
--[=[
	Returns the scalar, or the default when a supplied player is unsubscribed.
]=]
function ChannelState:get(player: Player?): any return nil end
--[=[
	Defers the current server value, then observes changes; returns cleanup.
]=]
function ChannelState:observe(callback: (any, any) -> ()): () -> () return function() end end
--[=[
	Subscribes to subsequent server changes.
]=]
function ChannelState:connect(callback: (any, any) -> ()): any return nil end
--[=[
	Subscribes to one subsequent server change.
]=]
function ChannelState:once(callback: (any, any) -> ()): any return nil end
--[=[
	Yields for the next server change.
]=]
function ChannelState:wait(): ...any return end
--[=[
	Fires local listeners without changing storage.
]=]
function ChannelState:fire(...: any) end
--[=[
	Fires one client without changing storage or subscription.
]=]
function ChannelState:fireClient(player: Player, ...: any) end
--[=[
	Fires all clients without changing storage or subscription.
]=]
function ChannelState:fireAllClients(...: any) end
--[=[
	Fires one client and local listeners without changing storage.
]=]
function ChannelState:fireClientAndLocal(player: Player, ...: any) end
--[=[
	Fires all clients and local listeners without changing storage.
]=]
function ChannelState:fireAll(...: any) end
--[=[
	Releases subscribers, registry membership, and signal resources.
]=]
function ChannelState:destroy() end

-- ComputedState

--[=[
	@prop isState boolean
	@within ComputedState
	@readonly
	State marker used by Flite metadata.
]=]
ComputedState.isState = true
--[=[
	Returns the cached scalar or resolves one keyed generator value.
]=]
function ComputedState:get(key: any?): any return nil end
--[=[
	Defers the current result, then observes the selected key; returns cleanup.
]=]
function ComputedState:observe(key: any?, callback: (any, any) -> ()): () -> () return function() end end
--[=[
	Disconnects dependencies and releases caches and signal resources.
]=]
function ComputedState:destroy() end

-- GlobalValueState

--[=[
	@prop isState boolean
	@within GlobalValueState
	@readonly
	State marker used by Flite metadata.
]=]
GlobalValueState.isState = true
--[=[
	Returns the current local cache, which may initially be the default.
]=]
function GlobalValueState:get(): any return nil end
--[=[
	Atomically replaces the backend value and returns a Promise for the result.
]=]
function GlobalValueState:set(value: any): any return nil end
--[=[
	Runs MemoryStore UpdateAsync with the transform and returns a Promise.
]=]
function GlobalValueState:update(transform: (any) -> any): any return nil end
--[=[
	Defers the current cache, then observes applied values; returns cleanup.
]=]
function GlobalValueState:observe(callback: (any, any) -> ()): () -> () return function() end end
--[=[
	Disconnects MessagingService and local replication resources.
]=]
function GlobalValueState:destroy() end

return Flite
