--!optimize 2
--[=[
	@module StateSignalFacade
	@within Flite

	Composes FrameworkSignal's public server methods onto replicated state
	classes while leaving state storage and lifecycle in their owning modules.
]=]

local StateSignalFacade = {}

function StateSignalFacade.Compose(component: any)
	function component:fire(...)
		return self._dispatcher:fire(...)
	end

	function component:fireClient(player: Player, ...)
		return self._dispatcher:fireClient(player, ...)
	end

	function component:fireAllClients(...)
		return self._dispatcher:fireAllClients(...)
	end

	function component:fireClientAndLocal(player: Player, ...)
		return self._dispatcher:fireClientAndLocal(player, ...)
	end

	function component:fireAll(...)
		return self._dispatcher:fireAll(...)
	end

	function component:connect(callback: (...any) -> ())
		return self._dispatcher:connect(callback)
	end

	function component:once(callback: (...any) -> ())
		return self._dispatcher:once(callback)
	end

	function component:wait()
		return self._dispatcher:wait()
	end

	return component
end

return StateSignalFacade
