local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local DMG_ADDON = "Blizzard_DamageMeter"

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.damageMeter = {
	enable = false,
	skinHeader = true,
	skinBars = true,
	barHeight = 0, -- 0 = Blizzard default
	windowWidth = 0, -- 0 = Blizzard default
	nameFontSize = 11,
	valFontSize = 11,
	formatNumbers = true, -- format 14,000 as 14k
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

-- Load and show the damage meter (loads Blizzard_DamageMeter lazily if needed)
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
local function FormatDMNumber(s)
	if type(s) ~= "string" then return s end
	local clean = s:gsub(",", ""):gsub("%s+", "")
	local n = tonumber(clean)
	if not n then return s end
	if n >= 1e6 then
		return string.format("%.1fM", n / 1e6)
	elseif n >= 1e3 then
		return string.format("%.0fk", n / 1e3)
	end
	return tostring(math.floor(n))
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
-- Entry bar skinning
-- Frame structure: entry.StatusBar = StatusBar
--   StatusBar.Background, StatusBar.BackgroundEdge
--   StatusBar.Name (FontString for player name)
--   StatusBar.Value (FontString for damage/healing value)
----------------------------------------------------------------
local hookedValueFS = {} -- prevent double-hooking

local function SkinEntry(entry)
	if not entry then return end
	local db = GetDB()
	if not db or not db.skinBars then return end

	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
	local sb = entry.StatusBar

	if sb then
		local stex = sb.GetStatusBarTexture and sb:GetStatusBarTexture()
		if stex and E.media.normTex then stex:SetTexture(E.media.normTex) end

		if sb.Background then
			local r, g, b, a = unpack(E.media.backdropfadecolor)
			sb.Background:SetTexture(E.media.blankTex)
			sb.Background:SetVertexColor(r, g, b, a)
		end
		if sb.BackgroundEdge then sb.BackgroundEdge:Hide() end

		local nameFS = sb.Name
		if nameFS and nameFS.SetFont then nameFS:SetFont(font, db.nameFontSize or 11, "OUTLINE") end

		local valFS = sb.Value
		if valFS and valFS.SetFont then
			valFS:SetFont(font, db.valFontSize or 11, "OUTLINE")

			-- Hook SetText once per FontString to format numbers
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

	if db.barHeight and db.barHeight > 0 then entry:SetHeight(db.barHeight) end
end

----------------------------------------------------------------
-- ScrollBox skinning
----------------------------------------------------------------
local hookedScrollBoxes = {}

local function SkinScrollBox(scrollBox)
	if not scrollBox then return end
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
	if win.CreateBackdrop and not win.vtDMBackdrop then
		pcall(win.CreateBackdrop, win)
		win.vtDMBackdrop = true
	end
	pcall(VT.ApplySegmentStyle, VT, win)
end

----------------------------------------------------------------
-- Skin individual button-style dropdown (TypeDropdown, SessionDropdown)
----------------------------------------------------------------
local function SkinDropdown(btn)
	if not btn or btn.vtSkinned then return end
	if btn.Background and btn.Background.Hide then btn.Background:Hide() end
	if btn.CreateBackdrop then
		pcall(btn.CreateBackdrop, btn)
		pcall(VT.ApplySegmentStyle, VT, btn)
	end
	if btn.Arrow then btn.Arrow:SetAlpha(0) end
	if btn.Icon then btn.Icon:SetAlpha(0) end
	btn.vtSkinned = true
end

----------------------------------------------------------------
-- Header dropdown layout — stack buttons on the right of the header
----------------------------------------------------------------
local function LayoutHeaderButtons(win)
	local buttons = { win.SettingsDropdown, win.SessionDropdown, win.DamageMeterTypeDropdown }
	local headerH = win.Header and type(win.Header.GetHeight) == "function" and win.Header:GetHeight() or 0
	-- Vertical center offset relative to the top of the window
	local yOff = headerH > 0 and -(headerH / 2) or -10
	local x = -2
	for _, btn in ipairs(buttons) do
		if btn then
			local bw = btn:GetWidth() or 20
			btn:ClearAllPoints()
			btn:SetPoint("RIGHT", win, "RIGHT", x, yOff)
			x = x - bw - 2
		end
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
			-- Hide default background, apply VT backdrop
			if win.Background then win.Background:Hide() end
			ApplyWindowBackdrop(win)

			local sw = win.SourceWindow
			if sw then
				if sw.Background then sw.Background:Hide() end
				ApplyWindowBackdrop(sw)
			end

			skinnedWindows[win] = true
		end

		-- Header: apply GlobalStyle color
		if db.skinHeader and win.Header then
			local r, g, b, a = unpack(E.media.backdropfadecolor)
			win.Header:SetTexture(E.media.blankTex)
			win.Header:SetVertexColor(r, g, b, a)
		end

		-- Skin and reposition the dropdowns
		if db.skinHeader then
			SkinDropdown(win.DamageMeterTypeDropdown)
			SkinDropdown(win.SessionDropdown)
			SkinDropdown(win.SettingsDropdown)
			LayoutHeaderButtons(win)
		end

		-- Skin bars in main scroll area
		local mainSB = win.GetScrollBox and win:GetScrollBox()
		if mainSB then SkinScrollBox(mainSB) end

		-- Skin bars in source window scroll area
		local sw = win.SourceWindow
		if sw and sw.GetScrollBox then SkinScrollBox(sw:GetScrollBox()) end

		if win.ForEachEntryFrame then win:ForEachEntryFrame(SkinEntry) end

		-- Hook OnSizeChanged to keep mover anchor in sync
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
	SetElvUISkin(false)
	HookDamageMeter()
	ApplyWindowWidth()
	ApplyDMMoverPosition()
	SyncMoverToWindow()
end

local function ResetAndRefresh()
	skinnedWindows = {}
	hookedValueFS = {}
	RefreshAll()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Create VT mover anchor for the damage meter window.
		-- Size will be synced to the actual window via SyncMoverToWindow.
		dmAnchor = CreateFrame("Frame", "VT_DamageMeterAnchor", E.UIParent)
		dmAnchor:SetSize(320, 220) -- default before first sync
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
				if IsEnabled() then
					C_Timer.After(0.2, function()
						local dm = GetDM()
						if dm and not dm:IsShown() then pcall(dm.Show, dm) end
						local win1 = _G.DamageMeterSessionWindow1
						if win1 and not win1:IsShown() then pcall(win1.Show, win1) end
					end)
				end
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
						.. "Enabling this will disable ElvUI's own damage meter skin and show the meter.\n"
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
					desc = "Style the header bar and dropdown buttons with the VT theme.",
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
					desc = "Replace bar textures with the ElvUI normal texture.",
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
				formatNumbers = {
					order = 12,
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
				barHeight = {
					order = 21,
					type = "range",
					name = "Bar Height",
					desc = "Override each player bar height. 0 = Blizzard default.",
					min = 0,
					max = 50,
					step = 1,
					disabled = dis,
					get = function()
						local d = GetDB()
						return d and d.barHeight or 0
					end,
					set = function(_, v)
						local d = GetDB()
						if d then d.barHeight = v end
						ResetAndRefresh()
					end,
				},
				fontHdr = { order = 29, type = "header", name = "Fonts" },
				nameFontSize = {
					order = 30,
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
					order = 31,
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
