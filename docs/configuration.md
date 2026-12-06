# Configuration

Pass overrides as `Config` to `OpenFarmServer.new`. Anything you leave out keeps its default.

```lua
local server = OpenFarmServer.new({
	-- content ...
	Config = {
		DataStore = { Name = "MyFarm_PlayerData_v1" },
		Inventory = { Capacity = 30, StartingItems = { wheat_seed = 5 } },
		Farm = { StartingPlots = 4, MaxPlots = 16 },
	},
})
```

Rules:

- **Unknown sections or keys are errors.** For example, `Farm = { StartingPlot = 4 }` stops startup instead of being ignored.
- Values are validated (types and ranges), and some are checked against each other (for example `StartingPlots ≤ MaxPlots`, and `DefaultCurrency` must be one of `Currencies`).
- **Dictionary settings are replaced as a whole:** `Economy.Currencies`, `Inventory.StartingItems`, `Security.Weights` and `Security.ActionRateLimits`. If you set `Currencies = { Gems = {...} }`, there are no Coins unless you list them too.
- The resolved config is frozen and available as `server.Config`.

## DataStore

| Key | Default | Description |
| --- | --- | --- |
| `Name` | `"OpenFarm_PlayerData"` | DataStore name. Changing it starts everyone fresh |
| `KeyPrefix` | `"player_"` | Key = `KeyPrefix .. UserId` |
| `AutosaveInterval` | `120` | Seconds between autosave passes |
| `SessionLockTimeout` | `600` | Seconds after which a lock left by a crashed server is considered stale and taken over |
| `LoadRetries` | `5` | Attempts to load (including waiting for another server's lock) before kicking |
| `SaveRetries` | `3` | Attempts per save |
| `RetryDelay` | `2` | Seconds, multiplied by the attempt number |
| `UseMemoryStore` | `"auto"` | `true`: always in-memory (nothing persists). `false`: always DataStores. `"auto"`: in-memory only in Studio when API access is disabled |
| `KickOnSessionLost` | `true` | Kick a player whose data was taken over by another server, so this server can't overwrite it |

## Inventory

| Key | Default | Description |
| --- | --- | --- |
| `Capacity` | `24` | Slots per player. Existing saves are raised to this value, never lowered |
| `StartingItems` | `{}` | `{ [itemId] = count }` for new players |
| `DropUnknownItems` | `false` | Delete saved items whose id no longer exists. When `false`, they're kept (but can't be used) in case you add the item back |

## Economy

| Key | Default | Description |
| --- | --- | --- |
| `Currencies` | `{ Coins = { Starting = 50, Max = 1000000000 } }` | Every currency with its starting balance and cap |
| `DefaultCurrency` | `"Coins"` | Used when a price or action doesn't name one |
| `MaxTradeQuantity` | `999` | Maximum units per buy or sell request |

## Farm

| Key | Default | Description |
| --- | --- | --- |
| `StartingPlots` | `6` | Plots unlocked for new players |
| `MaxPlots` | `12` | Total plots a player can own |
| `PlotUnlockCost` | `100` | Price of the first extra plot |
| `PlotUnlockCostGrowth` | `1.5` | Each further plot costs this many times more (rounded) |
| `PlotUnlockCurrency` | `""` | `""` uses `Economy.DefaultCurrency` |
| `OfflineGrowth` | `true` | Crops keep growing while the owner is offline |
| `TickInterval` | `1` | Seconds between stage-change checks (affects events and client updates, not growth accuracy) |
| `InteractionDistance` | `24` | Max studs between the character and a plot. Only enforced when you pass `GetPlotPosition` to the server. `0` disables |
| `WaterItem` | `""` | Item the player must own to water (not consumed). `""` = no requirement |

The price of the next plot is `round(PlotUnlockCost × PlotUnlockCostGrowth ^ plotsBought)`. With the defaults that's 100, 150, 225, 338, …

## Npc

| Key | Default | Description |
| --- | --- | --- |
| `DefaultInteractionDistance` | `12` | Studs, for NPCs without their own `InteractionDistance` |
| `SessionTimeout` | `300` | Seconds of inactivity before a dialogue expires |
| `RequirePosition` | `false` | When `true`, NPCs without an adornee (see `Npc:SetAdornee`) can't be talked to. When `false`, they skip the distance check |

## Security

| Key | Default | Description |
| --- | --- | --- |
| `KickEnabled` | `true` | Kick players whose violation score crosses `KickThreshold` |
| `KickThreshold` | `100` | |
| `DecayPerSecond` | `1` | Score forgiven per second |
| `DefaultWeight` | `5` | Score for violation kinds not listed in `Weights` |
| `Weights` | `{ InvalidPayload = 10, UnknownAction = 10, RateLimited = 2 }` | Score per violation kind |
| `LogViolations` | `true` | `warn` about violations (throttled per player) |
| `KickMessage` | `"You were disconnected for sending too many invalid requests."` | |
| `GlobalRateLimit` | `{ Capacity = 30, RefillPerSecond = 15 }` | Token bucket for all requests of one player |
| `DefaultActionRateLimit` | `{ Capacity = 8, RefillPerSecond = 4 }` | Token bucket per action and player |
| `ActionRateLimits` | `{}` | Per-action overrides, e.g. `{ ["Shop.Buy"] = { Capacity = 4, RefillPerSecond = 2 } }` |

`Capacity` is the burst size; `RefillPerSecond` is the sustained rate.

## Other server options

These are separate options to `OpenFarmServer.new`, not part of `Config`:

| Option | Description |
| --- | --- |
| `CustomData` | Template table saved under `profile.Data.Custom` for every player. New keys are added to existing saves automatically |
| `DataVersion` | Current data version (default `1`) |
| `Migrations` | `{ [fromVersion] = function(data) ... end }`. Upgrades saves step by step to `DataVersion`. Return a new table or change `data` in place |
| `GetPlotPosition` | `function(player, plotId): Vector3?`. Enables plot distance checks |
| `GetCharacterPosition` | `function(player): Vector3?`. Defaults to the character's root part position |

Migration example:

```lua
OpenFarmServer.new({
	DataVersion = 2,
	Migrations = {
		[1] = function(data)
			-- v1 -> v2: the item "carrot_seeds" was renamed to "carrot_seed"
			for _, slot in data.Inventory.Slots do
				if slot.Id == "carrot_seeds" then
					slot.Id = "carrot_seed"
				end
			end
		end,
	},
	-- ...
})
```

Migrations only run on existing saves. New players start directly at `DataVersion`. After migrating, missing keys are filled in from the current template.

If a save is newer than the server's `DataVersion` (for example during a rollback), the player is kicked rather than having their data downgraded.
