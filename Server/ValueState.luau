--!native
--!optimize 2
--[=[
	@module ValueState
	@within Flite

	ValueState
	Global reactive state (scalar) that composes FrameworkSignal dispatch with value storage.
	Replaces the old approach where `useSharedState` reused `PlayerState`.

	Server API:
		state:set(value)                 -- Set value for all clients
		state:get()                      -- Get current value
		state:observe(fn)                -- Observe changes
		state:destroy()                  -- Cleanup
]=]

local FrameworkSignal = require(script.Parent.FrameworkSignal)
local StateObserver = require(script.Parent.StateObserver)
local StateSignalFacade = require(script.Parent.StateSignalFacade)

local ValueState = {}
ValueState.__index = ValueState

--[=[
	Constructs a new ValueState.
]=]
function ValueState.new(globalEvent: RemoteEvent, serviceName: string, fieldName: string, default: any)
	local self = setmetatable({}, ValueState)

	self.isState = true
	self._replicateToClients = true
	self._dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)
	self._default = default
	self._value = default

	return self
end

--[=[ Set the value for all clients. Replicates automatically. ]=]
function ValueState:set(value: any)
	local oldValue = self._value
	self._value = value
	
	-- Replicate to all clients
	self._dispatcher:fireAllClients(value)
	
	-- Notify server listeners
	if oldValue ~= value then
		self._dispatcher:fire(value, oldValue)
	end
end

--[=[ Get the current value. ]=]
function ValueState:get(): any
	return self._value
end

--[=[ Like connect(), but fires immediately with the current value. ]=]
function ValueState:observe(callback: (any, any) -> ())
	return StateObserver.connect(self._dispatcher, self._value, callback)
end

--[=[ Destroy the ValueState. ]=]
function ValueState:destroy()
	self._dispatcher:destroy()
end

StateSignalFacade.Compose(ValueState)

return ValueState
