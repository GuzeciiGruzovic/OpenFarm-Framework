# Contributing to OpenFarm-Framework

Thanks for your interest in improving OpenFarm. Bug reports, documentation fixes, tests and features are all welcome.

## Before you start

- **Bugs:** open an issue with steps to reproduce, what you expected and what happened. Include the OpenFarm version, and whether it happened in Studio, a live server or the test suite.
- **Features:** open an issue to discuss the idea before writing a large change. Check [ROADMAP.md](ROADMAP.md); it may already be planned.
- **Security problems:** please report them privately, see [docs/security.md](docs/security.md#reporting-vulnerabilities).

## Development setup

```sh
git clone https://github.com/GuzeCiiGruzovic/OpenFarm-Framework.git
cd OpenFarm-Framework
aftman install            # installs the pinned lune and rojo from aftman.toml
lune run tests/run        # should print "... passed, 0 failed"
```

To try changes in Studio, run `rojo serve` (port 34890) and connect the Rojo plugin from a new Baseplate place.

## Making a change

1. Fork the repository and create a branch from `main`, for example `fix/harvest-bonus` or `feature/withering`.
2. Make your change, with tests (see below).
3. Run the full suite: `lune run tests/run`.
4. If you changed the project files or moved scripts, also run the build check from [docs/testing.md](docs/testing.md).
5. Update the documentation in `docs/` and the `Unreleased` section of [CHANGELOG.md](CHANGELOG.md).
6. Open a pull request that explains what changed and why.

## Code guidelines

- **Server-authoritative.** Clients send requests, never state. Validate every remote payload with a schema, and check the game rules in the server handler.
- **Atomic changes.** Operations that touch several things (items and coins, harvest and bonus seeds) must check everything first and then apply everything, without yielding in between.
- **Data-driven content.** Prefer new fields in content definitions over game-specific code. Validate new fields in the registry schemas so mistakes fail at startup.
- **Dependency injection.** Services take their dependencies (clock, store, transport, players) as options so they can run in tests. Don't call Roblox services directly from service logic. Add an option with a Roblox default instead.
- **No new runtime dependencies** without discussion; the framework is self-contained.
- **Style:** tabs for indentation, `PascalCase` for modules, classes, public methods and data fields, `camelCase` for locals and functions. Prefix internal methods with `_`. Keep the existing comment style: a block comment at the top of each module explaining what it does, and `---` comments on public functions.
- **Errors:** return `false, Errors.Code` for expected failures. Raise errors only for programming mistakes (invalid content or config, wrong arguments).
- **Saved data** must stay DataStore-safe (no mixed tables, NaN, functions or instances). Add a migration when you change the shape of saved data.

## Tests

- Put specs in `tests/specs/<Name>.spec.luau`; the runner picks them up automatically.
- Test the public behaviour, including error paths and edge cases (zero, negative, NaN, full inventory, player leaving mid-operation).
- Use `Fixtures.harness` for anything that needs a server, and the mock network for client and server tests.
- A bug fix should come with a test that fails without the fix.

## Commit messages

Use short, imperative subjects ("Add crop withering", "Fix bonus seeds when inventory is full") and explain the reasoning in the body if it isn't obvious.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE) of this project.
