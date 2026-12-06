--[[
	NpcService

	Server-authoritative NPC dialogue with conditions and transactional actions.

	The server tracks which dialogue node each player is on. A client can
	only choose among the options of its current node, and every option's
	conditions and the player's distance are re-checked on the server, so
	a client can't skip to a reward or trigger an action remotely.

	NPC definition:
		{
			Id = "mira",
			DisplayName = "Mira",
			InteractionDistance = 12,        -- optional, studs
			StartNode = "start",             -- optional, default "start"
			Nodes = {
				start = {
					Text = "Hello {player}!",
					Options = {
						{ Text = "Show me your seeds.", Actions = { { Type = "OpenShop", Shop = "seed_shop" } }, Close = true },
						{
							Text = "Here are 5 wheat.",
							Conditions = { { Type = "HasItem", Item = "wheat", Count = 5 } },
							Actions = {
								{ Type = "TakeItem", Item = "wheat", Count = 5 },
								{ Type = "GiveCurrency", Amount = 60 },
							},
							Next = "thanks",
						},
						{ Text = "Bye.", Close = true },
					},
				},
				thanks = { Text = "Thank you!", Options = { { Text = "Bye.", Close = true } } },
			},
		}

	Built-in conditions: HasItem, MinCurrency, Flag, NotFlag.
	Built-in actions:    GiveItem, TakeItem, GiveCurrency, TakeCurrency,
	                     SetFlag, ClearFlag, OpenShop.

	All item and currency actions of one option are validated together and
	then applied together; if anything doesn't fit (inventory full, not
	enough coins), nothing changes. Register your own condition and action
	types with RegisterCondition / RegisterAction.
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local Signal = require(Shared.Signal)
local TableUtil = require(Shared.TableUtil)
local Validation = require(Shared.Validation)

local V = Validation

local typed = V.object({ Type = V.identifier() }, { strict = false })

local OptionSchema = V.object({
	Text = V.string({ minLength = 1, maxLength = 300 }),
	Next = V.optional(V.identifier()),
	Close = V.optional(V.boolean()),
	Conditions = V.optional(V.array(typed, { maxLength = 20 })),
	Actions = V.optional(V.array(typed, { maxLength = 20 })),
	ShowWhenLocked = V.optional(V.boolean()),
})

local NodeSchema = V.object({
	Text = V.string({ maxLength = 2000 }),
	Speaker = V.optional(V.string({ minLength = 1, maxLength = 100 })),
	Options = V.optional(V.array(OptionSchema, { maxLength = 12 })),
})

local NpcSchema = V.object({
	Id = V.identifier(),
	DisplayName = V.optional(V.string({ minLength = 1, maxLength = 100 })),
	InteractionDistance = V.optional(V.number({ min = 0, max = 10000 })),
	StartNode = V.optional(V.identifier()),
	Nodes = V.map(V.identifier(), NodeSchema, 500),
	Custom = V.optional(V.map(V.any(), V.any(), 1000)),
})

local positiveInteger = V.integer({ min = 1, max = 1e15 })

local NpcService = {}
NpcService.__index = NpcService

function NpcService.new(options)
	assert(options.Data and options.Inventory and options.Economy and options.Config, "NpcService: missing dependencies")
	assert(type(options.Now) == "function", "NpcService needs a Now function")
	local self = setmetatable({
		_data = options.Data,
		_inventory = options.Inventory,
		_economy = options.Economy,
		_items = options.Items,
		_config = options.Config,
		_bus = options.Bus,
		_now = options.Now,
		_getCharacterPosition = options.GetCharacterPosition,
		_npcs = {},
		_adornees = {},
		_sessions = {},
		_conditions = {},
		_actions = {},

		DialogueStarted = Signal.new(), -- (player, npcId)
		OptionChosen = Signal.new(), -- (player, npcId, nodeId, optionIndex)
		DialogueEnded = Signal.new(), -- (player, npcId, reason)
	}, NpcService)

	self:_registerBuiltIns()
	for name, condition in options.Conditions or {} do
		self:RegisterCondition(name, condition)
	end
	for name, action in options.Actions or {} do
		self:RegisterAction(name, action)
	end
	for _, definition in options.Npcs or {} do
		self:Register(definition)
	end
	return self
end

function NpcService:_emit(name: string, ...)
	if self._bus then
		self._bus:Emit(name, ...)
	end
end

-- Extension points --------------------------------------------------------

--- Registers a condition type.
--- condition = { Validate = (def) -> (ok, err)?, Check = (player, def, service) -> boolean }
function NpcService:RegisterCondition(name: string, condition)
	assert(type(name) == "string" and name ~= "", "condition name must be a string")
	assert(type(condition) == "table" and type(condition.Check) == "function", "condition needs a Check function")
	self._conditions[name] = condition
end

--- Registers an action type.
--- action = {
---     Validate = (def) -> (ok, err)?,                 -- checked at registration time
---     Plan = (player, def, plan, service)?,           -- add item/currency/flag changes to `plan`
---     CanRun = (player, def, service) -> (ok, err)?,  -- extra checks before anything changes
---     Run = (player, def, service) -> result?,        -- side effects after the plan is applied
--- }
--- `plan` has fields Items = { [itemId] = delta }, Currencies = { [currency] = delta },
--- Flags = { [flag] = true | false } and Results = { [key] = value } (sent to the client).
function NpcService:RegisterAction(name: string, action)
	assert(type(name) == "string" and name ~= "", "action name must be a string")
	assert(type(action) == "table", "action must be a table")
	assert(action.Plan or action.Run, "action needs a Plan or Run function")
	self._actions[name] = action
end

function NpcService:_registerBuiltIns()
	local items = self._items
	local function itemValidator(def)
		local okItem, err = V.identifier()(def.Item, "Item")
		if not okItem then
			return false, err
		end
		if items and not items:Has(def.Item) then
			return false, string.format("unknown item %q", def.Item)
		end
		return V.optional(positiveInteger)(def.Count, "Count")
	end
	local function amountValidator(def)
		local ok, err =
			V.object({ Type = V.identifier(), Amount = positiveInteger, Currency = V.optional(V.identifier()) })(def, "entry")
		if not ok then
			return false, err
		end
		if def.Currency and not self._economy:HasCurrency(def.Currency) then
			return false, string.format("unknown currency %q", def.Currency)
		end
		return true
	end
	local function flagValidator(def)
		return V.object({ Type = V.identifier(), Flag = V.identifier() })(def, "condition")
	end
	local function add(map, key, delta)
		map[key] = (map[key] or 0) + delta
	end

	self:RegisterCondition("HasItem", {
		Validate = itemValidator,
		Check = function(player, def)
			return self._inventory:Has(player, def.Item, def.Count or 1)
		end,
	})
	self:RegisterCondition("MinCurrency", {
		Validate = amountValidator,
		Check = function(player, def)
			local balance = self._economy:GetBalance(player, def.Currency)
			return balance ~= nil and balance >= def.Amount
		end,
	})
	self:RegisterCondition("Flag", {
		Validate = flagValidator,
		Check = function(player, def)
			return self:GetFlag(player, def.Flag)
		end,
	})
	self:RegisterCondition("NotFlag", {
		Validate = flagValidator,
		Check = function(player, def)
			return not self:GetFlag(player, def.Flag)
		end,
	})

	self:RegisterAction("GiveItem", {
		Validate = itemValidator,
		Plan = function(_, def, plan)
			add(plan.Items, def.Item, def.Count or 1)
		end,
	})
	self:RegisterAction("TakeItem", {
		Validate = itemValidator,
		Plan = function(_, def, plan)
			add(plan.Items, def.Item, -(def.Count or 1))
		end,
	})
	self:RegisterAction("GiveCurrency", {
		Validate = amountValidator,
		Plan = function(_, def, plan)
			add(plan.Currencies, def.Currency or self._economy:GetDefaultCurrency(), def.Amount)
		end,
	})
	self:RegisterAction("TakeCurrency", {
		Validate = amountValidator,
		Plan = function(_, def, plan)
			add(plan.Currencies, def.Currency or self._economy:GetDefaultCurrency(), -def.Amount)
		end,
	})
	self:RegisterAction("SetFlag", {
		Validate = flagValidator,
		Plan = function(_, def, plan)
			plan.Flags[def.Flag] = true
		end,
	})
	self:RegisterAction("ClearFlag", {
		Validate = flagValidator,
		Plan = function(_, def, plan)
			plan.Flags[def.Flag] = false
		end,
	})
	self:RegisterAction("OpenShop", {
		Validate = function(def)
			local ok, err = V.object({ Type = V.identifier(), Shop = V.identifier() })(def, "action")
			if not ok then
				return false, err
			end
			if not self._economy:HasShop(def.Shop) then
				return false, string.format("unknown shop %q", def.Shop)
			end
			return true
		end,
		Plan = function(_, def, plan)
			plan.Results.Shop = self._economy:GetShop(def.Shop)
		end,
	})
end

-- Registration ----------------------------------------------------------------

function NpcService:_validateEntries(entries, registry, kind: string, where: string)
	for index, entry in entries or {} do
		local handler = registry[entry.Type]
		if not handler then
			return false, string.format("%s[%d]: unknown %s type %q", where, index, kind, tostring(entry.Type))
		end
		if handler.Validate then
			local ok, err = handler.Validate(entry)
			if not ok then
				return false, string.format("%s[%d] (%s): %s", where, index, entry.Type, tostring(err))
			end
		end
	end
	return true
end

--- Validates an NPC definition against the registered condition and action types.
function NpcService:Validate(definition): (boolean, string?)
	local ok, err = NpcSchema(definition, "npc")
	if not ok then
		return false, err
	end
	local start = definition.StartNode or "start"
	if definition.Nodes[start] == nil then
		return false, string.format("npc.StartNode: node %q does not exist", start)
	end
	for nodeId, node in definition.Nodes do
		for index, option in node.Options or {} do
			local where = string.format("npc.Nodes.%s.Options[%d]", nodeId, index)
			if option.Next and definition.Nodes[option.Next] == nil then
				return false, string.format("%s.Next: node %q does not exist", where, option.Next)
			end
			local okConditions, conditionError =
				self:_validateEntries(option.Conditions, self._conditions, "condition", where .. ".Conditions")
			if not okConditions then
				return false, conditionError
			end
			local okActions, actionError = self:_validateEntries(option.Actions, self._actions, "action", where .. ".Actions")
			if not okActions then
				return false, actionError
			end
		end
	end
	return true
end

--- Registers an NPC. Raises if the definition is invalid.
function NpcService:Register(definition)
	local ok, err = self:Validate(definition)
	if not ok then
		error(string.format("NpcService: invalid NPC %s: %s", tostring(definition and definition.Id), tostring(err)), 2)
	end
	local npc = TableUtil.deepCopy(definition)
	npc.DisplayName = npc.DisplayName or npc.Id
	npc.StartNode = npc.StartNode or "start"
	self._npcs[npc.Id] = TableUtil.deepFreeze(npc)
	return self._npcs[npc.Id]
end

function NpcService:Get(npcId: string)
	return self._npcs[npcId]
end

--- Associates an NPC with something that has a position: a BasePart, a
--- Model, an Attachment, a Vector3, or a function returning a Vector3.
function NpcService:SetAdornee(npcId: string, adornee: any)
	assert(self._npcs[npcId], "SetAdornee: unknown NPC " .. tostring(npcId))
	self._adornees[npcId] = adornee
end

local function resolvePosition(adornee: any)
	if adornee == nil then
		return nil
	end
	if type(adornee) == "function" then
		return adornee()
	end
	local kind = typeof(adornee)
	if kind == "Vector3" then
		return adornee
	end
	if kind == "Instance" then
		if adornee:IsA("BasePart") then
			return adornee.Position
		elseif adornee:IsA("Model") then
			return adornee:GetPivot().Position
		elseif adornee:IsA("Attachment") then
			return adornee.WorldPosition
		end
		return nil
	end
	if type(adornee) == "table" then
		return adornee.Position
	end
	return nil
end

--- Position of an NPC, or nil when it has no adornee.
function NpcService:GetPosition(npcId: string)
	return resolvePosition(self._adornees[npcId])
end

--- True if the player is close enough to talk to (or trade with) the NPC.
function NpcService:CanReach(player, npcId: string): (boolean, string?)
	local npc = self._npcs[npcId]
	if not npc then
		return false, Errors.UnknownNpc
	end
	local position = self:GetPosition(npcId)
	if position == nil then
		if self._config.RequirePosition then
			return false, Errors.TooFar
		end
		return true
	end
	local characterPosition = self._getCharacterPosition and self._getCharacterPosition(player)
	if characterPosition == nil then
		return false, Errors.NoCharacter
	end
	local limit = npc.InteractionDistance or self._config.DefaultInteractionDistance
	if (characterPosition - position).Magnitude > limit then
		return false, Errors.TooFar
	end
	return true
end

-- Flags -------------------------------------------------------------------------

function NpcService:_attach(_player, profile)
	if type(profile.Data.Flags) ~= "table" then
		profile.Data.Flags = {}
	end
end

function NpcService:_detach(player)
	self:EndDialogue(player, "Left")
end

function NpcService:GetFlag(player, flag: string): boolean
	local profile = self._data:GetProfile(player)
	return profile ~= nil and profile.Data.Flags[flag] == true
end

function NpcService:SetFlag(player, flag: string, value: boolean)
	local profile = self._data:GetProfile(player)
	if not profile then
		return false
	end
	profile.Data.Flags[flag] = if value then true else nil
	self._data:MarkDirty(player, "Flags")
	return true
end

-- Dialogue ----------------------------------------------------------------------

function NpcService:_conditionsPass(player, conditions): boolean
	for _, condition in conditions or {} do
		local handler = self._conditions[condition.Type]
		if not handler then
			return false
		end
		local ok, passed = pcall(handler.Check, player, condition, self)
		if not ok then
			warn("[OpenFarm] NPC condition error: " .. tostring(passed))
			return false
		end
		if not passed then
			return false
		end
	end
	return true
end

local function formatText(text: string, player): string
	local name = tostring(player.DisplayName or player.Name or "friend")
	return (string.gsub(text, "{player}", (string.gsub(name, "%%", "%%%%"))))
end

function NpcService:_view(player, npc, nodeId: string, results)
	local node = npc.Nodes[nodeId]
	local options = {}
	for index, option in node.Options or {} do
		local available = self:_conditionsPass(player, option.Conditions)
		if available or option.ShowWhenLocked then
			table.insert(options, { Index = index, Text = formatText(option.Text, player), Locked = not available })
		end
	end
	return {
		NpcId = npc.Id,
		DisplayName = npc.DisplayName,
		NodeId = nodeId,
		Speaker = node.Speaker or npc.DisplayName,
		Text = formatText(node.Text, player),
		Options = options,
		Closed = false,
		Shop = results and results.Shop or nil,
		Results = results,
	}
end

--- The player's current dialogue session ({ NpcId, NodeId, Updated }), or nil.
function NpcService:GetSession(player)
	return self._sessions[player]
end

--- Starts talking to an NPC. Returns ok, errorCode | view.
function NpcService:Interact(player, npcId: string)
	local npc = self._npcs[npcId]
	if not npc then
		return false, Errors.UnknownNpc
	end
	if not self._data:GetProfile(player) then
		return false, Errors.NotLoaded
	end
	local okReach, reachError = self:CanReach(player, npcId)
	if not okReach then
		return false, reachError
	end
	local previous = self._sessions[player]
	if previous and previous.NpcId ~= npcId then
		self:EndDialogue(player, "Switched")
	end
	self._sessions[player] = { NpcId = npcId, NodeId = npc.StartNode, Updated = self._now() }
	self.DialogueStarted:Fire(player, npcId)
	self:_emit("Npc.DialogueStarted", player, npcId)
	return true, self:_view(player, npc, npc.StartNode, nil)
end

function NpcService:_plan(player, option)
	local plan = { Items = {}, Currencies = {}, Flags = {}, Results = {} }
	for _, action in option.Actions or {} do
		local handler = self._actions[action.Type]
		if handler.CanRun then
			local ok, err = handler.CanRun(player, action, self)
			if not ok then
				return nil, err or Errors.ConditionFailed
			end
		end
		if handler.Plan then
			handler.Plan(player, action, plan, self)
		end
	end
	return plan
end

--- Chooses an option of the current node. Returns ok, errorCode | view.
--- When the option closes the dialogue the view has Closed = true.
function NpcService:Choose(player, npcId: string, optionIndex: number)
	local session = self._sessions[player]
	if not session or session.NpcId ~= npcId then
		return false, Errors.NoDialogue
	end
	local now = self._now()
	if now - session.Updated > self._config.SessionTimeout then
		self:EndDialogue(player, "Timeout")
		return false, Errors.NoDialogue
	end
	local npc = self._npcs[npcId]
	local node = npc.Nodes[session.NodeId]
	local option = Validation.isInteger(optionIndex) and node.Options and node.Options[optionIndex]
	if not option then
		return false, Errors.InvalidOption
	end
	local okReach, reachError = self:CanReach(player, npcId)
	if not okReach then
		return false, reachError
	end
	if not self:_conditionsPass(player, option.Conditions) then
		return false, Errors.ConditionFailed
	end

	-- Plan, validate everything, then apply everything.
	local plan, planError = self:_plan(player, option)
	if not plan then
		return false, planError
	end
	local hasItems = next(plan.Items) ~= nil
	local hasCurrencies = next(plan.Currencies) ~= nil
	if hasItems then
		local ok, err = self._inventory:CanTransact(player, plan.Items)
		if not ok then
			return false, err
		end
	end
	if hasCurrencies then
		local ok, err = self._economy:CanTransact(player, plan.Currencies)
		if not ok then
			return false, err
		end
	end
	if hasItems then
		self._inventory:Transact(player, plan.Items, "Dialogue")
	end
	if hasCurrencies then
		self._economy:Transact(player, plan.Currencies, "Dialogue")
	end
	for flag, value in plan.Flags do
		self:SetFlag(player, flag, value)
	end
	for _, action in option.Actions or {} do
		local handler = self._actions[action.Type]
		if handler.Run then
			local ok, result = pcall(handler.Run, player, action, self)
			if not ok then
				warn("[OpenFarm] NPC action error: " .. tostring(result))
			elseif result ~= nil then
				plan.Results[action.Type] = result
			end
		end
	end

	local nodeId = session.NodeId
	session.Updated = now
	self.OptionChosen:Fire(player, npcId, nodeId, optionIndex)
	self:_emit("Npc.OptionChosen", player, npcId, nodeId, optionIndex)

	local results = if next(plan.Results) ~= nil then plan.Results else nil
	if option.Close or not option.Next then
		self:EndDialogue(player, "Closed")
		return true, {
			NpcId = npcId,
			DisplayName = npc.DisplayName,
			Closed = true,
			Options = {},
			Shop = results and results.Shop or nil,
			Results = results,
		}
	end
	session.NodeId = option.Next
	return true, self:_view(player, npc, option.Next, results)
end

--- Ends the player's dialogue, if any.
function NpcService:EndDialogue(player, reason: string?)
	local session = self._sessions[player]
	if not session then
		return true
	end
	self._sessions[player] = nil
	self.DialogueEnded:Fire(player, session.NpcId, reason or "Closed")
	self:_emit("Npc.DialogueEnded", player, session.NpcId, reason or "Closed")
	return true
end

return NpcService
