# Roadmap

This page lists **planned** work. Nothing here is implemented yet; see the [README](README.md#features) for what exists today. Priorities may change based on feedback, and there are no fixed dates.

## Next: 0.2 (verification and tooling)

- [ ] Play-test the demo in Roblox Studio and a live server with several players, and fix what comes up
- [ ] Publish an uncopylocked example place
- [ ] Continuous integration (GitHub Actions): run the Lune test suite and the Rojo build check on every pull request
- [ ] Strict type checking (`--!strict`) with luau-lsp, and exported types for the public API
- [ ] Linting and formatting with selene and StyLua
- [ ] Tests for `RobloxTransport` and `RobloxStore` against Lune's Roblox APIs where possible

## Distribution

- [ ] Wally package
- [ ] `.rbxm` attached to GitHub releases
- [ ] Versioned documentation for each release

## Gameplay features

- [ ] Crop withering when a ready crop isn't harvested in time
- [ ] Seasons and weather that change growth speed per crop
- [ ] Fertiliser and other consumable plot boosts
- [ ] Crop quality tiers that affect sell prices
- [ ] Player-to-player trading and gifting, with server-side escrow
- [ ] Quest chains built on top of NPC flags, with objectives and progress events
- [ ] Item crafting recipes (for example wheat to flour) using inventory transactions
- [ ] Shop stock limits and restock timers
- [ ] Tools and character animations for planting, watering and harvesting in the demo

## Platform features

- [ ] Leaderboards backed by OrderedDataStores
- [ ] Localization of item names and dialogue text
- [ ] Admin commands for inspecting and repairing player data
- [ ] Optional analytics hooks (economy sources and sinks)
- [ ] Helpers for MemoryStore-based cross-server features

## Contributing to the roadmap

Suggestions are welcome as GitHub issues. If you'd like to work on an item, comment on (or open) its issue first so work isn't duplicated. See [CONTRIBUTING.md](CONTRIBUTING.md).
