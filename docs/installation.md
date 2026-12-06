# Installation

OpenFarm is two folders of Luau code:

| Folder | Put it at | Contains |
| --- | --- | --- |
| `src/Shared` | `ReplicatedStorage.OpenFarm` | Code used by both server and client: registries, inventory, growth model, signals, validation, the client module |
| `src/Server` | `ServerScriptService.OpenFarmServer` | Server-only services: data, inventory, economy, farm, NPCs, networking, security |

The names matter. `OpenFarmServer` looks for the shared code at `ReplicatedStorage.OpenFarm`.

## Requirements

- Roblox Studio
- [Rojo](https://rojo.space/) 7.x for options A and B (the repository pins 7.7.1)
- Optional: [Aftman](https://github.com/LPGhatguy/aftman), which installs the pinned Rojo and [Lune](https://lune-org.github.io/docs) versions from `aftman.toml`
- Optional: Lune 0.11.x, to run the test suite

```sh
git clone https://github.com/GuzeCiiGruzovic/OpenFarm-Framework.git
cd OpenFarm-Framework
aftman install
```

## Option A: try the demo place

```sh
rojo serve
```

`default.project.json` sets `"servePort": 34890`, so the demo serves on **port 34890** and won't clash with another Rojo project on the default port (34872). In Studio:

1. Create a new **Baseplate** place.
2. Open the Rojo plugin, set the port to `34890` and click **Connect**.
3. Press **Play**.

The project syncs the framework, the demo scripts and a baseplate with a spawn. Rojo then manages those instances in the place.

To get a place file instead:

```sh
rojo build default.project.json -o OpenFarmDemo.rbxl
```

## Option B: add OpenFarm to your Rojo project

Copy or link the repository (for example as a git submodule in `packages/OpenFarm-Framework`), then add the two folders to your own project file:

```json
{
  "name": "MyFarmGame",
  "tree": {
    "$className": "DataModel",
    "ReplicatedStorage": {
      "$className": "ReplicatedStorage",
      "OpenFarm": { "$path": "packages/OpenFarm-Framework/src/Shared" }
    },
    "ServerScriptService": {
      "$className": "ServerScriptService",
      "OpenFarmServer": { "$path": "packages/OpenFarm-Framework/src/Server" }
    }
  }
}
```

Your project keeps its own port and settings; OpenFarm's `default.project.json` is only for the demo.

## Option C: model file (no Rojo in your workflow)

```sh
rojo build package.project.json -o OpenFarm.rbxm
```

In Studio, right-click **ServerScriptService → Insert from File…** and choose `OpenFarm.rbxm`. It contains a folder with two children:

- Move `OpenFarm` (a ModuleScript) to **ReplicatedStorage**.
- Move `OpenFarmServer` (a ModuleScript) to **ServerScriptService**.
- Delete the now-empty folder.

## Enabling saving in Studio

DataStores in Studio need **Game Settings → Security → Enable Studio Access to API Services**. With the default `DataStore.UseMemoryStore = "auto"`, OpenFarm checks this when the server starts:

- **Enabled:** real DataStores are used. Studio sessions read and write your experience's real data, so consider a separate `DataStore.Name` for testing.
- **Disabled:** OpenFarm prints one warning and uses an in-memory store. Everything works, but nothing is saved after the test ends.

In live servers OpenFarm always uses DataStores, unless you set `UseMemoryStore = true`.

## Minimal setup

Server (a `Script` in ServerScriptService):

```lua
local ServerScriptService = game:GetService("ServerScriptService")
local OpenFarmServer = require(ServerScriptService.OpenFarmServer)

local server = OpenFarmServer.new({
	Items = {
		{ Id = "wheat_seed", DisplayName = "Wheat Seeds" },
		{ Id = "wheat", DisplayName = "Wheat" },
	},
	Crops = {
		{ Id = "wheat", SeedItem = "wheat_seed", HarvestItem = "wheat", GrowthTime = 60 },
	},
	Config = { Inventory = { StartingItems = { wheat_seed = 3 } } },
})
server:Start()
```

Client (a `LocalScript` in StarterPlayerScripts):

```lua
local OpenFarm = require(game:GetService("ReplicatedStorage"):WaitForChild("OpenFarm"))

local client = OpenFarm.Client.new() -- registries are optional on the client
client:Start()
print("Wheat seeds:", client:Count("wheat_seed"))
```

To share item and crop definitions with the client (for display names and growth predictions), put them in a ModuleScript in ReplicatedStorage and pass registries to `Client.new`, as the demo does in `examples/demo/shared/DemoContent.luau`.

## Next steps

- [Content definitions](content.md): items, crops, shops and NPCs
- [Configuration](configuration.md): every setting and its default
- [API reference](api.md)
