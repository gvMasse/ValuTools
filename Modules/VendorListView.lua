local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local GameTooltip = GameTooltip

-- Patch 12.x moved many globals into namespaced APIs; prefer new, fall back to legacy.
local function BuyMerchantItem(index, qty)
	if C_MerchantFrame and C_MerchantFrame.BuyMerchantItem then
		C_MerchantFrame.BuyMerchantItem(index, qty or 1)
	elseif _G.BuyMerchantItem then
		_G.BuyMerchantItem(index, qty or 1)
	end
end

local GetCoinTextureString = GetCoinTextureString
	or (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString)
local GetItemInfo  = GetItemInfo  or (C_Item  and C_Item.GetItemInfo)
local GetItemSpell = GetItemSpell or (C_Item  and C_Item.GetItemSpell)
local IsSpellKnown = IsSpellKnown or (C_Spell and C_Spell.IsSpellKnown)
local PlayerHasToy = PlayerHasToy or (C_ToyBox and C_ToyBox.HasToy)

-- Lazy API helpers — evaluated at call time so we always get whatever exists
-- in the running client version (12.x moved these into C_MerchantFrame).
local function GetNumMerchantItems()
	-- Try all known API name variants across WoW versions
	if C_MerchantFrame then
		if C_MerchantFrame.GetNumMerchantItems then return C_MerchantFrame.GetNumMerchantItems() end
		if C_MerchantFrame.GetMerchantNumItems then return C_MerchantFrame.GetMerchantNumItems() end
	end
	if _G.GetMerchantNumItems  then return _G.GetMerchantNumItems()  end
	if _G.GetNumMerchantItems  then return _G.GetNumMerchantItems()  end

	-- Last resort: count by probing GetMerchantItemLink until it returns nil.
	-- GetMerchantItemLink is confirmed to work in 12.x (see debug-1 screenshot).
	local linkFn = _G.GetMerchantItemLink
	           or (C_MerchantFrame and C_MerchantFrame.GetMerchantItemLink)
	if linkFn then
		local count = 0
		for i = 1, 200 do
			local ok, link = pcall(linkFn, i)
			if ok and link and link ~= "" then
				count = i
			else
				break
			end
		end
		if count > 0 then return count end
	end
	return 0
end

local function GetMerchantItemData(index)
	-- price/isUsable may be populated by attempt 1 even when name parsing fails,
	-- so attempt 3 (link-based name) can reuse them.
	local savedPrice, savedUsable

	-- Attempt 1: C_MerchantFrame namespace (12.x).
	-- Some builds return a named-field table; others return positional values.
	if C_MerchantFrame and C_MerchantFrame.GetMerchantItemInfo then
		local ok, n, t, p, _, _, _, u = pcall(C_MerchantFrame.GetMerchantItemInfo, index)
		if ok then
			if type(n) == "table" then
				local info = n
				-- Try every field-name variant seen across WoW versions
				local name = info.name or info.itemName or info.Name
				local tex  = info.texture or info.icon or info.iconTexture or info.iconFileDataID
				local cost = info.price or info.cost or info.sellPrice or info.buyPrice
				local usbl = info.isUsable or info.usable
				-- Last-ditch: if none of the known names matched, take the first
				-- string value in the table — it is almost always the item name.
				if not name then
					for _, v in pairs(info) do
						if type(v) == "string" and #v > 0 then
							name = v
							break
						end
					end
				end
				-- Save price/usable so attempt 3 can reuse them if only name is missing
				savedPrice  = cost or 0
				savedUsable = usbl
				if name then return name, tex, savedPrice, savedUsable end
			elseif type(n) == "string" then
				return n, t, p or 0, u
			end
		end
	end

	-- Attempt 2: Legacy global (positional returns)
	if _G.GetMerchantItemInfo then
		local ok, n, t, p, _, _, _, u = pcall(_G.GetMerchantItemInfo, index)
		if ok and type(n) == "string" then return n, t, p or 0, u end
	end

	-- Attempt 3: item link — name is always embedded in the link string ("[Name]").
	-- Confirmed present in 12.x via /vtvendor debug.  Texture comes from GetItemInfo
	-- (async); rows show with name only, then GET_ITEM_INFO_RECEIVED fills icons.
	local linkFn = _G.GetMerchantItemLink
	           or (C_MerchantFrame and C_MerchantFrame.GetMerchantItemLink)
	if linkFn then
		local ok, link = pcall(linkFn, index)
		if ok and link then
			local name = link:match("%[(.-)%]")
			if name then
				local itemID = tonumber(link:match("item:(%d+)"))
				local texture = nil
				local infoFn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
				if infoFn and itemID then
					-- GetItemInfo: name,link,quality,iLevel,reqLevel,class,subclass,maxStack,equipSlot,icon,...
					-- pcall prepends ok, so icon is return 10 → need 9 underscores before it.
					local ok2, _, _, _, _, _, _, _, _, _, tex = pcall(infoFn, link)
					if ok2 and tex then
						texture = tex
					else
						local ok3, _, _, _, _, _, _, _, _, _, tex3 = pcall(infoFn, itemID)
						if ok3 and tex3 then texture = tex3 end
					end
					if not texture then
						if C_Item and C_Item.RequestLoadItemDataByID then
							pcall(C_Item.RequestLoadItemDataByID, itemID)
						else
							pcall(infoFn, itemID)
						end
					end
				end
				-- Reuse price/usable captured in attempt 1 if available
				return name, texture, savedPrice or 0, savedUsable
			end
		end
	end
	return nil, nil, nil, nil
end

local function GetMerchantItemLink(index)
	if C_MerchantFrame and C_MerchantFrame.GetMerchantItemLink then
		return C_MerchantFrame.GetMerchantItemLink(index)
	end
	if _G.GetMerchantItemLink then
		return _G.GetMerchantItemLink(index)
	end
end

local ROW_HEIGHT  = 44
local ICON_SIZE   = 32
local MAX_ROWS    = 128

-- Merchant grid elements to hide when list is active.
-- Includes speculative 12.x names; nil-guarded so wrong names are harmless.
local GRID_FRAMES = {
	"MerchantFrameInset",
	"MerchantNextPageButton",
	"MerchantPrevPageButton",
	"MerchantPageText",
	"MerchantBuyBackItem",         -- "last sold item" slot — overlaps list if visible
	"MerchantFrameScrollFrame",    -- 12.x scroll container (if redesigned)
	"MerchantFilterDropdown",      -- 12.x filter UI (if present)
	"MerchantSortOrdersFrame",     -- 12.x sort UI (if present)
}

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.vendorList = {
	enable        = false,
	iconSize      = 32,
	rowHeight     = 44,
	nameFontSize  = 11,
	priceFontSize = 10,
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local listFrame, scrollChild, rows
local gridHidden    = false
local updateRetries = 0
local MAX_RETRIES   = 10

local function GetVendorIconSize()
	local db = E.db.ValuTools and E.db.ValuTools.vendorList
	return (db and db.iconSize) or 32
end

local function GetVendorRowHeight()
	local db = E.db.ValuTools and E.db.ValuTools.vendorList
	return (db and db.rowHeight) or 44
end

local function HideMerchantGrid()
	if gridHidden then return end
	gridHidden = true
	for _, name in ipairs(GRID_FRAMES) do
		local f = _G[name]
		if f then f:Hide() end
	end
	-- Hide individual item buttons
	for i = 1, 12 do
		local btn = _G["MerchantItem" .. i]
		if btn then btn:Hide() end
	end
end

local function RestoreMerchantGrid()
	if not gridHidden then return end
	gridHidden = false
	for _, name in ipairs(GRID_FRAMES) do
		local f = _G[name]
		if f then f:Show() end
	end
	for i = 1, 12 do
		local btn = _G["MerchantItem" .. i]
		if btn then btn:Show() end
	end
end

local function CreateRow(parent, index)
	local row = CreateFrame("Button", nil, parent)
	row:SetHeight(ROW_HEIGHT)

	local bg = row:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0)
	row.bg = bg

	local icon = row:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_SIZE, ICON_SIZE)
	icon:SetPoint("LEFT", 4, 0)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row.icon = icon

	local name = row:CreateFontString(nil, "OVERLAY")
	name:SetFontObject(GameFontHighlight)
	name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 6, -4)
	name:SetPoint("RIGHT", row, "RIGHT", -130, 0)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)
	row.name = name

	local subtype = row:CreateFontString(nil, "OVERLAY")
	subtype:SetFontObject(GameFontHighlightSmall)
	subtype:SetTextColor(0.6, 0.6, 0.6)
	subtype:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -2)
	row.subtype = subtype

	local price = row:CreateFontString(nil, "OVERLAY")
	price:SetFontObject(GameFontHighlightSmall)
	price:SetPoint("RIGHT", -6, 0)
	price:SetJustifyH("RIGHT")
	row.price = price

	local known = row:CreateFontString(nil, "OVERLAY")
	known:SetFontObject(GameFontHighlight)
	known:SetPoint("RIGHT", price, "LEFT", -8, 0)
	row.known = known

	row:SetScript("OnClick", function(self)
		if self.itemIndex then
			BuyMerchantItem(self.itemIndex, 1)
		end
	end)

	row:SetScript("OnEnter", function(self)
		if not self.itemIndex then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetMerchantItem(self.itemIndex)
		GameTooltip:Show()
		self.bg:SetColorTexture(1, 1, 1, 0.12)
	end)

	row:SetScript("OnLeave", function(self)
		GameTooltip:Hide()
		self.bg:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.04 or 0)
	end)

	return row
end

local function PopulateRow(row, i)
	local itemName, texture, price, isUsable = GetMerchantItemData(i)
	if not itemName then return false end

	-- Apply dynamic sizing and font
	local iconSz  = GetVendorIconSize()
	local rowH    = GetVendorRowHeight()
	local font    = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local db      = E.db.ValuTools and E.db.ValuTools.vendorList
	row:SetHeight(rowH)
	row.icon:SetSize(iconSz, iconSz)
	row.name:SetFont(font,  (db and db.nameFontSize)  or 11, "")
	row.price:SetFont(font, (db and db.priceFontSize) or 10, "")

	row.icon:SetTexture(texture)
	row.name:SetText(itemName)
	if isUsable == false then
		row.name:SetTextColor(1, 0, 0)
	else
		row.name:SetTextColor(1, 1, 1)
	end

	if price and price > 0 then
		local coinStr = GetCoinTextureString and GetCoinTextureString(price)
		              or (math.floor(price / 10000) .. "g")
		row.price:SetText(coinStr)
	else
		row.price:SetText("")
	end

	-- Item type / sub-type
	local link = GetMerchantItemLink(i)
	local itemID = link and tonumber(link:match("item:(%d+)"))
	local typeName, subTypeName = "", ""
	if itemID then
		local ok, _, _, _, _, _, itype, stype = pcall(GetItemInfo, itemID)
		if ok then
			typeName    = itype  or ""
			subTypeName = stype  or ""
		end
	end
	if subTypeName ~= "" then
		row.subtype:SetText(typeName .. " \226\128\148 " .. subTypeName)  -- em dash
	else
		row.subtype:SetText(typeName)
	end

	-- Known status
	local isKnown = nil
	if itemID then
		if PlayerHasToy and PlayerHasToy(itemID) then
			isKnown = true
		else
			local ok2, spellID = pcall(GetItemSpell, itemID)
			if ok2 and spellID and IsSpellKnown then
				isKnown = IsSpellKnown(spellID)
			end
		end
	end
	if isKnown == true then
		row.known:SetText("|cff00ff00\226\156\147|r")   -- green checkmark
	elseif isKnown == false then
		row.known:SetText("|cff888888\226\156\147|r")   -- gray checkmark
	else
		row.known:SetText("")
	end

	row.itemIndex = i
	return true
end

local function UpdateList()
	if not listFrame or not listFrame:IsShown() then
		updateRetries = 0
		return
	end

	-- Use the actual merchant total so we don't stop at the first uncached item.
	-- Items whose data isn't cached yet will return nil from GetMerchantItemData;
	-- we skip those rows but continue — GET_ITEM_INFO_RECEIVED will fire and re-run us.
	local total    = GetNumMerchantItems()

	-- Merchant data not ready yet (0 is common immediately after MERCHANT_SHOW).
	-- Treat it the same as pending items: retry a few times before giving up.
	if total == 0 then
		if updateRetries < MAX_RETRIES then
			updateRetries = updateRetries + 1
			C_Timer.After(0.3, UpdateList)
		else
			updateRetries = 0
		end
		return
	end

	local numShown = 0
	local pending  = false

	for i = 1, math.min(total, MAX_ROWS) do
		if PopulateRow(rows[i], i) then
			rows[i]:Show()
			numShown = numShown + 1
		else
			rows[i]:Hide()
			rows[i].itemIndex = nil
			pending = true
		end
	end

	-- Hide rows beyond the current merchant's item count
	for i = total + 1, #rows do
		rows[i]:Hide()
		rows[i].itemIndex = nil
	end

	scrollChild:SetHeight(math.max(1, numShown * GetVendorRowHeight()))

	-- Retry a few times in case some items arrived after MERCHANT_SHOW
	if pending and updateRetries < MAX_RETRIES then
		updateRetries = updateRetries + 1
		C_Timer.After(0.3, UpdateList)
	else
		updateRetries = 0
	end
end

local function RefreshLayout()
	if not rows or not scrollChild then return end
	local rowH   = GetVendorRowHeight()
	local iconSz = GetVendorIconSize()
	for i, row in ipairs(rows) do
		row:SetHeight(rowH)
		row.icon:SetSize(iconSz, iconSz)
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -(i - 1) * rowH)
		row:SetPoint("RIGHT",   scrollChild, "RIGHT")
	end
	UpdateList()
end

local function BuildListFrame()
	if listFrame then return end

	local merchant = _G["MerchantFrame"]
	if not merchant then return end

	-- Parent directly to MerchantFrame so it lives inside the ElvUI merchant UI.
	-- Parenting here means position, strata, and z-order are all relative to the merchant.
	listFrame = CreateFrame("Frame", "VT_VendorListFrame", merchant, "BackdropTemplate")
	listFrame:SetFrameLevel(merchant:GetFrameLevel() + 100)
	listFrame:SetBackdrop({
		bgFile   = E.media.blankTex,
		edgeFile = E.media.blankTex,
		tile = false, tileSize = 0,
		edgeSize = 1,
		insets   = { left=1, right=1, top=1, bottom=1 },
	})
	listFrame:SetBackdropColor(0.05, 0.05, 0.05, 0.97)
	listFrame:SetBackdropBorderColor(0, 0, 0, 1)
	-- Anchored directly to the merchant; no SyncPosition needed — child moves with parent.
	-- Top: -63 aligns with where MerchantItem1 starts (~-65 in ElvUI) minus 1px border.
	-- Bottom: 80px clears money display (~35px) + Merchant/Buyback tabs (~30px) + margin.
	listFrame:SetPoint("TOPLEFT",     merchant, "TOPLEFT",     4,  -63)
	listFrame:SetPoint("BOTTOMRIGHT", merchant, "BOTTOMRIGHT", -4,  80)
	listFrame:Hide()

	-- Scroll frame
	local scroll = CreateFrame("ScrollFrame", "VT_VendorListScroll", listFrame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 4, -4)
	scroll:SetPoint("BOTTOMRIGHT", -24, 4)

	scrollChild = CreateFrame("Frame", nil, scroll)
	scrollChild:SetWidth(merchant:GetWidth() - 56)
	scrollChild:SetHeight(1)
	scroll:SetScrollChild(scrollChild)

	-- Resize scrollChild width whenever shown (layout may not be final at build time)
	listFrame:SetScript("OnShow", function()
		local w = scroll:GetWidth()
		if w and w > 0 then
			scrollChild:SetWidth(w)
		end
	end)

	-- Pre-create rows (show/hide based on item count)
	rows = {}
	for i = 1, MAX_ROWS do
		local row = CreateRow(scrollChild, i)
		row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -(i - 1) * GetVendorRowHeight())
		row:SetPoint("RIGHT", scrollChild, "RIGHT")
		row:Hide()
		rows[i] = row
	end

	-- Toggle button on the merchant frame
	local toggleBtn = CreateFrame("Button", nil, merchant, "UIPanelButtonTemplate")
	toggleBtn:SetSize(80, 22)
	toggleBtn:SetText("List View")
	toggleBtn:SetPoint("TOPRIGHT", merchant, "TOPRIGHT", -28, -30)
	toggleBtn:SetScript("OnClick", function()
		if listFrame:IsShown() then
			listFrame:Hide()
			RestoreMerchantGrid()
		else
			HideMerchantGrid()
			listFrame:Show()
			UpdateList()
		end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local f = CreateFrame("Frame")
		f:RegisterEvent("MERCHANT_SHOW")
		f:RegisterEvent("MERCHANT_UPDATE")
		f:RegisterEvent("MERCHANT_CLOSED")
		f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
		f:SetScript("OnEvent", function(_, event)
			-- Always build the frame/toggle button so it's available
			if event == "MERCHANT_SHOW" then
				BuildListFrame()
			end

			if not E.db.ValuTools.vendorList or not E.db.ValuTools.vendorList.enable then
				if listFrame then listFrame:Hide() end
				if event == "MERCHANT_CLOSED" then RestoreMerchantGrid() end
				return
			end

			if event == "MERCHANT_SHOW" then
				if listFrame then
					HideMerchantGrid()
					listFrame:Show()
					C_Timer.After(0, UpdateList)
				end
			elseif event == "MERCHANT_UPDATE" then
				if listFrame and listFrame:IsShown() then
					UpdateList()
				end
			elseif event == "GET_ITEM_INFO_RECEIVED" then
				-- Item data just arrived from the server — re-fill any blank rows
				if listFrame and listFrame:IsShown() then
					updateRetries = 0
					UpdateList()
				end
			elseif event == "MERCHANT_CLOSED" then
				updateRetries = 0
				if listFrame then listFrame:Hide() end
				RestoreMerchantGrid()
			end
		end)

		-- Hook Blizzard's own merchant refresh (fires after data is ready, if it exists)
		if MerchantFrame_UpdateMerchantInfo then
			hooksecurefunc("MerchantFrame_UpdateMerchantInfo", function()
				if listFrame and listFrame:IsShown() then
					updateRetries = 0
					UpdateList()
				end
			end)
		end
	end,

	options = function(args)
		args.vendorList = {
			order = 5, type = "group", name = "Vendor List View",
			args = {
				header = { order = 0, type = "header", name = "Vendor List View" },
				desc = {
					order = 1, type = "description",
					name = "Replace the default merchant item grid with a scrollable list.\n"
						.. "A toggle button is added to the merchant frame to switch between views.\n"
						.. "Shows item type, sub-type, and whether the item/spell is already known.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					desc = "Automatically show the list view when opening a vendor.",
					get = function() return E.db.ValuTools.vendorList.enable end,
					set = function(_, v) E.db.ValuTools.vendorList.enable = v end,
				},

				-- ── Layout ─────────────────────────────────────────────────
				layoutHeader = { order = 10, type = "header", name = "Layout" },
				rowHeight = {
					order = 11, type = "range", name = "Row Height",
					desc = "Height of each item row in pixels.",
					min = 24, max = 80, step = 0.1,
					get = function() return E.db.ValuTools.vendorList.rowHeight or 44 end,
					set = function(_, v)
						E.db.ValuTools.vendorList.rowHeight = v
						if listFrame and listFrame:IsShown() then RefreshLayout() end
					end,
				},
				iconSize = {
					order = 12, type = "range", name = "Icon Size",
					desc = "Size of the item icon within each row.",
					min = 16, max = 64, step = 0.1,
					get = function() return E.db.ValuTools.vendorList.iconSize or 32 end,
					set = function(_, v)
						E.db.ValuTools.vendorList.iconSize = v
						if listFrame and listFrame:IsShown() then RefreshLayout() end
					end,
				},

				-- ── Font Sizes ──────────────────────────────────────────────
				fontHeader = { order = 20, type = "header", name = "Font Sizes" },
				nameFontSize = {
					order = 21, type = "range", name = "Item Name Size",
					desc = "Font size for the item name text.",
					min = 6, max = 24, step = 0.5,
					get = function() return E.db.ValuTools.vendorList.nameFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.vendorList.nameFontSize = v
						if listFrame and listFrame:IsShown() then UpdateList() end
					end,
				},
				priceFontSize = {
					order = 22, type = "range", name = "Price Text Size",
					desc = "Font size for the item price text.",
					min = 6, max = 24, step = 0.5,
					get = function() return E.db.ValuTools.vendorList.priceFontSize or 10 end,
					set = function(_, v)
						E.db.ValuTools.vendorList.priceFontSize = v
						if listFrame and listFrame:IsShown() then UpdateList() end
					end,
				},
			},
		}
	end,
})
