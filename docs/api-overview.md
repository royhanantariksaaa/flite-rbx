---
sidebar_position: 10
---

# API Overview

## Root API

| API | Environment | Purpose |
|---|---|---|
| `createService` | Server | Registers and finalizes a service. |
| `createController` | Client | Registers and finalizes a controller. |
| `createDomain` | Both | Registers shared domain logic. |
| `loadModules` | Both | Requires descendant modules deterministically. |
| `getService` | Client | Returns or hydrates a service proxy. |
| `getDomain` | Client | Returns or hydrates a domain proxy. |
| `configure` | Both | Stores startup options. |
| `start` | Both | Starts transport and ordered lifecycle work. |
| `stop` | Both | Runs teardown once. |
| `contract` | Both | Marks a reusable validation contract. |
| `error` | Both | Creates a structured serializable error. |
| `CancelToken` | Client/shared | Creates cancellation tokens. |
| `Errors` | Both | Exposes canonical error codes. |
| `perm` | Server/shared | Builds permission policies. |

## Generated reference

- [`Flite`](../api/Flite)
- [`Service`](../api/Service)
- [`Controller`](../api/Controller)
- [`State`](../api/State)

The guide pages document the concrete state types, request context, service
config, and universal hooks that compose those surfaces.
