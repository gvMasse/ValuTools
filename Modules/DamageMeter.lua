local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local DMG_ADDON = "Blizzard_DamageMeter"
local HEADER_H = 24 -- estimated Blizzard header height in pixels

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.damageMeter = {
	enable = false,
	skinHeader = true,
	skinBars = true,
	barHeight = 16,
	windowWidth = 0, -- 0 = Blizzard default
	numBarsDisplayed = 10, -- 0 = Blizzard default (no height override)
	nameFontSize = 11,
	valFontSize = 11,
	headerFontSize = 11,
	formatNumbers = true,
	showClassIcon = true,
	showCombatTimer = true,
	headerTitleColor = { r = 1, g = 1, b = 1, a = 1 },
	headerTimerColor = { r = 0.8, g = 0.8, b = 0.8, a = 1 },
	nameOffsetX = 3,
	buttonSize = 20,
	showTooltip = true,
	tooltipPosition = "TOPRIGHT",
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.damageMeter end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

local function GetDM() return _G.DamageMeter end

local function SetElvUISkin(on)
	if E.private and E.private.skins and E.private.skins.blizzard then E.private.skins.blizzard.damageMeter = on end
end

local function SetBlizzardDMEnabled(on) pcall(C_CVar.SetCVar, "damageMeterEnabled", on and "1" or "0") end

local function ShowDamageMeter()
	local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or _G.IsAddOnLoaded
	if isLoaded and not isLoaded(DMG_ADDON) then
		local loadAddon = C_AddOns and C_AddOns.LoadAddOn or _G.LoadAddOn
		if loadAddon then pcall(loadAddon, DMG_ADDON) end
	end
	local dm = GetDM()
	if dm then pcall(dm.Show, dm) end
	local win1 = _G.DamageMeterSessionWindow1
	if win1 then pcall(win1.Show, win1) end
end

----------------------------------------------------------------
-- Number formatting
----------------------------------------------------------------
-- Parse a single value that may have K/M/B suffix and commas: "400 K", "1.2M", "4,624"
local function ParseDMValue(s)
	s = string.gsub(string.gsub(tostring(s), ",", ""), "%s+", "")
	local num, suffix = string.match(s, "^([%d%.]+)([KMBkmb]?)$")
	if not num then return nil end
	local base = tonumber(num)
	if not base then return nil end
	local up = suffix and suffix:upper() or ""
	if up == "K" then
		return base * 1e3
	elseif up == "M" then
		return base * 1e6
	elseif up == "B" then
		return base * 1e9
	end
	return base
end

local function FormatSingleNum(n)
	if n >= 1e6 then
		local v = n / 1e6
		return (v == math.floor(v)) and string.format("%.0fM", v) or string.format("%.1fM", v)
	elseif n >= 1e3 then
		local v = n / 1e3
		return (v == math.floor(v)) and string.format("%.0fk", v) or string.format("%.1fk", v)
	end
	return tostring(math.floor(n))
end

-- Format Blizzard DM value strings:
--   "400 K (4,624)"  →  "400k [4.6k]"
--   "14,523"         →  "14.5k"
local function FormatDMNumber(s)
	if type(s) ~= "string" then return s end
	-- Try compound: "mainPart (parenPart)"
	local mainPart, parenPart = string.match(s, "^(.-)%s*%(([^)]+)%)%s*$")
	if mainPart and parenPart then
		local mainVal = ParseDMValue(mainPart)
		local parenVal = ParseDMValue(parenPart)
		if mainVal and parenVal then return FormatSingleNum(mainVal) .. " [" .. FormatSingleNum(parenVal) .. "]" end
	end
	-- Single value fallback
	local n = ParseDMValue(s)
	if n then return FormatSingleNum(n) end
	return nil -- signal caller to keep original
end

-- Note: spec/class icons are read directly from entry.specIconID and entry.classFilename
-- (plain values on the entry frame) — no name-based cache needed.

----------------------------------------------------------------
-- Combat timer state
----------------------------------------------------------------
local combatStart = 0
local combatTimerTicker = nil
local headerTimers = {} -- [win] = FontString for timer

local function FormatCombatTime()
	if combatStart == 0 then return "" end
	local elapsed = math.floor(GetTime() - combatStart)
	return string.format("[%d:%02d]", math.floor(elapsed / 60), elapsed % 60)
end

local function UpdateAllTimers()
	local timeStr = FormatCombatTime()
	for _, fs in pairs(headerTimers) do
		if fs and fs.SetText then pcall(fs.SetText, fs, timeStr) end
	end
end

----------------------------------------------------------------
-- DamageMeter mover anchor
----------------------------------------------------------------
local dmAnchor -- created in init

local function SyncMoverToWindow()
	local win = _G.DamageMeterSessionWindow1
	if not win or not dmAnchor then return end
	local w = win:GetWidth()
	local h = win:GetHeight()
	if w and w > 10 and h and h > 10 then dmAnchor:SetSize(w, h) end
end

local function ApplyDMMoverPosition()
	local win = _G.DamageMeterSessionWindow1
	if not win or not dmAnchor then return end
	pcall(function()
		win:ClearAllPoints()
		win:SetPoint("TOPLEFT", dmAnchor, "TOPLEFT", 0, 0)
	end)
end

----------------------------------------------------------------
-- Window height from bar count
----------------------------------------------------------------
local function ApplyWindowHeight(win)
	if not win then return end
	local db = GetDB()
	if not db then return end
	local n = db.numBarsDisplayed or 0
	if n <= 0 then return end
	local bh = db.barHeight and db.barHeight > 0 and db.barHeight or 20
	pcall(win.SetHeight, win, n * bh + HEADER_H)
end

----------------------------------------------------------------
-- Header widgets (title + combat timer FontStrings)
----------------------------------------------------------------
local function AddHeaderWidgets(win)
	if not win or win.vtHeaderWidgets then return end
	local db = GetDB()
	if not db or not db.skinHeader then return end

	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local sz = db.headerFontSize or 11

	-- Title: "Damage Meter" anchored to top-left of window, vertically centred in header
	local titleFS = win:CreateFontString(nil, "OVERLAY")
	titleFS:SetFont(font, sz, "OUTLINE")
	titleFS:SetText("Damage Meter")
	titleFS:SetPoint("LEFT", win, "TOPLEFT", 4, -(HEADER_H / 2))
	local tc = db.headerTitleColor or { r = 1, g = 1, b = 1, a = 1 }
	titleFS:SetTextColor(tc.r, tc.g, tc.b, tc.a or 1)
	win.vtTitleFS = titleFS

	-- Combat timer: anchored right of the title
	local timerFS = win:CreateFontString(nil, "OVERLAY")
	timerFS:SetFont(font, sz, "OUTLINE")
	local tc2 = db.headerTimerColor or { r = 0.8, g = 0.8, b = 0.8, a = 1 }
	timerFS:SetTextColor(tc2.r, tc2.g, tc2.b, tc2.a or 1)
	timerFS:SetPoint("LEFT", titleFS, "RIGHT", 6, 0)
	win.vtTimerFS = timerFS
	headerTimers[win] = timerFS

	win.vtHeaderWidgets = true
end

local function UpdateHeaderWidgets(win)
	if not win then return end
	local db = GetDB()
	if not db then return end
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local sz = db.headerFontSize or 11
	if win.vtTitleFS then
		win.vtTitleFS:SetFont(font, sz, "OUTLINE")
		local tc = db.headerTitleColor or { r = 1, g = 1, b = 1, a = 1 }
		win.vtTitleFS:SetTextColor(tc.r, tc.g, tc.b, tc.a or 1)
	end
	if win.vtTimerFS then
		win.vtTimerFS:SetFont(font, sz, "OUTLINE")
		local tc2 = db.headerTimerColor or { r = 0.8, g = 0.8, b = 0.8, a = 1 }
		win.vtTimerFS:SetTextColor(tc2.r, tc2.g, tc2.b, tc2.a or 1)
	end
end

----------------------------------------------------------------
-- SourceWindow header update (called from entry OnEnter at runtime)
----------------------------------------------------------------
local function UpdateSourceWindowHeader(win, name, classFilename)
	if not win then return end
	local sw = win.SourceWindow
	if not sw or not sw.vtNameFS then return end
	local r, g, b = 1, 1, 1
	if classFilename then
		local cc = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[classFilename]
		if cc then
			r, g, b = cc.r, cc.g, cc.b
		end
	end
	pcall(function()
		sw.vtNameFS:SetText(name or "")
		sw.vtNameFS:SetTextColor(r, g, b, 1)
	end)
end

----------------------------------------------------------------
-- Entry bar skinning
----------------------------------------------------------------
local hookedValueFS = {}

-- Apply spec/class icon using plain fields on the entry frame:
--   entry.specIconID    = numeric fileDataID (plain, confirmed in debug dump)
--   entry.classFilename = class string like "PALADIN" (plain)
-- This avoids reading the secret Name FontString entirely.
local function ApplyEntryIcon(entry)
	local db = GetDB()
	if not db or not db.showClassIcon then return end
	local sb = entry.StatusBar
	if not sb then return end
	local sz = db.barHeight and db.barHeight > 0 and db.barHeight or 16

	if not sb.vtClassIcon then
		-- 1px border frame around the icon
		local border = sb:CreateTexture(nil, "BACKGROUND", nil, 1)
		border:SetSize(sz + 2, sz + 2)
		border:SetPoint("LEFT", sb, "LEFT", 0, 0)
		border:SetColorTexture(0, 0, 0, 1)
		sb.vtIconBorder = border

		local icon = sb:CreateTexture(nil, "ARTWORK")
		icon:SetSize(sz, sz)
		icon:SetPoint("CENTER", border, "CENTER", 0, 0)
		sb.vtClassIcon = icon
		-- Offset name and value text beyond the border; TOPLEFT so text top-aligns with icon
		if sb.Name then
			sb.Name:ClearAllPoints()
			sb.Name:SetPoint("TOPLEFT", border, "TOPRIGHT", db.nameOffsetX or 3, 0)
			sb.Name:SetJustifyH("LEFT")
		end
		if sb.Value then
			sb.Value:ClearAllPoints()
			sb.Value:SetPoint("RIGHT", sb, "RIGHT", -3, 0)
			sb.Value:SetJustifyH("RIGHT")
		end
	else
		sb.vtClassIcon:SetSize(sz, sz)
		if sb.vtIconBorder then sb.vtIconBorder:SetSize(sz + 2, sz + 2) end
	end

	-- Prefer specIconID (plain number), then iconAtlasElement (already correct format
	-- like "classicon-ROGUE"), then classFilename as last resort.
	-- Only show the icon (and its border) if we actually have a texture to display.
	local icon = sb.vtClassIcon
	local texSet = false
	local specID = entry.specIconID
	if specID and specID > 0 then
		local ok = pcall(icon.SetTexture, icon, specID)
		if ok then
			pcall(icon.SetTexCoord, icon, unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
			texSet = true
		end
	end
	-- iconAtlasElement is already formatted like "classicon-ROGUE" — use directly
	if not texSet and entry.iconAtlasElement then
		local lok, atlas = pcall(tostring, entry.iconAtlasElement)
		if lok and atlas then
			local ok = pcall(icon.SetAtlas, icon, atlas)
			if ok then
				pcall(icon.SetTexCoord, icon, 0, 1, 0, 1)
				texSet = true
			end
		end
	end
	if not texSet and entry.classFilename then
		-- pcall string.lower separately: classFilename is usually plain but guard for taint
		local lok, cfLower = pcall(string.lower, entry.classFilename)
		if lok and cfLower then
			local ok = pcall(icon.SetAtlas, icon, "classicon-" .. cfLower)
			if ok then
				pcall(icon.SetTexCoord, icon, 0, 1, 0, 1)
				texSet = true
			end
		end
	end
	if texSet then
		pcall(icon.Show, icon)
		if sb.vtIconBorder then pcall(sb.vtIconBorder.Show, sb.vtIconBorder) end
	else
		pcall(icon.Hide, icon)
		if sb.vtIconBorder then pcall(sb.vtIconBorder.Hide, sb.vtIconBorder) end
	end
end

local function SkinEntry(entry)
	if not entry then return end
	local db = GetDB()
	if not db or not db.skinBars then return end

	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local sb = entry.StatusBar

	if sb then
		-- Force bar to fill the full entry width
		sb:ClearAllPoints()
		sb:SetAllPoints(entry)

		local stex = sb.GetStatusBarTexture and sb:GetStatusBarTexture()
		if stex and E.media.normTex then stex:SetTexture(E.media.normTex) end

		-- Hide bar background completely: bars show fill colour only, no BG colour.
		if sb.Background then
			sb.Background:SetAlpha(0)
			if not sb.Background.vtHideHooked then
				sb.Background.vtHideHooked = true
				sb.Background:HookScript("OnShow", function(self) self:SetAlpha(0) end)
			end
		end
		if sb.BackgroundEdge then sb.BackgroundEdge:Hide() end

		-- Hide Blizzard's countdown/duration text via both Hide() and SetAlpha(0).
		-- Hide() prevents the brief flash before our deferred SkinEntry runs;
		-- SetAlpha(0) acts as a persistent guard in case Blizzard re-shows the frame.
		-- HookScript OnShow suppresses any Blizzard attempt to re-show these frames.
		local function HideFrame(f)
			if not f then return end
			f:Hide()
			f:SetAlpha(0)
			if not f.vtHideHooked then
				f.vtHideHooked = true
				f:HookScript("OnShow", function(self) self:Hide() end)
			end
		end
		HideFrame(sb.Duration)
		HideFrame(sb.Countdown)
		HideFrame(sb.Label)
		HideFrame(sb.Time)

		local nameFS = sb.Name
		if nameFS and nameFS.SetFont then
			nameFS:SetFont(font, db.nameFontSize or 11, "OUTLINE")
			-- Hook SetText to strip the "N. " rank prefix Blizzard prepends to names.
			-- text is tainted (Masque chain), so we navigate to the entry's sourceName
			-- field which is a PLAIN string (confirmed in BugSack: sourceName="Valubrew").
			-- Structure: nameFS → StatusBar (GetParent) → entry Button (GetParent).
			if not nameFS.vtRankStripHooked then
				nameFS.vtRankStripHooked = true
				hooksecurefunc(nameFS, "SetText", function(self, text)
					if self.vtStripping then return end
					-- Walk up to entry frame and read its plain sourceName field
					local ok, src = pcall(function()
						local statusBar = self:GetParent()
						local entryFrame = statusBar and statusBar:GetParent()
						return entryFrame and entryFrame.sourceName
					end)
					if ok and src and not (issecretvalue and issecretvalue(src)) then -- luacheck: ignore 113
						self.vtStripping = true
						self:SetText(src)
						self.vtStripping = false
						return
					end
					-- Fallback: strip rank prefix if text is not tainted
					if issecretvalue and issecretvalue(text) then return end -- luacheck: ignore 113
					local rest = string.match(text, "^%d+%.%s+(.+)$")
					if rest then
						self.vtStripping = true
						self:SetText(rest)
						self.vtStripping = false
					end
				end)
			end
			-- Force-apply sourceName immediately (Init sets name before sourceName is
			-- populated; hook fires on those early tainted calls but finds nil.  By the
			-- time SkinEntry runs deferred, sourceName is set — apply it now.)
			local ok, src = pcall(function() return entry.sourceName end)
			if ok and src and not (issecretvalue and issecretvalue(src)) then -- luacheck: ignore 113
				nameFS:SetText(src)
			end
		end

		local valFS = sb.Value
		if valFS and valFS.SetFont then
			valFS:SetFont(font, db.valFontSize or 11, "OUTLINE")

			if db.formatNumbers and not hookedValueFS[valFS] then
				hookedValueFS[valFS] = true
				hooksecurefunc(valFS, "SetText", function(self, text)
					if self.vtFormatting or not IsEnabled() then return end
					local db2 = GetDB()
					if not db2 or not db2.formatNumbers then return end
					-- text is a secret string from Blizzard secure code; pcall all string ops
					local ok, formatted = pcall(FormatDMNumber, text)
					if ok and formatted ~= nil then
						self.vtFormatting = true
						self:SetText(formatted)
						self.vtFormatting = false
					end
				end)
			end
		end
	end

	-- Hide ranking/position number persistently (entries are recycled — must re-hide every call)
	local function HideRankFrame(f)
		if not f then return end
		pcall(f.Hide, f)
		pcall(f.SetAlpha, f, 0)
		if not f.vtHideRankHooked then
			f.vtHideRankHooked = true
			pcall(f.HookScript, f, "OnShow", function(self)
				self:Hide()
				self:SetAlpha(0)
			end)
		end
	end
	for _, field in ipairs({ "Position", "Rank", "RankText", "PositionText", "RankFrame" }) do
		HideRankFrame(entry[field])
	end

	-- Add 1px bottom border on each bar for separation
	if sb and not entry.vtBarSep then
		local sep = sb:CreateTexture(nil, "OVERLAY", nil, 7)
		sep:SetColorTexture(0, 0, 0, 0.8)
		sep:SetHeight(1)
		sep:SetPoint("BOTTOMLEFT", sb, "BOTTOMLEFT", 0, 0)
		sep:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", 0, 0)
		entry.vtBarSep = sep
	end

	if db.barHeight and db.barHeight > 0 then entry:SetHeight(db.barHeight) end

	ApplyEntryIcon(entry)

	-- Hide Blizzard's built-in entry.Icon frame; we render vtClassIcon on the
	-- StatusBar instead.  Without this both icons show simultaneously.
	if entry.Icon then
		pcall(entry.Icon.Hide, entry.Icon)
		if not entry.Icon.vtHideHooked then
			entry.Icon.vtHideHooked = true
			pcall(entry.Icon.HookScript, entry.Icon, "OnShow", function(self) self:Hide() end)
		end
	end

	-- On hover: update SourceWindow header with this player's name (class-coloured).
	-- Blizzard's SourceWindow already shows the ability breakdown on hover;
	-- we just refresh our custom header text with the hovered player's info.
	if not entry.vtHoverHooked then
		entry.vtHoverHooked = true
		entry:HookScript("OnEnter", function(self)
			if not IsEnabled() then return end
			local win1 = _G.DamageMeterSessionWindow1
			if not win1 then return end
			pcall(function()
				local name = self.sourceName
				if issecretvalue and issecretvalue(name) then name = nil end -- luacheck: ignore 113
				UpdateSourceWindowHeader(win1, name, self.classFilename)
			end)
		end)
	end
end

----------------------------------------------------------------
-- ScrollBox skinning + padding removal
----------------------------------------------------------------
local hookedScrollBoxes = {}

local function RemoveScrollBoxPadding(scrollBox)
	if not scrollBox then return end
	pcall(function()
		if scrollBox.SetFramePadding then scrollBox:SetFramePadding(0, 0) end
		if scrollBox.layout then
			if scrollBox.layout.SetPadding then scrollBox.layout:SetPadding(0, 0, 0, 0) end
			if scrollBox.layout.SetSpacing then scrollBox.layout:SetSpacing(0) end
		end
		if scrollBox.SetScrollAllowedIndicatorInset then scrollBox:SetScrollAllowedIndicatorInset(0, 0) end
		-- Try view-level padding (GetView() in newer WoW builds)
		local view = scrollBox.GetView and scrollBox:GetView()
		if view then
			if view.SetPadding then pcall(view.SetPadding, view, 0, 0, 0, 0) end
			if view.SetSpacing then pcall(view.SetSpacing, view, 0) end
			-- Also zero out the raw padding table (layout stores it as a Lua table)
			if type(view.padding) == "table" then
				view.padding.top = 2 -- 2px gap so first bar clears the divider line
				view.padding.bottom = 0
				view.padding.left = 0
				view.padding.right = 0
			end
			if view.spacing ~= nil then view.spacing = 0 end
		end
		-- Note: do NOT manipulate the ScrollTarget's anchors — Blizzard's frame pool
		-- recycling relies on the ScrollTarget having its own layout anchors intact.
	end)
end

local function SkinScrollBox(scrollBox)
	if not scrollBox then return end
	RemoveScrollBoxPadding(scrollBox)
	if scrollBox.ForEachFrame then scrollBox:ForEachFrame(SkinEntry) end
	-- Hook Update with C_Timer.After(0) to break Masque taint chain:
	-- our SkinEntry runs in a fresh execution context, not inside Blizzard's Update call.
	if not hookedScrollBoxes[scrollBox] then
		hookedScrollBoxes[scrollBox] = true
		hooksecurefunc(scrollBox, "Update", function(self)
			if IsEnabled() then
				C_Timer.After(0, function()
					if IsEnabled() and self.ForEachFrame then pcall(self.ForEachFrame, self, SkinEntry) end
				end)
			end
		end)
	end
end

----------------------------------------------------------------
-- Session window backdrop
----------------------------------------------------------------
local function ApplyWindowBackdrop(win)
	if not win then return end

	-- Hide any ElvUI backdrop wrapper
	if win.backdropFrame then win.backdropFrame:Hide() end
	if win.NineSlice then win.NineSlice:Hide() end

	if not win.vtBg then
		local bg = win:CreateTexture(nil, "BACKGROUND", nil, 0)
		bg:SetAllPoints()
		bg:SetTexture(E.media.blankTex or "Interface\\Buttons\\WHITE8X8")
		win.vtBg = bg
	end
	-- Color vtBg with standard ElvUI backdrop — avoid double-darkening from ApplySegmentStyle
	if win.vtBg and E.media.backdropfadecolor then win.vtBg:SetVertexColor(unpack(E.media.backdropfadecolor)) end

	-- 1px border lines around the window
	if not win.vtBorders then
		local function MakeLine()
			local t = win:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local top = MakeLine()
		top:SetHeight(1)
		top:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
		top:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, 0)
		local bot = MakeLine()
		bot:SetHeight(1)
		bot:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 0, 0)
		bot:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
		local lft = MakeLine()
		lft:SetWidth(1)
		lft:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
		lft:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 0, 0)
		local rgt = MakeLine()
		rgt:SetWidth(1)
		rgt:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, 0)
		rgt:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
		-- Header / body divider line
		local div = MakeLine()
		div:SetHeight(1)
		div:SetPoint("TOPLEFT", win, "TOPLEFT", 0, -HEADER_H)
		div:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, -HEADER_H)
		win.vtBorders = { top = top, bot = bot, lft = lft, rgt = rgt, div = div }
	end
end

----------------------------------------------------------------
-- Dropdown skinning
----------------------------------------------------------------
local function SkinDropdown(btn, symbol)
	if not btn then return end
	if not btn.vtSkinned then
		-- Hide all Blizzard textures and FontStrings via GetRegions()
		for _, region in ipairs({ btn:GetRegions() }) do
			pcall(function()
				if region:IsObjectType("Texture") then region:SetAlpha(0) end
			end)
		end
		for _, region in ipairs({ btn:GetRegions() }) do
			pcall(function()
				if region:IsObjectType("FontString") then region:SetAlpha(0) end
			end)
		end
		-- Also clear standard Button textures (not always in GetRegions)
		pcall(btn.SetNormalTexture, btn, "")
		pcall(btn.SetHighlightTexture, btn, "")
		pcall(btn.SetPushedTexture, btn, "")
		pcall(btn.SetDisabledTexture, btn, "")
		if btn.Text then pcall(btn.Text.SetAlpha, btn.Text, 0) end
		if btn.ButtonText then pcall(btn.ButtonText.SetAlpha, btn.ButtonText, 0) end
		if btn.Background then btn.Background:SetAlpha(0) end
		if btn.backdropFrame then btn.backdropFrame:SetAlpha(0) end
		if btn.Arrow then btn.Arrow:SetAlpha(0) end
		-- Clear any backdrop that may render as a bordered box
		pcall(btn.SetBackdrop, btn, nil)
		if btn.Icon then
			btn.Icon:SetAlpha(0)
			-- Blizzard re-shows the Icon texture when the selected data type changes;
			-- use a persistent hook to keep it hidden.
			if not btn.vtIconHideHooked then
				btn.vtIconHideHooked = true
				pcall(btn.Icon.HookScript, btn.Icon, "OnShow", function(self) self:SetAlpha(0) end)
			end
		end
		btn.vtSkinned = true
	end
	if symbol then
		local db = GetDB()
		local btnSz = math.max(16, (db and db.buttonSize) or 20)
		local fontSz = math.max(10, btnSz - 2) -- slightly smaller than button to avoid clipping
		-- Arial Narrow covers Math Operators (≡ U+2261) and basic Geometric Shapes (■ ● ▲).
		-- Black Diamond (◆ U+25C6) is NOT in WoW's ARIALN subset — shows as a white tofu box.
		-- No OUTLINE flag: OUTLINE on a filled square glyph (■) renders as a visible white
		-- border making it look like a hollow empty square. Plain rendering looks correct.
		local font = "Fonts\\ARIALN.TTF"
		if not btn.vtSymbolFS then
			local fs = btn:CreateFontString(nil, "OVERLAY", nil, 7)
			fs:SetFont(font, fontSz, "")
			fs:SetText(symbol)
			fs:SetPoint("CENTER", btn, "CENTER", 0, 0)
			fs:SetAlpha(1)
			btn.vtSymbolFS = fs
		else
			btn.vtSymbolFS:SetFont(font, fontSz, "")
			btn.vtSymbolFS:SetText(symbol)
			btn.vtSymbolFS:SetAlpha(1)
		end
	end
end

----------------------------------------------------------------
-- Dropdown menu skinning (radio/check buttons in opened menus)
----------------------------------------------------------------
local hookedMenuFrames = {}

local function SkinContextMenuItem(item)
	if not item or item.vtMenuItemSkinned then return end
	item.vtMenuItemSkinned = true
	pcall(function()
		-- Hide Blizzard check/radio textures and replace with FontString symbols
		local function HideCheckTex(f)
			if not f then return end
			if f.IsObjectType and f:IsObjectType("Texture") then
				f:SetAlpha(0)
			else
				local t = f.GetNormalTexture and f:GetNormalTexture()
				if t then t:SetAlpha(0) end
				local t2 = f.GetCheckedTexture and f:GetCheckedTexture()
				if t2 then t2:SetAlpha(0) end
			end
		end
		HideCheckTex(item.CheckMark)
		HideCheckTex(item.Checkmark)
		HideCheckTex(item.RadioButton)
		HideCheckTex(item.LeftCheck)
		HideCheckTex(item.check)
		-- Add FontString symbol overlay for check marks; sync visibility with Blizzard's mark
		if not item.vtCheckFS then
			local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
			local fs = item:CreateFontString(nil, "OVERLAY")
			fs:SetFont(font, 10, "OUTLINE")
			fs:SetTextColor(0.4, 0.8, 1, 1)
			fs:SetText("■")
			fs:SetPoint("LEFT", item, "LEFT", 4, 0)
			item.vtCheckFS = fs
			fs:Hide()
			-- Mirror Blizzard check/radio visibility
			local function SyncCheck()
				local visible = false
				for _, field in ipairs({ "CheckMark", "Checkmark", "RadioButton", "LeftCheck", "check" }) do
					local f = item[field]
					if f and f.IsShown and f:IsShown() then
						visible = true
						break
					end
				end
				if visible then
					fs:Show()
				else
					fs:Hide()
				end
			end
			local function HookVis(f)
				if not f then return end
				pcall(f.HookScript, f, "OnShow", SyncCheck)
				pcall(f.HookScript, f, "OnHide", SyncCheck)
			end
			HookVis(item.CheckMark)
			HookVis(item.Checkmark)
			HookVis(item.RadioButton)
			HookVis(item.LeftCheck)
			HookVis(item.check)
		end
		-- Hide default highlight and add custom one
		if item.SelectionHighlight then item.SelectionHighlight:SetAlpha(0) end
		if item.HighlightTexture then item.HighlightTexture:SetAlpha(0) end
		if not item.vtHover then
			local hl = item:CreateTexture(nil, "HIGHLIGHT")
			hl:SetAllPoints()
			hl:SetTexture(E.media.blankTex or "Interface\\Buttons\\WHITE8X8")
			hl:SetVertexColor(1, 1, 1, 0.1)
			item.vtHover = hl
		end
	end)
end

local function SkinContextMenu(menuFrame)
	if not menuFrame or not menuFrame.IsObjectType then return end
	if not pcall(function() return menuFrame:IsObjectType("Frame") end) then return end
	if hookedMenuFrames[menuFrame] then
		-- Re-skin children in case new items appeared
		pcall(function()
			for _, child in ipairs({ menuFrame:GetChildren() }) do
				SkinContextMenuItem(child)
			end
		end)
		return
	end
	hookedMenuFrames[menuFrame] = true
	pcall(function()
		-- Dark background
		if not menuFrame.vtBg then
			local bg = menuFrame:CreateTexture(nil, "BACKGROUND")
			bg:SetAllPoints()
			bg:SetTexture(E.media.blankTex or "Interface\\Buttons\\WHITE8X8")
			if E.media.backdropfadecolor then bg:SetVertexColor(unpack(E.media.backdropfadecolor)) end
			menuFrame.vtBg = bg
		end
		-- Hide Blizzard border/backdrop
		if menuFrame.NineSlice then menuFrame.NineSlice:Hide() end
		if menuFrame.Border then menuFrame.Border:Hide() end
		for _, region in ipairs({ menuFrame:GetRegions() }) do
			if region:IsObjectType("Texture") then
				local hasAtlas = region.GetAtlas and region:GetAtlas()
				if hasAtlas then region:SetAlpha(0) end
			end
		end
		-- Skin existing items
		for _, child in ipairs({ menuFrame:GetChildren() }) do
			SkinContextMenuItem(child)
		end
	end)
	-- Re-skin on each Show (menu is reused/repopulated)
	pcall(hooksecurefunc, menuFrame, "Show", function(self)
		if not IsEnabled() then return end
		pcall(function()
			for _, child in ipairs({ self:GetChildren() }) do
				SkinContextMenuItem(child)
			end
		end)
	end)
end

local function TrySkinOpenedMenu(btn)
	pcall(function()
		local menu = nil
		-- Old-style paths
		if btn.GetOpenedMenu then menu = btn:GetOpenedMenu() end
		if not menu and btn.openedMenu then menu = btn.openedMenu end
		if not menu and btn.menu then menu = btn.menu end
		if not menu and btn.button then
			if btn.button.menu then menu = btn.button.menu end
		end
		-- New WoW Menu framework (WoW 10.x+/12.x): Menu.GetManager():GetOpenMenu()
		if not menu then
			local mgr = _G.Menu and _G.Menu.GetManager and _G.Menu.GetManager()
			if mgr and mgr.GetOpenMenu then
				local ok, m = pcall(mgr.GetOpenMenu, mgr)
				if ok and m then menu = m end
			end
		end
		-- Legacy UIDropDownMenu fallback
		if not menu then
			local dl = _G.DropDownList1
			if dl and dl.IsShown and dl:IsShown() then menu = dl end
		end
		if menu then SkinContextMenu(menu) end
	end)
end

local function HookDropdownMenuOpens(btn)
	if not btn or btn.vtMenuOpenHooked then return end
	btn.vtMenuOpenHooked = true
	pcall(function()
		btn:HookScript("OnMouseDown", function(self)
			C_Timer.After(0.05, function()
				if IsEnabled() then TrySkinOpenedMenu(self) end
			end)
		end)
	end)
end

----------------------------------------------------------------
-- Header layout — dropdowns right, title+timer left
----------------------------------------------------------------
local function LayoutHeaderButtons(win)
	local db = GetDB()
	local btnSz = math.max(16, (db and (db.buttonSize or db.headerFontSize)) or 20)
	local buttons = { win.SettingsDropdown, win.SessionDropdown, win.DamageMeterTypeDropdown }

	-- Size each button to btnSz × btnSz so symbols fit and buttons stack tightly
	for _, btn in ipairs(buttons) do
		if btn then pcall(btn.SetSize, btn, btnSz, btnSz) end
	end

	-- Position: stack from TOPRIGHT, no gap between buttons
	local yOff = -(HEADER_H / 2)
	local x = -2
	for _, btn in ipairs(buttons) do
		if btn then
			btn:ClearAllPoints()
			btn:SetPoint("RIGHT", win, "TOPRIGHT", x, yOff)
			x = x - btnSz
		end
	end
end

----------------------------------------------------------------
-- Session window skinning
----------------------------------------------------------------
local skinnedWindows = {}
local sourceWindowSetup = {}

----------------------------------------------------------------
-- SourceWindow tooltip panel
----------------------------------------------------------------

-- Position the SourceWindow beside the session window based on db.tooltipPosition.
local function PositionSourceWindow(win)
	if not win then return end
	local sw = win.SourceWindow
	if not sw then return end
	local db = GetDB()
	if not db or not db.showTooltip then return end
	local pos = db.tooltipPosition or "TOPRIGHT"
	if sw.vtPositioning then return end
	sw.vtPositioning = true
	pcall(function()
		sw:ClearAllPoints()
		if pos == "TOPRIGHT" then
			sw:SetPoint("TOPLEFT", win, "TOPRIGHT", 2, 0)
		elseif pos == "TOPLEFT" then
			sw:SetPoint("TOPRIGHT", win, "TOPLEFT", -2, 0)
		elseif pos == "BOTTOMRIGHT" then
			sw:SetPoint("BOTTOMLEFT", win, "BOTTOMRIGHT", 2, 0)
		elseif pos == "BOTTOMLEFT" then
			sw:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", -2, 0)
		end
	end)
	sw.vtPositioning = false
end

-- Light entry skinning for SourceWindow spell entries.
-- No class icon or rank stripping — spell entries don't have those fields.
local function SkinSourceEntry(entry)
	if not entry then return end
	local db = GetDB()
	if not db or not db.skinBars then return end
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local sb = entry.StatusBar
	if sb then
		sb:ClearAllPoints()
		sb:SetAllPoints(entry)
		local stex = sb.GetStatusBarTexture and sb:GetStatusBarTexture()
		if stex and E.media.normTex then stex:SetTexture(E.media.normTex) end
		if sb.Background then
			sb.Background:SetAlpha(0)
			if not sb.Background.vtSwHideHooked then
				sb.Background.vtSwHideHooked = true
				sb.Background:HookScript("OnShow", function(self) self:SetAlpha(0) end)
			end
		end
		if sb.BackgroundEdge then sb.BackgroundEdge:Hide() end
		if sb.Name and sb.Name.SetFont then sb.Name:SetFont(font, db.nameFontSize or 11, "OUTLINE") end
		if sb.Value and sb.Value.SetFont then sb.Value:SetFont(font, db.valFontSize or 11, "OUTLINE") end
	end
	if db.barHeight and db.barHeight > 0 then entry:SetHeight(db.barHeight) end
	if sb and not entry.vtSwBarSep then
		local sep = sb:CreateTexture(nil, "OVERLAY", nil, 7)
		sep:SetColorTexture(0, 0, 0, 0.8)
		sep:SetHeight(1)
		sep:SetPoint("BOTTOMLEFT", sb, "BOTTOMLEFT", 0, 0)
		sep:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", 0, 0)
		entry.vtSwBarSep = sep
	end
end

-- One-time setup for the SourceWindow: backdrop, custom header, scrollbox offset, hooks.
local function SetupSourceWindow(win)
	if not win then return end
	local sw = win.SourceWindow
	if not sw or sourceWindowSetup[sw] then return end
	sourceWindowSetup[sw] = true

	if sw.Background then sw.Background:Hide() end
	ApplyWindowBackdrop(sw)

	-- Custom header: player name (class-coloured) above the spell list.
	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	if not sw.vtHeaderBg then
		local bg = sw:CreateTexture(nil, "ARTWORK", nil, 2)
		bg:SetHeight(HEADER_H)
		bg:SetPoint("TOPLEFT", sw, "TOPLEFT", 0, 0)
		bg:SetPoint("TOPRIGHT", sw, "TOPRIGHT", 0, 0)
		bg:SetTexture(E.media.blankTex or "Interface\\Buttons\\WHITE8X8")
		bg:SetVertexColor(0.05, 0.05, 0.05, 0.85)
		sw.vtHeaderBg = bg

		local div = sw:CreateTexture(nil, "OVERLAY", nil, 7)
		div:SetHeight(1)
		div:SetPoint("TOPLEFT", sw, "TOPLEFT", 0, -HEADER_H)
		div:SetPoint("TOPRIGHT", sw, "TOPRIGHT", 0, -HEADER_H)
		div:SetColorTexture(0, 0, 0, 1)
		sw.vtHeaderDiv = div

		local nameFS = sw:CreateFontString(nil, "OVERLAY")
		nameFS:SetFont(font, 11, "OUTLINE")
		nameFS:SetPoint("LEFT", sw, "TOPLEFT", 4, -(HEADER_H / 2))
		nameFS:SetText("")
		nameFS:SetTextColor(1, 1, 1, 1)
		sw.vtNameFS = nameFS
	end

	-- Push scrollbox below the header so entries don't hide under it.
	local sb = sw.GetScrollBox and sw:GetScrollBox()
	if sb then
		pcall(function()
			sb:ClearAllPoints()
			sb:SetPoint("TOPLEFT", sw, "TOPLEFT", 1, -(HEADER_H + 1))
			sb:SetPoint("BOTTOMRIGHT", sw, "BOTTOMRIGHT", -1, 0)
		end)
		if sb.ForEachFrame then sb:ForEachFrame(SkinSourceEntry) end
		if not hookedScrollBoxes[sb] then
			hookedScrollBoxes[sb] = true
			hooksecurefunc(sb, "Update", function(self)
				if IsEnabled() then
					C_Timer.After(0, function()
						if IsEnabled() and self.ForEachFrame then pcall(self.ForEachFrame, self, SkinSourceEntry) end
					end)
				end
			end)
		end
	end

	-- Override Blizzard's AnchorToSessionWindow with our position setting.
	if sw.AnchorToSessionWindow and not sw.vtAnchorHooked then
		sw.vtAnchorHooked = true
		hooksecurefunc(sw, "AnchorToSessionWindow", function()
			if IsEnabled() then PositionSourceWindow(win) end
		end)
	end
	-- Also reposition whenever the SourceWindow is shown (e.g. on first hover).
	if not sw.vtShowHooked then
		sw.vtShowHooked = true
		sw:HookScript("OnShow", function()
			if IsEnabled() then PositionSourceWindow(win) end
		end)
	end
end

local function SkinSessionWindow(win)
	if not win then return end
	local db = GetDB()
	if not db then return end

	local ok, err = pcall(function()
		if not skinnedWindows[win] then
			if win.Background then win.Background:Hide() end
			ApplyWindowBackdrop(win)
			SetupSourceWindow(win)
			skinnedWindows[win] = true
		end

		-- Hide Blizzard's header texture so our vtBg shows uniformly
		if db.skinHeader and win.Header then win.Header:SetAlpha(0) end

		if db.skinHeader then
			-- ≡ (U+2261) ● (U+25CF) ■ (U+25A0) — confirmed in WoW's ARIALN.TTF.
			-- ◆ (U+25C6) is NOT present; replaced with ■ to avoid tofu-box rendering.
			SkinDropdown(win.DamageMeterTypeDropdown, "≡")
			SkinDropdown(win.SessionDropdown, "●")
			SkinDropdown(win.SettingsDropdown, "■")
			HookDropdownMenuOpens(win.DamageMeterTypeDropdown)
			HookDropdownMenuOpens(win.SessionDropdown)
			HookDropdownMenuOpens(win.SettingsDropdown)
			LayoutHeaderButtons(win)
			AddHeaderWidgets(win)
			-- Re-register timer FS after every skin pass (ResetAndRefresh wipes headerTimers
			-- but AddHeaderWidgets is guarded by vtHeaderWidgets so it won't re-add)
			if win.vtTimerFS then headerTimers[win] = win.vtTimerFS end
			UpdateHeaderWidgets(win)
		end

		-- Remove Blizzard's 4px gap between bars (we use 1px bottom border instead)
		pcall(function() win.barSpacing = 0 end)

		-- Hide Blizzard's native session timer; we show our own vtTimerFS instead.
		-- SessionTimer is a FontString so we can't HookScript; re-hide on every Refresh.
		if win.SessionTimer then pcall(win.SessionTimer.SetAlpha, win.SessionTimer, 0) end

		-- Hide Blizzard's "No Data" label (shown when meter is inactive)
		if win.NotActive then pcall(win.NotActive.SetAlpha, win.NotActive, 0) end

		local mainSB = win.GetScrollBox and win:GetScrollBox()
		if mainSB then SkinScrollBox(mainSB) end

		-- Skin LocalPlayerEntry — Blizzard keeps this Button outside the scrollbox
		if win.LocalPlayerEntry then pcall(SkinEntry, win.LocalPlayerEntry) end

		if win.ForEachEntryFrame then win:ForEachEntryFrame(SkinEntry) end

		ApplyWindowHeight(win)

		if not win.vtSizeHooked then
			win:HookScript("OnSizeChanged", function() SyncMoverToWindow() end)
			win.vtSizeHooked = true
		end

		-- Re-skin entries after Refresh via the scrollBox (deferred to break taint chain)
		if not win.vtRefreshHooked then
			win.vtRefreshHooked = true
			hooksecurefunc(win, "Refresh", function(self)
				if IsEnabled() then
					-- Re-apply barSpacing before Blizzard layout picks it up on the next pass
					pcall(function() self.barSpacing = 0 end)
					-- Re-hide native timer (Blizzard shows it via ShowSessionTimer each refresh)
					if self.SessionTimer then pcall(self.SessionTimer.SetAlpha, self.SessionTimer, 0) end
					if self.NotActive then pcall(self.NotActive.SetAlpha, self.NotActive, 0) end
					C_Timer.After(0, function()
						if not IsEnabled() then return end
						local sb = self.GetScrollBox and self:GetScrollBox()
						if sb and sb.ForEachFrame then pcall(sb.ForEachFrame, sb, SkinEntry) end
						-- Keep LocalPlayerEntry skinned across refreshes
						if self.LocalPlayerEntry then pcall(SkinEntry, self.LocalPlayerEntry) end
					end)
				end
			end)
		end
	end)
	if not ok then E:Print("|cffff0000VT DamageMeter:|r " .. tostring(err)) end
end

----------------------------------------------------------------
-- Hook DamageMeter global
----------------------------------------------------------------
local dmHooked = false

local function HookDamageMeter()
	local dm = GetDM()
	if not dm then return end
	if not dmHooked then
		dmHooked = true
		hooksecurefunc(dm, "SetupSessionWindow", function() dm:ForEachSessionWindow(SkinSessionWindow) end)
	end
	dm:ForEachSessionWindow(SkinSessionWindow)
end

----------------------------------------------------------------
-- Window width
----------------------------------------------------------------
local function ApplyWindowWidth()
	local db = GetDB()
	if not db then return end
	local dm = GetDM()
	if not dm then return end
	local w = db.windowWidth or 0
	if w > 0 then dm:ForEachSessionWindow(function(win) win:SetWidth(w) end) end
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local function RefreshAll()
	if not IsEnabled() then return end
	SetElvUISkin(false)
	HookDamageMeter()
	ApplyWindowWidth()
	local dm = GetDM()
	if dm then dm:ForEachSessionWindow(ApplyWindowHeight) end
	ApplyDMMoverPosition()
	SyncMoverToWindow()
end

local function ResetAndRefresh()
	skinnedWindows = {}
	hookedValueFS = {}
	hookedScrollBoxes = {}
	hookedMenuFrames = {}
	sourceWindowSetup = {}
	wipe(headerTimers)
	RefreshAll()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		dmAnchor = CreateFrame("Frame", "VT_DamageMeterAnchor", E.UIParent)
		dmAnchor:SetSize(320, 220)
		dmAnchor:SetPoint("CENTER", E.UIParent, "CENTER", 200, 0)
		E:CreateMover(dmAnchor, "VTDamageMeterMover", "ValuTools: Damage Meter", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

		if IsEnabled() then
			SetElvUISkin(false)
			SetBlizzardDMEnabled(true)
		end

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterEvent("PLAYER_REGEN_DISABLED")
		ef:RegisterEvent("PLAYER_REGEN_ENABLED")
		ef:SetScript("OnEvent", function(_, event, addonName)
			if event == "ADDON_LOADED" and addonName == DMG_ADDON then
				if IsEnabled() then
					SetElvUISkin(false)
					C_Timer.After(0, RefreshAll)
				end
			elseif event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(1, function()
					if IsEnabled() then
						SetBlizzardDMEnabled(true)
						ShowDamageMeter()
						RefreshAll()
					end
				end)
			elseif event == "PLAYER_REGEN_DISABLED" then
				combatStart = GetTime()
				if combatTimerTicker then combatTimerTicker:Cancel() end
				combatTimerTicker = C_Timer.NewTicker(1, UpdateAllTimers)
				if IsEnabled() then
					C_Timer.After(0.2, function()
						local dm = GetDM()
						if dm and not dm:IsShown() then pcall(dm.Show, dm) end
						local win1 = _G.DamageMeterSessionWindow1
						if win1 and not win1:IsShown() then pcall(win1.Show, win1) end
					end)
				end
			elseif event == "PLAYER_REGEN_ENABLED" then
				combatStart = 0
				if combatTimerTicker then
					combatTimerTicker:Cancel()
					combatTimerTicker = nil
				end
				UpdateAllTimers()
			end
		end)
	end,

	options = function(args)
		local function dis() return not IsEnabled() end

		args.damageMeter = {
			order = 13,
			type = "group",
			name = "Damage Meter",
			args = {
				header = { order = 0, type = "header", name = "Damage Meter" },
				desc = {
					order = 1,
					type = "description",
					name = "Skin Blizzard's built-in damage meter with the ValuTools style.\n"
						.. "Enabling this will disable ElvUI's own damage meter skin.\n"
						.. "Position the window with /moveui → ValuTools: Damage Meter.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return IsEnabled() end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						SetElvUISkin(not v)
						SetBlizzardDMEnabled(v)
						if v then
							ShowDamageMeter()
							C_Timer.After(0, ResetAndRefresh)
						end
					end,
				},
				skinHdr = { order = 9, type = "header", name = "Skinning" },
				skinHeader = {
					order = 10,
					type = "toggle",
					name = "Skin Header & Dropdowns",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.skinHeader
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.skinHeader = v end
						ResetAndRefresh()
					end,
				},
				skinBars = {
					order = 11,
					type = "toggle",
					name = "Skin Bars",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.skinBars
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.skinBars = v end
						ResetAndRefresh()
					end,
				},
				showClassIcon = {
					order = 12,
					type = "toggle",
					name = "Show Class / Spec Icon",
					desc = "Add a class or spec icon to the left of each bar entry.",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.showClassIcon
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.showClassIcon = v end
						ResetAndRefresh()
					end,
				},
				formatNumbers = {
					order = 13,
					type = "toggle",
					name = "Format Numbers",
					desc = "Show values as 14k / 1.4M instead of 14,000 / 1,400,000.",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.formatNumbers
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.formatNumbers = v end
						ResetAndRefresh()
					end,
				},
				showCombatTimer = {
					order = 14,
					type = "toggle",
					name = "Show Combat Timer",
					desc = "Show elapsed combat time in the header (left side).",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.showCombatTimer
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.showCombatTimer = v end
						ResetAndRefresh()
					end,
				},
				szHdr = { order = 19, type = "header", name = "Size" },
				windowWidth = {
					order = 20,
					type = "range",
					name = "Window Width",
					desc = "Override the damage meter window width. 0 = Blizzard default.",
					min = 0,
					max = 600,
					step = 0.1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.windowWidth or 0
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.windowWidth = v end
						ApplyWindowWidth()
						SyncMoverToWindow()
					end,
				},
				numBarsDisplayed = {
					order = 21,
					type = "range",
					name = "Bars Displayed",
					desc = "Number of player bars to display. Sets window height automatically. 0 = Blizzard default.",
					min = 0,
					max = 40,
					step = 1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.numBarsDisplayed or 0
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.numBarsDisplayed = v end
						local dm = GetDM()
						if dm then dm:ForEachSessionWindow(ApplyWindowHeight) end
						SyncMoverToWindow()
					end,
				},
				barHeight = {
					order = 22,
					type = "range",
					name = "Bar Height",
					desc = "Override each player bar height.",
					min = 10,
					max = 50,
					step = 1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.barHeight or 16
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.barHeight = v end
						ResetAndRefresh()
					end,
				},
				buttonSize = {
					order = 23,
					type = "range",
					name = "Button Symbol Size",
					desc = "Font size of the ⊕ ⊙ ≡ symbols on the header dropdown buttons.",
					min = 8,
					max = 30,
					step = 1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.buttonSize or 20
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.buttonSize = v end
						local dm = GetDM()
						if dm then
							dm:ForEachSessionWindow(function(win)
								SkinDropdown(win.DamageMeterTypeDropdown, "≡")
								SkinDropdown(win.SessionDropdown, "●")
								SkinDropdown(win.SettingsDropdown, "■")
								LayoutHeaderButtons(win)
							end)
						end
					end,
				},
				fontHdr = { order = 29, type = "header", name = "Fonts" },
				headerFontSize = {
					order = 30,
					type = "range",
					name = "Header Font Size",
					desc = "Font size for the title and timer text in the header.",
					min = 6,
					max = 20,
					step = 0.5,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.headerFontSize or 11
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.headerFontSize = v end
						local dm = GetDM()
						if dm then dm:ForEachSessionWindow(UpdateHeaderWidgets) end
						if dm then dm:ForEachSessionWindow(LayoutHeaderButtons) end
					end,
				},
				headerTitleColor = {
					order = 33,
					type = "color",
					name = "Header Title Color",
					desc = "Color of the Damage Meter title text in the header.",
					hasAlpha = false,
					disabled = dis,
					get = function()
						local d = GetDB()
						local c = d and d.headerTitleColor or { r = 1, g = 1, b = 1 }
						return c.r, c.g, c.b
					end,
					set = function(_, r, g, b)
						local d = GetDB()
						if not d then return end
						d.headerTitleColor = d.headerTitleColor or {}
						d.headerTitleColor.r, d.headerTitleColor.g, d.headerTitleColor.b = r, g, b
						local dm = GetDM()
						if dm then dm:ForEachSessionWindow(UpdateHeaderWidgets) end
					end,
				},
				headerTimerColor = {
					order = 34,
					type = "color",
					name = "Header Timer Color",
					desc = "Color of the combat timer text in the header.",
					hasAlpha = false,
					disabled = dis,
					get = function()
						local d = GetDB()
						local c = d and d.headerTimerColor or { r = 0.8, g = 0.8, b = 0.8 }
						return c.r, c.g, c.b
					end,
					set = function(_, r, g, b)
						local d = GetDB()
						if not d then return end
						d.headerTimerColor = d.headerTimerColor or {}
						d.headerTimerColor.r, d.headerTimerColor.g, d.headerTimerColor.b = r, g, b
						local dm = GetDM()
						if dm then dm:ForEachSessionWindow(UpdateHeaderWidgets) end
					end,
				},
				nameOffsetX = {
					order = 35,
					type = "range",
					name = "Icon-to-Name Gap",
					desc = "Horizontal gap in pixels between the class icon and the player name.",
					min = 0,
					max = 20,
					step = 1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.nameOffsetX or 3
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.nameOffsetX = v end
						ResetAndRefresh()
					end,
				},
				nameFontSize = {
					order = 31,
					type = "range",
					name = "Name Font Size",
					min = 6,
					max = 20,
					step = 0.5,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.nameFontSize or 11
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.nameFontSize = v end
						ResetAndRefresh()
					end,
				},
				valFontSize = {
					order = 32,
					type = "range",
					name = "Value Font Size",
					min = 6,
					max = 20,
					step = 0.5,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.valFontSize or 11
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.valFontSize = v end
						ResetAndRefresh()
					end,
				},
				tooltipHdr = { order = 39, type = "header", name = "Tooltip Panel" },
				showTooltip = {
					order = 40,
					type = "toggle",
					name = "Custom Tooltip Panel",
					desc = "Position Blizzard's ability breakdown panel beside the damage meter frame on hover.\nWhen disabled, Blizzard positions it freely.",
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.showTooltip
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.showTooltip = v end
						ResetAndRefresh()
					end,
				},
				tooltipPosition = {
					order = 41,
					type = "select",
					name = "Tooltip Position",
					desc = "Which side of the damage meter frame to attach the tooltip panel.",
					disabled = function()
						local d = GetDB()
						return (not IsEnabled()) or not (d and d.showTooltip)
					end,
					values = {
						TOPRIGHT = "Right (top-aligned)",
						TOPLEFT = "Left (top-aligned)",
						BOTTOMRIGHT = "Right (bottom-aligned)",
						BOTTOMLEFT = "Left (bottom-aligned)",
					},
					get = function()
						local d = GetDB()
						return d and d.tooltipPosition or "TOPRIGHT"
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.tooltipPosition = v end
						local dm = GetDM()
						if dm then dm:ForEachSessionWindow(PositionSourceWindow) end
					end,
				},
			},
		}
	end,
})
