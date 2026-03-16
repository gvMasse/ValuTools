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
	s = tostring(s):gsub(",", ""):gsub("%s+", "")
	local num, suffix = s:match("^([%d%.]+)([KMBkmb]?)$")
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
	local mainPart, parenPart = s:match("^(.-)%s*%(([^)]+)%)%s*$")
	if mainPart and parenPart then
		local mainVal = ParseDMValue(mainPart)
		local parenVal = ParseDMValue(parenPart)
		if mainVal and parenVal then return FormatSingleNum(mainVal) .. " [" .. FormatSingleNum(parenVal) .. "]" end
	end
	-- Single value fallback
	local n = ParseDMValue(s)
	if n then return FormatSingleNum(n) end
	return s
end

----------------------------------------------------------------
-- Class/spec icon cache  [playerName] = textureID
----------------------------------------------------------------
local classIconCache = {} -- [playerName] = icon (texture path or atlas)
local classIconIsAtlas = {} -- [playerName] = true when value is atlas name

local function RebuildIconCache()
	wipe(classIconCache)
	wipe(classIconIsAtlas)

	-- Local player: prefer spec icon
	local specIdx = GetSpecialization and GetSpecialization()
	local pName = UnitName("player")
	if specIdx and specIdx > 0 then
		local _, _, _, specIcon = GetSpecializationInfo(specIdx)
		if specIcon and pName then classIconCache[pName] = specIcon end
	elseif pName then
		local _, classFile = UnitClass("player")
		if classFile then
			classIconCache[pName] = "classicon-" .. classFile:lower()
			classIconIsAtlas[pName] = true
		end
	end

	-- Group members: class icon atlas
	local n = GetNumGroupMembers()
	local prefix = IsInRaid() and "raid" or "party"
	for i = 1, n do
		local unit = prefix .. i
		local name = UnitName(unit)
		if name then
			local _, classFile = UnitClass(unit)
			if classFile then
				classIconCache[name] = "classicon-" .. classFile:lower()
				classIconIsAtlas[name] = true
			end
		end
	end
end

----------------------------------------------------------------
-- Combat timer state
----------------------------------------------------------------
local combatStart = 0
local combatTimerTicker = nil
local headerTimers = {} -- [win] = FontString for timer

local function FormatCombatTime()
	if combatStart == 0 then return "" end
	local elapsed = math.floor(GetTime() - combatStart)
	return string.format("%d:%02d", math.floor(elapsed / 60), elapsed % 60)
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
	win.vtTitleFS = titleFS

	-- Combat timer: anchored right of the title
	local timerFS = win:CreateFontString(nil, "OVERLAY")
	timerFS:SetFont(font, sz, "OUTLINE")
	timerFS:SetTextColor(0.8, 0.8, 0.8, 1)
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
	if win.vtTitleFS then win.vtTitleFS:SetFont(font, sz, "OUTLINE") end
	if win.vtTimerFS then win.vtTimerFS:SetFont(font, sz, "OUTLINE") end
end

----------------------------------------------------------------
-- Entry bar skinning
----------------------------------------------------------------
local hookedValueFS = {}

local function AddEntryClassIcon(entry)
	local db = GetDB()
	if not db or not db.showClassIcon then return end
	local sb = entry.StatusBar
	if not sb then return end
	if sb.vtClassIcon then
		-- Just resize if bar height changed
		local sz = db.barHeight and db.barHeight > 0 and db.barHeight or 16
		sb.vtClassIcon:SetSize(sz, sz)
		return
	end

	local sz = db.barHeight and db.barHeight > 0 and db.barHeight or 16
	local icon = sb:CreateTexture(nil, "ARTWORK")
	icon:SetSize(sz, sz)
	icon:SetPoint("LEFT", sb, "LEFT", 1, 0)
	icon:SetTexCoord(unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
	sb.vtClassIcon = icon

	-- Offset name text to the right of the icon
	if sb.Name then
		sb.Name:ClearAllPoints()
		sb.Name:SetPoint("LEFT", icon, "RIGHT", 3, 0)
		sb.Name:SetJustifyH("LEFT")
	end
	-- Value text on the right
	if sb.Value then
		sb.Value:ClearAllPoints()
		sb.Value:SetPoint("RIGHT", sb, "RIGHT", -3, 0)
		sb.Value:SetJustifyH("RIGHT")
	end
end

local function RefreshEntryIcon(entry)
	local sb = entry.StatusBar
	if not sb or not sb.vtClassIcon then return end

	local nameFS = sb.Name
	if not nameFS then return end
	local ok, name = pcall(nameFS.GetText, nameFS)
	if not ok or name == nil then return end

	-- Strip server name ("Name-Server" → "Name") and look up cache
	local shortName = type(name) == "string" and name:match("^([^%-]+)") or name
	local icon = sb.vtClassIcon
	local tex = classIconCache[shortName] or classIconCache[name]
	local isAtlas = classIconIsAtlas[shortName] or classIconIsAtlas[name]
	if not tex then return end

	if isAtlas then
		pcall(icon.SetAtlas, icon, tex)
	else
		pcall(icon.SetTexture, icon, tex)
		pcall(icon.SetTexCoord, icon, unpack(E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }))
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

		if sb.Background then
			local r, g, b, a = unpack(E.media.backdropfadecolor)
			sb.Background:SetTexture(E.media.blankTex)
			sb.Background:SetVertexColor(r, g, b, a)
		end
		if sb.BackgroundEdge then sb.BackgroundEdge:Hide() end

		-- Hide any countdown / duration timer text on the bar
		if sb.Duration then sb.Duration:SetAlpha(0) end
		if sb.Countdown then sb.Countdown:SetAlpha(0) end

		local nameFS = sb.Name
		if nameFS and nameFS.SetFont then nameFS:SetFont(font, db.nameFontSize or 11, "OUTLINE") end

		local valFS = sb.Value
		if valFS and valFS.SetFont then
			valFS:SetFont(font, db.valFontSize or 11, "OUTLINE")

			if db.formatNumbers and not hookedValueFS[valFS] then
				hookedValueFS[valFS] = true
				hooksecurefunc(valFS, "SetText", function(self, text)
					if self.vtFormatting or not IsEnabled() then return end
					local db2 = GetDB()
					if not db2 or not db2.formatNumbers then return end
					local formatted = text and FormatDMNumber(text)
					if formatted and formatted ~= text then
						self.vtFormatting = true
						self:SetText(formatted)
						self.vtFormatting = false
					end
				end)
			end
		end
	end

	-- Hide ranking/position number (usually a small FontString on the entry itself)
	if not entry.vtRankHidden then
		for _, region in ipairs({ entry:GetRegions() }) do
			if region:IsObjectType("FontString") then
				local ok, txt = pcall(region.GetText, region)
				if ok and txt ~= nil then
					local n = tonumber(txt)
					if n and n >= 1 and n <= 40 then
						region:SetAlpha(0)
						entry.vtRankHidden = true
					end
				end
			end
		end
		-- Also check named fields
		if entry.Position then entry.Position:SetAlpha(0) end
		if entry.Rank then entry.Rank:SetAlpha(0) end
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

	AddEntryClassIcon(entry)
	RefreshEntryIcon(entry)
end

----------------------------------------------------------------
-- ScrollBox skinning + padding removal
----------------------------------------------------------------
local hookedScrollBoxes = {}

local function RemoveScrollBoxPadding(scrollBox)
	if not scrollBox then return end
	-- Try various known APIs for zeroing out layout padding
	pcall(function()
		if scrollBox.SetFramePadding then scrollBox:SetFramePadding(0, 0) end
		if scrollBox.layout then
			if scrollBox.layout.SetPadding then scrollBox.layout:SetPadding(0, 0, 0, 0) end
			if scrollBox.layout.SetSpacing then scrollBox.layout:SetSpacing(0) end
		end
		if scrollBox.SetScrollAllowedIndicatorInset then scrollBox:SetScrollAllowedIndicatorInset(0, 0) end
	end)
end

local function SkinScrollBox(scrollBox)
	if not scrollBox then return end
	RemoveScrollBoxPadding(scrollBox)
	if scrollBox.ForEachFrame then scrollBox:ForEachFrame(SkinEntry) end
	if not hookedScrollBoxes[scrollBox] then
		hooksecurefunc(scrollBox, "Update", function(self)
			if IsEnabled() then self:ForEachFrame(SkinEntry) end
		end)
		hookedScrollBoxes[scrollBox] = true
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
	VT:ApplySegmentStyle(win)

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
local function SkinDropdown(btn)
	if not btn or btn.vtSkinned then return end
	-- Hide all Blizzard textures and backdrop — show only the symbol text/icon
	for _, region in ipairs({ btn:GetRegions() }) do
		if region:IsObjectType("Texture") then region:SetAlpha(0) end
	end
	if btn.Background then btn.Background:SetAlpha(0) end
	if btn.backdropFrame then btn.backdropFrame:SetAlpha(0) end
	if btn.Arrow then btn.Arrow:SetAlpha(0) end
	if btn.Icon then btn.Icon:SetAlpha(0) end
	-- Keep any FontString (the dropdown symbol) visible
	btn.vtSkinned = true
end

----------------------------------------------------------------
-- Header layout — dropdowns right, title+timer left
----------------------------------------------------------------
local function LayoutHeaderButtons(win)
	local db = GetDB()
	local yOff = -(HEADER_H / 2)
	local x = -2
	local buttons = { win.SettingsDropdown, win.SessionDropdown, win.DamageMeterTypeDropdown }
	for _, btn in ipairs(buttons) do
		if btn then
			local bw = btn:GetWidth() or 20
			btn:ClearAllPoints()
			-- Anchor to TOPRIGHT so buttons sit in the header row, not the middle of the whole frame
			btn:SetPoint("RIGHT", win, "TOPRIGHT", x, yOff)
			x = x - bw - 2
		end
	end
	-- Resize buttons to header height
	local btnSz = db and db.headerFontSize or 11
	for _, btn in ipairs(buttons) do
		if btn then pcall(btn.SetHeight, btn, math.max(16, btnSz + 4)) end
	end
end

----------------------------------------------------------------
-- Session window skinning
----------------------------------------------------------------
local skinnedWindows = {}

local function SkinSessionWindow(win)
	if not win then return end
	local db = GetDB()
	if not db then return end

	local ok, err = pcall(function()
		if not skinnedWindows[win] then
			if win.Background then win.Background:Hide() end
			ApplyWindowBackdrop(win)

			local sw = win.SourceWindow
			if sw then
				if sw.Background then sw.Background:Hide() end
				ApplyWindowBackdrop(sw)
			end

			skinnedWindows[win] = true
		end

		if db.skinHeader and win.Header then
			local r, g, b, a = unpack(E.media.backdropfadecolor)
			win.Header:SetTexture(E.media.blankTex)
			win.Header:SetVertexColor(r, g, b, a)
		end

		if db.skinHeader then
			SkinDropdown(win.DamageMeterTypeDropdown)
			SkinDropdown(win.SessionDropdown)
			SkinDropdown(win.SettingsDropdown)
			LayoutHeaderButtons(win)
			AddHeaderWidgets(win)
			UpdateHeaderWidgets(win)
		end

		local mainSB = win.GetScrollBox and win:GetScrollBox()
		if mainSB then SkinScrollBox(mainSB) end

		local sw = win.SourceWindow
		if sw and sw.GetScrollBox then SkinScrollBox(sw:GetScrollBox()) end

		if win.ForEachEntryFrame then win:ForEachEntryFrame(SkinEntry) end

		ApplyWindowHeight(win)

		if not win.vtSizeHooked then
			win:HookScript("OnSizeChanged", function() SyncMoverToWindow() end)
			win.vtSizeHooked = true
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
	RebuildIconCache()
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
		ef:RegisterEvent("GROUP_ROSTER_UPDATE")
		ef:SetScript("OnEvent", function(_, event, addonName)
			if event == "ADDON_LOADED" and addonName == DMG_ADDON then
				if IsEnabled() then
					SetElvUISkin(false)
					C_Timer.After(0, RefreshAll)
				end
			elseif event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(1, function()
					if IsEnabled() then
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
			elseif event == "GROUP_ROSTER_UPDATE" then
				RebuildIconCache()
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
					step = 5,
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
			},
		}
	end,
})
