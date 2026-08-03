--!optimize 2
--[=[
	@module BoundCall
	@within Flite

	Normalizes proxy calls so public methods accept both `proxy.method(...)`
	and `proxy:method(...)` without dropping the first user argument.
]=]

local BoundCall = {}

function BoundCall.pack(receiver: any, ...: any)
	if select("#", ...) > 0 and select(1, ...) == receiver then
		return table.pack(select(2, ...))
	end
	return table.pack(...)
end

return BoundCall
