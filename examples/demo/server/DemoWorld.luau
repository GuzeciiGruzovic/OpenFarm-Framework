--[[
	DemoWorld

	Builds and updates the physical demo world on the server:
	* up to 8 farm areas; each joining player is assigned a free one
	* soil plots, crop visuals that grow with each stage, and labels
	* two simple NPC figures with a "Talk" prompt

	Everything here is presentation. All game rules live in OpenFarmServer;
	this module only listens to its signals (PlayerReady, PlotChanged, ...)
	and reads state through its public API. Because the visuals are built
	on the server, every player sees every farm automatically.
]]

local Workspace = game:GetService("Workspace")

local DemoWorld = {}
DemoWorld.__index = DemoWorld

local SLOT_COUNT = 8
local COLUMNS = 4
local PLOT_SIZE = 6
local PLOT_GAP = 2
local SLOT_SPACING = 44
local FARM_ROW_Z = 40

local SOIL = Color3.fromRGB(116, 84, 56)
local WET_SOIL = Color3.fromRGB(76, 54, 36)
local LOCKED = Color3.fromRGB(140, 140, 130)
local WHITE = Color3.new(1, 1, 1)

local NPC_LAYOUT = {
	mira = { Position = Vector3.new(-18, 0, -16), Color = Color3.fromRGB(70, 130, 200) },
	bram = { Position = Vector3.new(18, 0, -16), Color = Color3.fromRGB(190, 120, 60) },
}

local function rgb(values)
	if type(values) == "table" then
		return Color3.fromRGB(values[1], values[2], values[3])
	end
	return Color3.fromRGB(90, 170, 70)
end

local function makeLabel(parent: Instance, offsetY: number, size: UDim2)
	local billboard = Instance.new("BillboardGui")
	billboard.Size = size
	billboard.StudsOffset = Vector3.new(0, offsetY, 0)
	billboard.MaxDistance = 60
	billboard.Parent = parent

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.TextColor3 = WHITE
	label.TextStrokeTransparency = 0.3
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.Text = ""
	label.Parent = billboard
	return label
end

function DemoWorld.new(content, maxPlots: number)
	local folder = Instance.new("Folder")
	folder.Name = "OpenFarmDemoWorld"

	local self = setmetatable({
		_folder = folder,
		_content = content,
		_crops = {},
		_npcNames = {},
		_slots = {},
		_assigned = {}, -- [player] = slot
		_server = nil,
	}, DemoWorld)

	for _, crop in content.Crops do
		self._crops[crop.Id] = crop
	end
	for _, npc in content.Npcs do
		self._npcNames[npc.Id] = npc.DisplayName or npc.Id
	end
	for index = 1, SLOT_COUNT do
		self._slots[index] = self:_buildSlot(index, maxPlots)
	end

	folder.Parent = Workspace
	return self
end

function DemoWorld:_buildSlot(index: number, maxPlots: number)
	local origin = Vector3.new((index - (SLOT_COUNT + 1) / 2) * SLOT_SPACING, 0, FARM_ROW_Z)

	local model = Instance.new("Model")
	model.Name = "Farm" .. index
	model:SetAttribute("OwnerUserId", 0)

	local sign = Instance.new("Part")
	sign.Name = "Sign"
	sign.Anchored = true
	sign.CanCollide = false
	sign.Size = Vector3.new(6, 0.4, 0.4)
	sign.Color = Color3.fromRGB(150, 110, 70)
	sign.Position = origin + Vector3.new(0, 1, -(PLOT_SIZE / 2 + 3))
	sign.Parent = model
	local signLabel = makeLabel(sign, 2.5, UDim2.fromOffset(220, 40))
	signLabel.Text = "Free farm"

	local plots = {}
	for plotId = 1, maxPlots do
		local column = (plotId - 1) % COLUMNS
		local row = math.floor((plotId - 1) / COLUMNS)
		local offset = Vector3.new((column - (COLUMNS - 1) / 2) * (PLOT_SIZE + PLOT_GAP), 0.5, row * (PLOT_SIZE + PLOT_GAP))

		local part = Instance.new("Part")
		part.Name = "Plot" .. plotId
		part.Anchored = true
		part.Size = Vector3.new(PLOT_SIZE, 1, PLOT_SIZE)
		part.Position = origin + offset
		part.Color = LOCKED
		part.Material = Enum.Material.Ground
		part.TopSurface = Enum.SurfaceType.Smooth
		part:SetAttribute("PlotId", plotId)
		part.Parent = model

		plots[plotId] = {
			Part = part,
			Label = makeLabel(part, 3.5, UDim2.fromOffset(170, 34)),
			Crop = nil,
		}
	end

	model.Parent = self._folder
	return { Model = model, SignLabel = signLabel, Plots = plots, Owner = nil }
end

function DemoWorld:_buildNpc(npcId: string)
	local layout = NPC_LAYOUT[npcId] or { Position = Vector3.new(0, 0, -16), Color = WHITE }
	local model = Instance.new("Model")
	model.Name = self._npcNames[npcId] or npcId

	local body = Instance.new("Part")
	body.Name = "Body"
	body.Anchored = true
	body.Size = Vector3.new(2, 3, 1.2)
	body.Color = layout.Color
	body.CFrame = CFrame.lookAt(layout.Position + Vector3.new(0, 1.5, 0), Vector3.new(0, 1.5, 0))
	body.Parent = model

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Shape = Enum.PartType.Ball
	head.Anchored = true
	head.Size = Vector3.new(1.4, 1.4, 1.4)
	head.Color = Color3.fromRGB(255, 220, 180)
	head.Position = layout.Position + Vector3.new(0, 3.7, 0)
	head.Parent = model

	model.PrimaryPart = body
	makeLabel(head, 1.8, UDim2.fromOffset(160, 34)).Text = self._npcNames[npcId] or npcId

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Talk"
	prompt.ObjectText = self._npcNames[npcId] or npcId
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt:SetAttribute("OpenFarmKind", "Npc")
	prompt:SetAttribute("NpcId", npcId)
	prompt.Parent = body

	model.Parent = self._folder
	return model
end

--- Connects the world to a server instance. Call before server:Start().
function DemoWorld:Attach(server)
	self._server = server

	for _, npc in self._content.Npcs do
		server.Npc:SetAdornee(npc.Id, self:_buildNpc(npc.Id))
	end

	server.PlayerReady:Connect(function(player)
		self:_assign(player)
	end)
	server.PlayerLeft:Connect(function(player)
		self:_unassign(player)
	end)
	server.Farm.PlotChanged:Connect(function(player, plotId)
		self:_refreshPlot(player, plotId)
	end)
	server.Farm.FarmChanged:Connect(function(player)
		self:_refreshFarm(player)
	end)
end

--- World position of a player's plot (used for server-side distance checks).
function DemoWorld:GetPlotPosition(player, plotId: number)
	local slot = self._assigned[player]
	local plot = slot and slot.Plots[plotId]
	return plot and plot.Part.Position
end

function DemoWorld:_assign(player)
	if self._assigned[player] then
		return
	end
	for _, slot in self._slots do
		if slot.Owner == nil then
			slot.Owner = player
			self._assigned[player] = slot
			slot.Model:SetAttribute("OwnerUserId", player.UserId)
			slot.SignLabel.Text = player.DisplayName .. "'s farm"
			self:_refreshFarm(player)
			return
		end
	end
	warn("[OpenFarmDemo] no free farm area for " .. player.Name .. "; their farm has no visuals")
end

function DemoWorld:_unassign(player)
	local slot = self._assigned[player]
	if not slot then
		return
	end
	self._assigned[player] = nil
	slot.Owner = nil
	slot.Model:SetAttribute("OwnerUserId", 0)
	slot.SignLabel.Text = "Free farm"
	for _, plot in slot.Plots do
		if plot.Crop then
			plot.Crop:Destroy()
			plot.Crop = nil
		end
		plot.Part.Color = LOCKED
		plot.Part.Transparency = 0
		plot.Label.Text = ""
	end
end

function DemoWorld:_refreshFarm(player)
	local slot = self._assigned[player]
	if not slot then
		return
	end
	for plotId in slot.Plots do
		self:_refreshPlot(player, plotId)
	end
end

function DemoWorld:_refreshPlot(player, plotId: number)
	local slot = self._assigned[player]
	local plot = slot and slot.Plots[plotId]
	if not plot then
		return
	end
	local farm = self._server.Farm
	local unlocked = farm:GetUnlockedCount(player) or 0
	local view = farm:GetPlot(player, plotId)

	if plotId > unlocked then
		plot.Part.Color = LOCKED
		plot.Part.Transparency = 0.35
		local cost = farm:GetUnlockCost(player)
		plot.Label.Text = if plotId == unlocked + 1 and cost then string.format("For sale: %d coins", cost) else "Locked"
	else
		plot.Part.Transparency = 0
		plot.Part.Color = if view and view.Watered then WET_SOIL else SOIL
		if view and not view.Unknown then
			local crop = self._crops[view.CropId]
			local name = crop and crop.DisplayName or view.CropId
			plot.Label.Text = if view.Ready then name .. " - Ready!" else string.format("%s - %s", name, view.StageName)
		else
			plot.Label.Text = ""
		end
	end

	-- Crop visual: a block that grows taller with each stage.
	if view and not view.Unknown and plotId <= unlocked then
		local crop = self._crops[view.CropId]
		local visual = plot.Crop
		if not visual then
			visual = Instance.new("Part")
			visual.Name = "Crop"
			visual.Anchored = true
			visual.CanCollide = false
			visual.Material = Enum.Material.SmoothPlastic
			visual.Parent = plot.Part
			plot.Crop = visual
		end
		local growth = (view.Stage - 1) / math.max(1, view.StageCount - 1)
		local height = 0.4 + 2.6 * growth
		visual.Size = Vector3.new(1.2 + 1.8 * growth, height, 1.2 + 1.8 * growth)
		visual.Position = plot.Part.Position + Vector3.new(0, 0.5 + height / 2, 0)
		visual.Color = if view.Stage == 1 then Color3.fromRGB(110, 170, 70) else rgb(crop and crop.Custom and crop.Custom.Color)
		local sparkles = visual:FindFirstChildOfClass("Sparkles")
		if view.Ready and not sparkles then
			Instance.new("Sparkles").Parent = visual
		elseif not view.Ready and sparkles then
			sparkles:Destroy()
		end
	elseif plot.Crop then
		plot.Crop:Destroy()
		plot.Crop = nil
	end
end

return DemoWorld
