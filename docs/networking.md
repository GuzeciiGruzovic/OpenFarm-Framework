# Networking and the client

OpenFarm creates one folder with two remotes when the server starts:

```text
ReplicatedStorage
└─ OpenFarmNet (Folder)
   ├─ Request (RemoteFunction)  client → server: actions
   └─ Push    (RemoteEvent)     server → client: state updates
```

`OpenFarm.Client` wraps both. You only need the details below for a custom client, debugging or your own actions.

## Requests

```lua
local response = Request:InvokeServer(action, payload)
-- response = { ok = true, data = ... }  or  { ok = false, error = "ErrorCode" }
```

`Client:Request(action, payload)` turns this into `ok, dataOrError`. If the remote call itself fails (for example the server isn't reachable), it returns `false, "InternalError"`.

Server pipeline for every request, in order:

1. `action` must be a non-empty string (otherwise `InvalidPayload`) naming a registered action (otherwise `UnknownAction`). Both count as violations.
2. The global rate limit and the action's rate limit; otherwise `RateLimited` (counts as a violation).
3. The player's data must be loaded (unless the action sets `RequiresProfile = false`); otherwise `NotLoaded`.
4. The payload must pass the action's schema; otherwise `InvalidPayload` (counts as a violation).
5. The handler runs in a protected call. Its `ok, result` becomes the response; a raised error becomes `InternalError` and is logged on the server.

### Built-in actions

| Action | Payload | Data on success |
| --- | --- | --- |
| `Sync` | none / `{}` | `{ Snapshot, Farms = { [userIdString] = farm } }` |
| `Farm.Plant` | `{ PlotId, SeedId }` | plot view |
| `Farm.Water` | `{ PlotId }` | plot view |
| `Farm.Harvest` | `{ PlotId }` | `{ PlotId, CropId, ItemId, Amount, BonusSeeds, Regrowing }` |
| `Farm.Clear` | `{ PlotId }` | |
| `Farm.UnlockPlot` | none / `{}` | `{ PlotId, Cost, Currency }` |
| `Inventory.Move` | `{ From, To }` | |
| `Shop.Get` | `{ ShopId }` | shop listing |
| `Shop.Buy` / `Shop.Sell` | `{ ShopId, ItemId, Quantity }` | receipt |
| `Npc.Interact` | `{ NpcId }` | dialogue view |
| `Npc.Choose` | `{ NpcId, Option }` | dialogue view (`Closed = true` when it ended) |
| `Npc.Close` | none / `{}` | |

Plot ids must be integers from 1 to `Farm.MaxPlots`. `Quantity` must be an integer from 1 to `Economy.MaxTradeQuantity`. Slot indexes must be integers from 1 to 1000, and `Option` must be from 1 to 12. Extra keys are rejected. `Sync` has its own stricter rate limit (burst 3, then one every 5 seconds).

## Push channels

`Push.OnClientEvent` fires with `(channel, ...)`:

| Channel | Arguments | Sent to |
| --- | --- | --- |
| `Snapshot` | `{ UserId, Currencies, Inventory, Flags, Stats, Farm }` | Owner, when their data is ready |
| `Inventory` | `{ Capacity, Slots }` | Owner |
| `Currencies` | `{ [currency] = balance }` | Owner |
| `Flags` | `{ [flag] = true }` | Owner |
| `Stats` | `{ Planted, Harvests, Harvested }` | Owner |
| `Farm` | `userId, { Unlocked, MaxPlots, UnlockCost, Plots }` | Everyone |
| `FarmPlot` | `userId, plotId, view or false` | Everyone (`false` = plot is now empty) |
| `FarmRemoved` | `userId` | Everyone, when that player leaves |
| `Notice` | `code, message` | Sent only by your code via `server.Network:Send(player, "Notice", ...)` |

Updates are batched: all changes made in one frame are flushed together, with one message per changed domain.

Remote limitations shape the formats. Dictionaries keyed by numbers become string keys (`Plots["3"]`, `Farms["12345"]`), and nothing sent contains functions, instances or mixed tables. The test suite's mock network enforces this, so a change that sends a value Roblox can't replicate fails the tests.

## Client prediction

Plot views include `Progress`, `LastTick`, `WateredUntil` and the timestamps the server used. `Client:PredictPlot(userId, plotId)` reruns `GrowthModel` with `workspace:GetServerTimeNow()`, so you can animate progress bars and countdowns smoothly. Predictions are display only. The server decides when a crop is ready, and a harvest request that's slightly too early just returns `NotReady`.

## Writing your own actions

```lua
local V = OpenFarm.Validation

server:RegisterAction("Inventory.Drop", {
	Schema = V.object({
		ItemId = V.identifier(),
		Count = V.integer({ min = 1, max = 99 }),
	}),
	RateLimit = { Capacity = 5, RefillPerSecond = 2 },
	Handler = function(player, payload)
		local ok, err = server.Inventory:Take(player, payload.ItemId, payload.Count, "Drop")
		if not ok then
			return false, err
		end
		-- spawn a pickup in the world here
		return true
	end,
})
```

Guidelines:

- **Validate shape with the schema and rules in the handler.** The schema makes sure `payload.Count` is an integer. The handler decides whether the player may do it.
- **Never accept results from the client.** Take "drop item X", not "my inventory is now Y".
- **Check positions on the server** when an action depends on where the player is (use the character position, not a position from the payload).
- **Return error codes, don't raise.** `return false, "NotEnoughSpace"` reaches the client as is. A raised error is logged and returned as `InternalError`.
- **Call `server.Security:Report(player, "Kind")`** for requests that an honest client can't send, so repeated attempts lead to a kick.

## Using the client

```lua
local client = OpenFarm.Client.new({ Items = items, Crops = crops })

client.FarmChanged:Connect(function(userId, plotId)
	if userId == game:GetService("Players").LocalPlayer.UserId then
		refreshPlots()
	end
end)

client.Ready:Connect(function()
	print("Loaded with", client:GetBalance(), "coins")
end)

client:Start()
```

The demo's [DemoClient.client.luau](../examples/demo/client/DemoClient.client.luau) is a complete example with proximity prompts, a dialogue window and a shop.
