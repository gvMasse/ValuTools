local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local S = E:GetModule("Skins", true)

-- Vendor purchases that need a confirmation popup (extended cost, high price, non-refundable) cost
-- two clicks per item, and Blizzard's stack-split path is capped at one stack per confirmation.
-- All three popups do exactly one thing on Yes - BuyMerchantItem(MerchantFrame.itemIndex,
-- MerchantFrame.count) - so this module never touches them: while a configured modifier is held, a
-- transparent button is shown over each merchant item, swallows the click, and calls
-- BuyMerchantItem itself. Nothing in Blizzard's click path (MerchantItemButton_OnClick, the
-- StaticPopup system, StackSplitFrame) is hooked, wrapped or replaced, so it cannot taint them and
-- is independent of what Blizzard binds to Shift/Ctrl/Alt clicks. The overlays also take the mouse
-- over: as long as Blizzard's button is hovered, MerchantFrame sets the cursor on every frame (the
-- inspect one with Ctrl held) and ours would flicker against it. So they show the item tooltip too.
--
-- Limited-currency items keep Blizzard's flow: their confirmation has a 5s accept delay on purpose.
P.ValuTools.vendorQuickBuy = {
	enable = true,
	quickModifier = "ALT",
	quantityModifier = "CTRL-ALT",
	lastQuantity = 0,
}

local BUY_INTERVAL = 0.15
local MAX_UNLIMITED_UNITS = 255

local MODIFIER_DOWN = { SHIFT = IsShiftKeyDown, CTRL = IsControlKeyDown, ALT = IsAltKeyDown }
local MODIFIER_NAMES = {
	NONE = "Disabled",
	ALT = "Alt",
	CTRL = "Ctrl",
	SHIFT = "Shift",
	["CTRL-ALT"] = "Ctrl + Alt",
	["SHIFT-ALT"] = "Shift + Alt",
	["CTRL-SHIFT"] = "Ctrl + Shift",
}
local MODIFIER_SORT = { "NONE", "ALT", "CTRL", "SHIFT", "CTRL-ALT", "SHIFT-ALT", "CTRL-SHIFT" }

local overlays = {} -- [item button] = overlay
local merchantOpen = false
local hovered -- the overlay under the mouse
local job, window
local lastErrorPrint = 0

local function GetDB() return E.db.ValuTools and E.db.ValuTools.vendorQuickBuy end

local function ReportError(err)
	local now = GetTime()
	if now - lastErrorPrint < 10 then return end
	lastErrorPrint = now
	E:Print("|cffff0000VT VendorQuickBuy:|r " .. tostring(err))
end

-- Number of modifier keys in `spec` when all of them are held, else 0.
local function SpecWeight(spec)
	if not spec or spec == "NONE" then return 0 end
	local n = 0
	for key in spec:gmatch("[^-]+") do
		local isDown = MODIFIER_DOWN[key]
		if not (isDown and isDown()) then return 0 end
		n = n + 1
	end
	return n
end

local function CurrentMode()
	local db = GetDB()
	if not (db and db.enable) then return nil end
	local quick, quantity = SpecWeight(db.quickModifier), SpecWeight(db.quantityModifier)
	if quick == 0 and quantity == 0 then return nil end
	return quantity > quick and "QUANTITY" or "QUICK"
end

----------------------------------------------------------------
-- Affordability
----------------------------------------------------------------
-- Purchases (each of info.stackCount items) the player can pay for right now.
local function MaxAffordableUnits(index, info)
	local units = math.huge
	if info.price and info.price > 0 then units = math.floor(GetMoney() / info.price) end
	if info.numAvailable and info.numAvailable > 0 then
		units = math.min(units, info.numAvailable)
	end
	if info.hasExtendedCost then
		for i = 1, (GetMerchantItemCostInfo(index)) do
			local _, value, link, currencyName = GetMerchantItemCostItem(index, i)
			if link and value and value > 0 then
				local have
				if currencyName then
					local ok, currency = pcall(C_CurrencyInfo.GetCurrencyInfoFromLink, link)
					have = ok and currency and currency.quantity
				else
					have = VT.API.GetItemCount(link, false, false, true)
				end
				if have then units = math.min(units, math.floor(have / value)) end
			end
		end
	end
	if units == math.huge then units = MAX_UNLIMITED_UNITS end
	return units
end

local function CostString(index, info, units)
	local parts = {}
	if info.price and info.price > 0 then
		parts[#parts + 1] = GetCoinTextureString(info.price * units)
	end
	if info.hasExtendedCost then
		for i = 1, (GetMerchantItemCostInfo(index)) do
			local texture, value = GetMerchantItemCostItem(index, i)
			if texture and value and value > 0 then
				parts[#parts + 1] = value * units .. " |T" .. texture .. ":14|t"
			end
		end
	end
	return table.concat(parts, "   ")
end

----------------------------------------------------------------
-- Purchase job: BuyMerchantItem takes at most one max stack per call
----------------------------------------------------------------
local function StopJob(message)
	if not job then return end
	if job.ticker then job.ticker:Cancel() end
	job = nil
	if message then E:Print(message) end
end

local function StepJob()
	local j = job
	if not j then return end
	if not merchantOpen or GetMerchantItemLink(j.index) ~= j.link then
		StopJob(("Vendor Quick Buy stopped: bought %d of %d %s."):format(j.bought, j.total, j.link))
		return
	end
	local chunk = math.min(j.remaining, j.chunk)
	VT:DebugPrint("vendorQuickBuy", ("BuyMerchantItem(%d, %d)"):format(j.index, chunk))
	BuyMerchantItem(j.index, chunk)
	j.remaining = j.remaining - chunk
	j.bought = j.bought + chunk
	if j.remaining <= 0 then StopJob(("Bought %dx %s."):format(j.total, j.link)) end
end

local function SafeStepJob()
	local ok, err = pcall(StepJob)
	if not ok then
		StopJob()
		ReportError(err)
	end
end

local function StartJob(index, link, total, stackCount)
	StopJob()
	local maxStack = GetMerchantItemMaxStack(index) or stackCount
	job = {
		index = index,
		link = link,
		total = total,
		remaining = total,
		bought = 0,
		chunk = math.max(stackCount, maxStack - (maxStack % stackCount)),
	}
	SafeStepJob()
	if job then job.ticker = C_Timer.NewTicker(BUY_INTERVAL, SafeStepJob) end
end

----------------------------------------------------------------
-- Quantity window
----------------------------------------------------------------
local function CloseWindow()
	if not window then return end
	window.edit:ClearFocus()
	window:Hide()
end

local function ParseQuantity(f)
	local n = tonumber(f.edit:GetText()) or f.stackCount
	n = math.floor(n / f.stackCount) * f.stackCount
	return math.max(f.stackCount, math.min(n, f.maxItems))
end

local function UpdateWindowCost()
	local f = window
	if not (f and f:IsShown()) then return end
	f.cost:SetText(CostString(f.index, f.info, ParseQuantity(f) / f.stackCount))
end

local function ConfirmWindow()
	local f = window
	if not (f and f:IsShown()) then return end
	local quantity = ParseQuantity(f)
	local db = GetDB()
	if db then db.lastQuantity = quantity end
	local index, link, stackCount = f.index, f.link, f.stackCount
	CloseWindow()
	StartJob(index, link, quantity, stackCount)
end

local function GetWindow()
	if window then return window end

	local f = CreateFrame("Frame", "VT_VendorQuantityFrame", E.UIParent, "BackdropTemplate")
	f:SetSize(240, 142)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:EnableMouse(true)
	f:Hide()
	VT:ApplySegmentStyle(f)

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(32, 32)
	f.icon:SetPoint("TOPLEFT", 10, -10)
	f.icon:SetTexCoord(unpack(E.TexCoords))

	f.name = f:CreateFontString(nil, "OVERLAY")
	VT:ApplyFontStyle(f.name, 12)
	f.name:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 8, 0)
	f.name:SetPoint("RIGHT", f, "RIGHT", -10, 0)
	f.name:SetJustifyH("LEFT")
	f.name:SetWordWrap(false)

	f.maxText = f:CreateFontString(nil, "OVERLAY")
	VT:ApplyFontStyle(f.maxText, 11)
	f.maxText:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMRIGHT", 8, 0)
	f.maxText:SetJustifyH("LEFT")

	f.edit = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	f.edit:SetSize(90, 22)
	f.edit:SetPoint("TOPLEFT", 16, -58)
	f.edit:SetAutoFocus(false)
	f.edit:SetNumeric(true)
	f.edit:SetMaxLetters(6)
	f.edit:SetScript("OnTextChanged", UpdateWindowCost)
	f.edit:SetScript("OnEnterPressed", ConfirmWindow)
	f.edit:SetScript("OnEscapePressed", CloseWindow)

	f.maxButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.maxButton:SetSize(44, 22)
	f.maxButton:SetPoint("LEFT", f.edit, "RIGHT", 8, 0)
	f.maxButton:SetText("Max")
	f.maxButton:SetScript("OnClick", function() f.edit:SetText(tostring(f.maxItems)) end)

	f.cost = f:CreateFontString(nil, "OVERLAY")
	VT:ApplyFontStyle(f.cost, 11)
	f.cost:SetPoint("TOPLEFT", f.edit, "BOTTOMLEFT", -4, -8)
	f.cost:SetPoint("RIGHT", f, "RIGHT", -10, 0)
	f.cost:SetJustifyH("LEFT")

	f.cancelButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.cancelButton:SetSize(100, 22)
	f.cancelButton:SetPoint("BOTTOMLEFT", 10, 10)
	f.cancelButton:SetText(CANCEL)
	f.cancelButton:SetScript("OnClick", CloseWindow)

	f.buyButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.buyButton:SetSize(100, 22)
	f.buyButton:SetPoint("BOTTOMRIGHT", -10, 10)
	f.buyButton:SetText("Buy")
	f.buyButton:SetScript("OnClick", ConfirmWindow)

	if S then
		S:HandleEditBox(f.edit)
		S:HandleButton(f.maxButton)
		S:HandleButton(f.cancelButton)
		S:HandleButton(f.buyButton)
	end

	window = f
	return f
end

local function ShowWindow(index, info, anchor)
	local link = GetMerchantItemLink(index)
	if not link then return end

	local units = MaxAffordableUnits(index, info)
	if units < 1 then
		E:Print("Vendor Quick Buy: you can't afford " .. (info.name or "this item") .. ".")
		return
	end

	local f = GetWindow()
	f.index = index
	f.info = info
	f.link = link
	f.stackCount = math.max(1, info.stackCount or 1)
	f.maxItems = units * f.stackCount

	f.icon:SetTexture(info.texture)
	f.name:SetText(info.name or "")
	f.maxText:SetText("Max: " .. f.maxItems)

	local db = GetDB()
	local last = db and db.lastQuantity or 0
	f.edit:SetText(tostring(last > 0 and math.min(last, f.maxItems) or f.stackCount))

	f:ClearAllPoints()
	f:SetPoint("TOP", anchor, "BOTTOM", 0, -6)
	f:Show()
	f.edit:SetFocus()
	f.edit:HighlightText()
	UpdateWindowCost()
end

----------------------------------------------------------------
-- Click handling
----------------------------------------------------------------
-- The only vendor items Blizzard delays on purpose: 1 cost entry that is a limited-currency item.
local function NeedsBlizzardConfirmation(index)
	if GetMerchantItemCostInfo(index) ~= 1 then return false end
	local _, _, link, currencyName = GetMerchantItemCostItem(index, 1)
	return link and not currencyName and C_Item.GetLimitedCurrencyItemInfo(link) ~= nil or false
end

local function HandleClick(button, mode)
	local index = button:GetID()
	local info = index and C_MerchantFrame.GetItemInfo(index)
	if not (info and info.isPurchasable) or info.numAvailable == 0 then return end
	if NeedsBlizzardConfirmation(index) then
		E:Print(
			"Vendor Quick Buy: "
				.. (info.name or "this item")
				.. " uses a limited currency - click it normally to confirm."
		)
		return
	end
	if mode == "QUICK" then
		VT:DebugPrint("vendorQuickBuy", ("BuyMerchantItem(%d)"):format(index))
		BuyMerchantItem(index)
	else
		ShowWindow(index, info, button)
	end
end

local function OnOverlayClick(self)
	local ok, err = pcall(function()
		local mode = CurrentMode()
		if mode then HandleClick(self:GetParent(), mode) end
	end)
	if not ok then ReportError(err) end
end

local function UpdateCursor(self)
	local affordable = CanAffordMerchantItem(self:GetParent():GetID()) ~= false
	SetCursor(affordable and "BUY_CURSOR" or "BUY_ERROR_CURSOR")
end

-- The tooltip must not be owned by the item button: GameTooltip refreshes itself through its owner,
-- which runs the button's own OnEnter and brings Blizzard's cursor back.
local function OnOverlayEnter(self)
	hovered = self
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetMerchantItem(self:GetParent():GetID())
	GameTooltip_ShowCompareItem(GameTooltip)
	self:SetScript("OnUpdate", UpdateCursor)
	UpdateCursor(self)
end

-- Also runs when the overlay hides under the mouse. Blizzard's button may have been entered by then,
-- so the tooltip and cursor are only cleared while they are still ours.
local function OnOverlayLeave(self)
	if hovered ~= self then return end
	hovered = nil
	self:SetScript("OnUpdate", nil)
	GameTooltip:Hide()
	ResetCursor()
end

local function CreateOverlay(button)
	local overlay = CreateFrame("Button", nil, button)
	overlay:SetAllPoints(button)
	overlay:SetFrameLevel(button:GetFrameLevel() + 10)
	overlay:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	overlay:SetHighlightTexture(E.media.blankTex)
	overlay:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.3)
	overlay:SetScript("OnClick", OnOverlayClick)
	overlay:SetScript("OnEnter", OnOverlayEnter)
	overlay:SetScript("OnLeave", OnOverlayLeave)
	overlay:SetScript("OnHide", OnOverlayLeave)
	overlay:Hide()
	return overlay
end

local function BuildOverlays()
	for i = 1, 30 do
		local button = _G["MerchantItem" .. i .. "ItemButton"]
		if not button then break end
		overlays[button] = overlays[button] or CreateOverlay(button)
	end
end

local function UpdateOverlays()
	local active = merchantOpen and _G.MerchantFrame.selectedTab == 1 and CurrentMode() ~= nil
	for _, overlay in pairs(overlays) do
		overlay:SetShown(active)
	end
end

local function OnEvent(_, event)
	if event == "MERCHANT_SHOW" then
		merchantOpen = true
		BuildOverlays()
		UpdateOverlays()
	elseif event == "MERCHANT_UPDATE" then
		if merchantOpen then
			BuildOverlays()
			UpdateOverlays()
		end
	elseif event == "MERCHANT_CLOSED" then
		merchantOpen = false
		StopJob()
		CloseWindow()
		UpdateOverlays()
	elseif merchantOpen then -- MODIFIER_STATE_CHANGED
		UpdateOverlays()
	end
end

VT:RegisterSubModule({
	debugKey = "vendorQuickBuy",
	debugLabel = "Vendor Quick Buy",

	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("MERCHANT_SHOW")
		ef:RegisterEvent("MERCHANT_UPDATE")
		ef:RegisterEvent("MERCHANT_CLOSED")
		ef:RegisterEvent("MODIFIER_STATE_CHANGED")
		ef:SetScript("OnEvent", function(...)
			local ok, err = pcall(OnEvent, ...)
			if not ok then ReportError(err) end
		end)
	end,

	options = function(args)
		if not (args.loot and args.loot.args) then return end

		local function get(key)
			return function() return E.db.ValuTools.vendorQuickBuy[key] end
		end
		local function set(key)
			return function(_, v)
				E.db.ValuTools.vendorQuickBuy[key] = v
				UpdateOverlays()
			end
		end
		local disabled = function() return not E.db.ValuTools.vendorQuickBuy.enable end

		args.loot.args.vendorQuickBuy = {
			order = 4,
			type = "group",
			name = "Vendor Quick Buy",
			args = {
				header = VT:OptHeader("Vendor Quick Buy", 0),
				desc = VT:OptDesc(
					"Skip the vendor's purchase confirmation. Hold the first modifier below and click an item to buy "
						.. "it right away with no confirmation popup. Hold the second one and click an item to open a small "
						.. "window where you pick how many to buy (more than one stack is fine) and buy them all with a single click. "
						.. "The quantity is capped by what you can afford. Items bought with a limited currency keep Blizzard's "
						.. "own delayed confirmation.\n\n"
						.. "While the modifier is held the click is handled here instead of by the vendor window, so "
						.. "pick keys that don't clash with the shortcuts you use there (Shift-click links an item, "
						.. "Ctrl-click previews it).\n",
					1
				),
				enable = VT:OptToggle("Enable", nil, 2, get("enable"), set("enable")),
				quickModifier = VT:OptSelect(
					"Buy Without Confirmation",
					"Hold this and click an item to buy it immediately.",
					3,
					MODIFIER_NAMES,
					get("quickModifier"),
					set("quickModifier"),
					{ sorting = MODIFIER_SORT, disabled = disabled }
				),
				quantityModifier = VT:OptSelect(
					"Buy Several",
					"Hold this and click an item to choose how many to buy.",
					4,
					MODIFIER_NAMES,
					get("quantityModifier"),
					set("quantityModifier"),
					{ sorting = MODIFIER_SORT, disabled = disabled }
				),
			},
		}
	end,
})
