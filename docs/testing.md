# Testing

OpenFarm's tests run outside Roblox with [Lune](https://lune-org.github.io/docs), a standalone Luau runtime. They need no Studio, no place file and no network access.

## Running

From the repository root:

```sh
aftman install                    # once: installs the pinned lune and rojo
lune run tests/run                # everything
lune run tests/run Farm           # spec files whose name contains "Farm"
lune run tests/run --verbose      # list passing tests too
```

The runner first compiles every `.luau` file in `src/`, `examples/` and `tests/` (syntax check), then runs each `tests/specs/*.spec.luau` file. It prints failures with their location and exits with code 1 if anything failed, so it can be used in CI.

To check the Rojo builds as well:

```sh
rojo build default.project.json -o build/OpenFarmDemo.rbxl
rojo build package.project.json -o build/OpenFarm.rbxm
lune run tests/verify_build
```

This checks that every script ended up in the right service with the right class, that script sources match the files on disk and that no server code is in ReplicatedStorage.

## How Roblox code runs in Lune

- **`tests/lib/VirtualTree.luau`** reads `default.project.json` and builds a tree of instance-like nodes using Rojo's rules (`init.luau` folders become ModuleScripts, `*.server.luau` becomes a Script, and so on). Its loader runs each file with a Roblox-style `script` global and a `require` that accepts those nodes. The framework's `require(script.Parent.X)` calls work unchanged.
- **`tests/lib/Mocks.luau`** provides players (with `Kick` and a position), a controllable clock, a scripted random generator and a **mock network**. The mock network copies every argument the way Roblox remotes do and **rejects values remotes can't carry**: functions, mixed or sparse tables, and so on.
- **`OpenFarmServer.MemoryStore`** stands in for DataStores. It can inject failures (`FailNext`) and expose raw records (`Peek`, `Poke`).
- **`tests/lib/Fixtures.luau`** has sample content and a `harness()` that builds a complete server with all of the above, in manual-step mode.
- **`tests/lib/RobloxDom.luau`** wraps Lune's Roblox instance model (`@lune/roblox`) for the demo's world and UI code. Property names and value types are checked against Roblox's API database, so a typo like `part.Colour` fails a test. Engine behaviour Lune doesn't have (events, `GetAttributeChangedSignal`, `Model:GetPivot`, `WaitForChild`) is simulated.
- **`tests/lib/TestKit.luau`** is a small `describe` / `it` / `expect` framework.

## What's covered

| Spec | Covers |
| --- | --- |
| `Signal`, `EventBus` | Connections, ordering, `Once`, `Wait` with timeouts, wildcards, strict mode, error isolation |
| `Validation`, `TableUtil`, `RateLimiter` | Every validator including NaN, infinity, UTF-8 and limits; DataStore-safety rules; token refill |
| `Registries` | Item and crop definition checks, defaults, freezing, cross-references |
| `GrowthModel` | Growth with and without water, stage thresholds, regrowing, clock skew |
| `Inventory` | Stacking, capacity, transactions, moves, sanitizing corrupted data |
| `DataService` | New and existing profiles, migrations, session locks across two servers, stale locks, lost locks, retries, release races, shutdown |
| `FarmService`, `EconomyService`, `NpcService` | Operations and their error paths, events, atomicity, offline growth on and off |
| `NetworkSecurity` | Request pipeline, schemas, rate limits, scoring and kicks, handler errors |
| `Config` | Defaults, overrides, unknown keys, cross-field checks |
| `Integration` | Full server and several clients over the mock network: replication, private data, late joiners, moving to another server, double-session kicks, shutdown saving, strict events |
| `ReadmeExamples` | The usage examples from the README |
| `DemoContent`, `DemoPresentation` | The demo's content loads; the world, UI and client script work against the Roblox instance model |

## Writing tests

Spec files get these globals: `describe`, `it`, `beforeEach`, `afterEach`, `expect`, `require` (the virtual-tree loader), `task`, `Shared` and `Server` (the framework's nodes), `Tree`, `Mocks`, `Fixtures`, `RobloxDom`, `VirtualTree`, `Vector3`, `ROOT`, `WarnLog` and `CaptureWarn`. `warn` is captured, so expected warnings don't clutter the output.

```lua
local OpenFarmServer = require(Server)

describe("my feature", function()
	it("does the thing", function()
		local h = Fixtures.harness(OpenFarmServer, Mocks)
		local player = h.Join(1, "Ava")

		h.Server.Farm:Plant(player, 1, "wheat_seed")
		h.Clock.Advance(60)
		local ok, result = h.Server.Farm:Harvest(player, 1)

		expect(ok).toBe(true)
		expect(result.ItemId).toBe("wheat")
	end)
end)
```

Matchers: `toBe`, `toEqual` (deep), `toBeNil`, `toBeTruthy`, `toBeFalsy`, `toBeCloseTo`, `toBeGreaterThan`, `toBeGreaterThanOrEqual`, `toBeLessThan`, `toBeLessThanOrEqual`, `toHaveLength`, `toContain`, `toBeType`, `toThrow(substring?)`, each with `.never`.

## What tests don't cover

The automated tests can't replace a real Roblox server:

- `RobloxTransport` and `RobloxStore` (the real remote and DataStore adapters) aren't executed.
- Physics, real character movement, real `ProximityPrompt` behaviour and rendering aren't tested.
- DataStore limits and throttling are only modelled by retries.

Play-test in Studio (and ideally in a live server with several players) before relying on OpenFarm in production. Please report what you find.
