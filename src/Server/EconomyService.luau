--[[
	EconomyService

	Currencies and shops.

	* Any number of currencies (configured in Economy.Currencies), each with
	  a starting balance and a hard maximum.
	* Shops sell items for a currency and/or buy items back. A shop can be
	  tied to an NPC, in which case the player must be within that NPC's
	  interaction distance to trade.
	* Purchases and sales check funds, balance caps and inventory space
	  before changing anything, and don't yield between the checks and the
	  changes, so they are atomic on the server.

	Shop definitions (dictionary keyed by shop id):
		seed_shop = {
			DisplayName = "Seed Shop",
			Npc = "mira",                                -- optional
			Sells = { wheat_seed = { Price = 5 } },      -- player buys these
			Buys = { wheat = { Price = 8, Currency = "Coins" } }, -- player sells these
		}
]]

local Shared = require(script.Parent.SharedModules)
local Errors = require(Shared.Errors)
local Signal = require(Shared.Signal)
local TableUtil = require(Shared.TableUtil)
local Validation = require(Shared.Validation)

local V = Validation

local OfferSchema = V.object({
	Price = V.integer({ min = 0, max = 1e15 }),
	Currency = V.optional(V.identifier()),
})

local ShopSchema = V.object({
	DisplayName = V.optional(V.string({ minLength = 1, maxLength = 100 })),
	Npc = V.optional(V.identifier()),
	Sells = V.optional(V.map(V.identifier(), OfferSchema, 500)),
	Buys = V.optional(V.map(V.identifier(), OfferSchema, 500)),
})

local EconomyService = {}
EconomyService.__index = EconomyService

local function buildListing(shopId: string, shop, items)
	local function offers(source)
		local list = {}
		for itemId, offer in source do
			table.insert(list, {
				ItemId = itemId,
				DisplayName = items:GetDisplayName(itemId),
				Price = offer.Price,
				Currency = offer.Currency,
			})
		end
		table.sort(list, function(a, b)
			if a.Price ~= b.Price then
				return a.Price < b.Price
			end
			return a.ItemId < b.ItemId
		end)
		return list
	end
	return {
		Id = shopId,
		DisplayName = shop.DisplayName,
		Npc = shop.Npc,
		Sells = offers(shop.Sells),
		Buys = offers(shop.Buys),
	}
end

function EconomyService.new(options)
	assert(options.Data and options.Inventory and options.Items and options.Config, "EconomyService: missing dependencies")
	local self = setmetatable({
		_data = options.Data,
		_inventory = options.Inventory,
		_items = options.Items,
		_config = options.Config,
		_bus = options.Bus,
		_shops = {},
		_listings = {},
		_accessCheck = nil,
		BalanceChanged = Signal.new(), -- (player, currency, balance, delta, reason)
	}, EconomyService)

	for shopId, definition in options.Shops or {} do
		self:RegisterShop(shopId, definition)
	end
	return self
end

function EconomyService:_emit(name: string, ...)
	if self._bus then
		self._bus:Emit(name, ...)
	end
end

--- Registers (or replaces) a shop at runtime. Raises on invalid definitions.
function EconomyService:RegisterShop(shopId: string, definition)
	local okId, idError = V.identifier()(shopId, "shopId")
	if not okId then
		error("EconomyService: " .. tostring(idError), 2)
	end
	local ok, err = ShopSchema(definition, "shops." .. shopId)
	if not ok then
		error("EconomyService: " .. tostring(err), 2)
	end
	local shop = {
		DisplayName = definition.DisplayName or shopId,
		Npc = definition.Npc,
		Sells = {},
		Buys = {},
	}
	for _, section in { "Sells", "Buys" } do
		for itemId, offer in definition[section] or {} do
			if not self._items:Has(itemId) then
				error(string.format("EconomyService: shops.%s.%s: unknown item %q", shopId, section, itemId), 2)
			end
			local currency = offer.Currency or self._config.DefaultCurrency
			if not self._config.Currencies[currency] then
				error(string.format("EconomyService: shops.%s.%s.%s: unknown currency %q", shopId, section, itemId, currency), 2)
			end
			shop[section][itemId] = { Price = offer.Price, Currency = currency }
		end
	end
	TableUtil.deepFreeze(shop)
	self._shops[shopId] = shop
	self._listings[shopId] = TableUtil.deepFreeze(buildListing(shopId, shop, self._items))
end

--- Sets a function(player, shopId, shop) -> (ok, errorCode) consulted before
--- trades. OpenFarmServer uses it to enforce NPC proximity.
function EconomyService:SetAccessCheck(check)
	self._accessCheck = check
end

--- The currencies section of a new player's data.
function EconomyService:BuildTemplate()
	local balances = {}
	for name, definition in self._config.Currencies do
		balances[name] = definition.Starting
	end
	return balances
end

function EconomyService:_attach(player, profile)
	local balances = profile.Data.Currencies
	if type(balances) ~= "table" then
		balances = {}
		profile.Data.Currencies = balances
	end
	for name, definition in self._config.Currencies do
		local value = balances[name]
		if not Validation.isInteger(value) or value < 0 then
			balances[name] = if value == nil then definition.Starting else 0
		elseif value > definition.Max then
			balances[name] = definition.Max
		end
	end
end

function EconomyService:_balances(player)
	local profile = self._data:GetProfile(player)
	return profile and profile.Data.Currencies
end

--- Name of the default currency (Economy.DefaultCurrency).
function EconomyService:GetDefaultCurrency(): string
	return self._config.DefaultCurrency
end

--- True if the currency is configured.
function EconomyService:HasCurrency(name: string): boolean
	return self._config.Currencies[name] ~= nil
end

--- Current balance, or nil if the player isn't loaded or the currency is unknown.
function EconomyService:GetBalance(player, currency: string?): number?
	local name = currency or self._config.DefaultCurrency
	if not self._config.Currencies[name] then
		return nil
	end
	local balances = self:_balances(player)
	return balances and balances[name]
end

function EconomyService:CanAfford(player, amount: number, currency: string?): boolean
	local balance = self:GetBalance(player, currency)
	return balance ~= nil and Validation.isInteger(amount) and amount >= 0 and balance >= amount
end

function EconomyService:_apply(player, currency: string, delta: number, reason: string?)
	local balances = self:_balances(player)
	local balance = balances[currency] + delta
	balances[currency] = balance
	self._data:MarkDirty(player, "Currencies")
	self.BalanceChanged:Fire(player, currency, balance, delta, reason)
	self:_emit("Economy.BalanceChanged", player, currency, balance, delta, reason)
	return balance
end

--- Checks whether a set of signed currency changes can be applied.
function EconomyService:CanTransact(player, deltas: { [string]: number }): (boolean, string?)
	local balances = self:_balances(player)
	if not balances then
		return false, Errors.NotLoaded
	end
	for currency, delta in deltas do
		local definition = self._config.Currencies[currency]
		if not definition then
			return false, Errors.UnknownCurrency
		end
		if not Validation.isInteger(delta) then
			return false, Errors.InvalidAmount
		end
		local result = balances[currency] + delta
		if result < 0 then
			return false, Errors.InsufficientFunds
		end
		if result > definition.Max then
			return false, Errors.BalanceCap
		end
	end
	return true
end

--- Applies signed currency changes atomically: { Coins = -50, Gems = 2 }.
function EconomyService:Transact(player, deltas: { [string]: number }, reason: string?): (boolean, string?)
	local ok, err = self:CanTransact(player, deltas)
	if not ok then
		return false, err
	end
	for _, currency in TableUtil.keys(deltas) do
		local delta = deltas[currency]
		if delta ~= 0 then
			self:_apply(player, currency, delta, reason)
		end
	end
	return true
end

--- Adds currency. Returns ok, errorCode | newBalance.
function EconomyService:Add(player, amount: number, currency: string?, reason: string?)
	if not (Validation.isInteger(amount) and amount > 0) then
		return false, Errors.InvalidAmount
	end
	local name = currency or self._config.DefaultCurrency
	local ok, err = self:CanTransact(player, { [name] = amount })
	if not ok then
		return false, err
	end
	return true, self:_apply(player, name, amount, reason or "Add")
end

--- Removes currency if the player can afford it. Returns ok, errorCode | newBalance.
function EconomyService:Spend(player, amount: number, currency: string?, reason: string?)
	if not (Validation.isInteger(amount) and amount > 0) then
		return false, Errors.InvalidAmount
	end
	local name = currency or self._config.DefaultCurrency
	local ok, err = self:CanTransact(player, { [name] = -amount })
	if not ok then
		return false, err
	end
	return true, self:_apply(player, name, -amount, reason or "Spend")
end

--- Sets a balance directly (admin tools). Clamped to [0, Max].
function EconomyService:SetBalance(player, amount: number, currency: string?, reason: string?)
	local name = currency or self._config.DefaultCurrency
	local definition = self._config.Currencies[name]
	if not definition then
		return false, Errors.UnknownCurrency
	end
	if not Validation.isInteger(amount) then
		return false, Errors.InvalidAmount
	end
	local balances = self:_balances(player)
	if not balances then
		return false, Errors.NotLoaded
	end
	local target = math.clamp(amount, 0, definition.Max)
	return true, self:_apply(player, name, target - balances[name], reason or "Set")
end

-- Shops -----------------------------------------------------------------------

function EconomyService:HasShop(shopId: string): boolean
	return self._shops[shopId] ~= nil
end

--- Public listing of a shop (sorted offers), or nil.
function EconomyService:GetShop(shopId: string)
	return self._listings[shopId]
end

function EconomyService:_checkAccess(player, shopId: string, shop): (boolean, string?)
	if self._accessCheck then
		return self._accessCheck(player, shopId, shop)
	end
	return true
end

--- Listing for a specific player, enforcing the access check.
function EconomyService:GetShopFor(player, shopId: string)
	local shop = self._shops[shopId]
	if not shop then
		return false, Errors.UnknownShop
	end
	local ok, err = self:_checkAccess(player, shopId, shop)
	if not ok then
		return false, err
	end
	return true, self._listings[shopId]
end

function EconomyService:_validQuantity(quantity: any): boolean
	return Validation.isInteger(quantity) and quantity >= 1 and quantity <= self._config.MaxTradeQuantity
end

--- Buys `quantity` units of an item from a shop.
--- Returns ok, errorCode | receipt { ShopId, ItemId, Quantity, Cost, Currency }.
function EconomyService:Buy(player, shopId: string, itemId: string, quantity: number)
	local shop = self._shops[shopId]
	if not shop then
		return false, Errors.UnknownShop
	end
	local offer = shop.Sells[itemId]
	if not offer then
		return false, Errors.NotForSale
	end
	if not self:_validQuantity(quantity) then
		return false, Errors.InvalidQuantity
	end
	local okAccess, accessError = self:_checkAccess(player, shopId, shop)
	if not okAccess then
		return false, accessError
	end

	local cost = offer.Price * quantity
	local okFunds, fundsError = self:CanTransact(player, { [offer.Currency] = -cost })
	if not okFunds then
		return false, fundsError
	end
	local okSpace, spaceError = self._inventory:CanAdd(player, itemId, quantity)
	if not okSpace then
		return false, spaceError
	end

	if cost > 0 then
		self:_apply(player, offer.Currency, -cost, "Purchase")
	end
	local okGive, giveError = self._inventory:Give(player, itemId, quantity, "Purchase")
	if not okGive then
		if cost > 0 then
			self:_apply(player, offer.Currency, cost, "Refund")
		end
		return false, giveError
	end

	local receipt = { ShopId = shopId, ItemId = itemId, Quantity = quantity, Cost = cost, Currency = offer.Currency }
	self:_emit("Economy.Purchased", player, receipt)
	return true, receipt
end

--- Sells `quantity` units of an item to a shop.
--- Returns ok, errorCode | receipt { ShopId, ItemId, Quantity, Income, Currency }.
function EconomyService:Sell(player, shopId: string, itemId: string, quantity: number)
	local shop = self._shops[shopId]
	if not shop then
		return false, Errors.UnknownShop
	end
	local offer = shop.Buys[itemId]
	if not offer then
		return false, Errors.NotBuying
	end
	if not self:_validQuantity(quantity) then
		return false, Errors.InvalidQuantity
	end
	local okAccess, accessError = self:_checkAccess(player, shopId, shop)
	if not okAccess then
		return false, accessError
	end
	if not self._inventory:Has(player, itemId, quantity) then
		return false, Errors.MissingItem
	end

	local income = offer.Price * quantity
	local okFunds, fundsError = self:CanTransact(player, { [offer.Currency] = income })
	if not okFunds then
		return false, fundsError
	end

	local okTake, takeError = self._inventory:Take(player, itemId, quantity, "Sale")
	if not okTake then
		return false, takeError
	end
	if income > 0 then
		self:_apply(player, offer.Currency, income, "Sale")
	end

	local receipt = { ShopId = shopId, ItemId = itemId, Quantity = quantity, Income = income, Currency = offer.Currency }
	self:_emit("Economy.Sold", player, receipt)
	return true, receipt
end

return EconomyService
