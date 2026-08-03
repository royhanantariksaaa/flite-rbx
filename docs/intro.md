---
sidebar_position: 1
slug: /intro
---

# Flite

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--identity" aria-hidden="true"></span> Introduction / Chapter 1</p>
  <p className="lesson-summary">Flite is a typed Roblox game framework for services, controllers, shared domains, networking, reactive state, persistence, and lifecycle hooks. It keeps server authority explicit while giving client code ergonomic service proxies.</p>
  <div className="lesson-progress" aria-label="Learn Flite progress: 20 percent"><span className="lesson-progress__fill lesson-progress__fill--20"></span></div>
</div>

<div className="lesson-goals">
  <strong>By the end of this chapter</strong>
  <ul>
    <li>See how services, controllers, networking, state, and persistence fit together.</li>
    <li>Choose a focused lesson, request lab, or the complete game track.</li>
    <li>Identify the server-authoritative boundaries Flite is designed to protect.</li>
  </ul>
</div>

<figure className="tutorial-demo intro-demo">
  <img className="tutorial-demo__motion" src="/flite-rbx/tutorials/flite-networked-coins.gif" alt="A Flite service request crossing the client-server boundary in Roblox Studio" />
  <img className="tutorial-demo__still" src="/flite-rbx/tutorials/flite-networked-coins.png" alt="Completed Flite networked coin service tutorial" />
  <figcaption>A validated proxy call crossing the network while coin state remains server authoritative.</figcaption>
</figure>

## Choose your path

<div className="learning-path learning-path--four">
  <a className="learning-path__item" href="/flite-rbx/docs/playground/"><span>01 / Experiment</span><strong>Trace a request</strong><small>Trigger contract, policy, rule, rate-limit, state, and Promise outcomes.</small></a>
  <a className="learning-path__item" href="/flite-rbx/docs/tutorial-networked-coins/"><span>02 / Focus</span><strong>Create a coin service</strong><small>Learn one validated server boundary and its client controller.</small></a>
  <a className="learning-path__item" href="/flite-rbx/docs/project-crystal-run/"><span>03 / Complete game</span><strong>Build Crystal Run's core</strong><small>Create the arena, round loop, pickups, ready request, state, and saves.</small></a>
  <a className="learning-path__item" href="/flite-rbx/docs/api-overview/"><span>04 / Reference</span><strong>Explore the framework</strong><small>Find services, controllers, domains, persistence, state, and networking APIs.</small></a>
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

Continue with [Getting Started](getting-started), use the
[interactive playground](playground) to trace request gates, then build
Crystal Run's [complete server and client core](project-crystal-run).

:::info Runtime dependencies
Flite uses Echo for local signals, Promise for asynchronous client requests,
and Weave for reactive client state integration.
:::
