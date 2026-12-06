--[[
	Runs the demo's world builder and UI against Lune's Roblox instance
	model (see tests/lib/RobloxDom.luau). Every property the demo sets is
	checked against Roblox's reflection database, and the world reacts to
	real server events.
]]

local Signal = require(Shared.Signal)
local dom = RobloxDom.create(Signal)

local dataModel = dom.Instance.new("DataModel")
local workspaceService = dataModel:GetService("Workspace")
local playerGui = dom.Instance.new("PlayerGui")
local localPlayer = { UserId = 1, Name = "Ava", DisplayName = "Ava" }
function localPlayer:WaitForChild(name)
	return if name == "PlayerGui" then playerGui else nil
end

-- The demo client talks to "remotes" in ReplicatedStorage.OpenFarmNet; these
-- fakes forward to whichever mock client transport the current test sets.
local current = { Transport = nil, Clock = nil }
local fakeRequest = {}
function fakeRequest:InvokeServer(action, payload)
	return current.Transport:Request(action, payload)
end
local fakePush = { OnClientEvent = {} }
function fakePush.OnClientEvent:Connect(handler)
	return current.Transport:OnMessage(handler)
end
local fakeNet = {}
function fakeNet:WaitForChild(name)
	return if name == "Request" then fakeRequest else fakePush
end

local replicatedStorage = {}
function replicatedStorage:FindFirstChild(name)
	if name == "OpenFarmNet" then
		return fakeNet
	end
	return Tree.ReplicatedStorage:FindFirstChild(name)
end
replicatedStorage.WaitForChild = replicatedStorage.FindFirstChild

local promptService = { PromptTriggered = Signal.new() }

local hybridGame = {}
function hybridGame:GetService(name)
	if name == "Workspace" then
		return workspaceService
	elseif name == "Players" then
		return { LocalPlayer = localPlayer }
	elseif name == "ReplicatedStorage" then
		return replicatedStorage
	elseif name == "ProximityPromptService" then
		return promptService
	end
	return Tree:FindFirstChild(name)
end

local globals = table.clone(dom.Globals)
globals.game = hybridGame
globals.workspace = {
	GetServerTimeNow = function()
		return current.Clock.Now()
	end,
}
globals.task = task
globals.warn = CaptureWarn
local loader = VirtualTree.newLoader(ROOT, globals)

local Content = loader.require(Tree.ReplicatedStorage.OpenFarmDemoContent)
local DemoWorld = loader.require(Tree.ServerScriptService.OpenFarmDemo.DemoWorld)
local DemoUI = loader.require(Tree.StarterPlayer.StarterPlayerScripts.OpenFarmDemoClient.DemoUI)
local OpenFarmServer = loader.require(Tree.ServerScriptService.OpenFarmServer)
local OpenFarm = loader.require(Tree.ReplicatedStorage.OpenFarm)

local function demoHarness(world)
	local config = Content.Config
	return Fixtures.harness(OpenFarmServer, Mocks, {
		Items = Content.Items,
		Crops = Content.Crops,
		Shops = Content.Shops,
		Npcs = Content.Npcs,
		Config = {
			DataStore = { RetryDelay = 0 },
			Inventory = config.Inventory,
			Economy = config.Economy,
			Farm = config.Farm,
			Security = { LogViolations = false },
		},
		GetPlotPosition = function(player, plotId)
			return world:GetPlotPosition(player, plotId)
		end,
		NoStart = true,
	})
end

local function buttons(container)
	local found = {}
	for _, child in container:GetChildren() do
		if child:IsA("TextButton") then
			table.insert(found, child)
		end
	end
	return found
end

describe("demo world", function()
	local world, h, ava

	beforeEach(function()
		local old = workspaceService:FindFirstChild("OpenFarmDemoWorld")
		if old then
			old:Destroy()
		end
		world = DemoWorld.new(Content, Content.Config.Farm.MaxPlots)
		h = demoHarness(world)
		world:Attach(h.Server)
		h.Server:Start()
		ava = h.Join(1, "Ava")
	end)

	it("builds farm areas and NPCs", function()
		local folder = workspaceService:FindFirstChild("OpenFarmDemoWorld")
		expect(folder).toBeTruthy()
		expect(#folder:GetChildren()).toBe(10) -- 8 farms + 2 NPCs
		local mira = folder:FindFirstChild("Mira")
		expect(mira.PrimaryPart).toBeTruthy()
		local prompt = mira.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
		expect(prompt:GetAttribute("NpcId")).toBe("mira")
	end)

	it("assigns a farm to a joining player and shows plot states", function()
		local farm = workspaceService.OpenFarmDemoWorld.Farm1
		expect(farm:GetAttribute("OwnerUserId")).toBe(1)
		expect(farm.Sign:FindFirstChildOfClass("BillboardGui").TextLabel.Text).toBe("Ava's farm")
		local label7 = farm.Plot7:FindFirstChildOfClass("BillboardGui").TextLabel
		local label8 = farm.Plot8:FindFirstChildOfClass("BillboardGui").TextLabel
		expect(label7.Text).toBe("For sale: 75 coins")
		expect(label8.Text).toBe("Locked")
	end)

	it("grows crop visuals as the server reports stages", function()
		ava.Position = world:GetPlotPosition(ava, 1)
		expect((h.Server.Farm:Plant(ava, 1, "wheat_seed"))).toBe(true)
		local plot = workspaceService.OpenFarmDemoWorld.Farm1.Plot1
		local crop = plot:FindFirstChild("Crop")
		expect(crop).toBeTruthy()
		local seedlingHeight = crop.Size.Y
		expect(plot:FindFirstChildOfClass("BillboardGui").TextLabel.Text).toBe("Wheat - Seed")

		h.Clock.Advance(30)
		h.Server:Step()
		expect(plot:FindFirstChildOfClass("BillboardGui").TextLabel.Text).toBe("Wheat - Ready!")
		expect(crop.Size.Y).toBeGreaterThan(seedlingHeight)
		expect(crop:FindFirstChildOfClass("Sparkles")).toBeTruthy()

		expect((h.Server.Farm:Harvest(ava, 1))).toBe(true)
		expect(plot:FindFirstChild("Crop")).toBeNil()
	end)

	it("plot distance checks use the world positions", function()
		ava.Position = Vector3.new(0, 0, -200)
		expect(select(2, h.Server.Farm:Plant(ava, 1, "wheat_seed"))).toBe("TooFar")
	end)

	it("NPC models work as adornees for distance checks", function()
		ava.Position = Vector3.new(0, 0, 200)
		expect(select(2, h.Server.Npc:Interact(ava, "mira"))).toBe("TooFar")
		ava.Position = Vector3.new(-16, 0, -12)
		expect((h.Server.Npc:Interact(ava, "mira"))).toBe(true)
	end)

	it("updates the sale sign after unlocking and frees the farm on leave", function()
		h.Server.Economy:Add(ava, 100)
		expect((h.Server.Farm:UnlockPlot(ava))).toBe(true)
		local farm = workspaceService.OpenFarmDemoWorld.Farm1
		expect(farm.Plot8:FindFirstChildOfClass("BillboardGui").TextLabel.Text).toBe("For sale: 113 coins")
		h.Leave(ava)
		expect(farm:GetAttribute("OwnerUserId")).toBe(0)
		expect(farm.Sign:FindFirstChildOfClass("BillboardGui").TextLabel.Text).toBe("Free farm")
	end)
end)

describe("demo client script", function()
	local world, h, ava, thread, gui, scriptError

	local function notice()
		return gui.Notice.Text
	end

	beforeEach(function()
		local old = workspaceService:FindFirstChild("OpenFarmDemoWorld")
		if old then
			old:Destroy()
		end
		for _, child in playerGui:GetChildren() do
			child:Destroy()
		end
		world = DemoWorld.new(Content, Content.Config.Farm.MaxPlots)
		h = demoHarness(world)
		world:Attach(h.Server)
		h.Server:Start()
		ava = h.Join(1, "Ava")
		current.Transport = h.Net:client(ava)
		current.Clock = h.Clock
		scriptError = nil
		local main = loader.compile(Tree.StarterPlayer.StarterPlayerScripts.OpenFarmDemoClient.DemoClient)
		thread = task.spawn(function()
			local ok, err = pcall(main)
			if not ok then
				scriptError = tostring(err)
			end
		end)
		gui = playerGui:FindFirstChild("OpenFarmDemoUI")
		assert(scriptError == nil, "demo client script error: " .. tostring(scriptError))
	end)

	afterEach(function()
		task.cancel(thread)
		assert(scriptError == nil, "demo client script error: " .. tostring(scriptError))
	end)

	local function plotPrompt(plotId)
		local plot = workspaceService.OpenFarmDemoWorld.Farm1:FindFirstChild("Plot" .. plotId)
		return plot:FindFirstChildOfClass("ProximityPrompt")
	end

	it("starts, shows coins and creates prompts only on the player's farm", function()
		expect(gui).toBeTruthy()
		expect(gui:FindFirstChild("TextLabel").Text).toBe("Coins: 40")
		expect(plotPrompt(1)).toBeTruthy()
		expect(plotPrompt(1).ActionText).toBe("Plant Wheat Seeds")
		expect(plotPrompt(7).ActionText).toBe("Unlock (75 coins)")
		local otherFarmPlot = workspaceService.OpenFarmDemoWorld.Farm2.Plot1
		expect(otherFarmPlot:FindFirstChildOfClass("ProximityPrompt")).toBeNil()
	end)

	it("plants, harvests and reports results through prompts", function()
		ava.Position = world:GetPlotPosition(ava, 1)
		promptService.PromptTriggered:Fire(plotPrompt(1))
		expect(h.Server.Farm:GetPlot(ava, 1).CropId).toBe("wheat")
		expect(gui:FindFirstChild("TextLabel", true)).toBeTruthy()

		h.Clock.Advance(30)
		h.Server:Step()
		h.Random:QueueIntegers(3)
		promptService.PromptTriggered:Fire(plotPrompt(1))
		expect(h.Server.Inventory:Count(ava, "wheat")).toBe(3)
		local found = false
		for _, child in gui:GetChildren() do
			if child:IsA("TextLabel") and child.Text == "Harvested 3 Wheat" then
				found = true
			end
		end
		expect(found).toBe(true)
	end)

	it("shows errors from the server as notices", function()
		ava.Position = Vector3.new(0, 0, -300)
		promptService.PromptTriggered:Fire(plotPrompt(1))
		local found = false
		for _, child in gui:GetChildren() do
			if child:IsA("TextLabel") and child.Text == "You're too far away." then
				found = true
			end
		end
		expect(found).toBe(true)
	end)

	it("talks to an NPC, opens the shop and buys", function()
		ava.Position = Vector3.new(-16, 0, -12)
		local miraPrompt = workspaceService.OpenFarmDemoWorld.Mira.Body:FindFirstChildOfClass("ProximityPrompt")
		promptService.PromptTriggered:Fire(miraPrompt)
		local dialogue
		for _, child in gui:GetChildren() do
			if child:IsA("Frame") and child.Visible and child.Size.Y.Offset == 250 then
				dialogue = child
			end
		end
		expect(dialogue).toBeTruthy()

		local optionsFrame
		for _, child in dialogue:GetChildren() do
			if child:IsA("Frame") then
				optionsFrame = child
			end
		end
		local first = buttons(optionsFrame)[1]
		expect(first.Text).toBe("Show me your seeds.")
		dom.fire(first, "Activated")

		local shop
		for _, child in gui:GetChildren() do
			if child:IsA("Frame") and child.Visible and child.Size.Y.Offset == 380 then
				shop = child
			end
		end
		expect(shop).toBeTruthy()
		local list = shop:FindFirstChildOfClass("ScrollingFrame")
		for _, row in list:GetChildren() do
			if row:IsA("Frame") and row.LayoutOrder == 1 then
				for _, rowButton in buttons(row) do
					if rowButton.Text == "Buy 1" then
						dom.fire(rowButton, "Activated")
					end
				end
			end
		end
		expect(h.Server.Economy:GetBalance(ava)).toBe(35)
		expect(h.Server.Inventory:Count(ava, "wheat_seed")).toBe(7)
	end)
end)

describe("demo UI", function()
	local items = OpenFarm.ItemRegistry.new(Content.Items)
	local crops = OpenFarm.CropRegistry.new(Content.Crops, items)
	local ui

	beforeEach(function()
		for _, child in playerGui:GetChildren() do
			child:Destroy()
		end
		ui = DemoUI.new(Signal, items, crops)
	end)

	it("builds its interface in PlayerGui", function()
		expect(playerGui:FindFirstChild("OpenFarmDemoUI")).toBeTruthy()
		ui:SetCoins(42)
		expect(ui.Coins.Text).toBe("Coins: 42")
	end)

	it("lists inventory and lets the player select seeds", function()
		local selected
		ui.SeedSelected:Connect(function(itemId)
			selected = itemId
		end)
		ui:SetInventory({ Capacity = 20, Slots = { { Id = "wheat", Count = 2 }, { Id = "carrot_seed", Count = 3 } } }, nil)
		local entries = buttons(ui.Inventory)
		expect(#entries).toBe(2)
		expect(entries[2].Text).toBe("Carrot Seeds  x3")
		dom.fire(entries[1], "Activated") -- wheat is not a seed: ignored
		expect(selected).toBeNil()
		dom.fire(entries[2], "Activated")
		expect(selected).toBe("carrot_seed")
	end)

	it("shows dialogue options and reports choices", function()
		local chosen
		ui.OptionChosen:Connect(function(npcId, index)
			chosen = { npcId, index }
		end)
		ui:ShowDialogue({
			NpcId = "mira",
			Speaker = "Mira",
			Text = "Hello!",
			Options = { { Index = 2, Text = "Seeds please" }, { Index = 4, Text = "Bye", Locked = true } },
		})
		expect(ui.Dialogue.Visible).toBe(true)
		expect(ui.Line.Text).toBe("Hello!")
		local options = buttons(ui.Options)
		expect(#options).toBe(2)
		dom.fire(options[1], "Activated")
		expect(chosen).toEqual({ "mira", 2 })
	end)

	it("renders a shop and raises buy and sell requests", function()
		local h = Fixtures.harness(OpenFarmServer, Mocks, {
			Items = Content.Items,
			Crops = Content.Crops,
			Shops = Content.Shops,
			Npcs = Content.Npcs,
		})
		local requests = {}
		ui.BuyRequested:Connect(function(shopId, itemId, quantity)
			table.insert(requests, { "buy", shopId, itemId, quantity })
		end)
		ui.SellRequested:Connect(function(shopId, itemId, quantity)
			table.insert(requests, { "sell", shopId, itemId, quantity })
		end)

		ui:ShowShop(h.Server.Economy:GetShop("seed_shop"))
		expect(ui.Shop.Visible).toBe(true)
		local rows = ui.ShopList:GetChildren()
		local firstRow
		for _, row in rows do
			if row:IsA("Frame") and row.LayoutOrder == 1 then
				firstRow = row
			end
		end
		local rowButtons = buttons(firstRow)
		for _, rowButton in rowButtons do
			if rowButton.Text == "Buy 1" then
				dom.fire(rowButton, "Activated")
			end
		end
		expect(requests[1]).toEqual({ "buy", "seed_shop", "wheat_seed", 1 })

		ui:ShowShop(h.Server.Economy:GetShop("produce_stand"))
		for _, row in ui.ShopList:GetChildren() do
			if row:IsA("Frame") then
				for _, rowButton in buttons(row) do
					if rowButton.Text == "Sell all" and #requests == 1 then
						dom.fire(rowButton, "Activated")
					end
				end
			end
		end
		expect(requests[2][1]).toBe("sell")
		expect(requests[2][4]).toBe("all")
	end)

	it("shows notices", function()
		ui:Notify("Not enough coins", true)
		expect(ui.Notice.Visible).toBe(true)
		expect(ui.Notice.Text).toBe("Not enough coins")
	end)
end)
