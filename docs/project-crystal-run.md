---
title: "Crystal Run: Authoritative Game Loop"
description: Build the complete Flite backend for a multiplayer crystal-collection round, including state, networking, persistence, world tags, and lifecycle.
---

# Crystal Run: Authoritative Game Loop

<div className="project-header">
  <p className="project-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Complete game / Layer 1 of 4</p>
  <p className="project-summary">Build the server authority for a playable multiplayer round: lobby readiness, countdowns, tagged pickups, per-player scores, persistent totals, replicated state, and results.</p>
  <div className="lesson-progress" aria-label="Complete game progress: layer 1 of 4"><span className="lesson-progress__fill lesson-progress__fill--25"></span></div>
</div>

<div className="project-outcome">
  <strong>What you will finish</strong>
  <ul>
    <li>A 10-second lobby that starts early when every player is ready.</li>
    <li>A 60-second server-authoritative collection round.</li>
    <li>Replicated phase, timer, ready, round-score, and lifetime-total state.</li>
    <li>Validated and rate-limited client readiness requests.</li>
    <li>Persistent lifetime totals with a Studio-safe fallback.</li>
  </ul>
</div>

## The complete project route

Crystal Run is one vertical slice taught across the four libraries. Each layer
uses the public contract produced by the layer before it.

<div className="project-map">
  <div className="project-map__current"><span>01 / Flite</span><strong>Authoritative loop</strong><small>Rounds, networking, state, persistence.</small></div>
  <a href="https://royhanantariksaaa.github.io/echo-rbx/docs/project-crystal-run/"><span>02 / Echo</span><strong>Local event bridge</strong><small>Typed fan-out and teardown.</small></a>
  <a href="https://royhanantariksaaa.github.io/weave-rbx/docs/project-crystal-run/"><span>03 / Weave</span><strong>Reactive HUD</strong><small>Live timer, score, and feedback.</small></a>
  <a href="https://royhanantariksaaa.github.io/weavekit-rbx/docs/project-crystal-run/"><span>04 / WeaveKit</span><strong>Game surfaces</strong><small>Lobby, settings, and results.</small></a>
</div>

<div className="project-contract">
  <div><span>Server owns</span><strong>phase, timer, pickups, rewards</strong></div>
  <div><span>Client requests</span><strong>ready state only</strong></div>
  <div><span>Client observes</span><strong>replicated state and signals</strong></div>
</div>

## 1. Create the project tree

Map the libraries as siblings, then create these game folders and scripts:

```text
ReplicatedStorage
`- Libraries
   |- Flite
   |- Weave
   |- WeaveKit
   |- Echo
   |- Promise
   |- Symbol
   |- Trove
   `- Tween
ServerScriptService
|- Services
|  `- RoundService.luau
`- ServerBootstrap.server.luau
StarterPlayer
`- StarterPlayerScripts
   |- Controllers
   |  `- RoundController.luau
   `- ClientBootstrap.client.luau
Workspace
`- CrystalRun
   |- SpawnLocation
   `- Crystals
```

The UI layers are added in the Weave and WeaveKit chapters. The server works
before those layers exist, which makes authority bugs easier to isolate.

## 2. Build the arena once

Open **View -> Command Bar** in Studio, paste this script, and run it. It creates
a simple floor, spawn, and twelve tagged crystal parts. You can replace the
geometry later without changing the service.

```lua title="Studio Command Bar"
local CollectionService = game:GetService("CollectionService")

local oldArena = workspace:FindFirstChild("CrystalRun")
if oldArena then
    oldArena:Destroy()
end

local arena = Instance.new("Folder")
arena.Name = "CrystalRun"
arena.Parent = workspace

local floor = Instance.new("Part")
floor.Name = "Floor"
floor.Anchored = true
floor.Size = Vector3.new(96, 1, 96)
floor.Position = Vector3.new(0, 0, 0)
floor.Material = Enum.Material.Slate
floor.Color = Color3.fromRGB(35, 47, 55)
floor.Parent = arena

local spawn = Instance.new("SpawnLocation")
spawn.Name = "SpawnLocation"
spawn.Anchored = true
spawn.Size = Vector3.new(8, 1, 8)
spawn.Position = Vector3.new(0, 1, 0)
spawn.Neutral = true
spawn.Parent = arena

local crystals = Instance.new("Folder")
crystals.Name = "Crystals"
crystals.Parent = arena

local positions = {
    Vector3.new(-30, 3, -28), Vector3.new(-10, 3, -30),
    Vector3.new(12, 3, -27), Vector3.new(31, 3, -15),
    Vector3.new(29, 3, 8), Vector3.new(24, 3, 29),
    Vector3.new(3, 3, 31), Vector3.new(-19, 3, 27),
    Vector3.new(-32, 3, 13), Vector3.new(-26, 3, -8),
    Vector3.new(-7, 3, 15), Vector3.new(11, 3, 9),
}

for index, position in positions do
    local crystal = Instance.new("Part")
    crystal.Name = `Crystal_{index:02}`
    crystal.Shape = Enum.PartType.Ball
    crystal.Anchored = true
    crystal.CanCollide = false
    crystal.CanTouch = false
    crystal.Size = Vector3.new(3, 3, 3)
    crystal.Position = position
    crystal.Material = Enum.Material.Neon
    crystal.Color = Color3.fromRGB(92, 225, 190)
    crystal:SetAttribute("CrystalId", index)
    crystal.Parent = crystals
    CollectionService:AddTag(crystal, "CrystalRunCrystal")
end
```

:::tip Why tags instead of a hard-coded folder walk?
The service owns crystal behavior, not arena hierarchy. A level designer can
move a tagged part into another model or stream in a new section and the same
observer still attaches the correct server behavior.
:::

## 3. Implement the complete service

This is the whole server game loop. The only client-originated method changes
readiness. Crystal rewards come from server `Touched` events, so a client never
submits a crystal id or a score.

<p className="project-file">ServerScriptService/Services/RoundService.luau</p>

```lua title="ServerScriptService/Services/RoundService.luau"
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)
local DataStoreWrapper = require(Flite.Server.DataStoreWrapper)

local profileStore = DataStoreWrapper.createStore({
    Name = "CrystalRunProfiles_v1",
    Schema = {
        Initial = {
            lifetimeCrystals = 0,
        },
        Migrations = {},
    },
    FlushInterval = 45,
})

local LOBBY_SECONDS = 10
local ROUND_SECONDS = 60
local RESULTS_SECONDS = 8

return Flite.createService("RoundService", function(self)
    local phase = self:useValueState("phase", "Lobby")
    local timeRemaining = self:useValueState("timeRemaining", LOBBY_SECONDS)
    local ready = self:useMapState("ready", false)
    local roundScore = self:useMapState("roundScore", 0)
    local lifetimeCrystals = self:useMapState("lifetimeCrystals", 0)

    local crystalCollected = self:useSignal("crystalCollected")
    local roundEnded = self:useSignal("roundEnded")

    self:usePersistent(profileStore, { "lifetimeCrystals" })

    local running = true
    local claimed = {}
    local crystalConnections = {}

    local function setCrystalEnabled(crystal, enabled)
        if not crystal:IsA("BasePart") then
            return
        end

        crystal.Transparency = enabled and 0 or 1
        crystal.CanTouch = enabled
        crystal:SetAttribute("Active", enabled)
    end

    local function setAllCrystalsEnabled(enabled)
        if enabled then
            table.clear(claimed)
        end

        for _, crystal in self:getTagged("CrystalRunCrystal") do
            setCrystalEnabled(crystal, enabled)
        end
    end

    local function playerFromHit(hit)
        local character = hit:FindFirstAncestorOfClass("Model")
        if not character or not character:FindFirstChildOfClass("Humanoid") then
            return nil
        end
        return Players:GetPlayerFromCharacter(character)
    end

    local function collect(crystal, hit)
        if phase:get() ~= "Playing" or claimed[crystal] then
            return
        end

        local player = playerFromHit(hit)
        if not player then
            return
        end

        claimed[crystal] = true
        setCrystalEnabled(crystal, false)

        local nextScore = roundScore:get(player) + 1
        roundScore:set(player, nextScore)
        crystalCollected:fireClient(
            player,
            nextScore,
            crystal:GetAttribute("CrystalId")
        )
    end

    local function trackCrystal(instance)
        if not instance:IsA("BasePart") or crystalConnections[instance] then
            return
        end

        setCrystalEnabled(instance, false)
        crystalConnections[instance] = instance.Touched:Connect(function(hit)
            collect(instance, hit)
        end)
    end

    local function untrackCrystal(instance)
        local connection = crystalConnections[instance]
        if connection then
            connection:Disconnect()
            crystalConnections[instance] = nil
        end
        claimed[instance] = nil
    end

    self:useTagged("CrystalRunCrystal", trackCrystal, untrackCrystal)

    local function allPlayersReady()
        local players = Players:GetPlayers()
        if #players == 0 then
            return false
        end

        for _, player in players do
            if not ready:get(player) then
                return false
            end
        end
        return true
    end

    local function resetPlayers()
        for _, player in Players:GetPlayers() do
            ready:set(player, false)
            roundScore:set(player, 0)
        end
    end

    local function runLobby()
        phase:set("Lobby")
        setAllCrystalsEnabled(false)

        for seconds = LOBBY_SECONDS, 1, -1 do
            if not running then
                return false
            end
            timeRemaining:set(seconds)
            if allPlayersReady() then
                return true
            end
            task.wait(1)
        end
        timeRemaining:set(0)
        return true
    end

    local function runTimedPhase(nextPhase, seconds)
        phase:set(nextPhase)
        for remaining = seconds, 1, -1 do
            if not running then
                return false
            end
            timeRemaining:set(remaining)
            task.wait(1)
        end
        timeRemaining:set(0)
        return true
    end

    local function finishRound()
        setAllCrystalsEnabled(false)

        for _, player in Players:GetPlayers() do
            local score = roundScore:get(player)
            local lifetime = lifetimeCrystals:get(player) + score
            lifetimeCrystals:set(player, lifetime)
            roundEnded:fireClient(player, score, lifetime)
        end
    end

    self:expose("setReady", {
        args = { "boolean" },
        returns = { "boolean" },
        allow = Flite.perm.allowAll(),
        rateLimit = { limit = 6, window = 1000 },
    }, function(_, player, nextReady)
        if phase:get() ~= "Lobby" then
            return false
        end

        ready:set(player, nextReady)
        return nextReady
    end)

    self:onPlayerAdded(function(player)
        ready:set(player, false)
        roundScore:set(player, 0)
    end)

    self:onStart(function()
        task.spawn(function()
            while running do
                resetPlayers()
                if not runLobby() then break end

                setAllCrystalsEnabled(true)
                if not runTimedPhase("Playing", ROUND_SECONDS) then break end

                finishRound()
                if not runTimedPhase("Results", RESULTS_SECONDS) then break end
            end
        end)
    end)

    self:onStop(function()
        running = false
        setAllCrystalsEnabled(false)
        for _, connection in crystalConnections do
            connection:Disconnect()
        end
        table.clear(crystalConnections)
        table.clear(claimed)
    end)
end)
```

## 4. Bootstrap the server

Load every service before `start`. Flite sorts descendants by full name, so
registration order remains deterministic as the project grows.

<p className="project-file">ServerScriptService/ServerBootstrap.server.luau</p>

```lua title="ServerScriptService/ServerBootstrap.server.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.configure({
    parallelInit = true,
})

Flite.loadModules(ServerScriptService.Services)
Flite.start()
```

## 5. Add the first client controller

The controller proves the proxy contract before UI is involved. It exposes a
small local method for the WeaveKit layer and logs both gameplay signals.

<p className="project-file">StarterPlayerScripts/Controllers/RoundController.luau</p>

```lua title="StarterPlayerScripts/Controllers/RoundController.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

return Flite.createController("RoundController", function(self)
    local roundService = self:useService("RoundService")

    self.model = roundService

    function self:setReady(nextReady)
        return roundService:setReady(nextReady)
    end

    self:onStart(function()
        local collectedConnection = roundService.crystalCollected:connect(
            function(score, crystalId)
                print(`Collected crystal {crystalId}; round score is {score}`)
            end
        )

        local endedConnection = roundService.roundEnded:connect(
            function(score, lifetime)
                print(`Round complete: {score} this round, {lifetime} lifetime`)
            end
        )

        self:AddCleanup(function()
            collectedConnection:disconnect()
            endedConnection:disconnect()
        end)
    end)
end)
```

<p className="project-file">StarterPlayerScripts/ClientBootstrap.client.luau</p>

```lua title="StarterPlayerScripts/ClientBootstrap.client.luau"
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Flite = require(ReplicatedStorage.Libraries.Flite)

Flite.loadModules(script.Parent.Controllers)
Flite.start()
```

## 6. Verify authority before adding UI

Use **Test -> Start** with one server and two clients.

<ul className="project-checklist">
  <li>Both clients receive the same phase and countdown values.</li>
  <li>A crystal disappears for everyone after one player touches it.</li>
  <li>Only the collecting player's `roundScore` changes.</li>
  <li>Calling `setReady` during Playing resolves to `false`.</li>
  <li>Rapid readiness calls exceed the rate limit and reject on the client.</li>
  <li>Rejoining restores `lifetimeCrystals` when DataStore access is enabled.</li>
  <li>Calling `Flite.stop()` disables pickups and invokes persistent-session teardown.</li>
</ul>

:::note Studio persistence
Enable **Game Settings -> Security -> Enable Studio Access to API Services** to
exercise a real DataStore. Without access, Flite's wrapper uses its in-memory
Studio fallback so the round remains testable, but values do not survive a new
Studio session.
:::

## Failure paths you should test

| Failure | Expected boundary |
|---|---|
| Client sends `"yes"` to `setReady` | Argument contract rejects before the callback. |
| Client calls `setReady` during Playing | Service returns `false`; phase remains unchanged. |
| Two characters touch one crystal together | `claimed[crystal]` permits one award. |
| Player leaves while data loads | Persistence bridge ends the abandoned session. |
| Tagged crystal is removed mid-round | Tag cleanup disconnects its `Touched` listener. |
| Server stops during a countdown | `onStop` ends the loop and disables every pickup. |

<div className="quick-challenge">
  <span className="quick-challenge__label">Production extension</span>
  <p>Add a second tagged crystal type worth five points. Keep the value in a server attribute, clamp it to an allowed range, and continue sending only the resulting score to the client.</p>
</div>

## API trail

Use these pages when you want the full behavior behind the project code:

- [Services](./services) for registration, dependencies, and lifecycle.
- [Networking and Contracts](./networking) for validation and rate limits.
- [Reactive State](./state) for `ValueState` and `MapState` semantics.
- [Persistence](./persistence) for session ownership and migrations.
- [Generated Flite API](../api/Flite) for exact root signatures.

<div className="chapter-next">
  <p><strong>Next layer:</strong> fan the two network signals into independent local gameplay subscribers without coupling them to Flite.</p>
  <a href="https://royhanantariksaaa.github.io/echo-rbx/docs/project-crystal-run/">Continue in Echo</a>
</div>
