---
sidebar_position: 1.5
title: Interactive Playground
description: Send Flite service calls through contracts, permissions, rate limits, server rules, state, and Promise results.
---

# Flite Playground

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--play" aria-hidden="true"></span> Practice lab / Chapter 4</p>
  <p className="lesson-summary">Send editable client proxy calls through contract, policy, rate-limit, gameplay, state, and Promise stages, with rejected calls stopping at the responsible boundary.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 80 percent"><span className="lesson-progress__fill lesson-progress__fill--80"></span></div>
</div>

<div className="lesson-goals">
  <strong>Use the lab to answer</strong>
  <ul>
    <li>Which gate should reject each kind of invalid request?</li>
    <li>When can authoritative state change, and who is allowed to write it?</li>
    <li>How should Crystal Run divide transport, gameplay, state, and client feedback?</li>
  </ul>
</div>

<div className="playground-actions">
  <a className="button button--primary" href="/flite-rbx/playground/" target="_blank" rel="noreferrer">Open full screen</a>
  <a className="button button--secondary" href="/flite-rbx/docs/tutorial-networked-coins/">Build it in Studio</a>
  <a className="button button--secondary" href="/flite-rbx/docs/project-crystal-run/">Continue to Crystal Run</a>
</div>

<div className="playground-frame">
  <iframe src="/flite-rbx/playground/" title="Flite validated network request playground" loading="eager"></iframe>
</div>

## A useful five-minute path

1. Send **Accepted requests** and watch each Promise resolve with the new
   authoritative total.
2. Run **Contract rejection**. The string stops before permission and handler
   code, while later valid requests still execute.
3. Run **Gameplay rule** to distinguish a valid number from an amount the
   service refuses.
4. Choose **VIP only**, compare Standard and VIP callers, and verify that a
   denied client cannot change MapState.
5. Enable the sliding-window rate limit. Only the first request in the run
   reaches the handler.

## Boundary map

| Stage | Responsibility |
|---|---|
| Client proxy | Serializes the public service method call. |
| Contract | Validates the argument type before business logic. |
| Policy | Applies permission and rate-limit decisions. |
| Handler | Enforces the gameplay range of 1 through 100. |
| MapState | Writes the per-player value on the server. |
| Promise | Resolves a checked return value or rejects with an error. |

:::note Browser model versus Roblox runtime
The playground models validation order and authority. Remote transport,
Player identity, replication, and actual Promise objects execute in the
recorded [Networked Coin Service tutorial](./tutorial-networked-coins).
:::

Continue with [Getting Started](./getting-started), then study
[Services](./services), [Networking and Contracts](./networking),
[Reactive State](./state), and the [API overview](./api-overview).

<div className="chapter-next">
  <p><strong>Ready for the complete game boundary?</strong><br />Build Crystal Run's round loop, pickups, ready request, reactive state, and persistence.</p>
  <a href="./project-crystal-run">Build the game core</a>
</div>
