local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Candidates to try when frameName is not set manually
-- Run /vtdmg after a combat segment to find the right name.
----------------------------------------------------------------
local FRAME_CANDIDATES = {
	"ScoreFrame", "ScoreCardFrame", "Blizzard_Scorecard",
	"CombatAnalyticsFrame", "PersonalDPSFrame", "CombatSummaryFrame",
	"DamageMeterFrame", "CombatScoreFrame", "PersonalScoreFrame",
}

-- CVars that may control the built-in damage meter
local CVAR_CANDIDATES = {
	"showDamageMeter", "showPersonalDamageDone", "showCombatDamageMeter",
	"PersonalDamageDone", "combatDamage",
}

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.damageMeter = {
	enable       = false,
	frameName    = "",    -- leave blank to auto-detect; or enter exact global name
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

-- Returns the live damage meter frame, or nil
local function GetDMF()
	local db = GetDB()
	if db and db.frameName and db.frameName ~= "" then
		return _G[db.frameName]
	end
	for _, name in ipairs(FRAME_CANDIDATES) do
		if _G[name] then return _G[name] end
	end
	return nil
end

local dmgAnchor    -- ElvUI mover anchor for the meter frame
local dmfMoving    -- recursion guard for SetPoint hook

----------------------------------------------------------------
-- CVar toggle — tries all known CVars
----------------------------------------------------------------
local function SetBlizzardMeterCVars(on)
	local setCVar = (C_CVar and C_CVar.SetCVar) or _G.SetCVar
	if not setCVar then return end
	local val = on and "1" or "0"
	for _, cvar in ipairs(CVAR_CANDIDATES) do
		pcall(setCVar, cvar, val)
	end
end

----------------------------------------------------------------
-- Skinning
----------------------------------------------------------------
local function SkinDamageMeter()
	local db  = GetDB()
	local dmf = GetDMF()
	if not db or not dmf then return end

	if db.skinFrame then
		for _, region in ipairs({ dmf:GetRegions() }) do
			if region:IsObjectType("Texture") then
				region:SetAlpha(0)
			end
		end
		VT:ApplySegmentStyle(dmf)
	end

	if db.skinHeader then
		local header = dmf.Header or dmf.TitleBar or dmf.header
		if header then
			for _, region in ipairs({ header:GetRegions() }) do
				if region:IsObjectType("Texture") then region:SetAlpha(0) end
			end
			VT:ApplySegmentStyle(header)
		end
	end

	if db.skinBars then
		local font    = E.media.normFont or "Fonts\\FRIZQT__.TTF"
		local normTex = E.media.normTex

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
				bar:SetSize(bar:GetWidth(), db.barHeight)
			end
			if bar.Name and db.nameFontSize then
				bar.Name:SetFont(font, db.nameFontSize, "OUTLINE")
			end
			if bar.Value and db.valFontSize then
				bar.Value:SetFont(font, db.valFontSize, "OUTLINE")
			end
			VT:ApplySegmentStyle(bar)
		end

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
	local dmf = GetDMF()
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
		"ValuTools: Damage Meter", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")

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
		-- Try to refresh when any addon loads (meter may load lazily)
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function(_, event)
			if not IsEnabled() then return end
			if GetDMF() then
				SetBlizzardMeterCVars(true)
				C_Timer.After(0, RefreshAll)
				ef:UnregisterAllEvents()
			elseif event == "PLAYER_ENTERING_WORLD" then
				SetBlizzardMeterCVars(true)
			end
		end)
	end,

	options = function(args)
		local function dis() return not IsEnabled() end

		args.damageMeter = {
			order = 13, type = "group", name = "Damage Meter",
			args = {
				header = { order = 0, type = "header", name = "Damage Meter" },
				desc = {
					order = 1, type = "description",
					name = "Skin Blizzard's built-in damage meter and reposition with /moveui.\n"
					    .. "Enabling attempts to toggle the meter on in Blizzard's settings.\n"
					    .. "If the frame is not found automatically, use /vtdmg after combat to find the frame name.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() return IsEnabled() end,
					set = function(_, v)
						local db = GetDB(); if db then db.enable = v end
						if v then
							SetBlizzardMeterCVars(true)
							RefreshAll()
						else
							SetBlizzardMeterCVars(false)
						end
					end,
				},
				frameName = {
					order = 3, type = "input", name = "Frame Name",
					desc = "Leave blank for auto-detect. Enter the exact global frame name if auto-detect fails.\n"
					    .. "Use /vtdmg after a combat encounter to find candidates.",
					width = "full",
					get = function() local d = GetDB(); return d and d.frameName or "" end,
					set = function(_, v)
						local d = GetDB()
						if d then d.frameName = (v and v ~= "") and v or "" end
						dmgAnchor = nil  -- reset anchor so it re-creates with new frame
						RefreshAll()
					end,
				},
				skinHeader2 = { order = 9, type = "header", name = "Skinning" },
				skinFrame = {
					order = 10, type = "toggle", name = "Skin Frame",
					desc = "Strip default Blizzard textures and apply ElvUI backdrop.",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinFrame end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinFrame = v end; RefreshAll()
					end,
				},
				skinHeader = {
					order = 11, type = "toggle", name = "Skin Header",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinHeader end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinHeader = v end; RefreshAll()
					end,
				},
				skinBars = {
					order = 12, type = "toggle", name = "Skin Bars",
					desc = "Replace bar textures with ElvUI normTex and apply borders.",
					disabled = dis,
					get = function() local d = GetDB(); return d and d.skinBars end,
					set = function(_, v)
						local d = GetDB(); if d then d.skinBars = v end; RefreshAll()
					end,
				},
				barHeight = {
					order = 13, type = "range", name = "Bar Height",
					desc = "Override each player bar height. 0 = Blizzard default.",
					min = 0, max = 40, step = 0.5, disabled = dis,
					get = function() local d = GetDB(); return d and d.barHeight or 0 end,
					set = function(_, v)
						local d = GetDB(); if d then d.barHeight = v end; RefreshAll()
					end,
				},
				fontHeader = { order = 20, type = "header", name = "Fonts" },
				nameFontSize = {
					order = 21, type = "range", name = "Name Font Size",
					min = 6, max = 20, step = 0.5, disabled = dis,
					get = function() local d = GetDB(); return d and d.nameFontSize or 11 end,
					set = function(_, v)
						local d = GetDB(); if d then d.nameFontSize = v end; RefreshAll()
					end,
				},
				valFontSize = {
					order = 22, type = "range", name = "Value Font Size",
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
