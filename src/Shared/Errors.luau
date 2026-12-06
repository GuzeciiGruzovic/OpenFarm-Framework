--[[
	Errors

	Stable error codes returned by server operations and remote requests.
	Codes are plain strings so they travel over the network unchanged; use
	Errors.describe(code) to show a friendly English message in UI.
]]

local Messages = {
	InvalidPayload = "The request was malformed.",
	UnknownAction = "That action does not exist.",
	RateLimited = "You're doing that too fast.",
	NotLoaded = "Your data is still loading.",
	InternalError = "Something went wrong on the server.",
	NoCharacter = "You need a character to do that.",
	TooFar = "You're too far away.",

	UnknownItem = "That item does not exist.",
	InvalidQuantity = "That quantity is not allowed.",
	InventoryFull = "Your inventory is full.",
	MissingItem = "You don't have enough of that item.",
	InvalidSlot = "That inventory slot is empty or does not exist.",

	InvalidPlot = "That plot does not exist.",
	PlotLocked = "That plot is not unlocked yet.",
	PlotOccupied = "Something is already growing there.",
	PlotEmpty = "Nothing is planted there.",
	NotASeed = "That item can't be planted.",
	NotReady = "That crop isn't ready yet.",
	AlreadyWatered = "That crop is already watered.",
	CannotWater = "That crop doesn't need water.",
	MaxPlotsReached = "You already own every plot.",

	UnknownCurrency = "That currency does not exist.",
	InvalidAmount = "That amount is not allowed.",
	InsufficientFunds = "You can't afford that.",
	BalanceCap = "You can't hold any more of that currency.",
	UnknownShop = "That shop does not exist.",
	NotForSale = "That shop doesn't sell this item.",
	NotBuying = "That shop doesn't buy this item.",

	UnknownNpc = "That character does not exist.",
	NoDialogue = "You're not talking to that character.",
	InvalidOption = "That choice is not available.",
	ConditionFailed = "You don't meet the requirements for that.",

	SessionLocked = "Your data is open on another server. Please rejoin in a moment.",
	SessionLost = "Your data was opened on another server.",
	DataError = "Your data could not be loaded. Please rejoin.",
}

local Errors = {}
for code in Messages do
	Errors[code] = code
end

--- Returns a human readable message for an error code.
function Errors.describe(code: string?): string
	if code == nil then
		return "Unknown error."
	end
	return Messages[code] or tostring(code)
end

--- True if `code` is a built-in error code.
function Errors.isKnown(code: any): boolean
	return type(code) == "string" and Messages[code] ~= nil
end

return table.freeze(Errors)
