--[[
	GrowthModel

	Pure functions that describe how a planted crop grows over time. The
	server uses them to decide what is ready to harvest; clients use the
	same functions to predict progress bars between network updates.

	A plot record (stored in player data) looks like:
		{
			CropId = "wheat",
			Progress = 12.5,     -- seconds of growth accumulated at LastTick
			LastTick = 1700000000, -- unix time when Progress was last brought up to date
			WateredUntil = 0,    -- unix time when the watering boost ends
			Harvests = 0,        -- harvests taken so far (regrowing crops)
			PlantedAt = 1700000000,
		}

	Growth is lazy: nothing is stored per second. Progress at any time is
	computed from the record, so it costs nothing while a crop grows, and
	it can continue while the player is offline.
]]

local GrowthModel = {}

local EPSILON = 1e-6

export type PlotRecord = {
	CropId: string,
	Progress: number,
	LastTick: number,
	WateredUntil: number,
	Harvests: number,
	PlantedAt: number,
}

--- Creates a fresh plot record for a crop planted at `now`.
function GrowthModel.newPlot(crop, now: number): PlotRecord
	return {
		CropId = crop.Id,
		Progress = 0,
		LastTick = now,
		WateredUntil = 0,
		Harvests = 0,
		PlantedAt = now,
	}
end

--- Growth seconds accumulated at time `now` (never exceeds GrowthTime).
--- Does not modify the record.
function GrowthModel.computeProgress(crop, plot: PlotRecord, now: number): number
	local progress = plot.Progress or 0
	local from = plot.LastTick or now
	if now > from then
		local multiplier = crop.WaterSpeedMultiplier or 1
		local wateredUntil = plot.WateredUntil or 0
		if multiplier > 1 and wateredUntil > from then
			local boostedEnd = math.min(now, wateredUntil)
			progress += (boostedEnd - from) * multiplier
			from = boostedEnd
		end
		progress += now - from
	end
	return math.clamp(progress, 0, crop.GrowthTime)
end

--- Brings the record's Progress up to `now` and returns it. If `now` is
--- earlier than LastTick (clock skew between servers), growth simply
--- waits until real time catches up.
function GrowthModel.advance(crop, plot: PlotRecord, now: number): number
	local progress = GrowthModel.computeProgress(crop, plot, now)
	plot.Progress = progress
	plot.LastTick = math.max(plot.LastTick or now, now)
	return progress
end

--- Growth as a 0..1 fraction.
function GrowthModel.fraction(crop, progress: number): number
	return math.clamp(progress / crop.GrowthTime, 0, 1)
end

--- True once the crop has reached full growth.
function GrowthModel.isReady(crop, progress: number): boolean
	return progress + EPSILON >= crop.GrowthTime
end

--- 1-based index of the stage for the given progress.
function GrowthModel.stageIndex(crop, progress: number): number
	if GrowthModel.isReady(crop, progress) then
		return #crop.Stages
	end
	local fraction = GrowthModel.fraction(crop, progress)
	local thresholds = crop.StageThresholds
	local index = 1
	for stage = 2, #thresholds - 1 do
		if fraction + EPSILON >= thresholds[stage] then
			index = stage
		else
			break
		end
	end
	return index
end

--- Name of the stage for the given progress.
function GrowthModel.stageName(crop, progress: number): string
	return crop.Stages[GrowthModel.stageIndex(crop, progress)]
end

--- Seconds until the crop is ready, taking an active watering boost into account.
function GrowthModel.timeUntilReady(crop, plot: PlotRecord, now: number): number
	local progress = GrowthModel.computeProgress(crop, plot, now)
	local remaining = crop.GrowthTime - progress
	if remaining <= EPSILON then
		return 0
	end
	local start = math.max(now, plot.LastTick or now)
	local delay = start - now
	local multiplier = crop.WaterSpeedMultiplier or 1
	local boostWindow = math.max(0, (plot.WateredUntil or 0) - start)
	if multiplier > 1 and boostWindow > 0 then
		local boosted = boostWindow * multiplier
		if remaining <= boosted then
			return delay + remaining / multiplier
		end
		return delay + boostWindow + (remaining - boosted)
	end
	return delay + remaining
end

--- Checks whether the crop can be watered right now. Returns ok, errorCode.
function GrowthModel.canWater(crop, plot: PlotRecord, now: number): (boolean, string?)
	if (crop.WaterSpeedMultiplier or 1) <= 1 or (crop.WaterDuration or 0) <= 0 then
		return false, "CannotWater"
	end
	if GrowthModel.isReady(crop, GrowthModel.computeProgress(crop, plot, now)) then
		return false, "CannotWater"
	end
	if (plot.WateredUntil or 0) > now then
		return false, "AlreadyWatered"
	end
	return true
end

--- Applies a watering at `now` (call canWater first).
function GrowthModel.water(crop, plot: PlotRecord, now: number)
	GrowthModel.advance(crop, plot, now)
	plot.WateredUntil = now + crop.WaterDuration
end

--- Resets a regrowing crop after a harvest. Returns true if the plant
--- stays, false if it has used all of its harvests (caller clears the plot).
function GrowthModel.regrow(crop, plot: PlotRecord, now: number): boolean
	local regrow = crop.Regrow
	if not regrow then
		return false
	end
	local harvests = (plot.Harvests or 0) + 1
	if regrow.MaxHarvests and harvests >= regrow.MaxHarvests then
		return false
	end
	plot.Harvests = harvests
	plot.Progress = crop.StageThresholds[regrow.Stage] * crop.GrowthTime
	plot.LastTick = now
	plot.WateredUntil = 0
	return true
end

--- A read-only description of a plot suitable for UI and replication.
function GrowthModel.view(crop, plot: PlotRecord, now: number)
	local progress = GrowthModel.computeProgress(crop, plot, now)
	local stage = GrowthModel.stageIndex(crop, progress)
	return {
		CropId = crop.Id,
		Progress = progress,
		LastTick = now,
		GrowthTime = crop.GrowthTime,
		Fraction = GrowthModel.fraction(crop, progress),
		Stage = stage,
		StageName = crop.Stages[stage],
		StageCount = #crop.Stages,
		Ready = GrowthModel.isReady(crop, progress),
		TimeRemaining = GrowthModel.timeUntilReady(crop, plot, now),
		WateredUntil = plot.WateredUntil or 0,
		Watered = (plot.WateredUntil or 0) > now,
		Harvests = plot.Harvests or 0,
		PlantedAt = plot.PlantedAt or now,
	}
end

return GrowthModel
