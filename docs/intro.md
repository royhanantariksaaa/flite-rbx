---
sidebar_position: 1
slug: /intro
---

# Flite

Flite is a typed Roblox game framework for services, controllers, shared
domains, networking, reactive state, persistence, and lifecycle hooks. It keeps
server authority explicit while giving client code ergonomic service proxies.

<figure className="tutorial-demo intro-demo">
  <img className="tutorial-demo__motion" src="/flite-rbx/tutorials/flite-networked-coins.gif" alt="A Flite service request crossing the client-server boundary in Roblox Studio" />
  <img className="tutorial-demo__still" src="/flite-rbx/tutorials/flite-networked-coins.png" alt="Completed Flite networked coin service tutorial" />
  <figcaption>A validated proxy call crossing the network while coin state remains server authoritative.</figcaption>
</figure>

## Choose your path

<div className="learning-path">
  <a className="learning-path__item" href="/flite-rbx/docs/playground/"><span>01 / Experiment</span><strong>Trace a request</strong><small>Trigger contract, policy, rule, rate-limit, state, and Promise outcomes.</small></a>
  <a className="learning-path__item" href="/flite-rbx/docs/tutorial-networked-coins/"><span>02 / Build</span><strong>Create a coin service</strong><small>Follow the recorded server and client implementation in Studio.</small></a>
  <a className="learning-path__item" href="/flite-rbx/docs/api-overview/"><span>03 / Scale</span><strong>Explore the framework</strong><small>Find services, controllers, domains, persistence, state, and networking APIs.</small></a>
</div>

## Why Flite

- **Structured ownership:** services, controllers, and domains have explicit
  setup, dependency, startup, and teardown phases.
- **One networking layer:** exposed methods, signals, validation, permissions,
  cancellation, progress, and rate limits share one transport.
- **Reactive state:** per-player, global, channel, computed, and cross-server
  state types expose a consistent observed signal surface.
- **Typed contracts:** runtime validation and compiled buffer codecs support
  high-value boundaries without infecting business logic.

Start in the [interactive playground](playground), continue with
[Getting Started](getting-started), then build a server boundary with
[Services](services).

:::info Runtime dependencies
Flite uses Echo for local signals, Promise for asynchronous client requests,
and Weave for reactive client state integration.
:::
