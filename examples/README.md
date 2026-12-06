# Examples

## Demo place (`examples/demo`)

A small, complete farming game built only with OpenFarm's public API.

```sh
rojo serve   # from the repository root; port 34890
```

Connect the Rojo plugin in a new Baseplate place to `localhost:34890` and press **Play**. Or build a place file with `rojo build default.project.json -o OpenFarmDemo.rbxl`.

### What to try

1. Walk to your farm, a row of soil plots with a sign showing your name. Each player gets one of 8 farm areas.
2. Stand on a plot and press **E** to plant the selected seed. You start with 6 wheat seeds. Pick another seed in the inventory panel.
3. Watch the crop grow through its stages. Carrots and pumpkins can be **watered** for faster growth.
4. **Harvest** when the label says *Ready!*. Wheat sometimes gives seeds back. Tomatoes keep producing up to three times.
5. Talk to **Mira** (blue) for seeds and a one-time starter gift.
6. Talk to **Bram** (orange) to sell crops, and bring him 10 wheat for the festival delivery (80 coins, once).
7. Buy more plots: the plot after your last unlocked one shows its price.
8. Leave and rejoin. Your farm kept growing while you were away (with Studio API access enabled, see the main README).

### Files

| File | Runs on | What it shows |
| --- | --- | --- |
| [`shared/DemoContent.luau`](demo/shared/DemoContent.luau) | both | All content and config as data: 8 items, 4 crops (bonus seeds, watering, regrowing), 2 shops, 2 NPCs with conditions, actions and flags |
| [`server/Demo.server.luau`](demo/server/Demo.server.luau) | server | Creating and starting `OpenFarmServer`, plot distance checks via `GetPlotPosition`, listening to events |
| [`server/DemoWorld.luau`](demo/server/DemoWorld.luau) | server | Building the world and keeping it in sync with `PlayerReady`, `PlotChanged` and `FarmChanged`; NPC models as adornees for distance checks |
| [`client/DemoClient.client.luau`](demo/client/DemoClient.client.luau) | client | `OpenFarm.Client`: state signals, requests, error notices, local proximity prompts on your own plots, NPC dialogue and shops, `PredictPlot` for live timers |
| [`client/DemoUI.luau`](demo/client/DemoUI.luau) | client | A plain UI built from code: coins, inventory, plot list, dialogue and shop windows |

### Design notes

- **The server builds the world.** Farms and crops are created on the server, so every player sees every farm without extra replication code.
- **Plot prompts are created by the client**, only on the local player's own farm, so you never see prompts for other players' plots. The server still checks ownership and distance for every request.
- **The UI never decides anything.** It shows `client.State` and sends requests. Errors come back as codes, shown with `OpenFarm.Errors.describe`.
- The demo uses simple blocks for crops. Replace `DemoWorld:_refreshPlot` with your own models (for example by stage name) to give it your own look.

### Using it as a template

1. Copy `examples/demo` into your project.
2. Replace the content in `DemoContent.luau` with your items, crops, shops and NPCs.
3. Replace `DemoWorld` and `DemoUI` with your own world and interface. The OpenFarm calls stay the same.
