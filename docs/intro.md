---
sidebar_position: 1
slug: /intro
---

# Flite

Flite is a typed Roblox game framework for services, controllers, shared
domains, networking, reactive state, persistence, and lifecycle hooks. It keeps
server authority explicit while giving client code ergonomic service proxies.

## Why Flite

- **Structured ownership:** services, controllers, and domains have explicit
  setup, dependency, startup, and teardown phases.
- **One networking layer:** exposed methods, signals, validation, permissions,
  cancellation, progress, and rate limits share one transport.
- **Reactive state:** per-player, global, channel, computed, and cross-server
  state types expose a consistent observed signal surface.
- **Typed contracts:** runtime validation and compiled buffer codecs support
  high-value boundaries without infecting business logic.

Start with [Getting Started](getting-started), then build a server boundary
with [Services](services).

:::info Runtime dependencies
Flite uses Echo for local signals, Promise for asynchronous client requests,
and Weave for reactive client state integration.
:::
