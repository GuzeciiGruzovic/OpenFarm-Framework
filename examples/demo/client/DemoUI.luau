--[[
	DemoUI

	A deliberately simple interface built from code: coins, inventory,
	plot progress, notices, NPC dialogue and a shop window. It knows
	nothing about networking; DemoClient connects it to OpenFarm.Client
	through the signals below.

	Signals:
		SeedSelected(itemId)
		OptionChosen(npcId, optionIndex)
		DialogueClosed()
		BuyRequested(shopId, itemId, quantity)
		SellRequested(shopId, itemId, quantity | "all")
]]

local Players = game:GetService("Players")

local DemoUI = {}
DemoUI.__index = DemoUI

local PANEL = Color3.fromRGB(28, 32, 38)
local BUTTON = Color3.fromRGB(52, 60, 70)
local ACCENT = Color3.fromRGB(96, 170, 80)
local TEXT = Color3.fromRGB(240, 240, 240)
local ERROR = Color3.fromRGB(235, 100, 90)

local function create(className: string, properties: { [string]: any }, children: { Instance }?)
	local instance = Instance.new(className)
	for key, value in properties do
		if key ~= "Parent" then
			instance[key] = value
		end
	end
	for _, child in children or {} do
		child.Parent = instance
	end
	if properties.Parent then
		instance.Parent = properties.Parent
	end
	return instance
end

local function corner(radius: number?)
	return create("UICorner", { CornerRadius = UDim.new(0, radius or 8) })
end

local function list(padding: number?)
	return create("UIListLayout", { Padding = UDim.new(0, padding or 4), SortOrder = Enum.SortOrder.LayoutOrder })
end

local function label(text: string, properties: { [string]: any }?)
	local props = {
		Text = text,
		BackgroundTransparency = 1,
		TextColor3 = TEXT,
		Font = Enum.Font.Gotham,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 22),
	}
	for key, value in properties or {} do
		props[key] = value
	end
	return create("TextLabel", props)
end

local function button(text: string, properties: { [string]: any }?)
	local props = {
		Text = text,
		BackgroundColor3 = BUTTON,
		TextColor3 = TEXT,
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		AutoButtonColor = true,
		Size = UDim2.new(1, 0, 0, 30),
	}
	for key, value in properties or {} do
		props[key] = value
	end
	return create("TextButton", props, { corner(6) })
end

local function clear(container: Instance)
	for _, child in container:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function DemoUI.new(Signal, items, crops)
	local self = setmetatable({
		_items = items,
		_crops = crops,
		SeedSelected = Signal.new(),
		OptionChosen = Signal.new(),
		DialogueClosed = Signal.new(),
		BuyRequested = Signal.new(),
		SellRequested = Signal.new(),
	}, DemoUI)

	local gui = create("ScreenGui", {
		Name = "OpenFarmDemoUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})
	self.Gui = gui

	self.Coins = label("Coins: 0", {
		Parent = gui,
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.fromOffset(240, 36),
		BackgroundTransparency = 0.15,
		BackgroundColor3 = PANEL,
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	corner().Parent = self.Coins

	local side = create("Frame", {
		Parent = gui,
		Position = UDim2.fromOffset(12, 56),
		Size = UDim2.fromOffset(240, 430),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.15,
	}, { corner(), create("UIPadding", {
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
	}) })

	label("Inventory (click a seed to select it)", { Parent = side, TextSize = 13, TextWrapped = true })
	self.Inventory = create("ScrollingFrame", {
		Parent = side,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 220),
		BackgroundTransparency = 1,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
	}, { list() })

	label("My plots", { Parent = side, Position = UDim2.fromOffset(0, 252), Font = Enum.Font.GothamBold })
	self.Plots = create("ScrollingFrame", {
		Parent = side,
		Position = UDim2.fromOffset(0, 276),
		Size = UDim2.new(1, 0, 1, -276),
		BackgroundTransparency = 1,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
	}, { list(2) })

	self.Notice = label("", {
		Parent = gui,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -110),
		Size = UDim2.fromOffset(520, 34),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.2,
		TextXAlignment = Enum.TextXAlignment.Center,
		Font = Enum.Font.GothamMedium,
		Visible = false,
	})
	corner().Parent = self.Notice

	-- Dialogue window
	self.Dialogue = create("Frame", {
		Parent = gui,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -150),
		Size = UDim2.fromOffset(540, 250),
		BackgroundColor3 = PANEL,
		Visible = false,
	}, { corner(10), create("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}) })
	self.Speaker = label("", { Parent = self.Dialogue, Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = ACCENT })
	self.Line = label("", {
		Parent = self.Dialogue,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 60),
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
	})
	self.Options = create("Frame", {
		Parent = self.Dialogue,
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 1, -92),
		BackgroundTransparency = 1,
	}, { list() })
	local closeDialogue = button("X", {
		Parent = self.Dialogue,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(28, 28),
	})
	closeDialogue.Activated:Connect(function()
		self:HideDialogue()
		self.DialogueClosed:Fire()
	end)

	-- Shop window
	self.Shop = create("Frame", {
		Parent = gui,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(420, 380),
		BackgroundColor3 = PANEL,
		Visible = false,
	}, { corner(10), create("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}) })
	self.ShopTitle = label("", { Parent = self.Shop, Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = ACCENT })
	self.ShopList = create("ScrollingFrame", {
		Parent = self.Shop,
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 1, -32),
		BackgroundTransparency = 1,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 4,
	}, { list(6) })
	local closeShop = button("X", {
		Parent = self.Shop,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(28, 28),
	})
	closeShop.Activated:Connect(function()
		self:HideShop()
	end)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	return self
end

function DemoUI:SetCoins(amount: number)
	self.Coins.Text = string.format("Coins: %d", amount)
end

function DemoUI:SetInventory(inventory, selectedSeed: string?)
	clear(self.Inventory)
	if #inventory.Slots == 0 then
		label("Empty", { Parent = self.Inventory, TextColor3 = Color3.fromRGB(170, 170, 170) })
	end
	for index, slot in inventory.Slots do
		local isSeed = self._crops:IsSeed(slot.Id)
		local entry = button(string.format("%s  x%d", self._items:GetDisplayName(slot.Id), slot.Count), {
			Parent = self.Inventory,
			LayoutOrder = index,
			BackgroundColor3 = if slot.Id == selectedSeed then ACCENT else BUTTON,
			AutoButtonColor = isSeed,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		create("UIPadding", { PaddingLeft = UDim.new(0, 8), Parent = entry })
		if isSeed then
			entry.Activated:Connect(function()
				self.SeedSelected:Fire(slot.Id)
			end)
		end
	end
end

function DemoUI:SetPlots(lines: { string })
	clear(self.Plots)
	for index, text in lines do
		label(text, { Parent = self.Plots, LayoutOrder = index, TextSize = 14, Size = UDim2.new(1, 0, 0, 18) })
	end
end

function DemoUI:Notify(text: string, isError: boolean?)
	self.Notice.Text = text
	self.Notice.TextColor3 = if isError then ERROR else TEXT
	self.Notice.Visible = true
	local stamp = os.clock()
	self._noticeStamp = stamp
	task.delay(3, function()
		if self._noticeStamp == stamp then
			self.Notice.Visible = false
		end
	end)
end

function DemoUI:ShowDialogue(view)
	self.Speaker.Text = view.Speaker or view.DisplayName or ""
	self.Line.Text = view.Text or ""
	clear(self.Options)
	for order, option in view.Options do
		local choice = button(option.Text, {
			Parent = self.Options,
			LayoutOrder = order,
			TextColor3 = if option.Locked then Color3.fromRGB(150, 150, 150) else TEXT,
		})
		choice.Activated:Connect(function()
			self.OptionChosen:Fire(view.NpcId, option.Index)
		end)
	end
	self.Dialogue.Visible = true
end

function DemoUI:HideDialogue()
	self.Dialogue.Visible = false
end

function DemoUI:ShowShop(listing)
	self.ShopTitle.Text = listing.DisplayName or listing.Id
	clear(self.ShopList)
	local order = 0
	-- actions: list of { buttonText, callback }
	local function row(text: string, actions: { { any } })
		order += 1
		local frame = create("Frame", {
			Parent = self.ShopList,
			LayoutOrder = order,
			Size = UDim2.new(1, -6, 0, 30),
			BackgroundTransparency = 1,
		})
		label(text, { Parent = frame, Size = UDim2.new(1, -170, 1, 0), TextSize = 15 })
		for index, action in actions do
			local actionButton = button(action[1], {
				Parent = frame,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -(index - 1) * 84, 0, 0),
				Size = UDim2.fromOffset(80, 30),
			})
			actionButton.Activated:Connect(action[2])
		end
	end
	for _, offer in listing.Sells do
		row(string.format("%s - %d %s", offer.DisplayName, offer.Price, offer.Currency), {
			{ "Buy 10", function()
				self.BuyRequested:Fire(listing.Id, offer.ItemId, 10)
			end },
			{ "Buy 1", function()
				self.BuyRequested:Fire(listing.Id, offer.ItemId, 1)
			end },
		})
	end
	for _, offer in listing.Buys do
		row(string.format("%s - pays %d %s", offer.DisplayName, offer.Price, offer.Currency), {
			{ "Sell all", function()
				self.SellRequested:Fire(listing.Id, offer.ItemId, "all")
			end },
			{ "Sell 1", function()
				self.SellRequested:Fire(listing.Id, offer.ItemId, 1)
			end },
		})
	end
	self.Shop.Visible = true
end

function DemoUI:HideShop()
	self.Shop.Visible = false
end

return DemoUI
