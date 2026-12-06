# Architecture

## Overview

```text
                ┌──────────────────────── Server (OpenFarmServer) ─────────────────────────┐
 Client         │                                                                          │
 (LocalScript)  │  NetworkService ──► validation ─► rate limits ─► action handler          │
 OpenFarm.Client│       │                                             │                   │
   Request ─────┼──►  Request (RemoteFunction)          FarmService ──┼── InventoryService │
   Push    ◄────┼───  Push    (RemoteEvent)             EconomyService┼── NpcService       │
                │       ▲                                             │                   │
                │  ReplicationService ◄── Changed events ─────────────┘                   │
                │                                                                          │
                │  DataService (session-locked profiles) ──► DataStore                     │
                │  SecurityService (violation score)     EventBus (26 public events)       │
                └──────────────────────────────────────────────────────────────────────────┘
```

OpenFarm is **server-authoritative**. The server holds each player's data and applies all rules. A client asks for actions ("harvest plot 2") and receives the resulting state. It never tells the server what the outcome is.

## Modules

### Shared (`ReplicatedStorage.OpenFarm`)

| Module | Role |
| --- | --- |
| `Signal` | Lightweight event class (`Connect`, `Once`, `Wait`, `Fire`). Each handler runs in its own thread, so one failing handler doesn't stop the others. |
| `EventBus` | Named events with wildcards (`"Farm.*"`, `"*"`) and optional declared names (strict mode). |
| `Validation` | Composable validators used for remote payloads, content definitions and config. |
| `TableUtil` | Deep copy, freeze, equality, reconcile, and the `isDataStoreSafe` check. |
| `RateLimiter` | Token bucket keyed by any value (usually the Player). |
| `Errors` | Error codes and player-facing messages. |
| `Protocol` | Names of remotes, actions and push channels. |
| `ItemRegistry`, `CropRegistry` | Validate content tables once and freeze them. |
| `GrowthModel` | Pure functions for crop growth over time. |
| `Inventory` | Slot inventory over a plain data table. |
| `RobloxTransport` | Creates and wraps the two remotes. |
| `Client` | Client-side state mirror and request API. |

### Server (`ServerScriptService.OpenFarmServer`)

| Service | Role |
| --- | --- |
| `Config` | Defaults plus validated overrides. |
| `DataService` | Loads, locks, saves and releases player profiles. |
| `InventoryService` | One `Inventory` per loaded player, saved in the profile. |
| `EconomyService` | Currencies, shops, buying and selling. |
| `FarmService` | Plots, planting, watering, harvesting, unlocking, growth ticks. |
| `NpcService` | Dialogue sessions, conditions, transactional actions. |
| `NetworkService` | Remote request pipeline: validation, rate limits, dispatch. |
| `ReplicationService` | Batches state changes into push messages. |
| `SecurityService` | Violation scoring and kicking. |
| `init` (`OpenFarmServer`) | Wires everything together and runs the player lifecycle. |

Services receive their dependencies through constructor options. The top-level `OpenFarmServer.new` accepts overrides for Roblox services (`Players`, `Store`, `Transport`, clocks, `Kick`, `BindToClose`, …). The test suite runs the whole server outside Roblox this way, and you can use the same overrides for custom setups.

## Player lifecycle

1. **PlayerAdded:** `DataService:LoadProfile` claims the player's session lock and loads, migrates and reconciles their data. It waits and retries if another server still holds the lock.
2. The services attach their per-player state (`Economy`, `Inventory`, `Farm`, `Npc`).
3. `ReplicationService:PlayerReady` sends the full snapshot. `server.PlayerReady` and the `Player.Ready` event fire.
4. During play, services change `profile.Data` and mark the profile dirty. Autosave writes dirty profiles every `AutosaveInterval` seconds. It also refreshes the session lock well before it can go stale.
5. **PlayerRemoving:** the farm is advanced to "now", the profile is saved, the lock is released and per-player state is cleaned up.
6. **BindToClose:** all profiles are saved and released in parallel.

If a player leaves while their data is still loading, the profile is released as soon as loading finishes.

## Data model

Each player's DataStore record has this shape:

```lua
{
	Data = {
		Version = 1,
		Currencies = { Coins = 50 },
		Inventory = { Capacity = 24, Slots = { { Id = "wheat_seed", Count = 5 } } },
		Farm = { Unlocked = 6, Plots = { ["1"] = PlotRecord, ... } },
		Flags = { mira_starter_gift = true },
		Stats = { Planted = 0, Harvests = 0, Harvested = { wheat = 12 } },
		Custom = { ... }, -- your CustomData template
	},
	Session = { JobId = "…", Time = 1700000000 }, -- nil when no server holds the player
	SavedAt = 1700000000,
}
```

Plot keys are strings. DataStores can't save tables that mix array and dictionary keys, so dictionary keys like `"1"` are safer. A `PlotRecord` is `{ CropId, Progress, LastTick, WateredUntil, Harvests, PlantedAt }`. The cost of the next plot is derived from `Unlocked - StartingPlots`.

## Crop growth

Growth is not simulated every frame. Each plot stores `Progress` (seconds of growth so far), `LastTick` (time of the last update) and `WateredUntil`. Whenever a plot is read or changed, the progress is brought up to date:

```text
progress += (watered seconds since LastTick) × WaterSpeedMultiplier
          + (dry seconds since LastTick) × 1
```

This is exact no matter how rarely it runs, works across server restarts and costs nothing for idle plots. `FarmService:Step` runs every `TickInterval` seconds. It only checks whether a plot changed stage, so it can send `Farm.StageChanged` and `Farm.CropReady` events and update clients. With `Farm.OfflineGrowth = false`, the time a player was offline is skipped when they rejoin.

## Replication

- **Private domains** (`Inventory`, `Currencies`, `Flags`, `Stats`) go only to the owning player.
- **Farms** are public: every player receives every loaded farm, so you can show other players' crops.
- Changes are queued and flushed once per frame (`task.defer`). Ten changes in one frame produce one message per changed domain, carrying that domain's current state. A changed plot is sent alone on the `FarmPlot` channel, not with the whole farm.
- The client can request a full `Sync` at any time; `Client:Start` does this.

See [networking.md](networking.md) for the message formats.

## Transactions

Changes that touch several things are planned first, validated as a whole and then applied:

- `Inventory:Transact({ wheat = -10, flour = 2 })` checks that the removals are possible and that the additions fit *after* the removals, then applies everything.
- Buying checks the price, the balance cap and inventory space before anything changes.
- Harvesting grants the crop and any bonus seeds together, or fails with `InventoryFull` and leaves the crop in place.
- NPC options collect the item, currency and flag changes of all their actions into one plan, check it, then apply it.

## Extending

- **Content:** items, crops, shops and NPCs are plain tables ([content.md](content.md)).
- **Remote actions:** `server:RegisterAction(name, { Schema, Handler, RateLimit? })`.
- **NPC conditions and actions:** `server.Npc:RegisterCondition` and `RegisterAction`, or the `NpcConditions` and `NpcActions` options.
- **Events:** `server.Events:On("Farm.Harvested", fn)`, or `On("Farm.*", fn)` for all farm events.
- **Saved data:** `CustomData` adds a template under `profile.Data.Custom`; `DataVersion` and `Migrations` upgrade old saves.
