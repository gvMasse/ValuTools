local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.cooldownCenter = {
	enable     = false,
	skinIcons  = true,
	iconSize   = 0,   -- 0 = Blizzard default
	cdFontSize = 11,
	ctFontSize = 11,
	-- Cooldown countdown text position (relative to icon area)
	cdAnchor   = "CENTER",
	cdOffsetX  = 0,
	cdOffsetY  = 0,
	-- Count / stack text position (relative to icon)
	ctAnchor   = "BOTTOMRIGHT",
	ctOffsetX  = -1,
	ctOffsetY  = 1,
	-- Icon spacing override
	useCustomSpacing = false,
	iconSpacing      = 2,
	-- Bar viewer (Tracked Cooldowns / Buff Bars)
	skinBars         = true,
	barNameFontSize  = 11,
	barTimerFontSize = 11,
}

local VIEWERS = { "EssentialCooldownViewer", "UtilityCooldownViewer", "BuffIconCooldownViewer" }

local ANCHORS9 = {
	TOPLEFT     = "Top Left",
	TOP         = "Top",
	TOPRIGHT    = "Top Right",
	LEFT        = "Left",
	CENTER      = "Center",
	RIGHT       = "Right",
	BOTTOMLEFT  = "Bottom Left",
	BOTTOM      = "Bottom",
	BOTTOMRIGHT = "Bottom Right",
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function IsEnabled()
	local db = E.db.ValuTools and E.db.ValuTools.cooldownCenter
	return db and db.enable
end

local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.cooldownCenter
end

----------------------------------------------------------------
-- Skinning
----------------------------------------------------------------
local function ResizeIcons()
	local db = GetDB()
	local sz = db and db.iconSize
	if not sz or sz <= 0 then return end   -- 0 = keep Blizzard default
	for _, viewerName in ipairs(VIEWERS) do
		local viewer = _G[viewerName]
		if viewer then
			for _, child in ipairs({ viewer:GetChildren() }) do
				if child and child.Icon then
					child:SetSize(sz, sz)
					if child.Cooldown then
						child.Cooldown:SetAllPoints(child)
					end
				end
			end
		end
	end
end

local function SkinIcon(childFrame)
	if not childFrame then return end

	-- Square icon: trim texcoords and remove circular mask
	if childFrame.Icon then
		-- No TexCoord trim — mask removal already makes icons square, and trim causes
		-- the cooldown swipe (which covers the full frame) to not align with the icon.
		childFrame.Icon:SetTexCoord(0, 1, 0, 1)
		-- RemoveMaskTexture loop (safer than GetNumMaskTextures which may not exist)
		if childFrame.Icon.RemoveMaskTexture then
			local mask = childFrame.Icon:GetMaskTexture(1)
			while mask do
				childFrame.Icon:RemoveMaskTexture(mask)
				mask = childFrame.Icon:GetMaskTexture(1)
			end
		end
	end

	-- Strip overlay textures from the icon frame (everything that isn't the Icon)
	for _, region in ipairs({ childFrame:GetRegions() }) do
		if region:IsObjectType("Texture") and region ~= childFrame.Icon then
			region:SetAlpha(0)
		end
	end

	-- Hide known overlay child objects
	if childFrame.CooldownFlash then childFrame.CooldownFlash:SetAlpha(0) end
	if childFrame.DebuffBorder   then childFrame.DebuffBorder:SetAlpha(0)  end

	-- Cooldown swipe — anchor to childFrame with explicit SetPoint (BetterCooldownManager pattern).
	-- Blizzard's default Cooldown placement may not align the swipe with the visible icon;
	-- ClearAllPoints + SetPoint ensures the swipe covers exactly the same area as the icon.
	if childFrame.Cooldown then
		childFrame.Cooldown:SetSwipeColor(0, 0, 0, 0.8)
		childFrame.Cooldown:SetDrawEdge(false)
		childFrame.Cooldown:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
		childFrame.Cooldown:ClearAllPoints()
		childFrame.Cooldown:SetPoint("TOPLEFT",     childFrame, "TOPLEFT",     0,  0)
		childFrame.Cooldown:SetPoint("BOTTOMRIGHT", childFrame, "BOTTOMRIGHT", 0,  0)
	end

	-- Pixel border (created once per frame, colored by GlobalStyle)
	if not childFrame.vtBorders then
		local anchor = childFrame.Icon or childFrame
		local function MakeLine()
			local t = childFrame:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local top    = MakeLine()
		local bottom = MakeLine()
		local left   = MakeLine()
		local right  = MakeLine()

		top:SetPoint("TOPLEFT",     anchor, "TOPLEFT",     0,  0)
		top:SetPoint("TOPRIGHT",    anchor, "TOPRIGHT",    0,  0)
		top:SetHeight(1)
		bottom:SetPoint("BOTTOMLEFT",  anchor, "BOTTOMLEFT",  0,  0)
		bottom:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0,  0)
		bottom:SetHeight(1)
		left:SetPoint("TOPLEFT",    anchor, "TOPLEFT",    0,  0)
		left:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0,  0)
		left:SetWidth(1)
		right:SetPoint("TOPRIGHT",    anchor, "TOPRIGHT",    0,  0)
		right:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", 0,  0)
		right:SetWidth(1)

		childFrame.vtBorders = { top = top, bottom = bottom, left = left, right = right }
	end

	-- Apply GlobalStyle colors to the border (registers frame for RefreshAllStyles too)
	VT:ApplySegmentStyle(childFrame)
end

local function SkinViewer(viewerName)
	local db = GetDB()
	if not db or not db.skinIcons then return end
	local viewer = _G[viewerName]
	if not viewer then return end
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child.Icon then
			SkinIcon(child)
		end
	end
end

local function SkinAll()
	for _, name in ipairs(VIEWERS) do
		SkinViewer(name)
	end
end

----------------------------------------------------------------
-- Bar viewer (BuffBarCooldownViewer) — Tracked Cooldowns / Externals
----------------------------------------------------------------
local function SkinBarFrame(childFrame)
	if not childFrame then return end
	local db = GetDB()
	if not db or not db.skinBars then return end

	-- The icon on bar frames is nested: frame.Icon.Icon is the texture.
	-- SkinIcon(frame.Icon) works because it reads childFrame.Icon as the texture.
	if childFrame.Icon then
		SkinIcon(childFrame.Icon)
	end

	-- Skin the status bar
	local bar = childFrame.Bar
	if not bar then return end

	-- Replace fill texture with ElvUI's flat normTex
	local stex = bar:GetStatusBarTexture()
	if stex then
		stex:SetTexture(E.media.normTex)
		if stex.ClearTextureSlice then stex:ClearTextureSlice() end
		if stex.SetTextureSliceMode then stex:SetTextureSliceMode(0) end
	end

	-- Strip Blizzard bar atlas textures
	for _, region in ipairs({ bar:GetRegions() }) do
		if region:IsObjectType("Texture") then
			local atlas = region.GetAtlas and region:GetAtlas()
			if atlas then region:SetAlpha(0) end
		end
	end

	-- Pixel border + background on bar (created once per bar)
	if not bar.vtBorders then
		local vtBg = bar:CreateTexture(nil, "BACKGROUND")
		vtBg:SetAllPoints()
		vtBg:SetTexture(E.media.blankTex)
		bar.vtBg = vtBg

		local function MakeLine()
			local t = bar:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local top    = MakeLine()
		local bottom = MakeLine()
		local left   = MakeLine()
		local right  = MakeLine()
		top:SetPoint("TOPLEFT",      bar, "TOPLEFT",     0,  0)
		top:SetPoint("TOPRIGHT",     bar, "TOPRIGHT",    0,  0)
		top:SetHeight(1)
		bottom:SetPoint("BOTTOMLEFT",  bar, "BOTTOMLEFT",  0,  0)
		bottom:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0,  0)
		bottom:SetHeight(1)
		left:SetPoint("TOPLEFT",    bar, "TOPLEFT",    0,  0)
		left:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0,  0)
		left:SetWidth(1)
		right:SetPoint("TOPRIGHT",    bar, "TOPRIGHT",    0,  0)
		right:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0,  0)
		right:SetWidth(1)
		bar.vtBorders = { top = top, bottom = bottom, left = left, right = right }
		VT:ApplySegmentStyle(bar)
	end
end

local function StyleBarTexts(childFrame, db)
	if not childFrame or not childFrame.Bar then return end
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local bar  = childFrame.Bar
	if bar.Name then
		bar.Name:SetFont(font, db.barNameFontSize or 11, "OUTLINE")
	end
	if bar.Duration then
		bar.Duration:SetFont(font, db.barTimerFontSize or 11, "OUTLINE")
	end
end

local function SkinBarViewer()
	local viewer = _G["BuffBarCooldownViewer"]
	if not viewer or not viewer.itemFramePool then return end
	for frame in viewer.itemFramePool:EnumerateActive() do
		SkinBarFrame(frame)
	end
end

local function StyleAllBarTexts()
	local db = GetDB()
	if not db then return end
	local viewer = _G["BuffBarCooldownViewer"]
	if not viewer or not viewer.itemFramePool then return end
	for frame in viewer.itemFramePool:EnumerateActive() do
		StyleBarTexts(frame, db)
	end
end

----------------------------------------------------------------
-- Text styling + positioning
----------------------------------------------------------------
local function StyleIconTexts(childFrame, db)
	if not childFrame then return end
	local cdSize  = (db and db.cdFontSize)  or 11
	local ctSize  = (db and db.ctFontSize)  or 11
	local font    = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local cdAnchor = (db and db.cdAnchor)  or "CENTER"
	local cdX      = (db and db.cdOffsetX) or 0
	local cdY      = (db and db.cdOffsetY) or 0
	local ctAnchor = (db and db.ctAnchor)  or "BOTTOMRIGHT"
	local ctX      = (db and db.ctOffsetX) or -1
	local ctY      = (db and db.ctOffsetY) or 1

	-- Cooldown timer text (FontString inside the Cooldown swipe frame)
	if childFrame.Cooldown then
		for _, region in ipairs({ childFrame.Cooldown:GetRegions() }) do
			if region:GetObjectType() == "FontString" then
				region:SetFont(font, cdSize, "OUTLINE")
				region:ClearAllPoints()
				region:SetPoint(cdAnchor, childFrame.Cooldown, cdAnchor, cdX, cdY)
				break
			end
		end
	end

	-- Charge count text
	if childFrame.ChargeCount and childFrame.ChargeCount.Current then
		local fs = childFrame.ChargeCount.Current
		fs:SetFont(font, ctSize, "OUTLINE")
		fs:ClearAllPoints()
		local anchor = childFrame.Icon or childFrame
		fs:SetPoint(ctAnchor, anchor, ctAnchor, ctX, ctY)
	end

	-- Application / stack count text
	if childFrame.Applications and childFrame.Applications.Applications then
		local fs = childFrame.Applications.Applications
		fs:SetFont(font, ctSize, "OUTLINE")
		fs:ClearAllPoints()
		local anchor = childFrame.Icon or childFrame
		fs:SetPoint(ctAnchor, anchor, ctAnchor, ctX, ctY)
	end
end

local function StyleAllTexts()
	local db = GetDB()
	for _, viewerName in ipairs(VIEWERS) do
		local viewer = _G[viewerName]
		if viewer then
			for _, child in ipairs({ viewer:GetChildren() }) do
				if child and child.Cooldown then
					StyleIconTexts(child, db)
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Centering — wrapped rows (Essential / Utility)
----------------------------------------------------------------
local function CenterWrappedRows(viewerName)
	if not IsEnabled() then return end
	local db = GetDB()
	local viewer = _G[viewerName]
	if not viewer then return end

	local iconLimit = viewer.iconLimit
	if not iconLimit or iconLimit <= 0 then return end

	local visible = {}
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child:IsShown() and child.layoutIndex then
			visible[#visible + 1] = child
		end
	end
	table.sort(visible, function(a, b) return (a.layoutIndex or 0) < (b.layoutIndex or 0) end)

	local count = #visible
	if count == 0 then return end

	local iconW = visible[1]:GetWidth()
	local iconH = visible[1]:GetHeight()
	-- Use custom spacing if enabled, otherwise fall back to Blizzard's value
	local xPad  = (db and db.useCustomSpacing and db.iconSpacing) or viewer.childXPadding or 0
	local yPad  = (db and db.useCustomSpacing and db.iconSpacing) or viewer.childYPadding or 0
	local rowH  = math.max(iconH, iconW) + yPad

	local basePoint, _, _, _, baseY = visible[1]:GetPoint(1)
	if not basePoint or not baseY then return end
	local anchor = basePoint:find("BOTTOM") and "BOTTOM" or "TOP"
	local yDir   = (anchor == "BOTTOM") and 1 or -1

	local rowCount = math.ceil(count / iconLimit)
	for rowIdx = 1, rowCount do
		local rowStart = (rowIdx - 1) * iconLimit + 1
		local rowEnd   = math.min(rowStart + iconLimit - 1, count)
		local rowIcons = rowEnd - rowStart + 1
		local rowWidth = rowIcons * iconW + (rowIcons - 1) * xPad
		-- Floor ensures integer pixel positions so the center gap never doubles
		-- to 2px when rowWidth is odd and iconW is even (or vice-versa).
		local startX   = math.floor(-rowWidth / 2 + iconW / 2)
		local rowY     = baseY + yDir * (rowIdx - 1) * rowH
		for idx = rowStart, rowEnd do
			local frame = visible[idx]
			frame:ClearAllPoints()
			frame:SetPoint(anchor, viewer, anchor, startX + (idx - rowStart) * (iconW + xPad), rowY)
		end
	end
end

----------------------------------------------------------------
-- Centering — buff icon viewer (single row or column)
----------------------------------------------------------------
local BUFF_THROTTLE  = 0.05
local buffNextUpdate = 0

local function CenterBuffs()
	if not IsEnabled() then return end
	local now = GetTime()
	if now < buffNextUpdate then return end
	buffNextUpdate = now + BUFF_THROTTLE

	local db = GetDB()
	local viewer = _G["BuffIconCooldownViewer"]
	if not viewer then return end

	local visible = {}
	for _, child in ipairs({ viewer:GetChildren() }) do
		if child and child:IsShown() and child.Icon then
			visible[#visible + 1] = child
		end
	end
	table.sort(visible, function(a, b) return (a.layoutIndex or 0) < (b.layoutIndex or 0) end)

	local count = #visible
	if count == 0 then return end

	local iconW = visible[1]:GetWidth()
	local iconH = visible[1]:GetHeight()
	local customSp = db and db.useCustomSpacing and db.iconSpacing

	if viewer.isHorizontal then
		local xPad   = customSp or viewer.childXPadding or 0
		local totalW = count * iconW + (count - 1) * xPad
		local startX = math.floor(-totalW / 2 + iconW / 2)
		for i, frame in ipairs(visible) do
			frame:ClearAllPoints()
			frame:SetPoint("CENTER", viewer, "CENTER", startX + (i - 1) * (iconW + xPad), 0)
		end
	else
		local yPad   = customSp or viewer.childYPadding or 0
		local totalH = count * iconH + (count - 1) * yPad
		local startY = math.floor(totalH / 2 - iconH / 2)
		for i, frame in ipairs(visible) do
			frame:ClearAllPoints()
			frame:SetPoint("CENTER", viewer, "CENTER", 0, startY - (i - 1) * (iconH + yPad))
		end
	end
end

local buffUpdateFrame = CreateFrame("Frame")

local function SetBuffOnUpdate(enabled)
	if enabled then
		buffUpdateFrame:SetScript("OnUpdate", CenterBuffs)
	else
		buffUpdateFrame:SetScript("OnUpdate", nil)
	end
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local function RefreshAll()
	if not IsEnabled() then return end
	ResizeIcons()   -- resize first so centering uses the new dimensions
	SkinAll()
	SkinBarViewer()
	StyleAllTexts()
	StyleAllBarTexts()
	CenterWrappedRows("EssentialCooldownViewer")
	CenterWrappedRows("UtilityCooldownViewer")
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local function OnCDVLoaded()
			-- Hook per-viewer layout refresh
			local function HookViewer(name)
				local v = _G[name]
				if v and v.RefreshLayout then
					hooksecurefunc(v, "RefreshLayout", function()
						if not IsEnabled() then return end
						C_Timer.After(0, function()
							SkinViewer(name)
							StyleAllTexts()
							CenterWrappedRows(name)
						end)
					end)
				end
			end
			HookViewer("EssentialCooldownViewer")
			HookViewer("UtilityCooldownViewer")

			-- Bar viewer: hook OnAcquireItemFrame to skin/style newly created bar frames
			local bv = _G["BuffBarCooldownViewer"]
			if bv and bv.OnAcquireItemFrame then
				hooksecurefunc(bv, "OnAcquireItemFrame", function(_, frame)
					if not IsEnabled() then return end
					SkinBarFrame(frame)
					StyleBarTexts(frame, GetDB())
				end)
			end

			-- Hook the top-level settings refresh (triggers all viewers at once)
			if CooldownViewerSettings and CooldownViewerSettings.RefreshLayout then
				hooksecurefunc(CooldownViewerSettings, "RefreshLayout", function()
					if not IsEnabled() then return end
					C_Timer.After(0, RefreshAll)
				end)
			end

			-- Buff centering runs every frame (throttled)
			SetBuffOnUpdate(IsEnabled())

			-- Initial pass in case icons are already shown
			C_Timer.After(0, RefreshAll)
		end

		-- Blizzard_CooldownViewer loads automatically in retail; check first
		local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)
		if isLoaded and isLoaded("Blizzard_CooldownViewer") then
			OnCDVLoaded()
		else
			local ef = CreateFrame("Frame")
			ef:RegisterEvent("ADDON_LOADED")
			ef:SetScript("OnEvent", function(_, _, addon)
				if addon == "Blizzard_CooldownViewer" then
					ef:UnregisterEvent("ADDON_LOADED")
					OnCDVLoaded()
				end
			end)
		end
	end,

	options = function(args)
		local function isDisabled()
			local db = GetDB()
			return not (db and db.enable)
		end

		args.cooldownCenter = {
			order = 8, type = "group", name = "Cooldown Manager",
			args = {
				header = { order = 0, type = "header", name = "Cooldown Manager" },
				desc = {
					order = 1, type = "description",
					name = "Skin and center Blizzard's Cooldown Manager icons (Essential, Utility, Buff).\n"
					    .. "Strips Blizzard overlay textures, squares icons, and centers each row.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					desc = "Enable skinning and centering of Cooldown Manager icons.",
					get = function() return E.db.ValuTools.cooldownCenter.enable end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.enable = v
						SetBuffOnUpdate(v)
						if v then RefreshAll() end
					end,
				},
				skinIcons = {
					order = 3, type = "toggle", name = "Skin Icons",
					desc = "Strip Blizzard overlay textures and apply a 1px border to each icon.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.skinIcons end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.skinIcons = v
						if IsEnabled() then SkinAll() end
					end,
				},
				iconSize = {
					order = 3.5, type = "range", name = "Icon Size",
					desc = "Override icon size in pixels. Set to 0 to keep Blizzard's default size.",
					min = 0, max = 64, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.iconSize or 0 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.iconSize = v
						if IsEnabled() then RefreshAll() end
					end,
				},

				-- ── Font sizes ─────────────────────────────────────────────
				fontHeader = { order = 4, type = "header", name = "Font Sizes" },
				cdFontSize = {
					order = 5, type = "range", name = "Cooldown Text Size",
					desc = "Font size for the cooldown timer shown while an ability is on cooldown.",
					min = 6, max = 24, step = 0.5,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.cdFontSize end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.cdFontSize = v
						StyleAllTexts()
					end,
				},
				ctFontSize = {
					order = 6, type = "range", name = "Count/Stack Text Size",
					desc = "Font size for charge count and application stack text on icons.",
					min = 6, max = 24, step = 0.5,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.ctFontSize end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.ctFontSize = v
						StyleAllTexts()
					end,
				},

				-- ── Cooldown text position ──────────────────────────────────
				cdPosHeader = { order = 10, type = "header", name = "Cooldown Text Position" },
				cdAnchor = {
					order = 11, type = "select", name = "Anchor",
					desc = "Where on the icon the cooldown countdown is anchored.",
					values = ANCHORS9, disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.cdAnchor or "CENTER" end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.cdAnchor = v
						StyleAllTexts()
					end,
				},
				cdOffsetX = {
					order = 12, type = "range", name = "X Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.cdOffsetX or 0 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.cdOffsetX = v
						StyleAllTexts()
					end,
				},
				cdOffsetY = {
					order = 13, type = "range", name = "Y Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.cdOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.cdOffsetY = v
						StyleAllTexts()
					end,
				},

				-- ── Count / stack text position ─────────────────────────────
				ctPosHeader = { order = 20, type = "header", name = "Count / Stack Text Position" },
				ctAnchor = {
					order = 21, type = "select", name = "Anchor",
					desc = "Where on the icon the charge count / stack text is anchored.",
					values = ANCHORS9, disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.ctAnchor or "BOTTOMRIGHT" end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.ctAnchor = v
						StyleAllTexts()
					end,
				},
				ctOffsetX = {
					order = 22, type = "range", name = "X Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.ctOffsetX or -1 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.ctOffsetX = v
						StyleAllTexts()
					end,
				},
				ctOffsetY = {
					order = 23, type = "range", name = "Y Offset",
					min = -50, max = 50, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.ctOffsetY or 1 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.ctOffsetY = v
						StyleAllTexts()
					end,
				},

				-- ── Icon spacing ────────────────────────────────────────────
				spacingHeader = { order = 30, type = "header", name = "Icon Spacing" },
				useCustomSpacing = {
					order = 31, type = "toggle", name = "Override Icon Spacing",
					desc = "Override Blizzard's icon spacing with a custom value.\n"
					    .. "Icons are always centered in their row.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.useCustomSpacing end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.useCustomSpacing = v
						if IsEnabled() then RefreshAll() end
					end,
				},
				iconSpacing = {
					order = 32, type = "range", name = "Spacing",
					desc = "Pixel gap between icons.",
					min = 0, max = 30, step = 0.1,
					disabled = function()
						local db = GetDB()
						return isDisabled() or not (db and db.useCustomSpacing)
					end,
					get = function() return E.db.ValuTools.cooldownCenter.iconSpacing or 2 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.iconSpacing = v
						if IsEnabled() then RefreshAll() end
					end,
				},

				-- ── Tracked Bars (BuffBarCooldownViewer) ────────────────────
				barHeader = { order = 40, type = "header", name = "Tracked Bars" },
				barDesc = {
					order = 41, type = "description",
					name = "Skin the Tracked Cooldowns bar viewer (Externals, Defensives, etc.).\n",
				},
				skinBars = {
					order = 42, type = "toggle", name = "Skin Bars",
					desc = "Strip Blizzard overlay textures, replace fill with ElvUI style, and add border.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.skinBars end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.skinBars = v
						if IsEnabled() then SkinBarViewer() end
					end,
				},
				barNameFontSize = {
					order = 43, type = "range", name = "Name Text Size",
					desc = "Font size for the ability name on tracked bars.",
					min = 6, max = 24, step = 0.5,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.barNameFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.barNameFontSize = v
						StyleAllBarTexts()
					end,
				},
				barTimerFontSize = {
					order = 44, type = "range", name = "Timer Text Size",
					desc = "Font size for the duration timer on tracked bars.",
					min = 6, max = 24, step = 0.5,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.cooldownCenter.barTimerFontSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.cooldownCenter.barTimerFontSize = v
						StyleAllBarTexts()
					end,
				},
			},
		}
	end,
})
