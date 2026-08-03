--!strict

--[=[
	@class Flite

	Typed services, controllers, domains, state, and networking for Roblox.
]=]
local Flite = {}

--[=[
	@class Service

	Server-owned singleton assembled during `createService` setup.
]=]
local Service = {}

--- Declares a dependency on another service or domain.
function Service:use(name: string): any return nil end

--- Exposes a method to clients, with optional validation and policy config.
function Service:expose(nameOrNames: any, configOrCallback: any?, callback: any?) end

--- Creates a framework signal owned by the service.
function Service:useSignal(name: string, options: any?): any return nil end

--- Creates keyed or per-player replicated map state.
function Service:useMapState(name: string, defaultValue: any?): any return nil end

--- Creates globally replicated scalar state.
function Service:useValueState(name: string, defaultValue: any?): any return nil end

--- Creates subscription-based channel state.
function Service:useChannelState(name: string, defaultValue: any): any return nil end

--- Creates computed state from explicit dependencies.
function Service:useComputedState(name: string, dependencies: { any }, compute: (...any) -> any, options: any?): any return nil end

--- Registers setup-phase initialization.
function Service:onInit(callback: () -> ()) end

--- Registers post-initialization startup.
function Service:onStart(callback: () -> ()) end

--- Registers deterministic teardown.
function Service:onStop(callback: () -> ()) end

--- Registers one cleanup callback or destroyable resource.
function Service:AddCleanup(resource: any): any return resource end

--[=[
	@class Controller

	Client-owned singleton with lifecycle and universal hooks.
]=]
local Controller = {}

--- Declares a dependency on a server service and returns its client proxy.
function Controller:useService(name: string): any return nil end

--- Declares a dependency on another client controller.
function Controller:useController(name: string): any return nil end

--- Declares a dependency on a shared domain.
function Controller:useDomain(name: string): any return nil end

--- Reads and optionally observes one replicated service state field.
function Controller:useServiceState(target: any, field: string, callback: ((any, any) -> ())?): any return nil end

--- Registers setup-phase initialization.
function Controller:onInit(callback: () -> ()) end

--- Registers post-initialization startup.
function Controller:onStart(callback: () -> ()) end

--- Registers deterministic teardown.
function Controller:onStop(callback: () -> ()) end

--- Registers one cleanup callback or destroyable resource.
function Controller:AddCleanup(resource: any): any return resource end

--[=[
	@class State

	Common server reactive state and signal facade.
]=]
local State = {}

--- Returns the current value for scalar state.
function State:get(): any return nil end

--- Writes state and replicates according to the concrete state type.
function State:set(value: any, key: any?) end

--- Observes changes, immediately receiving the current value where supported.
function State:observe(callback: (...any) -> ()): any return nil end

--- Connects to subsequent changes.
function State:connect(callback: (...any) -> ()): any return nil end

--- Releases state resources.
function State:destroy() end

--- Registers and finalizes a server service.
function Flite.createService(name: string, setup: (any) -> ()): any return nil end

--- Registers and finalizes a client controller.
function Flite.createController(name: string, setup: (any) -> ()): any return nil end

--- Registers shared domain logic.
function Flite.createDomain(name: string, setup: (any) -> ()): any return nil end

--- Requires descendant ModuleScripts in deterministic full-name order.
function Flite.loadModules(folder: Instance?): number return 0 end

--- Returns or hydrates a client service proxy.
function Flite.getService(name: string): any return nil end

--- Returns or hydrates a client domain proxy.
function Flite.getDomain(name: string): any return nil end

--- Stores startup options before registration begins.
function Flite.configure(options: { [string]: any }) end

--- Starts networking and dependency-ordered lifecycle callbacks.
function Flite.start(options: { [string]: any }?) end

--- Stops the framework and releases owned resources.
function Flite.stop() end

--- Marks a shallow-cloned definition as a reusable validation contract.
function Flite.contract(definition: { [string]: any }): { [string]: any } return definition end

--- Creates a serializable structured framework error.
function Flite.error(code: string, message: string, details: any?): any return nil end

return Flite
