local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Blizzard damage meter frame name(s)
-- Run /vtdmg to identify the correct frame on your version.
-- Known candidates: "Blizzard_Scorecard", "ScoreFrame", "CombatAnalyticsFrame"
----------------------------------------------------------------
local DMG_ADDON   = "Blizzard_Scorecard"   -- addon to watch for
local DMG_FRAME   = "ScoreFrame"           -- global frame name
local DMG_CVAR    = "showDamageMeter"      -- CVar to enable it (may differ per build)
local DMG_CVAR_ON = "1"

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.damageMeter = {
	enable       = false,
	skinFrame    = true,
	skinBars     = true,
	skinHeader   = true,
	barHeight    = 0,    -- 0 = Blizzard default
	nameFontSize = 11,
	valFontSize  = 11,
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.damageMeter
end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

local dmgAnchor    -- ElvUI mover anchor for the meter frame
local dmfMoving    -- recursion guard for SetPoint hook

----------------------------------------------------------------
-- CVar toggle
----------------------------------------------------------------
local function SetBlizzardMeterCVar(on)
	local setCVar = (C_CVar and C_CVar.SetCVar) or _G.SetCVar
	if not setCVar then return end
	pcall(setCVar, DMG_CVAR, on and DMG_CVAR_ON or "0")
end

----------------------------------------------------------------
-- Skinning
----------------------------------------------------------------
local function SkinDamageMeter()
	local db  = GetDB()
	local dmf = _G[DMG_FRAME]
	if not db or not dmf then return end

	if db.skinFrame then
		-- Strip default background/border regions
		for _, region in ipairs({ dmf:GetRegions() }) do
			if region:IsObjectType("Texture") then
				region:SetAlpha(0)
			end
		end
		-- Apply VT backdrop
		VT:ApplySegmentStyle(dmf)
	end

	-- Header
	if db.skinHeader then
		local header = dmf.Header or dmf.TitleBar or dmf.header
		if header then
			for _, region in ipairs({ header:GetRegions() }) do
				if region:IsObjectType("Texture") then region:SetAlpha(0) end
			end
			VT:ApplySegmentStyle(header)
		end
	end

	-- Player bars
	if db.skinBars then
		local font = E.media.normFont or "Fonts\\FRIZQT__.TTF"
		local normTex = E.media.normTex

		-- Try common child naming patterns
		local function SkinBar(bar)
			if not bar then return end
			local sb = bar.Bar or bar.StatusBar or bar
			if sb and sb.GetStatusBarTexture then
				local stex = sb:GetStatusBarTexture()
				if stex and normTex then stex:SetTexture(normTex) end
			end
			for _, region in ipairs({ bar:GetRegions() }) do
				if region:IsObjectType("Texture") then
					local atlas = region.GetAtlas and region:GetAtlas()
					if atlas then region:SetAlpha(0) end
				end
			end
			if db.barHeight and db.barHeight > 0 then
				local cw = bar:GetWidth()
				bar:SetSize(cw, db.barHeight)
			end
			if bar.Name and db.nameFontSize then
				bar.Name:SetFont(font, db.nameFontSize, "OUTLINE")
			end
			if bar.Value and db.valFontSize then
				bar.Value:SetFont(font, db.valFontSize, "OUTLINE")
			end
			VT:ApplySegmentStyle(bar)
		end

		-- EnumerateActive pool or GetChildren
		if dmf.itemFramePool then
			for bar in dmf.itemFramePool:EnumerateActive() do SkinBar(bar) end
		else
			for _, child in ipairs({ dmf:GetChildren() }) do
				if child.Bar or child.StatusBar then SkinBar(child) end
			end
		end
	end
end

----------------------------------------------------------------
-- Mover anchor
----------------------------------------------------------------
local function CreateMoverAnchor()
	if dmgAnchor then return end
	local dmf = _G[DMG_FRAME]
	if not dmf then return end

	dmgAnchor = CreateFrame("Frame", "VT_DamageMeterAnchor", E.UIParent)
	dmgAnchor:SetSize(dmf:GetSize())
	local px, py = dmf:GetCenter()
	if px and py then
		dmgAnchor:SetPoint("CENTER", E.UIParent, "BOTTOMLEFT", px, py)
	else
		dmgAnchor:SetPoint("CENTER", E.UIParent, "CENTER", 200, 0)
	end

	E:CreateMover(dmgAnchor, "VTDamageMeterMover",
		"ValuTools: Damage Meter", nil, nil, nil, "ALL,GENERAL")

	-- Keep meter anchored to mover
	hooksecurefunc(dmf, "SetPoint", function()
		if not IsEnabled() then return end
		if dmgAnchor and not dmfMoving then
			dmfMoving = true
			dmf:ClearAllPoints()
			dmf:SetPoint("CENTER", dmgAnchor, "CENTER", 0, 0)
			dmfMoving = nil
		end
	end)
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local function RefreshAll()
	if not IsEnabled() then return end
	SkinDamageMeter()
	CreateMoverAnchor()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)
		local function OnDMGLoaded()
			if not IsEnabled() then return end
			SetBlizzardMeterCVar(true)
			C_Timer.After(0, RefreshAll)
		end

		if isLoaded and isLoaded(DMG_ADDON) then
			OnDMGLoaded()
		else
			local ef = CreateFrame("Frame")
			ef:RegisterEvent("ADDON_LOADED")
			ef:SetScript("OnEvent", function(_, _, addon)
				if addon == DMG_ADDON then
					ef:UnregisterEvent("ADDON_LOADED")
					OnDMGLoaded()
				end
			end)
		end
	end,

	options = function(args)
		local function dis() return not IsEnabled() end

		args.damageMeter = {
			order = 13, type = "group", name = "Damage Meter",
			args = {
				header = { order = 0, type = "header", name = "Damage Meter" },
				desc = {
					order = 1, type = "description",
					name = "Skin Blizzard's built-in damage meter and reposition it with /moveui.\n"
					    .. "Enabling also turns on the meter in Blizzard's interface options.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() return IsEnabled() end,
					set = function(_, v)
						local db = GetDB(); if db then db.enable = v end
						if v then
							SetBlizzardMeterCVar(true)
							RefreshAll()
						else
							SetBlizzardMeterCVar(false)
						end
					end,
				},
				skinFrame = {
					order = 3, type = "toggle", name = "Skin Frame",
					desc = "Strip default Blizzard textures and apply ElvUI backdrop.",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinFrame end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinFrame = v end; RefreshAll()
					end,
				},
				skinHeader = {
					order = 4, type = "toggle", name = "Skin Header",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinHeader end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinHeader = v end; RefreshAll()
					end,
				},
				skinBars = {
					order = 5, type = "toggle", name = "Skin Bars",
					desc = "Replace bar textures with ElvUI normTex and apply borders.",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinBars end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinBars = v end; RefreshAll()
					end,
				},
				barHeight = {
					order = 6, type = "range", name = "Bar Height",
					desc = "Override each player bar height. 0 = Blizzard default.",
					min = 0, max = 40, step = 0.5, disabled = dis,
					get = function() local d = GetDB(); return d and d.barHeight or 0 end,
					set = function(_, v)
						local d = GetDB(); if d then d.barHeight = v end; RefreshAll()
					end,
				},
				fontHeader = { order = 10, type = "header", name = "Fonts" },
				nameFontSize = {
					order = 11, type = "range", name = "Name Font Size",
					min = 6, max = 20, step = 0.5, disabled = dis,
					get = function() local d = GetDB(); return d and d.nameFontSize or 11 end,
					set = function(_, v)
						local d = GetDB(); if d then d.nameFontSize = v end; RefreshAll()
					end,
				},
				valFontSize = {
					order = 12, type = "range", name = "Value Font Size",
					min = 6, max = 20, step = 0.5, disabled = dis,
					get = function() local d = GetDB(); return d and d.valFontSize or 11 end,
					set = function(_, v)
						local d = GetDB(); if d then d.valFontSize = v end; RefreshAll()
					end,
				},
			},
		}
	end,
})
