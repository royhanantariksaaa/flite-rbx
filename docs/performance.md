---
sidebar_position: 12
---

# Performance

<div className="lesson-header">
  <p className="lesson-kicker"><span className="streamline-icon streamline-icon--code" aria-hidden="true"></span> Production / Profiling</p>
  <p className="lesson-summary">Measure complete requests, state fan-out, payloads, and frame work before optimizing codec or storage internals.</p>
</div>

Flite optimizes data shape and dispatch work that Luau can control:

- Pure schema lists compile to cached serializer/deserializer plans.
- Zero-to-four-argument request paths avoid transient invocation arrays while
  retaining the trailing request context.
- Player `MapState` storage uses dense slots with swap removal.
- Heartbeat hooks share one frame scheduler.
- State observation and signal behavior compose through shared facades.
- Sliding-window rate-limit storage compacts expired entries correctly.

## Native execution boundary

Hot modules request Luau native compilation and optimization where useful.
Luau does not expose portable user-controlled SIMD or L1/L2/L3/L4 placement.
Packed buffers, dense iteration, fewer closures, and fewer transient tables are
the practical ways to improve locality.

## Measure complete requests

Profile validation, serialization, RemoteEvent/RemoteFunction latency,
middleware, callback work, and payload size together. A faster codec cannot
compensate for an unnecessarily chatty protocol or expensive service method.

## Profile Crystal Run

Use the [complete game loop](./project-crystal-run) to separate ready-request
latency, timer replication, pickup contention, state fan-out, persistence, and
UI work. Treat each subsystem as a different performance budget.
