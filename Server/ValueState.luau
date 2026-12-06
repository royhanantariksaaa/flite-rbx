--!native
--!optimize 2
--[=[
	@module ValueState
	@within Flite

	Global reactive scalar state. Skips redundant network broadcasts on no-op sets.
]=]

local FrameworkSignal = require(script.Parent.FrameworkSignal)

local ValueState = {}
ValueState.__index = ValueState

function ValueState.new(globalEvent: RemoteEvent, serviceName: string, fieldName: string, default: any)
	local self = setmetatable({}, ValueState)

	self.isState = true
	self._replicateToClients = true
	self._dispatcher = FrameworkSignal.new(globalEvent, serviceName, fieldName)
	self._default = default
	self._value = default

	return self
end

function ValueState:set(value: any)
	local oldValue = self._value
	if oldValue == value then
		return
	end
	self._value = value
	self._dispatcher:fireAllClients(value)
	self._dispatcher:fire(value, oldValue)
end

function ValueState:get(): any
	return self._value
end

function ValueState:observe(callback: (any, any) -> ())
	task.defer(callback, self._value, nil)
	local connection = self._dispatcher:connect(callback)
	return function()
		connection:disconnect()
	end
end

function ValueState:destroy()
	self._dispatcher:destroy()
end

return ValueState
