--[[
	OpenFarm demo: client

	Connects OpenFarm.Client to the demo UI and to proximity prompts:
	* prompts on the local player's own plots (created locally, so other
	  players never see them) plant / water / harvest / unlock
	* NPC prompts (created by the server) open the dialogue window
	* a small loop uses Client:PredictPlot to show smooth progress
]]

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local OpenFarm = require(ReplicatedStorage:WaitForChild("OpenFarm"))
local Content = require(ReplicatedStorage:WaitForChild("OpenFarmDemoContent"))
local DemoUI = require(script.Parent:WaitForChild("DemoUI"))

local player = Players.LocalPlayer
local items = OpenFarm.ItemRegistry.new(Content.Items)
local crops = OpenFarm.CropRegistry.new(Content.Crops, items)
local Errors = OpenFarm.Errors

local ui = DemoUI.new(OpenFarm.Signal, items, crops)
local client = OpenFarm.Client.new({ Items = items, Crops = crops })

local selectedSeed: string? = nil

local function firstSeed(): string?
	for _, slot in client.State.Inventory.Slots do
		if crops:IsSeed(slot.Id) then
			return slot.Id
		end
	end
	return nil
end

local function report(ok: boolean, result: any, successText: string?)
	if not ok then
		ui:Notify(Errors.describe(result), true)
	elseif successText then
		ui:Notify(successText)
	end
end

-- State -> UI -------------------------------------------------------------------

client.CurrenciesChanged:Connect(function(currencies)
	ui:SetCoins(currencies.Coins or 0)
end)

client.InventoryChanged:Connect(function(inventory)
	if selectedSeed and client:Count(selectedSeed) == 0 then
		selectedSeed = nil
	end
	ui:SetInventory(inventory, selectedSeed)
end)

ui.SeedSelected:Connect(function(itemId)
	selectedSeed = itemId
	ui:SetInventory(client.State.Inventory, selectedSeed)
	ui:Notify("Selected " .. items:GetDisplayName(itemId))
end)

-- Plot prompts (local player's farm only) ---------------------------------------------

local world = Workspace:WaitForChild("OpenFarmDemoWorld")
local plotPrompts: { [number]: ProximityPrompt } = {}
local boundFarm: Model? = nil

local function promptText(plotId: number): string
	local farm = client:GetFarm()
	if not farm then
		return "..."
	end
	if plotId > farm.Unlocked then
		return if plotId == farm.Unlocked + 1 then string.format("Unlock (%d coins)", farm.UnlockCost) else "Locked"
	end
	local plot = client:PredictPlot(nil, plotId)
	if not plot then
		local seed = selectedSeed or firstSeed()
		return if seed then "Plant " .. items:GetDisplayName(seed) else "Plant"
	end
	if plot.Ready then
		return "Harvest"
	end
	local crop = crops:Get(plot.CropId)
	if crop and crop.WaterSpeedMultiplier > 1 and not plot.Watered then
		return string.format("Water (%d%%)", math.floor(plot.Fraction * 100))
	end
	return string.format("Growing (%d%%)", math.floor(plot.Fraction * 100))
end

local function addPrompt(part: Instance)
	local plotId = part:GetAttribute("PlotId")
	if typeof(plotId) ~= "number" or plotPrompts[plotId] then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.ObjectText = "Plot " .. plotId
	prompt.ActionText = promptText(plotId)
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("OpenFarmKind", "Plot")
	prompt:SetAttribute("PlotId", plotId)
	prompt.Parent = part
	plotPrompts[plotId] = prompt
end

local function bindFarm(model: Model?)
	if model == boundFarm then
		return
	end
	for _, prompt in plotPrompts do
		prompt:Destroy()
	end
	table.clear(plotPrompts)
	boundFarm = model
	if model then
		for _, child in model:GetChildren() do
			addPrompt(child)
		end
	end
end

local function findMyFarm()
	for _, child in world:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("OwnerUserId") == player.UserId then
			bindFarm(child)
			return
		end
	end
	bindFarm(nil)
end

local function watchFarm(child: Instance)
	if child:IsA("Model") then
		child:GetAttributeChangedSignal("OwnerUserId"):Connect(findMyFarm)
		child.ChildAdded:Connect(function(part)
			if child == boundFarm then
				addPrompt(part)
			end
		end)
	end
end

for _, child in world:GetChildren() do
	watchFarm(child)
end
world.ChildAdded:Connect(function(child)
	watchFarm(child)
	findMyFarm()
end)

-- Prompt handling ---------------------------------------------------------------

local function usePlot(plotId: number)
	local farm = client:GetFarm()
	if not farm then
		return
	end
	if plotId > farm.Unlocked then
		local ok, result = client:UnlockPlot()
		report(ok, result, ok and string.format("Unlocked plot %d for %d coins", result.PlotId, result.Cost) or nil)
		return
	end
	local plot = client:GetPlot(nil, plotId)
	local predicted = client:PredictPlot(nil, plotId)
	if not plot then
		local seed = selectedSeed or firstSeed()
		if not seed then
			ui:Notify("You have no seeds. Visit Mira!", true)
			return
		end
		local ok, result = client:Plant(plotId, seed)
		report(ok, result, ok and ("Planted " .. items:GetDisplayName(seed)) or nil)
	elseif predicted and predicted.Ready then
		local ok, result = client:Harvest(plotId)
		local text
		if ok then
			text = string.format("Harvested %d %s", result.Amount, items:GetDisplayName(result.ItemId))
			if result.BonusSeeds > 0 then
				text ..= string.format(" (+%d seeds!)", result.BonusSeeds)
			end
		end
		report(ok, result, text)
	else
		local ok, result = client:Water(plotId)
		report(ok, result, ok and "Watered!" or nil)
	end
end

ProximityPromptService.PromptTriggered:Connect(function(prompt)
	local kind = prompt:GetAttribute("OpenFarmKind")
	if kind == "Plot" then
		usePlot(prompt:GetAttribute("PlotId"))
	elseif kind == "Npc" then
		local ok, view = client:Interact(prompt:GetAttribute("NpcId"))
		if ok then
			ui:HideShop()
			ui:ShowDialogue(view)
		else
			report(false, view)
		end
	end
end)

-- Dialogue and shop ---------------------------------------------------------------

ui.OptionChosen:Connect(function(npcId, optionIndex)
	local ok, view = client:Choose(npcId, optionIndex)
	if not ok then
		report(false, view)
		return
	end
	if view.Closed then
		ui:HideDialogue()
	else
		ui:ShowDialogue(view)
	end
	if view.Shop then
		ui:ShowShop(view.Shop)
	end
end)

ui.DialogueClosed:Connect(function()
	client:CloseDialogue()
end)

ui.BuyRequested:Connect(function(shopId, itemId, quantity)
	local ok, receipt = client:Buy(shopId, itemId, quantity)
	report(ok, receipt, ok and string.format("Bought %d %s for %d", receipt.Quantity, items:GetDisplayName(itemId), receipt.Cost) or nil)
end)

ui.SellRequested:Connect(function(shopId, itemId, quantity)
	local amount = if quantity == "all" then client:Count(itemId) else quantity
	if amount <= 0 then
		ui:Notify("You don't have any " .. items:GetDisplayName(itemId), true)
		return
	end
	local ok, receipt = client:Sell(shopId, itemId, amount)
	report(ok, receipt, ok and string.format("Sold %d %s for %d", receipt.Quantity, items:GetDisplayName(itemId), receipt.Income) or nil)
end)

-- Start ---------------------------------------------------------------------------

client:Start()
findMyFarm()

-- Smooth progress: predict growth locally between server updates.
while true do
	local farm = client:GetFarm()
	if farm then
		local lines = {}
		for plotId = 1, farm.Unlocked do
			local plot = client:PredictPlot(nil, plotId)
			if plot then
				local crop = crops:Get(plot.CropId)
				local name = crop and crop.DisplayName or plot.CropId
				local status = if plot.Ready then "Ready!" else string.format("%d%%", math.floor(plot.Fraction * 100))
				table.insert(lines, string.format("Plot %d: %s %s%s", plotId, name, status, if plot.Watered then " (watered)" else ""))
			else
				table.insert(lines, string.format("Plot %d: empty", plotId))
			end
		end
		ui:SetPlots(lines)
	end
	for plotId, prompt in plotPrompts do
		prompt.ActionText = promptText(plotId)
	end
	task.wait(0.5)
end
