local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

local GetTime = GetTime
local floor = math.floor

-- Resolve spell cooldown API (12.0 C_Spell vs legacy)
local GetSpellCooldownFn
if C_Spell and C_Spell.GetSpellCooldown then
	GetSpellCooldownFn = function(id)
		local info = C_Spell.GetSpellCooldown(id)
		if info then return info.startTime, info.duration end
	end
elseif GetSpellCooldown then
	GetSpellCooldownFn = GetSpellCooldown
end

local IsPlayerSpell = IsPlayerSpell
local IsSpellKnown  = IsSpellKnown

----------------------------------------------------------------
-- Interrupt spell IDs per class
----------------------------------------------------------------
local InterruptSpells = {
	DEATHKNIGHT = 47528,   -- Mind Freeze
	DEMONHUNTER = 183752,  -- Disrupt
	DRUID       = 106839,  -- Skull Bash
	EVOKER      = 351338,  -- Quell
	HUNTER      = 147362,  -- Counter Shot
	MAGE        = 2139,    -- Counterspell
	MONK        = 116705,  -- Spear Hand Strike
	PALADIN     = 96231,   -- Rebuke
	PRIEST      = 15487,   -- Silence
	ROGUE       = 1766,    -- Kick
	SHAMAN      = 57994,   -- Wind Shear
	WARLOCK     = 119910,  -- Spell Lock / Command Demon
	WARRIOR     = 6552,    -- Pummel
}

local myInterruptID = InterruptSpells[E.myclass]

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.castBarColors = {
	enable = false,
	applyTarget     = true,
	applyFocus      = true,
	applyNameplates = true,

	-- Colors
	uninterruptibleR = 0.50, uninterruptibleG = 0.50, uninterruptibleB = 0.50,
	interruptReadyR  = 0.00, interruptReadyG  = 1.00, interruptReadyB  = 0.00,
	interruptOnCDR   = 1.00, interruptOnCDG   = 0.00, interruptOnCDB   = 0.00,
	interruptSoonR   = 1.00, interruptSoonG   = 0.80, interruptSoonB   = 0.00,

	showMarker = true,
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.castBarColors
end

local function HasInterrupt()
	if not myInterruptID then return false end
	if IsPlayerSpell and IsPlayerSpell(myInterruptID) then return true end
	if IsSpellKnown  and IsSpellKnown(myInterruptID)  then return true end
	return false
end

local function GetInterruptCD()
	if not myInterruptID or not GetSpellCooldownFn then return 0 end
	local start, duration = GetSpellCooldownFn(myInterruptID)
	if not start or not duration or start == 0 then return 0 end
	local remaining = start + duration - GetTime()
	return remaining > 0 and remaining or 0
end

local function UnitMatches(unit)
	if not unit then return false end
	local db = GetDB()
	if not db then return false end

	if unit == "target"    and db.applyTarget     then return true end
	if unit == "focus"     and db.applyFocus       then return true end
	if unit:match("^nameplate") and db.applyNameplates then return true end
	return false
end

----------------------------------------------------------------
-- Marker line (thin black 2px line showing when interrupt is up)
----------------------------------------------------------------
local function EnsureMarker(castbar)
	if castbar._vtMarker then return castbar._vtMarker end
	local marker = castbar:CreateTexture(nil, "OVERLAY", nil, 7)
	marker:SetColorTexture(0, 0, 0, 1)
	marker:SetWidth(2)
	marker:Hide()
	castbar._vtMarker = marker
	return marker
end

local function UpdateMarker(castbar, cdRemaining)
	local db = GetDB()
	if not db or not db.showMarker or not cdRemaining or cdRemaining <= 0 then
		if castbar._vtMarker then castbar._vtMarker:Hide() end
		return
	end

	local marker = EnsureMarker(castbar)
	local barWidth = castbar:GetWidth()
	if barWidth <= 0 then marker:Hide(); return end

	local castValue = castbar.value or 0
	local castMax   = castbar.max or 1
	if castMax <= 0 then marker:Hide(); return end

	-- Channels count down (value → 0), regular casts count up (0 → max)
	local markerFrac
	if castbar.channeling then
		markerFrac = (castValue - cdRemaining) / castMax
	else
		markerFrac = (castValue + cdRemaining) / castMax
	end

	if markerFrac > 0 and markerFrac < 1 then
		marker:ClearAllPoints()
		marker:SetPoint("TOP",    castbar, "TOPLEFT",    barWidth * markerFrac, 0)
		marker:SetPoint("BOTTOM", castbar, "BOTTOMLEFT", barWidth * markerFrac, 0)
		marker:Show()
	else
		marker:Hide()
	end
end

----------------------------------------------------------------
-- Core coloring logic (called on every castbar refresh)
----------------------------------------------------------------
local function ApplyColor(castbar, unit)
	local db = GetDB()
	if not db or not db.enable then return end
	if not UnitMatches(unit) then return end

	if castbar.notInterruptible then
		castbar:SetStatusBarColor(db.uninterruptibleR, db.uninterruptibleG, db.uninterruptibleB)
		if castbar._vtMarker then castbar._vtMarker:Hide() end
		return
	end

	-- Player has no interrupt → just show "ready" colour (no CD info)
	if not HasInterrupt() then
		castbar:SetStatusBarColor(db.interruptReadyR, db.interruptReadyG, db.interruptReadyB)
		if castbar._vtMarker then castbar._vtMarker:Hide() end
		return
	end

	local cd = GetInterruptCD()

	if cd <= 0 then
		-- Interrupt is ready
		castbar:SetStatusBarColor(db.interruptReadyR, db.interruptReadyG, db.interruptReadyB)
		if castbar._vtMarker then castbar._vtMarker:Hide() end
	else
		local castTimeLeft
		if castbar.channeling then
			castTimeLeft = castbar.value or 0
		else
			castTimeLeft = (castbar.max or 0) - (castbar.value or 0)
		end

		if cd < castTimeLeft then
			-- Interrupt will come back before cast finishes
			castbar:SetStatusBarColor(db.interruptSoonR, db.interruptSoonG, db.interruptSoonB)
			UpdateMarker(castbar, cd)
		else
			-- Interrupt won't be back in time
			castbar:SetStatusBarColor(db.interruptOnCDR, db.interruptOnCDG, db.interruptOnCDB)
			if castbar._vtMarker then castbar._vtMarker:Hide() end
		end
	end
end

----------------------------------------------------------------
-- Hook into ElvUI castbar updates
-- UF:PostCastStart is called as castbar:PostCastStart(unit)
-- so the args to hooksecurefunc are (castbar, unit)
----------------------------------------------------------------
local hooked = false

local function HookCastbars()
	if hooked then return end
	hooked = true

	local function hookFn(castbar, unit) ApplyColor(castbar, unit) end

	-- UnitFrames (target / focus)
	if UF then
		if UF.PostCastStart            then hooksecurefunc(UF, "PostCastStart",            hookFn) end
		if UF.PostCastInterruptible    then hooksecurefunc(UF, "PostCastInterruptible",    hookFn) end
		if UF.PostCastNotInterruptible then hooksecurefunc(UF, "PostCastNotInterruptible", hookFn) end
		if UF.PostChannelStart         then hooksecurefunc(UF, "PostChannelStart",         hookFn) end
	end

	-- NamePlates module (may use same or separate callbacks)
	local NP = E:GetModule("NamePlates", true)
	if NP then
		if NP.PostCastStart            then hooksecurefunc(NP, "PostCastStart",            hookFn) end
		if NP.PostCastInterruptible    then hooksecurefunc(NP, "PostCastInterruptible",    hookFn) end
		if NP.PostCastNotInterruptible then hooksecurefunc(NP, "PostCastNotInterruptible", hookFn) end
		if NP.PostChannelStart         then hooksecurefunc(NP, "PostChannelStart",         hookFn) end
	end
end

----------------------------------------------------------------
-- Continuous OnUpdate ticker for active castbars
-- Re-evaluates colour + marker position as interrupt CD ticks.
----------------------------------------------------------------
local trackedBars = {}

local function TrackCastbar(castbar, unit)
	if not castbar or not unit then return end
	trackedBars[castbar] = unit
end

local function UntrackCastbar(castbar)
	trackedBars[castbar] = nil
	if castbar and castbar._vtMarker then castbar._vtMarker:Hide() end
end

local tickElapsed = 0
local function OnUpdateTick(_, dt)
	tickElapsed = tickElapsed + dt
	if tickElapsed < 0.05 then return end
	tickElapsed = 0

	for castbar, unit in pairs(trackedBars) do
		if castbar:IsVisible() and (castbar.casting or castbar.channeling) then
			ApplyColor(castbar, unit)
		else
			UntrackCastbar(castbar)
		end
	end
end

local tickFrame

local function HookCastTracking()
	-- Hook PostCastStart to register castbar for continuous tracking
	local function startTrack(castbar, unit)
		if GetDB() and GetDB().enable and UnitMatches(unit) then
			TrackCastbar(castbar, unit)
		end
	end
	local function stopTrack(castbar)
		UntrackCastbar(castbar)
	end

	if UF then
		if UF.PostCastStart    then hooksecurefunc(UF, "PostCastStart",    startTrack) end
		if UF.PostChannelStart then hooksecurefunc(UF, "PostChannelStart", startTrack) end
		if UF.PostCastStop     then hooksecurefunc(UF, "PostCastStop",     stopTrack) end
		if UF.PostCastFail     then hooksecurefunc(UF, "PostCastFail",     stopTrack) end
	end

	local NP = E:GetModule("NamePlates", true)
	if NP then
		if NP.PostCastStart    then hooksecurefunc(NP, "PostCastStart",    startTrack) end
		if NP.PostChannelStart then hooksecurefunc(NP, "PostChannelStart", startTrack) end
		if NP.PostCastStop     then hooksecurefunc(NP, "PostCastStop",     stopTrack) end
		if NP.PostCastFail     then hooksecurefunc(NP, "PostCastFail",     stopTrack) end
	end

	tickFrame = CreateFrame("Frame")
	tickFrame:SetScript("OnUpdate", OnUpdateTick)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		HookCastbars()
		HookCastTracking()
	end,

	options = function(args)
		args.castBarColors = {
			order = 9, type = "group", name = "Cast Bar Colors",
			args = {
				header = { order = 0, type = "header", name = "Interrupt-Aware Cast Bar Colors" },
				desc = {
					order = 1, type = "description",
					name = "Color enemy cast bars based on interruptibility and your interrupt cooldown.\n"
						.. "A thin marker line shows when your interrupt will come off cooldown.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() return E.db.ValuTools.castBarColors.enable end,
					set = function(_, v) E.db.ValuTools.castBarColors.enable = v end,
				},
				applyTarget = {
					order = 3, type = "toggle", name = "Target",
					desc = "Apply to target castbar.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function() return E.db.ValuTools.castBarColors.applyTarget end,
					set = function(_, v) E.db.ValuTools.castBarColors.applyTarget = v end,
				},
				applyFocus = {
					order = 4, type = "toggle", name = "Focus",
					desc = "Apply to focus castbar.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function() return E.db.ValuTools.castBarColors.applyFocus end,
					set = function(_, v) E.db.ValuTools.castBarColors.applyFocus = v end,
				},
				applyNameplates = {
					order = 5, type = "toggle", name = "Nameplates",
					desc = "Apply to nameplate castbars.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function() return E.db.ValuTools.castBarColors.applyNameplates end,
					set = function(_, v) E.db.ValuTools.castBarColors.applyNameplates = v end,
				},
				showMarker = {
					order = 6, type = "toggle", name = "Show CD Marker",
					desc = "Show a thin line on the castbar where your interrupt comes off cooldown.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function() return E.db.ValuTools.castBarColors.showMarker end,
					set = function(_, v) E.db.ValuTools.castBarColors.showMarker = v end,
				},
				colorHeader = { order = 10, type = "header", name = "Colors" },
				uninterruptible = {
					order = 11, type = "color", name = "Uninterruptible",
					desc = "Shielded / immune casts.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function()
						local db = E.db.ValuTools.castBarColors
						return db.uninterruptibleR, db.uninterruptibleG, db.uninterruptibleB
					end,
					set = function(_, r, g, b)
						local db = E.db.ValuTools.castBarColors
						db.uninterruptibleR, db.uninterruptibleG, db.uninterruptibleB = r, g, b
					end,
				},
				interruptReady = {
					order = 12, type = "color", name = "Interrupt Ready",
					desc = "Interruptible and your interrupt is available.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function()
						local db = E.db.ValuTools.castBarColors
						return db.interruptReadyR, db.interruptReadyG, db.interruptReadyB
					end,
					set = function(_, r, g, b)
						local db = E.db.ValuTools.castBarColors
						db.interruptReadyR, db.interruptReadyG, db.interruptReadyB = r, g, b
					end,
				},
				interruptOnCD = {
					order = 13, type = "color", name = "Interrupt on CD",
					desc = "Interruptible but your interrupt won't be back in time.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function()
						local db = E.db.ValuTools.castBarColors
						return db.interruptOnCDR, db.interruptOnCDG, db.interruptOnCDB
					end,
					set = function(_, r, g, b)
						local db = E.db.ValuTools.castBarColors
						db.interruptOnCDR, db.interruptOnCDG, db.interruptOnCDB = r, g, b
					end,
				},
				interruptSoon = {
					order = 14, type = "color", name = "Interrupt Coming Back",
					desc = "Interruptible and your interrupt will be ready before the cast finishes.",
					disabled = function() return not E.db.ValuTools.castBarColors.enable end,
					get = function()
						local db = E.db.ValuTools.castBarColors
						return db.interruptSoonR, db.interruptSoonG, db.interruptSoonB
					end,
					set = function(_, r, g, b)
						local db = E.db.ValuTools.castBarColors
						db.interruptSoonR, db.interruptSoonG, db.interruptSoonB = r, g, b
					end,
				},
			},
		}
	end,
})
