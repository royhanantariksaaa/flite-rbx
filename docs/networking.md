---
sidebar_position: 6
---

# Networking and Contracts

## Expose a method

```lua
self:expose("buy", {
    args = { "string", "number" },
    returns = { "boolean" },
    rateLimit = { limit = 5, window = 1000 },
    allow = Flite.perm.allowAll(),
}, function(service, player, itemId, amount, ctx)
    return purchase(player, itemId, amount), nil
end)
```

You may also pass the callback directly, assign the method separately before
exposing it, or expose an array of method names with shared config.

## Config fields

| Field | Behavior |
|---|---|
| `args` | Validates client arguments in order. |
| `returns` | Validates server results before transport. |
| `contract` | Reuses a marked args/returns definition. |
| `allow` | Applies a permission policy, predicate, or boolean. |
| `rateLimit` | Uses a minimum interval or sliding-window config. |
| `onSpam` | Handles rejected rate-limited requests. |
| `middleware` | Adds method middleware after service middleware. |

Validators may be Roblox `typeof` strings, optional strings such as
`Player?`, predicates, or Flite `t` schemas. Pure `t` schema lists use cached
compiled codec plans.

## Request context

The server callback receives `RequestContext` after validated user arguments.

| Member | Purpose |
|---|---|
| `player`, `scope`, `method` | Request identity. |
| `metadata`, `timeoutMs` | Transport metadata and deadline. |
| `elapsedMs()` | Milliseconds elapsed. |
| `remainingMs()` | Remaining deadline, if any. |
| `isTimedOut()` | Deadline state. |
| `isCanceled()` | Cancellation or timeout state. |
| `assertActive()` | Returns success or a structured error without throwing. |
| `error(...)` | Creates a structured framework error. |
| `pushProgress(payload)` | Sends progress to the client Promise. |

## Cancellation

```lua
local token = Flite.CancelToken.new()

service:longOperation(token)
    :onProgress(updateProgress)
    :catch(warn)

token:cancel("screen closed")
```

Cancel tokens notify listeners once and retain the first cancellation reason.
