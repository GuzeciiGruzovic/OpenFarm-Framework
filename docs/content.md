# Content definitions

Your game's content is passed to `OpenFarmServer.new` as plain tables. The content is checked when the server starts. A misspelled field, a crop that points to a missing item or a shop that sells an unknown item stops startup with a clear error message. Validated definitions are frozen, so they can't be changed by accident later.

Item and crop definitions are usually kept in a ModuleScript in ReplicatedStorage so the client can use them too (display names, stages and growth predictions).

```lua
local server = OpenFarmServer.new({
	Items = Content.Items,  -- array (or dictionary keyed by Id)
	Crops = Content.Crops,  -- array (or dictionary keyed by Id)
	Shops = Content.Shops,  -- dictionary keyed by shop id
	Npcs = Content.Npcs,    -- array (or dictionary keyed by Id)
})
```

Identifiers (`Id`, item ids, flag names, node ids, shop ids) must match `^[%a_][%w_%-]*$`: start with a letter or `_`, then letters, digits, `_` or `-`, at most 64 characters.

## Items

| Field | Type | Default | Notes |
| --- | --- | --- | --- |
| `Id` | identifier | required | Unique |
| `DisplayName` | string | `Id` | 1–100 characters |
| `Category` | identifier | `"Misc"` | Used by `ItemRegistry:ByCategory` |
| `MaxStack` | integer | `99` | 1–1,000,000 per slot |
| `Description` | string | `nil` | Up to 2000 characters |
| `Icon` | string | `nil` | Any string, e.g. `"rbxassetid://123"` |
| `Tags` | {identifier} | `{}` | Used by `ItemRegistry:ByTag` |
| `Custom` | table | `{}` | Your own data; not validated |

```lua
{ Id = "watering_can", DisplayName = "Watering Can", Category = "Tool", MaxStack = 1, Tags = { "tool" } }
```

## Crops

| Field | Type | Default | Notes |
| --- | --- | --- | --- |
| `Id` | identifier | required | Unique |
| `DisplayName` | string | `Id` | |
| `SeedItem` | item id | required | Consumed when planting; each item can be the seed of only one crop |
| `HarvestItem` | item id | required | Granted on harvest |
| `GrowthTime` | number | required | Seconds from planting to ready, unwatered (0.001 to 1 year) |
| `Stages` | {string} | `{"Seed","Sprout","Growing","Ready"}` | 2–20 names; the last stage means "ready" |
| `StageThresholds` | {number} | evenly spaced | Growth fraction at which each stage starts. One per stage, starts at `0`, ends at `1`, strictly increasing |
| `Yield` | `{ Min, Max }` | `{1, 1}` | Random integer amount per harvest |
| `BonusSeedChance` | number | `0` | 0–1 chance to also get seeds back |
| `BonusSeedAmount` | integer | `1` | Seeds granted when the bonus triggers |
| `WaterSpeedMultiplier` | number | `1` | Growth speed while watered (≥ 1). `1` means the crop can't be watered |
| `WaterDuration` | number | `0` | Seconds one watering lasts; required (> 0) when the multiplier is above 1 |
| `Regrow` | `{ Stage, MaxHarvests? }` | `nil` | After a harvest the plant goes back to stage `Stage` instead of disappearing. After `MaxHarvests` harvests the plot is cleared (`nil` = never) |
| `Tags` | {identifier} | `{}` | |
| `Custom` | table | `{}` | Your own data, e.g. model names or colors |

```lua
{
	Id = "tomato",
	DisplayName = "Tomato",
	SeedItem = "tomato_seed",
	HarvestItem = "tomato",
	GrowthTime = 60,
	Stages = { "Seed", "Sprout", "Flowering", "Ripe" },
	StageThresholds = { 0, 0.2, 0.6, 1 },
	Yield = { Min = 2, Max = 3 },
	WaterSpeedMultiplier = 1.5,
	WaterDuration = 30,
	Regrow = { Stage = 3, MaxHarvests = 3 }, -- back to "Flowering" after each harvest
}
```

How growth works:

- Progress is measured in "growth seconds". A crop is ready once progress reaches `GrowthTime`.
- While watered, progress advances `WaterSpeedMultiplier` growth seconds per real second. Watering lasts `WaterDuration` seconds and can't be repeated until it runs out (`AlreadyWatered`). Ready crops can't be watered.
- With `Farm.WaterItem` set, the player must own that item to water (it isn't consumed).
- With `Regrow`, progress is reset to the start of the `Regrow.Stage` stage after each harvest.

## Shops

Shops are a dictionary keyed by shop id.

| Field | Type | Notes |
| --- | --- | --- |
| `DisplayName` | string | Optional |
| `Npc` | NPC id | Optional. Players must be within that NPC's interaction distance to use the shop |
| `Sells` | `{ [itemId] = { Price, Currency? } }` | Items the **player buys** |
| `Buys` | `{ [itemId] = { Price, Currency? } }` | Items the **player sells** |

`Price` is a whole number of currency per unit (0 or more). `Currency` defaults to `Economy.DefaultCurrency` and must be a configured currency.

```lua
Shops = {
	seed_shop = {
		DisplayName = "Mira's Seeds",
		Npc = "mira",
		Sells = { wheat_seed = { Price = 5 }, golden_seed = { Price = 3, Currency = "Gems" } },
	},
	market = {
		Buys = { wheat = { Price = 8 } },
	},
}
```

A purchase fails without changing anything if the player can't afford it (`InsufficientFunds`) or the items don't fit (`InventoryFull`). A sale fails if the player doesn't have the items (`MissingItem`) or the income would exceed the currency's `Max` (`BalanceCap`). One request can trade at most `Economy.MaxTradeQuantity` units.

## NPCs

```lua
{
	Id = "bram",
	DisplayName = "Bram",
	InteractionDistance = 14, -- studs; default Npc.DefaultInteractionDistance
	StartNode = "start",      -- default "start"
	Nodes = {
		start = {
			Text = "Fresh produce, {player}? I pay fair prices.", -- {player} = DisplayName
			Options = {
				{ Text = "I'd like to sell.", Actions = { { Type = "OpenShop", Shop = "market" } }, Close = true },
				{
					Text = "Here's the festival delivery (10 wheat).",
					Conditions = {
						{ Type = "HasItem", Item = "wheat", Count = 10 },
						{ Type = "NotFlag", Flag = "bram_festival" },
					},
					ShowWhenLocked = true, -- shown greyed out when the conditions fail
					Actions = {
						{ Type = "TakeItem", Item = "wheat", Count = 10 },
						{ Type = "GiveCurrency", Amount = 80 },
						{ Type = "SetFlag", Flag = "bram_festival" },
					},
					Next = "festival",
				},
				{ Text = "Goodbye.", Close = true },
			},
		},
		festival = {
			Text = "Wonderful! Here are 80 coins.",
			Options = { { Text = "Glad to help.", Close = true } },
		},
	},
}
```

| Node field | Notes |
| --- | --- |
| `Text` | Up to 2000 characters; `{player}` is replaced by the player's display name |
| `Speaker` | Optional name shown instead of the NPC's `DisplayName` |
| `Options` | Up to 12 options |

| Option field | Notes |
| --- | --- |
| `Text` | 1–300 characters |
| `Next` | Node to go to after the actions run |
| `Close` | `true` ends the dialogue after the actions run |
| `Conditions` | All must pass for the option to be shown and chosen |
| `Actions` | Run in order when the option is chosen |
| `ShowWhenLocked` | Show the option (with `Locked = true`) even when its conditions fail |

An option without `Next` (or with `Close = true`) ends the dialogue after its actions run. Every `Next` and the `StartNode` must name existing nodes, and every condition and action `Type` must be registered. Otherwise the server refuses to start. NPCs may also carry a `Custom` table for your own data.

### Built-in conditions

| Type | Fields | Passes when |
| --- | --- | --- |
| `HasItem` | `Item`, `Count?` (1) | The player has at least `Count` of `Item` |
| `MinCurrency` | `Amount`, `Currency?` | The balance is at least `Amount` |
| `Flag` | `Flag` | The player's flag is set |
| `NotFlag` | `Flag` | The player's flag isn't set |

### Built-in actions

| Type | Fields | Effect |
| --- | --- | --- |
| `GiveItem` / `TakeItem` | `Item`, `Count?` (1) | Adds or removes items |
| `GiveCurrency` / `TakeCurrency` | `Amount`, `Currency?` | Adds or removes currency |
| `SetFlag` / `ClearFlag` | `Flag` | Sets or clears a saved per-player flag |
| `OpenShop` | `Shop` | Returns the shop listing to the client as `view.Shop` |

All item, currency and flag changes of one option are applied together. If anything fails (for example the inventory is full), nothing changes and the player stays on the same node.

### Custom conditions and actions

```lua
local server -- declared first so the handlers below can use it
server = OpenFarmServer.new({
	-- ...
	NpcConditions = {
		MinHarvests = {
			Validate = function(def) -- optional, checked at startup
				if type(def.Count) ~= "number" then
					return false, "MinHarvests needs a Count"
				end
				return true
			end,
			Check = function(player, def, npcService)
				local profile = server.Data:GetProfile(player)
				return profile ~= nil and profile.Data.Stats.Harvests >= def.Count
			end,
		},
	},
	NpcActions = {
		Announce = {
			-- Plan adds item/currency/flag changes to the shared plan (applied atomically).
			-- CanRun can veto the option before anything changes.
			-- Run performs side effects after the plan was applied; a non-nil result is
			-- returned to the client as view.Results[<action type>] (here view.Results.Announce).
			Run = function(player, def, npcService)
				print(player.Name .. " " .. def.Message)
				return true
			end,
		},
	},
})
```

You can also call `server.Npc:RegisterCondition(name, condition)` and `server.Npc:RegisterAction(name, action)` before registering NPCs that use them. The `NpcConditions` and `NpcActions` options do this for you before your `Npcs` are validated.

The `plan` passed to `Plan(player, def, plan, npcService)` has `Items = { [itemId] = delta }`, `Currencies = { [currency] = delta }`, `Flags = { [flag] = true | false }` and `Results = { [key] = value }`. `Results` is returned to the client in `view.Results`. An error raised inside `Run` is logged with `warn` and doesn't undo the plan, which has already been applied. Put anything that must be atomic in `Plan` or `CanRun`.
