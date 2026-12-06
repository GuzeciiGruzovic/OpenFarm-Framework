local ItemRegistry = require(Shared.ItemRegistry)
local Inventory = require(Shared.Inventory)

local items = ItemRegistry.new({
	{ Id = "seed", MaxStack = 10 },
	{ Id = "crop", MaxStack = 5 },
	{ Id = "tool", MaxStack = 1 },
})

describe("Inventory", function()
	local inventory

	beforeEach(function()
		inventory = Inventory.new(items, Inventory.createData(3))
	end)

	it("stacks items up to MaxStack and opens new slots", function()
		expect((inventory:Add("seed", 15))).toBe(true)
		expect(inventory:GetSlots()).toEqual({ { Id = "seed", Count = 10 }, { Id = "seed", Count = 5 } })
		expect(inventory:Count("seed")).toBe(15)
		expect(inventory:FreeSlots()).toBe(1)
	end)

	it("fills existing stacks before opening slots", function()
		inventory:Add("seed", 4)
		inventory:Add("seed", 4)
		expect(inventory:UsedSlots()).toBe(1)
		expect(inventory:Count("seed")).toBe(8)
	end)

	it("Add is all-or-nothing when space runs out", function()
		inventory:Add("tool", 1)
		inventory:Add("tool", 1)
		local before = inventory:GetSlots()
		local ok, err = inventory:Add("seed", 11)
		expect(ok).toBe(false)
		expect(err).toBe("InventoryFull")
		expect(inventory:GetSlots()).toEqual(before)
		expect(inventory:SpaceFor("seed")).toBe(10)
	end)

	it("rejects unknown items and invalid quantities", function()
		expect(select(2, inventory:Add("dragon", 1))).toBe("UnknownItem")
		expect(select(2, inventory:Add("seed", 0))).toBe("InvalidQuantity")
		expect(select(2, inventory:Add("seed", -5))).toBe("InvalidQuantity")
		expect(select(2, inventory:Add("seed", 1.5))).toBe("InvalidQuantity")
		expect(select(2, inventory:Add("seed", 0 / 0))).toBe("InvalidQuantity")
	end)

	it("Remove takes from the newest stacks and keeps slots dense", function()
		inventory:Add("seed", 10)
		inventory:Add("crop", 2)
		inventory:Add("seed", 3)
		expect((inventory:Remove("seed", 5))).toBe(true)
		expect(inventory:GetSlots()).toEqual({ { Id = "seed", Count = 8 }, { Id = "crop", Count = 2 } })
		expect(select(2, inventory:Remove("crop", 3))).toBe("MissingItem")
		expect(inventory:Count("crop")).toBe(2)
	end)

	it("Transact applies removals before additions, atomically", function()
		inventory:Add("crop", 5)
		inventory:Add("crop", 5)
		inventory:Add("tool", 1)
		-- Full: trading 5 crops for 10 seeds only fits because a slot is freed first.
		expect((inventory:Transact({ crop = -5, seed = 10 }))).toBe(true)
		expect(inventory:Count("crop")).toBe(5)
		expect(inventory:Count("seed")).toBe(10)

		local before = inventory:GetSlots()
		local ok, err = inventory:Transact({ crop = -1, seed = 50 })
		expect(ok).toBe(false)
		expect(err).toBe("InventoryFull")
		expect(inventory:GetSlots()).toEqual(before)
		expect((inventory:CanTransact({ crop = -6 }))).toBe(false)
	end)

	it("Move merges matching stacks and swaps different ones", function()
		inventory:Add("seed", 10)
		inventory:Add("crop", 1)
		inventory:Add("seed", 10)
		inventory:Remove("seed", 3) -- slots: seed 10, crop 1, seed 7
		expect((inventory:Move(3, 1))).toBe(true) -- target stack is full: swap
		expect(inventory:GetSlots()).toEqual({
			{ Id = "seed", Count = 7 },
			{ Id = "crop", Count = 1 },
			{ Id = "seed", Count = 10 },
		})
		expect((inventory:Move(1, 2))).toBe(true) -- different items: swap
		expect(inventory:GetSlot(1)).toEqual({ Id = "crop", Count = 1 })
		expect(inventory:GetSlot(2)).toEqual({ Id = "seed", Count = 7 })
		expect(select(2, inventory:Move(1, 9))).toBe("InvalidSlot")
		expect(select(2, inventory:Move(1.5, 2))).toBe("InvalidSlot")
	end)

	it("Move merges partial stacks of the same item", function()
		local data = { Capacity = 3, Slots = { { Id = "seed", Count = 6 }, { Id = "seed", Count = 7 } } }
		local inv = Inventory.new(items, data)
		expect((inv:Move(2, 1))).toBe(true)
		expect(inv:GetSlots()).toEqual({ { Id = "seed", Count = 10 }, { Id = "seed", Count = 3 } })
		expect((inv:Move(2, 1))).toBe(true) -- target full: swap equal stacks
		expect(inv:Count("seed")).toBe(13)
	end)

	it("fires Changed with deltas and reason", function()
		local events = {}
		inventory.Changed:Connect(function(deltas, reason)
			table.insert(events, { deltas, reason })
		end)
		inventory:Add("seed", 2, "Test")
		inventory:Remove("seed", 1)
		expect(events).toEqual({ { { seed = 2 }, "Test" }, { { seed = -1 }, "Remove" } })
	end)

	it("SetCapacity refuses to shrink below used slots", function()
		inventory:Add("tool", 1)
		inventory:Add("tool", 1)
		expect(select(2, inventory:SetCapacity(1))).toBe("InventoryFull")
		expect((inventory:SetCapacity(5))).toBe(true)
		expect(inventory:GetCapacity()).toBe(5)
	end)

	it("operates on the provided data table (persistence friendly)", function()
		local data = Inventory.createData(5)
		local inv = Inventory.new(items, data)
		inv:Add("crop", 7)
		expect(data.Slots).toEqual({ { Id = "crop", Count = 5 }, { Id = "crop", Count = 2 } })
	end)

	describe("sanitize", function()
		it("removes invalid slots and splits over-full stacks", function()
			local data = {
				Capacity = 5,
				Slots = {
					{ Id = "seed", Count = 25 },
					{ Id = "crop", Count = -1 },
					"garbage",
					{ Id = "tool", Count = 1.5 },
				},
			}
			local issues = Inventory.sanitize(items, data)
			expect(#issues).toBe(4)
			expect(data.Slots).toEqual({
				{ Id = "seed", Count = 10 },
				{ Id = "seed", Count = 10 },
				{ Id = "seed", Count = 5 },
			})
		end)

		it("keeps unknown items unless asked to drop them", function()
			local data = { Capacity = 5, Slots = { { Id = "retired_item", Count = 3 } } }
			Inventory.sanitize(items, data)
			expect(#data.Slots).toBe(1)
			Inventory.sanitize(items, data, { DropUnknownItems = true })
			expect(#data.Slots).toBe(0)
		end)
	end)
end)
