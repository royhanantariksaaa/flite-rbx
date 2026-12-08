--!native
--!optimize 2
--[=[
	@module DependencyProxy
	@within Flite

	DependencyProxy
	Creates a lazy proxy that resolves a dependency on first access and caches
	auto-bound method wrappers via `rawset` (0 per-call closure allocations).
]=]

local DependencyProxy = {}

function DependencyProxy.create(dependencyName: string, resolveFn: (string) -> any, notFoundMessage: string)
	local proxy = {}
	local resolved = nil

	setmetatable(proxy, {
		__index = function(_, key)
			if not resolved then
				resolved = resolveFn(dependencyName)
			end
			if not resolved then
				error(notFoundMessage)
			end

			local value = resolved[key]
			if type(value) == "function" then
				local target = resolved
				local bound = function(first, ...)
					if first == proxy then
						return value(target, ...)
					end
					return value(first, ...)
				end
				rawset(proxy, key, bound)
				return bound
			end
			return value
		end,
	})

	return proxy
end

return DependencyProxy
