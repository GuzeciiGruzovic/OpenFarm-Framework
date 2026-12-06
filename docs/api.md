# API reference

Conventions:

- **`ok, result`**: most operations return `true, value` on success or `false, errorCode` on failure. Error codes are strings listed in `OpenFarm.Errors` ([Errors](#errors)).
- **`player`**: a `Player` instance (or a mock in tests). Per-player functions return `nil` or `NotLoaded` while the player's data isn't loaded yet.
- Methods with a leading underscore are internal and may change without notice.

Contents: [OpenFarmServer](#openfarmserver) · [DataService](#dataservice) · [InventoryService](#inventoryservice) · [EconomyService](#economyservice) · [FarmService](#farmservice) · [NpcService](#npcservice) · [NetworkService](#networkservice) · [SecurityService](#securityservice) · [Events](#server-events) · [Client](#openfarmclient) · [Signal](#signal) · [EventBus](#eventbus) · [Inventory](#inventory) · [ItemRegistry](#itemregistry) · [CropRegistry](#cropregistry) · [GrowthModel](#growthmodel) · [Validation](#validation) · [RateLimiter](#ratelimiter) · [TableUtil](#tableutil) · [Errors](#errors) · [Stores](#stores)

---

## OpenFarmServer

`require(ServerScriptService.OpenFarmServer)`

### `OpenFarmServer.new(options): server`

Creates a server and validates the content and configuration. Raises an error with a descriptive message if anything is invalid.

| Option | Type | Description |
| --- | --- | --- |
| `Items`, `Crops`, `Npcs` | array or dictionary | Content definitions, see [content.md](content.md) |
| `Shops` | dictionary | Shop definitions keyed by shop id |
| `Config` | table | Overrides, see [configuration.md](configuration.md) |
| `NpcConditions`, `NpcActions` | `{ [name] = handler }` | Custom NPC condition and action types |
| `CustomData` | table | Template for `profile.Data.Custom` |
| `DataVersion`, `Migrations` | number, `{ [v] = fn }` | Save data versioning |
| `GetPlotPosition` | `(player, plotId) -> Vector3?` | Enables plot distance checks |
| `GetCharacterPosition` | `(player) -> Vector3?` | Default: character root part position |

Dependency overrides, mostly for tests: `Players`, `Store`, `Transport`, `Now`, `Clock`, `Random`, `Wait`, `Defer`, `JobId`, `Kick`, `BindToClose`, `IsStudio`, `ManualStep` (don't start the autosave and growth loops; call `server:Step()` yourself).

### Fields

| Field | Description |
| --- | --- |
| `server.Config` | Resolved, frozen configuration |
| `server.Items`, `server.Crops` | `ItemRegistry`, `CropRegistry` |
| `server.Data` | [DataService](#dataservice) |
| `server.Inventory` | [InventoryService](#inventoryservice) |
| `server.Economy` | [EconomyService](#economyservice) |
| `server.Farm` | [FarmService](#farmservice) |
| `server.Npc` | [NpcService](#npcservice) |
| `server.Network` | [NetworkService](#networkservice) |
| `server.Security` | [SecurityService](#securityservice) |
| `server.Replication` | Replication service (internal batching of state updates) |
| `server.Events` | [EventBus](#eventbus) with the [server events](#server-events) declared (strict) |
| `server.PlayerReady` | Signal `(player, profile)`: data loaded and attached to every service |
| `server.PlayerLeft` | Signal `(player)` |

### Methods

| Method | Description |
| --- | --- |
| `server:Start()` | Picks the data store, creates the remotes, handles players already in the game and future joins and leaves, binds shutdown saving and starts the loops. Call once, after registering custom actions and connecting events |
| `server:RegisterAction(name, definition)` | Adds a remote action, see [NetworkService:RegisterAction](#registeractionname-definition) |
| `server:IsPlayerReady(player): boolean` | `true` between `PlayerReady` and leaving |
| `server:Step(now?)` | Runs one growth tick and flushes replication (used with `ManualStep`) |
| `server:Shutdown()` | Saves and releases every profile (what `BindToClose` runs) |
| `server:Destroy()` | Disconnects everything; used by tests |

Static: `OpenFarmServer.Version`, `OpenFarmServer.Config` (the config module), `OpenFarmServer.MemoryStore`, `OpenFarmServer.RobloxStore`, `OpenFarmServer.EventNames`.

---

## DataService

Session-locked player profiles. `server.Data`.

| Member | Description |
| --- | --- |
| `GetProfile(player): Profile?` | The loaded profile, or `nil` |
| `WaitForProfile(player, timeout?): Profile?` | Yields until loaded (or timeout) |
| `GetProfiles(): { [player]: Profile }` | All loaded profiles |
| `MarkDirty(player, domain?)` | Call after changing `profile.Data` yourself, so the change is saved and (for replicated domains) sent to the client |
| `SaveProfile(player): (ok, err?)` | Saves now |
| `ReleaseProfile(player): (ok, err?)` | Saves, releases the session lock and forgets the profile (done automatically on leave) |
| `AutosaveStep()` | One autosave pass (run by the loop) |
| `SaveAll(release?)` | Saves (and optionally releases) every profile in parallel |
| `PeekData(userId)` | Reads stored data without locking (admin tools) |
| `RemoveData(userId): (ok, err?)` | Deletes stored data (e.g. right-to-erasure requests). Refused while the profile is loaded on this server; it can't detect other servers, so only use it for players who aren't in any server |
| `GetKey(userId): string` | DataStore key for a user |
| `GetTemplate()` | The data template |

`Profile`: `{ Player, UserId, Key, Data, IsNew, Dirty, Released, LoadedAt, LastSaved, LockTime }`.

Signals: `ProfileLoaded (player, profile)`, `BeforeSave (player, profile)` (handlers must not yield), `ProfileReleased (player, profile)`, `Changed (player, domain)`, `SaveFailed (player, message)`, `SessionLost (player)`.

Storing your own data:

```lua
local server = OpenFarmServer.new({ CustomData = { Tutorial = { Step = 1 } }, ... })

local profile = server.Data:GetProfile(player)
profile.Data.Custom.Tutorial.Step = 2
server.Data:MarkDirty(player, "Custom")
```

Only `Inventory`, `Currencies`, `Flags` and `Stats` are replicated to the client. `Custom` is saved but not sent. Send what you need yourself, for example with a custom action.

---

## InventoryService

`server.Inventory`. All functions take the player first.

| Method | Returns | Description |
| --- | --- | --- |
| `Get(player)` | `Inventory?` | The player's [Inventory](#inventory) object |
| `Give(player, itemId, count, reason?)` | `ok, err` | `InventoryFull`, `UnknownItem`, `InvalidQuantity` |
| `Take(player, itemId, count, reason?)` | `ok, err` | `MissingItem` |
| `Transact(player, changes, reason?)` | `ok, err` | `changes = { [itemId] = delta }`, all or nothing |
| `CanTransact(player, changes)` | `ok, err` | Check only |
| `CanAdd(player, itemId, count)` | `ok, err` | |
| `Move(player, from, to)` | `ok, err` | Moves, merges or swaps slots |
| `Count(player, itemId)` | `number` | |
| `Has(player, itemId, count?)` | `boolean` | |
| `Snapshot(player)` | `{ Capacity, Slots }` | Copy |

Signal: `Changed (player, deltas, reason)`.

---

## EconomyService

`server.Economy`. `currency` defaults to `Economy.DefaultCurrency`.

| Method | Returns | Description |
| --- | --- | --- |
| `GetBalance(player, currency?)` | `number?` | |
| `CanAfford(player, amount, currency?)` | `boolean` | |
| `Add(player, amount, currency?, reason?)` | `ok, err` | `BalanceCap` if it would exceed `Max` |
| `Spend(player, amount, currency?, reason?)` | `ok, err` | `InsufficientFunds` |
| `SetBalance(player, amount, currency?, reason?)` | `ok, err` | Clamped to `0..Max` |
| `Transact(player, deltas, reason?)` | `ok, err` | `deltas = { [currency] = delta }`, all or nothing |
| `CanTransact(player, deltas)` | `ok, err` | Check only |
| `HasCurrency(name)`, `GetDefaultCurrency()` | | |
| `RegisterShop(shopId, definition)` | | Adds a shop at runtime |
| `HasShop(shopId)`, `GetShop(shopId)` | | `GetShop` returns the listing |
| `GetShopFor(player, shopId)` | `ok, listing \| err` | With the access check (NPC distance) |
| `Buy(player, shopId, itemId, quantity)` | `ok, receipt \| err` | `{ ShopId, ItemId, Quantity, Cost, Currency }` |
| `Sell(player, shopId, itemId, quantity)` | `ok, receipt \| err` | `{ ShopId, ItemId, Quantity, Income, Currency }` |
| `SetAccessCheck(fn)` | | `fn(player, shopId, shop) -> (ok, err)`. OpenFarmServer installs one that checks the shop's NPC distance |

Shop listing: `{ Id, DisplayName, Npc, Sells = { { ItemId, DisplayName, Price, Currency } }, Buys = { ... } }`, sorted by price.

Signal: `BalanceChanged (player, currency, balance, delta, reason)`.

---

## FarmService

`server.Farm`. Plot ids are integers `1..Unlocked`.

| Method | Returns | Errors |
| --- | --- | --- |
| `Plant(player, plotId, seedItemId)` | `ok, view` | `InvalidPlot`, `PlotLocked`, `PlotOccupied`, `NotASeed`, `MissingItem`, `TooFar` |
| `Water(player, plotId)` | `ok, view` | `PlotEmpty`, `CannotWater`, `AlreadyWatered`, `MissingItem` (water item) |
| `Harvest(player, plotId)` | `ok, result` | `PlotEmpty`, `NotReady`, `InventoryFull` |
| `Clear(player, plotId)` | `ok` | `PlotEmpty` |
| `UnlockPlot(player)` | `ok, { PlotId, Cost, Currency }` | `MaxPlotsReached`, `InsufficientFunds` |
| `GetPlot(player, plotId)` | `view?` | |
| `GetPlots(player)` | `{ [plotIdString] = view }?` | |
| `GetFarmSnapshot(player)` | `{ Unlocked, MaxPlots, UnlockCost, Plots }?` | |
| `GetUnlockedCount(player)` | `number?` | |
| `GetUnlockCost(player)` | `number?` | `nil` at `MaxPlots` |
| `Step(now?)` | | Stage checks (run by the loop) |

Harvest result: `{ PlotId, CropId, ItemId, Amount, BonusSeeds, Regrowing }`.

Plot view (also what clients receive):

| Field | Description |
| --- | --- |
| `PlotId` | Plot id |
| `CropId` | Crop id |
| `Progress`, `GrowthTime` | Growth seconds so far / needed |
| `Fraction` | `0..1` |
| `Stage`, `StageName`, `StageCount` | Current stage (1-based) |
| `Ready` | Can be harvested |
| `TimeRemaining` | Real seconds until ready (accounts for watering) |
| `Watered`, `WateredUntil` | Watering state |
| `Harvests` | Harvests so far (regrowing crops) |
| `PlantedAt`, `LastTick` | Timestamps (`workspace:GetServerTimeNow()` scale) |
| `Unknown` | `true` if the saved crop no longer exists in your content (can only be cleared) |

Signals: `PlotChanged (player, plotId, view | nil)`, `FarmChanged (player)`.

---

## NpcService

`server.Npc`.

| Method | Returns | Description |
| --- | --- | --- |
| `Register(definition)` | | Adds an NPC (raises if invalid) |
| `Validate(definition)` | `ok, err` | |
| `Get(npcId)` | definition | |
| `SetAdornee(npcId, adornee)` | | Where the NPC is: a `BasePart`, `Model`, `Attachment`, `Vector3` or a function returning a `Vector3`. Used for distance checks |
| `GetPosition(npcId)` | `Vector3?` | |
| `CanReach(player, npcId)` | `ok, err` | `TooFar`, `NoCharacter`, `UnknownNpc` |
| `Interact(player, npcId)` | `ok, view \| err` | Starts the dialogue at `StartNode` |
| `Choose(player, npcId, optionIndex)` | `ok, view \| err` | `NoDialogue`, `InvalidOption`, `ConditionFailed`, `TooFar`, plus item and currency errors |
| `EndDialogue(player, reason?)` | | |
| `GetSession(player)` | `{ NpcId, NodeId, Updated }?` | |
| `GetFlag(player, flag)` / `SetFlag(player, flag, value)` | | Saved per-player booleans (also used by dialogue) |
| `RegisterCondition(name, { Validate?, Check })` | | See [content.md](content.md#custom-conditions-and-actions) |
| `RegisterAction(name, { Validate?, Plan?, CanRun?, Run? })` | | |

Dialogue view: `{ NpcId, DisplayName, NodeId, Speaker, Text, Options = { { Index, Text, Locked } }, Closed, Shop?, Results? }`. Use `Options[i].Index` when choosing: hidden options are left out of the list, but indexes refer to the node's full option list.

Signals: `DialogueStarted (player, npcId)`, `OptionChosen (player, npcId, nodeId, optionIndex)`, `DialogueEnded (player, npcId, reason)`.

---

## NetworkService

`server.Network`.

### `RegisterAction(name, definition)`

| Field | Description |
| --- | --- |
| `Schema` | Required validator for the payload, e.g. `Validation.object({ ... })` |
| `Handler` | Required. `function(player, payload) -> (ok, result)`. Return `false, "ErrorCode"` for expected failures. Errors raised inside are caught and logged; the client gets `InternalError` |
| `RateLimit` | Optional `{ Capacity, RefillPerSecond }` (default: `Security.ActionRateLimits[name]` or `DefaultActionRateLimit`) |
| `RequiresProfile` | Default `true`: refuse with `NotLoaded` until the player's data is loaded |

Action names must be unique. Registering a built-in name raises an error.

| Method | Description |
| --- | --- |
| `Send(player, channel, ...)` | Push a message to one client (`client.Notice` fires for the `"Notice"` channel) |
| `Broadcast(channel, ...)` | Push to all clients |
| `HasAction(name)` | |
| `HandleRequest(player, action, payload)` | The request pipeline (exposed for tests) |

```lua
server.Network:Send(player, "Notice", "Welcome", "Welcome to the valley!")
```

---

## SecurityService

`server.Security`.

| Member | Description |
| --- | --- |
| `Report(player, kind, detail?): score` | Adds `Weights[kind]` (or `DefaultWeight`) to the player's decaying score. Kicks at the threshold. Use it from your own handlers to flag suspicious requests |
| `GetScore(player)`, `GetViolationCount(player)` | |
| `Violation` | Signal `(player, kind, detail, score)` |

---

## Server events

`server.Events` is an [EventBus](#eventbus) in strict mode: listening to or emitting an undeclared name raises an error, which catches typos. Use `"Farm.*"` to listen to a whole group or `"*"` for everything.

| Event | Arguments |
| --- | --- |
| `Server.Started` / `Server.Stopping` | |
| `Player.Ready` | `player, profile` |
| `Player.Left` | `player` |
| `Data.ProfileLoaded` | `player, profile` |
| `Data.ProfileReleased` | `player` |
| `Data.Changed` | `player, domain` |
| `Data.Saved` | `player` |
| `Data.SaveFailed` | `player, message` |
| `Data.SessionLost` | `player` |
| `Inventory.Changed` | `player, deltas, reason` |
| `Economy.BalanceChanged` | `player, currency, balance, delta, reason` |
| `Economy.Purchased` / `Economy.Sold` | `player, receipt` |
| `Farm.Planted` / `Farm.Watered` / `Farm.Cleared` | `player, plotId, cropId` |
| `Farm.Harvested` | `player, result` |
| `Farm.StageChanged` | `player, plotId, stage, stageName` |
| `Farm.CropReady` | `player, plotId, cropId` |
| `Farm.PlotUnlocked` | `player, plotId, cost` |
| `Npc.DialogueStarted` | `player, npcId` |
| `Npc.OptionChosen` | `player, npcId, nodeId, optionIndex` |
| `Npc.DialogueEnded` | `player, npcId, reason` |
| `Security.Violation` | `player, kind, detail, score` |
| `Security.PlayerKicked` | `player, kind` |

To publish your own events, declare them first: `server.Events:Declare({ "Quest.Completed" })`.

---

## OpenFarm.Client

`require(ReplicatedStorage.OpenFarm).Client`. Runs in a LocalScript.

### `Client.new(options?)`

| Option | Description |
| --- | --- |
| `Items`, `Crops` | Registries (optional; `PredictPlot` needs `Crops`) |
| `Transport` | Default: `RobloxTransport.client()` |
| `LocalUserId` | Default: `Players.LocalPlayer.UserId` |
| `Now` | Default: `workspace:GetServerTimeNow` |

### `client:Start()`

Connects to the server and requests a full `Sync`, yielding until the request returns. `Ready` fires (and `State.Loaded` becomes `true`) when the first snapshot arrives. If the player's data was still loading during `Start`, the sync is refused with `NotLoaded`. The snapshot then arrives a moment later as a push from the server, so use `Ready` or `State.Loaded` rather than assuming the state is there right after `Start`.

### State

`client.State`: `{ Loaded, Currencies, Inventory = { Capacity, Slots }, Flags, Stats, Farms = { [userId] = { Unlocked, MaxPlots, UnlockCost, Plots } } }`. Treat it as read-only. It's replaced as updates arrive.

| Method | Description |
| --- | --- |
| `GetBalance(currency?)` | Defaults to `"Coins"` |
| `Count(itemId)` | |
| `GetFarm(userId?)` | Default: the local player |
| `GetPlot(userId?, plotId)` | Last view received from the server |
| `PredictPlot(userId?, plotId)` | View recomputed for "now" from the same growth model, for smooth progress bars between server updates |

### Requests

Each yields and returns `ok, result` (see the server methods for results and errors).

| Method | Server action |
| --- | --- |
| `Plant(plotId, seedId)` | `Farm.Plant` |
| `Water(plotId)` | `Farm.Water` |
| `Harvest(plotId)` | `Farm.Harvest` |
| `ClearPlot(plotId)` | `Farm.Clear` |
| `UnlockPlot()` | `Farm.UnlockPlot` |
| `MoveSlot(from, to)` | `Inventory.Move` |
| `GetShop(shopId)` | `Shop.Get` |
| `Buy(shopId, itemId, quantity?)` | `Shop.Buy` (quantity default 1) |
| `Sell(shopId, itemId, quantity?)` | `Shop.Sell` |
| `Interact(npcId)` | `Npc.Interact` |
| `Choose(npcId, optionIndex)` | `Npc.Choose` |
| `CloseDialogue()` | `Npc.Close` |
| `Request(action, payload?)` | Any action, including your own |

### Signals

| Signal | Arguments |
| --- | --- |
| `Ready` | |
| `Changed` | `domain` |
| `CurrenciesChanged` | `currencies` |
| `InventoryChanged` | `inventory` |
| `FlagsChanged` / `StatsChanged` | `flags` / `stats` |
| `FarmChanged` | `userId, plotId?` (`nil` = whole farm) |
| `FarmRemoved` | `userId` (that player left) |
| `Notice` | `code, message` |

---

## Signal

```lua
local signal = OpenFarm.Signal.new()
local connection = signal:Connect(function(a, b) print(a, b) end)
signal:Fire(1, 2)
connection:Disconnect()
```

| Method | Description |
| --- | --- |
| `Signal.new()`, `Signal.is(value)` | |
| `Connect(fn): connection` | `connection.Connected`, `connection:Disconnect()` |
| `Once(fn): connection` | Disconnects after the first call |
| `Fire(...)` | Each handler runs in its own thread; errors in one don't affect others |
| `Wait(timeout?)` | Yields until the next fire; returns its arguments, or nothing on timeout |
| `GetConnectionCount()`, `DisconnectAll()`, `Destroy()` | |

## EventBus

| Method | Description |
| --- | --- |
| `EventBus.new({ Strict? })` | Strict: only declared names may be used |
| `Declare(names)`, `GetDeclared()` | |
| `On(name, fn)`, `Once(name, fn)` | `name` may be `"Group.*"` or `"*"`. Wildcard handlers receive the event name first |
| `OnAny(fn)` | `fn(name, ...)` for every event |
| `Emit(name, ...)` | |
| `Wait(name, timeout?)` | |
| `GetSignal(name)`, `GetListenerCount(name)`, `Clear(name?)`, `Destroy()` | |

## Inventory

A slot inventory over a plain data table `{ Capacity, Slots = { { Id, Count } } }`. Used by `InventoryService`, and usable on its own (e.g. for chests).

| Member | Description |
| --- | --- |
| `Inventory.new(itemRegistry, data?, { Capacity? }?)` | |
| `Inventory.createData(capacity?)` | |
| `Inventory.sanitize(registry, data, { DropUnknownItems?, Capacity? }?)` | Repairs loaded data in place; returns a list of problems found |
| `Add(itemId, count, reason?)`, `Remove(itemId, count, reason?)` | `ok, err`. Fills existing stacks first; removes from the newest stacks first |
| `Transact(changes, reason?)`, `CanTransact(changes)` | All-or-nothing; removals are applied before additions |
| `CanAdd(itemId, count)`, `SpaceFor(itemId)` | |
| `Move(from, to)` | Move, merge or swap |
| `Count(itemId)`, `Has(itemId, count?)`, `Contents()` | |
| `GetCapacity()`, `SetCapacity(n)`, `UsedSlots()`, `FreeSlots()` | `SetCapacity` refuses to drop occupied slots |
| `GetSlot(i)`, `GetSlots()`, `Snapshot()`, `GetData()` | `GetData` returns the live table |
| `Clear(reason?)`, `Destroy()` | |
| `Changed` | Signal `(deltas, reason)` |

## ItemRegistry

`ItemRegistry.new(definitions)`, `ItemRegistry.validate(def)`, and methods `Get(id)`, `Has(id)`, `GetMaxStack(id)`, `GetDisplayName(id)`, `All()`, `ByCategory(category)`, `ByTag(tag)`, `Count()`.

## CropRegistry

`CropRegistry.new(definitions, itemRegistry)`, `CropRegistry.validate(def, items?)`, and methods `Get(id)`, `Has(id)`, `GetBySeed(seedItemId)`, `IsSeed(itemId)`, `All()`, `Count()`.

## GrowthModel

Pure functions over a crop definition and a `PlotRecord` (`{ CropId, Progress, LastTick, WateredUntil, Harvests, PlantedAt }`).

| Function | Description |
| --- | --- |
| `newPlot(crop, now)` | New record |
| `computeProgress(crop, plot, now)` | Progress at `now` without changing the record |
| `advance(crop, plot, now)` | Brings the record up to `now` |
| `fraction(crop, progress)`, `isReady(crop, progress)` | |
| `stageIndex(crop, progress)`, `stageName(crop, progress)` | |
| `timeUntilReady(crop, plot, now)` | Real seconds, including watering |
| `canWater(crop, plot, now)`, `water(crop, plot, now)` | |
| `regrow(crop, plot, now): boolean` | `false` when the plant is finished |
| `view(crop, plot, now)` | The plot view described under FarmService |

## Validation

A validator is `function(value, path?) -> (ok, errorMessage?)`.

| Constructor | Options |
| --- | --- |
| `string(opts?)` | `minLength`, `maxLength` (default 200), `pattern`. Rejects invalid UTF-8 |
| `identifier(maxLength?)` | `^[%a_][%w_%-]*$`, default max 64 |
| `number(opts?)`, `integer(opts?)` | `min`, `max`. Rejects NaN and ±infinity |
| `boolean()`, `literal(value)`, `enum(values)`, `any()` | |
| `optional(v)`, `oneOf(v1, v2, ...)` | |
| `array(v, opts?)` | `minLength`, `maxLength` (default 100). Must be a proper array |
| `object(shape, opts?)` | `strict` (default `true`: unknown keys are rejected) |
| `map(keyV, valueV, maxEntries?)` | Default max 200 entries |
| `assert(v, value, path?)` | Raises on failure |

Helpers: `isFiniteNumber(x)`, `isInteger(x)`.

```lua
local V = OpenFarm.Validation
local schema = V.object({
	PlotId = V.integer({ min = 1, max = 64 }),
	Note = V.optional(V.string({ maxLength = 50 })),
})
print(schema({ PlotId = 3 })) --> true
print(schema({ PlotId = 0 })) --> false   payload.PlotId: ... (message text varies)
```

## RateLimiter

`RateLimiter.new({ Capacity, RefillPerSecond, Clock? })`, and methods `Consume(key, cost?) -> boolean`, `Peek(key)`, `Reset(key)`, `Remove(key)`, `RemovePrefix(prefix)`.

## TableUtil

`deepCopy`, `deepFreeze`, `deepEqual`, `reconcile(target, template)` (fills missing keys), `count`, `keys`, `merge`, and `isDataStoreSafe(value) -> (ok, reason?)` (no functions, instances, NaN or infinity, mixed or sparse tables, cycles or metatables; depth up to 32).

## Errors

`Errors.describe(code) -> string` (a player-facing message; unknown codes are returned as-is) and `Errors.isKnown(code)`. Codes:

`InvalidPayload`, `UnknownAction`, `RateLimited`, `NotLoaded`, `InternalError`, `NoCharacter`, `TooFar`, `UnknownItem`, `InvalidQuantity`, `InventoryFull`, `MissingItem`, `InvalidSlot`, `InvalidPlot`, `PlotLocked`, `PlotOccupied`, `PlotEmpty`, `NotASeed`, `NotReady`, `AlreadyWatered`, `CannotWater`, `MaxPlotsReached`, `UnknownCurrency`, `InvalidAmount`, `InsufficientFunds`, `BalanceCap`, `UnknownShop`, `NotForSale`, `NotBuying`, `UnknownNpc`, `NoDialogue`, `InvalidOption`, `ConditionFailed`, `SessionLocked`, `SessionLost`, `DataError`.

## Stores

A store has `GetAsync`, `SetAsync`, `UpdateAsync(key, transform)` and `RemoveAsync`, each returning `(ok, valueOrError)`.

- `OpenFarmServer.RobloxStore.new(name)`: DataStoreService, with request-budget waiting and `pcall`.
- `OpenFarmServer.MemoryStore.new()`: in memory, with test helpers `FailNext(count, message?)`, `Peek(key)`, `Poke(key, value)` and `GetRequestCount()`.

Pass any object with this interface as the `Store` option, for example to wrap a different persistence library.
