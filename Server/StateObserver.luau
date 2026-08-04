--!optimize 2
--[=[
	@module StateObserver
	@within Flite

	Shared observation behavior for scalar server states. It standardizes the
	immediate first notification and returns an idempotent cleanup function.
]=]

local StateObserver = {}

--[=[
	Subscribes to a state signal after scheduling its current value.
	@param signal A FrameworkSignal or Echo signal.
	@param currentValue Current state value delivered to the observer first.
	@param callback Receives `(value, previousValue)`.
	@return An idempotent disconnect function.
]=]
function StateObserver.connect(signal: any, currentValue: any, callback: (any, any) -> ())
	task.defer(callback, currentValue, nil)
	local connection = signal:connect(callback)
	local connected = true

	return function()
		if connected then
			connected = false
			connection:disconnect()
		end
	end
end

return StateObserver
