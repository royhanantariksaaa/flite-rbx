--!native
--!optimize 2
--[=[
	@module DomainBus
	@within Flite

	Local event bus for shared domain events.
	Uses a 2-level table `buses[domain][event]` (0 string concatenation) and
	skips `Echo.new()` allocation on unsubscribed `emit()` calls.
]=]

local Signal = require(game:GetService("ReplicatedStorage").Libraries.Echo)

local DomainBus = {}

local buses: { [string]: { [string]: any } } = {}

function DomainBus.emit(domainName: string, eventName: string, payload: any?)
	local domainBuses = buses[domainName]
	if domainBuses == nil then
		return
	end
	local sig = domainBuses[eventName]
	if sig ~= nil then
		sig:fire(payload)
	end
end

function DomainBus.on(domainName: string, eventName: string, callback: (any?) -> ())
	local domainBuses = buses[domainName]
	if domainBuses == nil then
		domainBuses = {}
		buses[domainName] = domainBuses
	end
	local sig = domainBuses[eventName]
	if sig == nil then
		sig = Signal.new()
		domainBuses[eventName] = sig
	end
	return sig:connect(callback)
end

return DomainBus
