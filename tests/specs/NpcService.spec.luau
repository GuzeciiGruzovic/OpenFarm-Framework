local OpenFarmServer = require(Server)

local function optionTexts(view)
	local texts = {}
	for _, option in view.Options do
		table.insert(texts, option.Text .. (if option.Locked then " [locked]" else ""))
	end
	return texts
end

describe("NpcService", function()
	local h, server, npc, player

	beforeEach(function()
		h = Fixtures.harness(OpenFarmServer, Mocks)
		server = h.Server
		npc = server.Npc
		player = h.Join(1, "Ava")
	end)

	it("starts a dialogue with personalised text and visible options", function()
		local ok, view = npc:Interact(player, "trader")
		expect(ok).toBe(true)
		expect(view.Text).toBe("Hi Ava!")
		expect(view.Speaker).toBe("Trader")
		expect(optionTexts(view)).toEqual({ "Claim gift", "Open market", "VIP lounge [locked]", "Bye" })
		expect(view.Options[1].Index).toBe(2)
	end)

	it("runs actions, sets flags and moves between nodes", function()
		npc:Interact(player, "trader")
		local ok, view = npc:Choose(player, "trader", 2)
		expect(ok).toBe(true)
		expect(view.NodeId).toBe("thanks")
		expect(server.Inventory:Count(player, "pumpkin_seed")).toBe(2)
		expect(npc:GetFlag(player, "gift")).toBe(true)

		local _, back = npc:Choose(player, "trader", 1)
		expect(back.NodeId).toBe("start")
		expect(table.find(optionTexts(back), "Claim gift")).toBeNil()
		local again, err = npc:Choose(player, "trader", 2)
		expect(again).toBe(false)
		expect(err).toBe("ConditionFailed")
		expect(server.Inventory:Count(player, "pumpkin_seed")).toBe(2)
	end)

	it("trades items for currency in one transaction", function()
		server.Inventory:Give(player, "wheat", 6)
		local _, view = npc:Interact(player, "trader")
		expect(optionTexts(view)[1]).toBe("Trade 5 wheat for 40 coins")
		expect((npc:Choose(player, "trader", 1))).toBe(true)
		expect(server.Inventory:Count(player, "wheat")).toBe(1)
		expect(server.Economy:GetBalance(player)).toBe(140)
	end)

	it("changes nothing when an action can't be applied", function()
		for _ = 1, 9 do
			server.Inventory:Give(player, "watering_can", 1)
		end
		npc:Interact(player, "trader")
		local ok, err = npc:Choose(player, "trader", 2)
		expect(ok).toBe(false)
		expect(err).toBe("InventoryFull")
		expect(npc:GetFlag(player, "gift")).toBe(false)
		expect(npc:GetSession(player).NodeId).toBe("start")
	end)

	it("OpenShop returns the listing and closes the dialogue", function()
		npc:Interact(player, "trader")
		local ok, view = npc:Choose(player, "trader", 3)
		expect(ok).toBe(true)
		expect(view.Closed).toBe(true)
		expect(view.Shop.Id).toBe("market")
		expect(npc:GetSession(player)).toBeNil()
	end)

	it("rejects choices outside the current dialogue", function()
		expect(select(2, npc:Choose(player, "trader", 1))).toBe("NoDialogue")
		npc:Interact(player, "trader")
		expect(select(2, npc:Choose(player, "trader", 99))).toBe("InvalidOption")
		expect(select(2, npc:Choose(player, "trader", 1.5))).toBe("InvalidOption")
		expect(select(2, npc:Choose(player, "someone_else", 1))).toBe("NoDialogue")
		expect(select(2, npc:Choose(player, "trader", 4))).toBe("ConditionFailed")
		expect(select(2, npc:Interact(player, "ghost"))).toBe("UnknownNpc")
	end)

	it("enforces distance when talking and when choosing", function()
		npc:SetAdornee("trader", Vector3.new(0, 0, 8))
		expect((npc:Interact(player, "trader"))).toBe(true)
		player.Position = Vector3.new(0, 0, 100)
		expect(select(2, npc:Choose(player, "trader", 2))).toBe("TooFar")
		expect(select(2, npc:Interact(player, "trader"))).toBe("TooFar")
		npc:SetAdornee("trader", function()
			return Vector3.new(0, 0, 95)
		end)
		expect((npc:Interact(player, "trader"))).toBe(true)
	end)

	it("expires idle dialogue sessions", function()
		npc:Interact(player, "trader")
		h.Clock.Advance(301)
		expect(select(2, npc:Choose(player, "trader", 2))).toBe("NoDialogue")
		expect(npc:GetSession(player)).toBeNil()
	end)

	it("flags persist across sessions", function()
		npc:Interact(player, "trader")
		npc:Choose(player, "trader", 2)
		h.Leave(player)
		local again = h.Join(1, "Ava")
		expect(npc:GetFlag(again, "gift")).toBe(true)
	end)

	it("supports custom conditions and actions", function()
		local rewarded = {}
		local h2 = Fixtures.harness(OpenFarmServer, Mocks, {
			NpcConditions = {
				IsNamed = {
					Check = function(p, def)
						return p.Name == def.Name
					end,
				},
			},
			NpcActions = {
				Announce = {
					Run = function(p, def)
						table.insert(rewarded, p.Name)
						return { Message = def.Message }
					end,
				},
			},
			Npcs = {
				{
					Id = "herald",
					Nodes = {
						start = {
							Text = "Who goes there?",
							Options = {
								{
									Text = "It is I",
									Conditions = { { Type = "IsNamed", Name = "Ava" } },
									Actions = { { Type = "Announce", Message = "Welcome" } },
								},
							},
						},
					},
				},
			},
			Shops = {},
		})
		local ava = h2.Join(2, "Ava")
		local bob = h2.Join(3, "Bob")
		local _, view = h2.Server.Npc:Interact(bob, "herald")
		expect(#view.Options).toBe(0)
		h2.Server.Npc:Interact(ava, "herald")
		local ok, result = h2.Server.Npc:Choose(ava, "herald", 1)
		expect(ok).toBe(true)
		expect(result.Closed).toBe(true)
		expect(result.Results.Announce.Message).toBe("Welcome")
		expect(rewarded).toEqual({ "Ava" })
	end)

	it("validates NPC definitions", function()
		local function register(definition)
			return function()
				npc:Register(definition)
			end
		end
		expect(register({ Id = "x", Nodes = { start = { Text = "hi", Options = { { Text = "go", Next = "nowhere" } } } } })).toThrow(
			"does not exist"
		)
		expect(register({ Id = "x", Nodes = { intro = { Text = "hi" } } })).toThrow("StartNode")
		expect(
			register({ Id = "x", Nodes = { start = { Text = "hi", Options = { { Text = "go", Actions = { { Type = "Teleport" } } } } } } })
		).toThrow("unknown action type")
		expect(register({
			Id = "x",
			Nodes = {
				start = { Text = "hi", Options = { { Text = "go", Actions = { { Type = "GiveItem", Item = "dragon" } } } } },
			},
		})).toThrow("unknown item")
		expect(register({
			Id = "x",
			Nodes = { start = { Text = "hi", Options = { { Text = "go", Actions = { { Type = "OpenShop", Shop = "nope" } } } } } },
		})).toThrow("unknown shop")
	end)

	it("RequirePosition refuses NPCs without an adornee", function()
		local config = Fixtures.config()
		config.Npc = { RequirePosition = true }
		local h2 = Fixtures.harness(OpenFarmServer, Mocks, { Config = config })
		local p = h2.Join(4)
		expect(select(2, h2.Server.Npc:Interact(p, "trader"))).toBe("TooFar")
	end)
end)
