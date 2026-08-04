---
sidebar_position: 1.5
title: Interactive Playground
description: Send Flite service calls through contracts, permissions, rate limits, server rules, state, and Promise results.
hide_table_of_contents: true
---

# Flite Playground

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--play" aria-hidden="true"></span> Practice lab / Chapter 4</p>
  <p className="lesson-summary">Send editable client proxy calls through contract, policy, rate-limit, gameplay, state, and Promise stages, with rejected calls stopping at the responsible boundary.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 80 percent"><span className="lesson-progress__fill lesson-progress__fill--80"></span></div>
</div>

<div className="playground-runbook" aria-label="Flite playground workflow">
  <div><span>01 / Baseline</span><strong>Send a valid request</strong><p>Follow one client proxy call through contract, policy, handler, state, and Promise.</p></div>
  <div><span>02 / Reject</span><strong>Move the failure</strong><p>Trigger each boundary and verify that later stages never execute.</p></div>
  <div><span>03 / Transfer</span><strong>Build both runtime sides</strong><p>Implement the same contract in a service and consume it from a controller.</p></div>
</div>

## Run the accepted request path

Select **Accepted requests** and send the baseline program unchanged. Read the
pipeline from left to right while the Promise log and authoritative state
confirm the final outcome.

<div className="playground-actions">
  <a className="button button--primary" href="/flite-rbx/playground/" target="_blank" rel="noreferrer">Open full screen</a>
  <a className="button button--secondary" href="/flite-rbx/docs/tutorial-networked-coins/">Build it in Studio</a>
  <a className="button button--secondary" href="/flite-rbx/docs/project-crystal-run/">Continue to Crystal Run</a>
</div>

<div className="playground-frame">
  <iframe src="/flite-rbx/playground/" title="Flite validated network request playground" loading="eager"></iframe>
</div>

<div className="lesson-goals">
  <strong>Expected baseline</strong>
  <ul>
    <li>The client proxy starts the request but never writes state.</li>
    <li>The contract checks argument and return types.</li>
    <li>Policy runs before the gameplay handler.</li>
    <li>MapState changes only after every earlier gate accepts the call.</li>
    <li>The client receives the checked result through a Promise.</li>
  </ul>
</div>

## Read request and authority together

The editor is a sequence of client calls. The pipeline records the deepest
stage each call reached, while the lower panels separate Promise results from
server-owned state. Rejection is correct only when state remains unchanged.

| Stage | Responsibility |
|---|---|
| Client proxy | Serializes the public service method call. |
| Contract | Validates the argument type before business logic. |
| Policy | Applies permission and rate-limit decisions. |
| Handler | Enforces the gameplay range of 1 through 100. |
| MapState | Writes the per-player value on the server. |
| Promise | Resolves a checked return value or rejects with an error. |

## Complete four boundary experiments

### 1. Contract rejection

Run **Contract rejection**. The string argument must stop at Contract. Policy,
Handler, and MapState must not run, and a later valid request must still
resolve normally.

### 2. Gameplay rejection

Run **Gameplay rule**. The argument is a valid number, so Contract accepts it.
The handler then rejects the out-of-range amount before MapState changes. This
separates transport shape from domain rules.

### 3. Permission rejection

Enable **VIP only** and compare Standard with VIP callers. A denied request
stops at Policy and cannot modify the authoritative total.

### 4. Rate limiting

Enable the sliding-window rate limit and send the burst. Only the first
accepted request reaches Handler during the window. The remaining Promises
reject without producing state writes.

## Transfer the boundary to Roblox Studio

The real implementation keeps the contract and handler on the server, then
uses a Promise-returning proxy from the client:

```lua title="ServerScriptService/Services/CoinService.luau"
return Flite.createService("CoinService", function(self)
    local coins = self:useMapState("coins", 0)

    self:expose("addCoins", {
        args = { "number" },
        returns = { "number" },
        allow = Flite.perm.allowAll(),
    }, function(_, player, amount)
        assert(amount > 0 and amount <= 100, "Amount must be between 1 and 100")

        local total = coins:get(player) + amount
        coins:set(player, total)
        return total
    end)
end)
```

```lua title="StarterPlayerScripts/Controllers/CoinController.luau"
local coinService = self:useService("CoinService")

coinService:addCoins(10)
    :andThen(function(total)
        print(`Server confirmed {total} coins`)
    end)
    :catch(function(err)
        warn("Coin request rejected", err)
    end)
```

<figure className="tutorial-demo playground-proof">
  <img className="tutorial-demo__motion" src="/flite-rbx/tutorials/flite-networked-coins.gif" alt="Flite request crossing client and server boundaries in Roblox Studio" />
  <img className="tutorial-demo__still" src="/flite-rbx/tutorials/flite-networked-coins.png" alt="Completed Flite networked coin service in Roblox Studio" />
  <figcaption>The modeled pipeline running through real transport, Player identity, state, and Promise objects.</figcaption>
</figure>

Use the [Networked Coin Service tutorial](./tutorial-networked-coins) for the
complete dependency tree, service, bootstraps, controller, expected Studio
output, production checks, and common networking mistakes.

:::note Browser model versus Roblox runtime
The playground models validation order and authority. Remote transport,
Player identity, replication, and actual Promise objects execute in the
recorded [Networked Coin Service tutorial](./tutorial-networked-coins).
:::

## Continue into the complete game

Crystal Run expands this same boundary into lobby readiness, countdowns,
tagged pickups, per-player scores, persistence, replicated round state, and
results. The [complete authoritative loop](./project-crystal-run) includes the
arena, service, bootstraps, first controller, multiplayer authority checks,
production extensions, and failure paths.

<div className="chapter-next">
  <p><strong>Ready for the complete game boundary?</strong><br />Build Crystal Run's round loop, pickups, ready request, reactive state, and persistence.</p>
  <a href="/flite-rbx/docs/project-crystal-run/">Build the game core</a>
</div>
