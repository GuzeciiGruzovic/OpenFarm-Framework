local ItemRegistry = require(Shared.ItemRegistry)
local CropRegistry = require(Shared.CropRegistry)
local GrowthModel = require(Shared.GrowthModel)

local items = ItemRegistry.new(Fixtures.items())
local crops = CropRegistry.new(Fixtures.crops(), items)
local wheat = crops:Get("wheat") -- 60 s, 4 even stages
local tomato = crops:Get("tomato") -- 100 s, regrows to stage 3, max 3 harvests
local pumpkin = crops:Get("pumpkin") -- 200 s, x2 while watered for 50 s

describe("GrowthModel", function()
	it("progress grows with time and clamps at GrowthTime", function()
		local plot = GrowthModel.newPlot(wheat, 1000)
		expect(GrowthModel.computeProgress(wheat, plot, 1030)).toBe(30)
		expect(GrowthModel.computeProgress(wheat, plot, 5000)).toBe(60)
		expect(GrowthModel.computeProgress(wheat, plot, 900)).toBe(0)
	end)

	it("maps progress to stages", function()
		expect(GrowthModel.stageName(wheat, 0)).toBe("Seed")
		expect(GrowthModel.stageName(wheat, 19.9)).toBe("Seed")
		expect(GrowthModel.stageName(wheat, 20)).toBe("Sprout")
		expect(GrowthModel.stageName(wheat, 45)).toBe("Growing")
		expect(GrowthModel.stageName(wheat, 59.9)).toBe("Growing")
		expect(GrowthModel.stageName(wheat, 60)).toBe("Ready")
		expect(GrowthModel.isReady(wheat, 60)).toBe(true)
	end)

	it("watering speeds growth only during the boost window", function()
		local plot = GrowthModel.newPlot(pumpkin, 0)
		expect((GrowthModel.canWater(pumpkin, plot, 10))).toBe(true)
		GrowthModel.water(pumpkin, plot, 10) -- boosted from 10 to 60
		expect(plot.Progress).toBe(10)
		-- 10 s normal + 50 s at x2 + 40 s normal = 150
		expect(GrowthModel.computeProgress(pumpkin, plot, 100)).toBe(150)
		local ok, err = GrowthModel.canWater(pumpkin, plot, 30)
		expect(ok).toBe(false)
		expect(err).toBe("AlreadyWatered")
	end)

	it("timeUntilReady accounts for an active boost", function()
		local plot = GrowthModel.newPlot(pumpkin, 0)
		GrowthModel.water(pumpkin, plot, 0)
		-- 50 s at x2 = 100 progress, remaining 100 at x1
		expect(GrowthModel.timeUntilReady(pumpkin, plot, 0)).toBe(150)
		expect(GrowthModel.timeUntilReady(pumpkin, plot, 150)).toBe(0)
		local short = GrowthModel.newPlot(pumpkin, 0)
		short.Progress = 180
		GrowthModel.water(pumpkin, short, 0)
		expect(GrowthModel.timeUntilReady(pumpkin, short, 0)).toBe(10)
	end)

	it("crops without a water bonus can't be watered", function()
		local plot = GrowthModel.newPlot(wheat, 0)
		local ok, err = GrowthModel.canWater(wheat, plot, 0)
		expect(ok).toBe(false)
		expect(err).toBe("CannotWater")
	end)

	it("regrow resets progress until MaxHarvests is reached", function()
		local plot = GrowthModel.newPlot(tomato, 0)
		plot.Progress = 100
		expect(GrowthModel.regrow(tomato, plot, 500)).toBe(true)
		expect(plot.Harvests).toBe(1)
		expect(plot.Progress).toBeCloseTo(100 * 2 / 3)
		expect(GrowthModel.stageIndex(tomato, plot.Progress)).toBe(3)
		expect(GrowthModel.regrow(tomato, plot, 600)).toBe(true)
		expect(GrowthModel.regrow(tomato, plot, 700)).toBe(false)
		expect(GrowthModel.regrow(wheat, GrowthModel.newPlot(wheat, 0), 0)).toBe(false)
	end)

	it("advance never moves LastTick backwards (clock skew)", function()
		local plot = GrowthModel.newPlot(wheat, 1000)
		GrowthModel.advance(wheat, plot, 900)
		expect(plot.LastTick).toBe(1000)
		expect(plot.Progress).toBe(0)
	end)

	it("view summarises a plot for clients", function()
		local plot = GrowthModel.newPlot(wheat, 0)
		local view = GrowthModel.view(wheat, plot, 30)
		expect(view.Stage).toBe(2)
		expect(view.StageName).toBe("Sprout")
		expect(view.Fraction).toBe(0.5)
		expect(view.TimeRemaining).toBe(30)
		expect(view.Ready).toBe(false)
		expect(view.LastTick).toBe(30)
	end)
end)
