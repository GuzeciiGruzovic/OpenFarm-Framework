# OpenFarm-Framework

Open-source framework for Roblox and Luau game development, designed to provide modular inventory systems, persistent data management, crop growth mechanics, multiplayer synchronization, and reusable tools for independent developers.

OpenFarm gives you the server-authoritative core of a farming game: items, crops, plots, inventories, coins, shops, NPC dialogue and saving. Everything is driven by plain Luau tables, so you describe your game's content and OpenFarm runs the rules. Your game keeps full control of the world and the UI.

> **Status: 0.1.0, pre-release.** The framework is fully implemented and covered by an automated test suite that runs outside Roblox (see [Testing](#testing)). It has **not yet been play-tested in a live Roblox server**. Please read [Known limitations](#known-limitations) before you use it in production.

## Contents

- [Features](#features)
- [Quick start](#quick-start)
- [Installation](#installation)
- [Usage examples](#usage-examples)
- [Project structure](#project-structure)
- [Testing](#testing)
- [Security model](#security-model)
- [Known limitations](#known-limitations)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [License](#license)

## Features

### Implemented (0.1.0)

| Area | What you get |
| --- | --- |
| **Inventory** | Slot-based inventory with per-item stack limits. Atomic multi-item transactions (all-or-nothing), slot moves and swaps, capacity changes, and cleanup of saved data that no longer matches your item list. |
| **Crops** | Configurable crop definitions: growth time, custom stages and thresholds, yield ranges, bonus seed chance, watering boosts and regrowing crops with an optional harvest limit. Growth is computed from timestamps, so it is exact, cheap and keeps going while players are offline (configurable). |
| **Farm plots** | Per-player plots with plant, water, harvest and clear. Plots can be bought with a growing price. Optional server-side distance checks. Stage and "crop ready" events. |
| **Persistent data** | DataStore profiles with session locking (no duplication across servers), stale-lock recovery, retries with backoff, autosave, save on leave and shutdown, versioned migrations, template reconciliation, and a validity check before every write. In Studio it can fall back to an in-memory store. |
| **Multiplayer sync** | Two remotes total. Changes are batched per frame, and each changed domain is sent once (a changed plot is sent alone, not the whole farm). Farms are public (everyone sees every farm); inventories, balances, flags and stats go only to their owner. A client module mirrors the state and fires signals. |
| **NPC interaction** | Data-driven dialogue trees with conditions (`HasItem`, `MinCurrency`, `Flag`, `NotFlag`) and actions (`GiveItem`, `TakeItem`, `GiveCurrency`, `TakeCurrency`, `SetFlag`, `ClearFlag`, `OpenShop`). All checks run on the server and each choice is all-or-nothing. Distance checks, session timeouts, and custom condition and action types. |
| **Economy and shops** | Multiple currencies with caps, buy and sell price lists, shops that can be tied to an NPC, and atomic coin and item exchange. |
| **Server validation and anti-exploit** | Strict schema validation of every request (types, ranges, unknown keys, NaN, infinity, invalid UTF-8). Token-bucket rate limits (global and per action). A decaying violation score with an optional kick. The client is never trusted for state. |
| **Events and signals** | A dependency-free `Signal` class and an `EventBus` with declared event names, `"Farm.*"`-style wildcards and a strict mode that catches typos. The server publishes 26 events. |
| **Demo** | A complete playable example place: farm areas for 8 players, 4 crops, 2 NPCs with shops and a quest, and a simple UI. Built with the framework's public API only. |
| **Tests** | 191 automated unit, integration and presentation tests that run offline with [Lune](https://lune-org.github.io/docs). |

### Planned (not implemented yet)

These are ideas for future versions. They do **not** exist in the code today. See [ROADMAP.md](ROADMAP.md) for details.

- Verification in live Roblox servers and a published example place
- Strict-mode type checking (`--!strict`) with luau-lsp, plus selene and StyLua in CI
- Distribution as a Wally package and as a release `.rbxm`
- Seasons, weather, fertiliser and crop withering
- Player-to-player trading and gifting
- Quest chains on top of NPC flags
- Tools and character animations for farming actions
- Leaderboards and ordered DataStore statistics
- Localization support for item names and dialogue

## Quick start

Requirements: [Roblox Studio](https://create.roblox.com/) and [Rojo](https://rojo.space/) 7.x. The repository pins Rojo 7.7.1 and Lune 0.11.2 for [Aftman](https://github.com/LPGhatguy/aftman).

```sh
git clone https://github.com/GuzeCiiGruzovic/OpenFarm-Framework.git
cd OpenFarm-Framework
aftman install          # optional: installs the pinned rojo and lune
rojo serve              # serves the demo place on port 34890
```

In Roblox Studio, open a new **Baseplate** place, open the Rojo plugin and connect to `localhost:34890`. Then press **Play**.

This project uses port **34890** (`servePort` in `default.project.json`), so it can run next to another Rojo project on the default port 34872. To build a place file instead:

```sh
rojo build default.project.json -o OpenFarmDemo.rbxl
```

Saving in Studio needs **Game Settings → Security → Enable Studio Access to API Services**. With that setting off, OpenFarm warns once and uses an in-memory store, so data is lost when the test ends.

## Installation

See [docs/installation.md](docs/installation.md) for full instructions. In short:

1. **With Rojo (recommended).** Add the two framework folders to your own project file:

   ```json
   {
     "name": "MyFarmGame",
     "tree": {
       "$className": "DataModel",
       "ReplicatedStorage": {
         "OpenFarm": { "$path": "path/to/OpenFarm-Framework/src/Shared" }
       },
       "ServerScriptService": {
         "OpenFarmServer": { "$path": "path/to/OpenFarm-Framework/src/Server" }
       }
     }
   }
   ```

   The names `OpenFarm` (in ReplicatedStorage) and `OpenFarmServer` matter: the server module finds the shared module as `ReplicatedStorage.OpenFarm`.

2. **As a model file.** Run `rojo build package.project.json -o OpenFarm.rbxm` and insert the file in Studio. Move `OpenFarm` to ReplicatedStorage and `OpenFarmServer` to ServerScriptService.

## Usage examples

### Describe your content

```lua
-- ReplicatedStorage/GameContent (ModuleScript): shared by server and client
return {
	Items = {
		{ Id = "wheat_seed", DisplayName = "Wheat Seeds", Category = "Seed" },
		{ Id = "wheat", DisplayName = "Wheat", Category = "Crop" },
	},
	Crops = {
		{
			Id = "wheat",
			SeedItem = "wheat_seed",
			HarvestItem = "wheat",
			GrowthTime = 60, -- seconds
			Yield = { Min = 1, Max = 3 },
		},
	},
	Shops = {
		market = {
			Sells = { wheat_seed = { Price = 5 } },
			Buys = { wheat = { Price = 8 } },
		},
	},
}
```

### Start the server

```lua
-- ServerScriptService/Main.server.luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local OpenFarmServer = require(ServerScriptService.OpenFarmServer)
local Content = require(ReplicatedStorage.GameContent)

local server = OpenFarmServer.new({
	Items = Content.Items,
	Crops = Content.Crops,
	Shops = Content.Shops,
	Config = {
		Inventory = { StartingItems = { wheat_seed = 5 } },
		Farm = { StartingPlots = 4 },
	},
})

server.Events:On("Farm.Harvested", function(player, result)
	print(player.Name, "harvested", result.Amount, result.ItemId)
end)

server:Start()
```

### Use it from a LocalScript

```lua
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local OpenFarm = require(ReplicatedStorage.OpenFarm)
local Content = require(ReplicatedStorage.GameContent)

local items = OpenFarm.ItemRegistry.new(Content.Items)
local crops = OpenFarm.CropRegistry.new(Content.Crops, items)
local client = OpenFarm.Client.new({ Items = items, Crops = crops })

client.CurrenciesChanged:Connect(function(currencies)
	print("Coins:", currencies.Coins)
end)

client:Start() -- connects and downloads the player's state

local ok, result = client:Plant(1, "wheat_seed")
if not ok then
	warn(OpenFarm.Errors.describe(result)) -- e.g. "Something is already growing there."
end
```

Every client call returns `ok, result`. On failure `result` is an error code from `OpenFarm.Errors`. The server checks every request, so a modified client can't plant without seeds, sell items it doesn't have or reach plots that aren't its own.

### Add your own remote action

```lua
local V = require(game:GetService("ReplicatedStorage").OpenFarm).Validation

-- A one-time welcome gift. Call before server:Start().
server:RegisterAction("Gift.Claim", {
	Schema = V.object({}), -- the payload must be an empty table
	RateLimit = { Capacity = 2, RefillPerSecond = 0.2 },
	Handler = function(player)
		if server.Npc:GetFlag(player, "welcome_gift") then
			return false, "AlreadyClaimed"
		end
		local ok, err = server.Economy:Add(player, 25)
		if not ok then
			return false, err
		end
		server.Npc:SetFlag(player, "welcome_gift", true) -- flags are saved with the profile
		return true, { Coins = 25 }
	end,
})
-- client: local ok, data = client:Request("Gift.Claim", {})
```

See [examples/](examples/README.md) for the full demo and [docs/api.md](docs/api.md) for every function.

## Project structure

```text
src/
  Shared/   -> ReplicatedStorage.OpenFarm       (registries, inventory, growth model, signals, client)
  Server/   -> ServerScriptService.OpenFarmServer (services: data, inventory, economy, farm, NPC, network, security)
examples/demo/
  shared/   -> ReplicatedStorage.OpenFarmDemoContent
  server/   -> ServerScriptService.OpenFarmDemo (world builder + server script)
  client/   -> StarterPlayerScripts.OpenFarmDemoClient (UI + client script)
tests/      -> Lune test runner, test helpers and specs (not part of the place)
docs/       -> documentation
default.project.json  -> demo place (Rojo, port 34890)
package.project.json  -> framework only, for building an .rbxm
```

## Testing

The tests run on your computer with [Lune](https://lune-org.github.io/docs) (no Roblox Studio needed):

```sh
lune run tests/run                 # all tests
lune run tests/run Inventory       # only spec files whose name contains "Inventory"
lune run tests/run --verbose       # also print passing tests
```

Results for this release: **191 passed, 0 failed**, on Windows 11 with Lune 0.11.2. The suite covers:

- **Unit tests** for every shared module and server service.
- **Integration tests** that run the whole server with mock players, a mock DataStore and a mock network that copies values the way Roblox remotes do. These include two-server session locking, crashes and shutdown.
- **Presentation tests** that run the demo world, UI and client script against Lune's Roblox instance model, which checks every property name and value type against Roblox's API database.
- **Syntax checks** that compile every `.luau` file in the repository.

The test runner also checks that the Rojo builds contain the right scripts in the right places (`tests/verify_build.luau`). See [docs/testing.md](docs/testing.md).

## Security model

- **The server owns all state.** Clients send requests ("plant seed X in plot 3"). They never send results ("I now have 50 coins").
- **Every request is validated.** Schemas reject wrong types, unknown fields, out-of-range numbers, NaN, infinity, oversized strings or tables, and invalid UTF-8.
- **Rate limits.** A global and a per-action token bucket for each player.
- **Violation scoring.** Invalid or flooding requests add to a score that decays over time. Crossing the threshold kicks the player (configurable).
- **Atomic changes.** Purchases, harvests and NPC rewards either fully happen or not at all, so failures can't duplicate or lose items.
- **Session-locked saving.** A player's data can only be written by the server that holds their session, which prevents duplication when joining a second server.

Details: [docs/security.md](docs/security.md).

## Known limitations

- **Not yet play-tested in a live Roblox server or in Studio Play mode.** All tests run in Lune with simulated Roblox services. The Roblox-specific adapters (`RobloxTransport`, `RobloxStore` and the default `Players` and `BindToClose` hooks) are small, but they are not exercised by the automated tests.
- **No static type checking yet.** Files use non-strict Luau type annotations. They compile, but they have not been checked with luau-lsp.
- **The demo is intentionally simple.** It uses blocks for crops, supports 8 farm areas (a 9th player has a working farm without visuals) and has a minimal UI.
- **Character positions come from `HumanoidRootPart`.** Distance checks use the server's view of the character, which can lag behind the client by network latency. The default distances include slack for this.
- **The in-memory store is for testing.** It's used in Studio when API access is off and never persists anything.
- **No CI pipeline yet.** The tests run locally; continuous integration is planned.

## Documentation

- [Installation](docs/installation.md)
- [Architecture](docs/architecture.md)
- [Content definitions](docs/content.md): items, crops, shops, NPCs
- [Configuration](docs/configuration.md)
- [API reference](docs/api.md)
- [Networking and client](docs/networking.md)
- [Security](docs/security.md)
- [Testing](docs/testing.md)
- [Changelog](CHANGELOG.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md)

## Contributing

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, and run the test suite before opening a pull request.

## License

OpenFarm-Framework is released under the [MIT License](LICENSE).
