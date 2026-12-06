# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project aims to follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Until 1.0.0, minor versions may contain breaking changes.

## [Unreleased]

## [0.1.0] - Unreleased

First version of the framework.

### Added

- **Shared modules** (`ReplicatedStorage.OpenFarm`): `Signal`, `EventBus` (wildcards, strict mode), `Validation`, `TableUtil`, `RateLimiter`, `Errors`, `Protocol`, `ItemRegistry`, `CropRegistry`, `GrowthModel`, `Inventory`, `RobloxTransport` and `Client`.
- **Server** (`ServerScriptService.OpenFarmServer`):
  - `DataService`: session-locked DataStore profiles with stale-lock recovery, retries, autosave, release on leave and shutdown, migrations, template reconciliation and DataStore-safety checks. In-memory fallback in Studio.
  - `InventoryService`: per-player slot inventories with atomic transactions.
  - `EconomyService`: multiple currencies with caps, NPC-bound shops, buying and selling.
  - `FarmService`: plots with planting, watering, harvesting, clearing, buying plots, offline growth and stage events.
  - `NpcService`: data-driven dialogue with conditions, transactional actions, flags, distance checks and custom condition and action types.
  - `NetworkService`, `ReplicationService` and `SecurityService`: two remotes, schema validation, rate limits, violation scoring and batched replication (public farms, private inventories and balances).
  - Configuration with validation of every key, and 26 public events.
- **Demo place** with 8 farm areas, 4 crops, 2 NPCs, shops, a quest and a UI.
- **Test suite** running in Lune: unit, integration and presentation tests, plus a Rojo build check.
- Documentation: README, installation, architecture, content, configuration, API, networking, security and testing guides.
- Rojo project on port 34890 and a package project for building an `.rbxm`.
