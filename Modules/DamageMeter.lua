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

-- Load and show the damage meter (loads Blizzard_DamageMeter lazily if needed)
local function ShowDamageMeter()
	local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or _G.IsAddOnLoaded
	if isLoaded and not isLoaded(DMG_ADDON) then
		local loadAddon = C_AddOns and C_AddOns.LoadAddOn or _G.LoadAddOn
		if loadAddon then pcall(loadAddon, DMG_ADDON) end
	end
	local dm = GetDM()
	if dm then pcall(dm.Show, dm) end
end

----------------------------------------------------------------
-- Entry bar skinning
----------------------------------------------------------------
local function SkinEntry(entry)
	if not entry then return end
	local db = GetDB()
	if not db or not db.skinBars then return end

	local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"

	-- The entry may be the StatusBar itself, or it may have a .StatusBar child.
	-- Try both patterns (ElvUI uses .StatusBar child; WindTools treats entry as the bar).
	local sb = entry.StatusBar or (entry.GetStatusBarTexture and entry)
	if sb then
		local stex = sb.GetStatusBarTexture and sb:GetStatusBarTexture()
		if stex and E.media.normTex then stex:SetTexture(E.media.normTex) end
		if sb.Background then
			local r, g, b, a = unpack(E.media.backdropfadecolor)
			sb.Background:SetTexture(E.media.blankTex)
			sb.Background:SetVertexColor(r, g, b, a)
		end
		if sb.BackgroundEdge then sb.BackgroundEdge:Hide() end
	end

	if db.barHeight and db.barHeight > 0 then entry:SetHeight(db.barHeight) end

	-- Blizzard entries expose GetName()/GetValue() as custom methods returning FontStrings.
	local nameFS = entry.GetName and entry:GetName()
	if nameFS and type(nameFS) ~= "string" then nameFS:SetFont(font, db.nameFontSize or 11, "OUTLINE") end
	local valFS = entry.GetValue and entry:GetValue()
	if valFS and type(valFS) ~= "string" then valFS:SetFont(font, db.valFontSize or 11, "OUTLINE") end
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
-- DamageMeter session windows may not have SetBackdrop (removed in 12.x for
-- non-BackdropTemplate frames).  Use ElvUI's CreateBackdrop() which works on
-- any frame, then apply VT colours.
----------------------------------------------------------------
local function ApplyWindowBackdrop(win)
	if not win then return end
	-- ElvUI adds CreateBackdrop to all frames via its metatable; if missing fall back.
	if win.CreateBackdrop and not win.vtDMBackdrop then
		pcall(win.CreateBackdrop, win)
		win.vtDMBackdrop = true
	end
	-- Style via VT:ApplySegmentStyle which handles both backdrop and vtBg paths.
	pcall(VT.ApplySegmentStyle, VT, win)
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
			win.Header:SetTexture(nil)
			win.Header:SetAlpha(0)
		end

		local mainSB = win.GetScrollBox and win:GetScrollBox()
		if mainSB then SkinScrollBox(mainSB) end

		local sw = win.SourceWindow
		if sw and sw.GetScrollBox then SkinScrollBox(sw:GetScrollBox()) end

		if win.ForEachEntryFrame then win:ForEachEntryFrame(SkinEntry) end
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
end

local function ResetAndRefresh()
	skinnedWindows = {}
	RefreshAll()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		if IsEnabled() then SetElvUISkin(false) end

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function(_, event, addonName)
			if not IsEnabled() then return end
			SetElvUISkin(false)
			if event == "ADDON_LOADED" and addonName == DMG_ADDON then
				C_Timer.After(0, RefreshAll)
			elseif event == "PLAYER_ENTERING_WORLD" then
				-- Restore meter visibility on reload
				C_Timer.After(1, function()
					if IsEnabled() then
						ShowDamageMeter()
						RefreshAll()
					end
				end)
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
						.. "Enabling this will disable ElvUI's own damage meter skin and show the meter.\n",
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
						if v then
							ShowDamageMeter()
							C_Timer.After(0, RefreshAll)
						end
					end,
				},
				skinHdr = { order = 9, type = "header", name = "Skinning" },
				skinHeader = {
					order = 10,
					type = "toggle",
					name = "Skin Header",
					desc = "Hide the default header texture.",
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
