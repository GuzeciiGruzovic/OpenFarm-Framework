# Security

Exploiters can run any code on their own client. They can call remotes with any arguments, as often as they like, and read everything replicated to them. OpenFarm is built on the assumption that **every client message may be hostile**.

## What OpenFarm protects

| Threat | Protection |
| --- | --- |
| Giving yourself items or coins | The client never sends state, only requests. All changes happen in server code that checks the rules |
| Planting without seeds, harvesting unripe crops, buying without coins | Each operation checks its preconditions on the server at the moment it runs |
| Malformed arguments (wrong types, NaN, `math.huge`, negative or fractional amounts, huge strings, deep tables, invalid UTF-8, extra keys) | Strict per-action schemas; anything unexpected is `InvalidPayload` |
| Spamming remotes | Global and per-action token buckets per player |
| Repeated probing | Decaying violation score; kick at `Security.KickThreshold` |
| Using NPCs or shops from across the map | Server-side distance checks against the character's position (`Npc` adornees, shops tied to NPCs) |
| Farming other players' plots | Requests only ever act on the requesting player's own farm |
| Reaching your plots from far away | Optional: pass `GetPlotPosition` to enable plot distance checks |
| Skipping dialogue steps to get rewards | The server tracks each player's current dialogue node. Only that node's options can be chosen, and conditions are rechecked |
| Duplicating items with two servers | Session-locked profiles: a second server can't load or save a player whose session is held elsewhere, and a server that loses its lock stops saving and kicks the player |
| Duplicating or losing items through partial failures | Transactions: purchases, harvests and dialogue rewards are validated as a whole before anything changes |
| Errors in handlers | Each handler runs in a protected call; the client gets `InternalError` and the server keeps running |
| Corrupting saved data | Data is checked with `TableUtil.isDataStoreSafe` before every write; unsafe data is refused, not written |

## Violation scoring

```text
score = previous score − DecayPerSecond × seconds since the last violation  (never below 0)
score += Weights[kind]  (or DefaultWeight)
if KickEnabled and score ≥ KickThreshold: kick
```

With the defaults (threshold 100, `InvalidPayload` 10, `RateLimited` 2, decay 1 per second), a client must send around ten invalid requests in quick succession to be kicked. Occasional glitches from honest clients decay away. Rate-limit hits weigh little, because lag can bunch up legitimate requests.

Report your own violations from custom handlers:

```lua
if payload.Count > server.Inventory:Count(player, payload.ItemId) then
	server.Security:Report(player, "ImpossibleDrop", payload.ItemId)
	return false, "MissingItem"
end
```

Listen with `server.Events:On("Security.Violation", fn)` to log to your own analytics or moderation tools.

## Rate limits

Two token buckets apply to every request:

- **Global** (`Security.GlobalRateLimit`, default burst 30, 15/s): all actions of a player together.
- **Per action** (`Security.DefaultActionRateLimit`, default burst 8, 4/s), overridable in `Security.ActionRateLimits` or with `RateLimit` in `RegisterAction`.

Tune them to your UI. If players can click "Buy" quickly, raise the `Shop.Buy` burst rather than letting honest players hit `RateLimited`.

## Things you still have to do

OpenFarm can only protect what it controls. In your own game code:

- **Validate your own remotes** the same way, preferably by adding them with `server:RegisterAction` so they get schemas, rate limits and scoring for free.
- **Enable plot distance checks** by passing `GetPlotPosition` if plots exist in the world. Without it, a client can farm its plots from anywhere on the map (the demo enables this).
- **Give NPCs an adornee** (`server.Npc:SetAdornee`) so distance checks work, or set `Npc.RequirePosition = true` to refuse NPCs without one.
- **Don't trust the client for anything that matters**, including UI prices and dialogue text. The server ignores those anyway, but your own code might not.
- **Remember what's visible.** Every player receives every farm (public by design). Inventories, balances, flags and stats only go to their owner. Data you store under `Custom` isn't sent anywhere.
- **Keep secrets on the server.** Everything in ReplicatedStorage, including `OpenFarm` and your content module, can be read by clients. Put nothing secret in item or crop definitions.

## Known gaps

- Distance checks use the server's view of the character, which trails the client by network latency, and a client controls its own character's movement. Distance checks limit remote interaction; they don't detect speed or teleport hacks. Combine them with your own movement checks if that matters for your game.
- The violation score lives in memory per server; it resets when a player rejoins.
- OpenFarm doesn't throttle DataStore usage beyond what `RobloxStore` does (waiting for request budget). Very large servers with short autosave intervals can exceed DataStore limits.

## Reporting vulnerabilities

If you find a security problem in OpenFarm, please **don't open a public issue**. Use GitHub's private vulnerability reporting ("Report a vulnerability" on the repository's Security tab) if it's enabled, or contact the maintainer privately through GitHub.
