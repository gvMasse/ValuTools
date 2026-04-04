local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Pre-localize hot-path APIs (ellesmereUI optimization pattern).
local EvalColor = C_CurveUtil and C_CurveUtil.EvaluateColorValueFromBoolean
local GetSpellCDDur = C_Spell and C_Spell.GetSpellCooldownDuration
local IsKnownOrInBook = C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook -- luacheck: ignore 113
local UnitCastingInfo = UnitCastingInfo -- luacheck: ignore 431
local UnitChannelInfo = UnitChannelInfo -- luacheck: ignore 431
-- Duration-object APIs (WoW 11.x+): avoid taint from secret UnitCastingInfo timestamps.
local UnitCastingDuration = _G.UnitCastingDuration -- luacheck: ignore 113
local UnitChannelDuration = _G.UnitChannelDuration -- luacheck: ignore 113

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.castColors = {
	enable = false,
	nameplates = {
		enable = true,
		interruptR = 0.70,
		interruptG = 0.40,
		interruptB = 0.90,
		kickReadyR = 0.20,
		kickReadyG = 0.85,
		kickReadyB = 0.20,
		noKickR = 0.50,
		noKickG = 0.50,
		noKickB = 0.50,
	},
	unitframes = {
		enable = true,
		interruptR = 0.70,
		interruptG = 0.40,
		interruptB = 0.90,
		kickReadyR = 0.20,
		kickReadyG = 0.85,
		kickReadyB = 0.20,
		noKickR = 0.50,
		noKickG = 0.50,
		noKickB = 0.50,
	},
	-- Kick tick: vertical line on cast bar showing where kick comes off CD.
	-- Visible only when cast is interruptible AND kick is on cooldown.
	kickTick = {
		enable = true,
		r = 1.0,
		g = 0.8,
		b = 0.0,
		width = 2,
	},
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.castColors end

local function IsEnabled()
	local db = GetDB()
	return db and db.enable
end

----------------------------------------------------------------
-- Kick abilities by class
----------------------------------------------------------------
local KICK_SPELLS = {
	DEATHKNIGHT = { 47528 },
	DEMONHUNTER = { 183752 },
	DRUID = { 38675, 78675, 106839 },
	EVOKER = { 351338 },
	HUNTER = { 187707, 147362 },
	MAGE = { 2139 },
	MONK = { 116705 },
	PALADIN = { 96231 }, -- Rebuke only; Avenger's Shield is rotation, not tracked
	PRIEST = { 15487 },
	ROGUE = { 1766 },
	SHAMAN = { 57994 },
	WARLOCK = { 19647, 89766, 119910, 132409 },
	WARRIOR = { 6552 },
}

local activeKickSpell

local function RefreshKickAbility()
	local playerClass = UnitClassBase("player") -- luacheck: ignore 113
	local classKicks = KICK_SPELLS[playerClass]
	activeKickSpell = nil
	if not classKicks then return end
	for _, spellID in ipairs(classKicks) do
		local known = false
		if IsKnownOrInBook then
			known = IsKnownOrInBook(spellID)
			if not known and Enum and Enum.SpellBookSpellBank then known = IsKnownOrInBook(spellID, Enum.SpellBookSpellBank.Pet) end
		elseif _G.IsSpellKnown then
			known = _G.IsSpellKnown(spellID)
		end
		if known then
			activeKickSpell = spellID
			return
		end
	end
end

----------------------------------------------------------------
-- Color computation (taint-safe via EvaluateColorValueFromBoolean)
----------------------------------------------------------------
-- notInterruptible: secret bool from UnitCastingInfo pos 8 / UnitChannelInfo pos 7.
-- sdb: db.nameplates or db.unitframes sub-table.
-- Returns r, g, b — may be secret floats (safe to pass to SetVertexColor at C level).
local function ComputeCastColor(notInterruptible, sdb)
	local nr, ng, nb = sdb.noKickR or 0.50, sdb.noKickG or 0.50, sdb.noKickB or 0.50
	local ir, ig, ib = sdb.interruptR or 0.70, sdb.interruptG or 0.40, sdb.interruptB or 0.90
	local kr, kg, kb = sdb.kickReadyR or 0.20, sdb.kickReadyG or 0.85, sdb.kickReadyB or 0.20

	if not EvalColor then return nr, ng, nb end

	local blendR, blendG, blendB = ir, ig, ib
	if activeKickSpell and GetSpellCDDur then
		local cdDur = GetSpellCDDur(activeKickSpell)
		if cdDur and cdDur.IsZero then
			local kickReady = cdDur:IsZero()
			blendR = EvalColor(kickReady, kr, ir)
			blendG = EvalColor(kickReady, kg, ig)
			blendB = EvalColor(kickReady, kb, ib)
		end
	end

	local r = EvalColor(notInterruptible, nr, blendR)
	local g = EvalColor(notInterruptible, ng, blendG)
	local b = EvalColor(notInterruptible, nb, blendB)
	return r, g, b
end

----------------------------------------------------------------
-- Read notInterruptible + whether currently a channel.
-- Returns notInterruptible (secret bool or nil), isChannel (bool).
-- UnitCastingInfo: pos 8 = notInterruptible.
-- UnitChannelInfo: pos 7 = notInterruptible.
----------------------------------------------------------------
local function GetCastState(unit)
	local castName, _, _, _, _, _, _, castNI = UnitCastingInfo(unit)
	if castName ~= nil then return castNI, false end
	local chanName, _, _, _, _, _, chanNI = UnitChannelInfo(unit)
	if chanName ~= nil then return chanNI, true end
	return nil, false
end

local function GetNotInterruptible(unit)
	local ni = GetCastState(unit)
	return ni
end

----------------------------------------------------------------
-- Castbar lookup
----------------------------------------------------------------
local UF_UNITS = { "target", "focus" }
local UF_NAMES = { target = "ElvUF_Target", focus = "ElvUF_Focus" }

local function GetCastbarForUnit(unit)
	local fname = UF_NAMES[unit]
	if fname then
		local uf = _G[fname]
		return uf and uf.Castbar
	end
	if C_NamePlate then
		local plate = C_NamePlate.GetNamePlateForUnit(unit)
		if plate and plate.unitFrame then return plate.unitFrame.Castbar end
	end
end

----------------------------------------------------------------
-- Apply color to nameplate cast bar
----------------------------------------------------------------
local function ApplyNPColorBody(unit)
	local db = GetDB()
	if not db or not db.nameplates or not db.nameplates.enable then return end
	if not C_NamePlate then return end
	local plate = C_NamePlate.GetNamePlateForUnit(unit)
	if not plate or not plate.unitFrame then return end
	local castbar = plate.unitFrame.Castbar
	if not castbar then return end
	local ni = GetNotInterruptible(unit)
	if ni == nil then return end
	local r, g, b = ComputeCastColor(ni, db.nameplates)
	local tex = castbar:GetStatusBarTexture()
	if tex then tex:SetVertexColor(r, g, b) end
end

----------------------------------------------------------------
-- Apply color to target / focus unit frame cast bar
----------------------------------------------------------------
local function ApplyUFColorBody(unit)
	local db = GetDB()
	if not db or not db.unitframes or not db.unitframes.enable then return end
	local fname = UF_NAMES[unit]
	if not fname then return end
	local uf = _G[fname]
	if not uf then return end
	local castbar = uf.Castbar
	if not castbar then return end
	local ni = GetNotInterruptible(unit)
	if ni == nil then return end
	local r, g, b = ComputeCastColor(ni, db.unitframes)
	local tex = castbar:GetStatusBarTexture()
	if tex then tex:SetVertexColor(r, g, b) end
end

----------------------------------------------------------------
-- Kick tick — vertical line showing where kick comes off CD.
--
-- Two invisible StatusBars (ellesmereUI technique):
--   vtKickPositioner: min=0 max=totalDur value=elapsedDuration
--     → fill edge sits at current cast position on the bar.
--   vtKickMarker: same min/max, value=kickCDRemaining (secret duration
--     object — C engine auto-decrements it, moving the tick in real time).
--     Anchored LEFT to positioner fill RIGHT (regular) or vice-versa (channel).
--   vtKickTick: 2px-wide texture anchored to marker fill edge.
--
-- Alpha controlled via EvaluateColorValueFromBoolean:
--   tick visible ← interruptible AND kick on CD.
----------------------------------------------------------------
local function EnsureTickFrames(castbar)
	if castbar.vtKickTick then return end

	-- Own container so we never create textures on the foreign castbar directly.
	local container = CreateFrame("Frame", nil, castbar)
	container:SetAllPoints(castbar)
	castbar.vtKickContainer = container

	local function MakeSilentBar(parent)
		local bar = CreateFrame("StatusBar", nil, parent)
		bar:SetStatusBarTexture(E.media.blankTex)
		bar:GetStatusBarTexture():SetAlpha(0)
		if bar.Background then bar.Background:SetAlpha(0) end
		bar:SetMinMaxValues(0, 1)
		bar:SetValue(0)
		return bar
	end

	castbar.vtKickPositioner = MakeSilentBar(container)
	castbar.vtKickPositioner:SetAllPoints(container)

	castbar.vtKickMarker = MakeSilentBar(container)

	local tick = container:CreateTexture(nil, "OVERLAY", nil, 7)
	local db = GetDB()
	local ktdb = db and db.kickTick
	tick:SetWidth((ktdb and ktdb.width) or 2)
	tick:SetColorTexture((ktdb and ktdb.r) or 1.0, (ktdb and ktdb.g) or 0.8, (ktdb and ktdb.b) or 0.0, 1)
	tick:Hide()
	castbar.vtKickTick = tick
end

-- notInterruptible: secret bool.  Tick shown ← interruptible AND kick on CD.
local function UpdateTickAlpha(castbar, notInterruptible)
	local tick = castbar.vtKickTick
	if not tick then return end
	if not EvalColor or not GetSpellCDDur or not activeKickSpell then
		tick:Hide()
		return
	end
	local icd = GetSpellCDDur(activeKickSpell)
	if not (icd and icd.IsZero) then
		tick:Hide()
		return
	end
	-- interruptible = 1 when cast can be interrupted, 0 when it cannot.
	local interruptible = EvalColor(notInterruptible, 0, 1)
	-- alpha = 0 when kick is already ready (bar is green), else = interruptible.
	local kickReady = icd:IsZero()
	local alpha = EvalColor(kickReady, 0, interruptible)
	tick:SetAlpha(alpha)
	tick:Show()
end

local function ShowKickTickBody(unit, isChannel)
	local db = GetDB()
	if not db or not (db.kickTick and db.kickTick.enable) then return end
	if not activeKickSpell or not GetSpellCDDur then return end
	-- Duration APIs required for the positioning trick.
	if not UnitCastingDuration then return end

	local castbar = GetCastbarForUnit(unit)
	if not castbar then return end

	local castDurFn = isChannel and UnitChannelDuration or UnitCastingDuration
	local castDuration = castDurFn(unit)
	if not castDuration then return end
	local totalDur = castDuration:GetTotalDuration()

	local interruptCD = GetSpellCDDur(activeKickSpell)
	if not interruptCD then return end

	local ni, _ = GetCastState(unit)
	if ni == nil then return end

	local barW = castbar:GetWidth()
	local barH = castbar:GetHeight()
	if barW <= 0 then return end

	EnsureTickFrames(castbar)

	local positioner = castbar.vtKickPositioner
	local marker = castbar.vtKickMarker
	local tick = castbar.vtKickTick

	-- Refresh tick color from DB (user may have changed it).
	local ktdb = db.kickTick
	tick:SetColorTexture(ktdb.r or 1.0, ktdb.g or 0.8, ktdb.b or 0.0, 1)
	tick:SetWidth(ktdb.width or 2)

	positioner:SetSize(barW, barH)
	marker:SetSize(barW, barH)
	positioner:SetMinMaxValues(0, totalDur)
	marker:SetMinMaxValues(0, totalDur)

	-- positioner value = elapsed (static snapshot of cast position at setup).
	-- marker value    = kick CD remaining (secret duration; C engine auto-decrements it).
	positioner:SetValue(castDuration:GetElapsedDuration())
	marker:SetValue(interruptCD:GetRemainingDuration())

	-- Anchor marker + tick to positioner fill edge based on fill direction.
	if isChannel then
		-- Channel drains right-to-left; positioner fills from right, so elapsed
		-- eats from the right and the tick advances leftward.
		if Enum and Enum.StatusBarFillStyle then
			pcall(positioner.SetFillStyle, positioner, Enum.StatusBarFillStyle.Reverse)
			pcall(marker.SetFillStyle, marker, Enum.StatusBarFillStyle.Reverse)
		end
		marker:ClearAllPoints()
		marker:SetPoint("RIGHT", positioner:GetStatusBarTexture(), "LEFT")
		marker:SetPoint("TOP", castbar, "TOP", 0, 0)
		marker:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		tick:ClearAllPoints()
		tick:SetPoint("TOP", marker, "TOP", 0, 0)
		tick:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
		tick:SetPoint("RIGHT", marker:GetStatusBarTexture(), "LEFT")
	else
		if Enum and Enum.StatusBarFillStyle then
			pcall(positioner.SetFillStyle, positioner, Enum.StatusBarFillStyle.Standard)
			pcall(marker.SetFillStyle, marker, Enum.StatusBarFillStyle.Standard)
		end
		marker:ClearAllPoints()
		marker:SetPoint("LEFT", positioner:GetStatusBarTexture(), "RIGHT")
		marker:SetPoint("TOP", castbar, "TOP", 0, 0)
		marker:SetPoint("BOTTOM", castbar, "BOTTOM", 0, 0)
		tick:ClearAllPoints()
		tick:SetPoint("TOP", marker, "TOP", 0, 0)
		tick:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
		tick:SetPoint("LEFT", marker:GetStatusBarTexture(), "RIGHT")
	end

	tick:Show()
	UpdateTickAlpha(castbar, ni)
end

local function HideKickTickOnCastbar(castbar)
	if castbar and castbar.vtKickTick then castbar.vtKickTick:Hide() end
end

local function HideKickTickForUnit(unit)
	local castbar = GetCastbarForUnit(unit)
	if castbar then HideKickTickOnCastbar(castbar) end
end

----------------------------------------------------------------
-- Active plate tracking + 0.2 s ticker
----------------------------------------------------------------
local activePlateUnits = {}
local castColorTicker

local function StopTicker()
	if castColorTicker then
		castColorTicker:Cancel()
		castColorTicker = nil
	end
end

local function TickBody()
	if not IsEnabled() then
		StopTicker()
		return
	end
	for unit in pairs(activePlateUnits) do
		pcall(ApplyNPColorBody, unit)
		pcall(function()
			local castbar = GetCastbarForUnit(unit)
			if not castbar or not castbar.vtKickTick then return end
			local ni = GetNotInterruptible(unit)
			if ni == nil then
				HideKickTickOnCastbar(castbar)
			else
				UpdateTickAlpha(castbar, ni)
			end
		end)
	end
	for _, unit in ipairs(UF_UNITS) do
		pcall(ApplyUFColorBody, unit)
		pcall(function()
			local castbar = GetCastbarForUnit(unit)
			if not castbar or not castbar.vtKickTick then return end
			local ni = GetNotInterruptible(unit)
			if ni == nil then
				HideKickTickOnCastbar(castbar)
			else
				UpdateTickAlpha(castbar, ni)
			end
		end)
	end
end

local function StartTickerIfNeeded()
	if castColorTicker or not next(activePlateUnits) then return end
	castColorTicker = C_Timer.NewTicker(0.2, TickBody)
end

----------------------------------------------------------------
-- Update all active plates + UF (called on SPELL_UPDATE_*)
----------------------------------------------------------------
local function UpdateAllColors()
	if not IsEnabled() then return end
	for unit in pairs(activePlateUnits) do
		pcall(ApplyNPColorBody, unit)
	end
	for _, unit in ipairs(UF_UNITS) do
		pcall(ApplyUFColorBody, unit)
	end
end

----------------------------------------------------------------
-- Event handler body
----------------------------------------------------------------
local function OnEventBody(event, unit)
	if not IsEnabled() then return end
	if event == "PLAYER_LOGIN" or event == "SPELLS_CHANGED" then
		RefreshKickAbility()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		activePlateUnits[unit] = true
		StartTickerIfNeeded()
		pcall(ApplyNPColorBody, unit)
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		activePlateUnits[unit] = nil
		if not next(activePlateUnits) then StopTicker() end
	elseif event == "UNIT_SPELLCAST_START" then
		pcall(ApplyNPColorBody, unit)
		pcall(ApplyUFColorBody, unit)
		pcall(ShowKickTickBody, unit, false)
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		pcall(ApplyNPColorBody, unit)
		pcall(ApplyUFColorBody, unit)
		pcall(ShowKickTickBody, unit, true)
	elseif event == "UNIT_SPELLCAST_INTERRUPTIBLE" or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
		pcall(ApplyNPColorBody, unit)
		pcall(ApplyUFColorBody, unit)
		pcall(function()
			local castbar = GetCastbarForUnit(unit)
			if castbar and castbar.vtKickTick then
				local ni = GetNotInterruptible(unit)
				if ni == nil then
					HideKickTickOnCastbar(castbar)
				else
					UpdateTickAlpha(castbar, ni)
				end
			end
		end)
	elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		pcall(HideKickTickForUnit, unit)
	elseif event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_USABLE" then
		UpdateAllColors()
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_LOGIN")
		ef:RegisterEvent("SPELLS_CHANGED")
		ef:RegisterEvent("NAME_PLATE_UNIT_ADDED")
		ef:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
		ef:RegisterEvent("UNIT_SPELLCAST_START")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTIBLE")
		ef:RegisterEvent("UNIT_SPELLCAST_NOT_INTERRUPTIBLE")
		ef:RegisterEvent("UNIT_SPELLCAST_STOP")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
		ef:RegisterEvent("SPELL_UPDATE_COOLDOWN")
		ef:RegisterEvent("SPELL_UPDATE_USABLE")

		ef:SetScript("OnEvent", function(_, event, unit)
			local ok, err = pcall(OnEventBody, event, unit)
			if not ok then E:Print("|cffff0000ValuTools CastColors:|r " .. tostring(err)) end
		end)
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end
		local function npDisabled()
			if not IsEnabled() then return true end
			local db = GetDB()
			return not (db and db.nameplates and db.nameplates.enable)
		end
		local function ufDisabled()
			if not IsEnabled() then return true end
			local db = GetDB()
			return not (db and db.unitframes and db.unitframes.enable)
		end
		local function tickDisabled()
			if not IsEnabled() then return true end
			local db = GetDB()
			return not (db and db.kickTick and db.kickTick.enable)
		end

		args.castColors = {
			order = 13,
			type = "group",
			name = "Cast Colors",
			args = {
				header = { order = 0, type = "header", name = "Cast Colors" },
				desc = {
					order = 1,
					type = "description",
					name = "Color enemy cast bars by interrupt state.\n"
						.. "Three states: interruptible (kick on CD), kick ready (off CD), non-interruptible.\n"
						.. "Applies to enemy nameplates and Target / Focus unit frames.\n"
						.. "Kick Tick: a line on the bar showing exactly when your kick comes off CD.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					desc = "Enable cast bar interrupt coloring.",
					get = function() return IsEnabled() and true or false end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						if not v then StopTicker() end
					end,
				},

				-- Nameplates ──────────────────────────────────────────────
				npSection = { order = 10, type = "header", name = "Enemy Nameplates" },
				npEnable = {
					order = 11,
					type = "toggle",
					name = "Enable",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.nameplates and db.nameplates.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db and db.nameplates then db.nameplates.enable = v end
					end,
				},
				npInterrupt = {
					order = 12,
					type = "color",
					name = "Interruptible",
					desc = "Cast bar color when interruptible (your kick is on cooldown).",
					disabled = npDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.nameplates
						return (s and s.interruptR) or 0.70, (s and s.interruptG) or 0.40, (s and s.interruptB) or 0.90
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.nameplates
						if s then
							s.interruptR, s.interruptG, s.interruptB = r, g, b
						end
					end,
				},
				npKickReady = {
					order = 13,
					type = "color",
					name = "Kick Ready",
					desc = "Cast bar color when interruptible and your kick is off cooldown.",
					disabled = npDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.nameplates
						return (s and s.kickReadyR) or 0.20, (s and s.kickReadyG) or 0.85, (s and s.kickReadyB) or 0.20
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.nameplates
						if s then
							s.kickReadyR, s.kickReadyG, s.kickReadyB = r, g, b
						end
					end,
				},
				npNoKick = {
					order = 14,
					type = "color",
					name = "Not Interruptible",
					desc = "Cast bar color when the spell cannot be interrupted.",
					disabled = npDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.nameplates
						return (s and s.noKickR) or 0.50, (s and s.noKickG) or 0.50, (s and s.noKickB) or 0.50
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.nameplates
						if s then
							s.noKickR, s.noKickG, s.noKickB = r, g, b
						end
					end,
				},

				-- Unit Frames ─────────────────────────────────────────────
				ufSection = { order = 20, type = "header", name = "Target / Focus Unit Frames" },
				ufEnable = {
					order = 21,
					type = "toggle",
					name = "Enable",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.unitframes and db.unitframes.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db and db.unitframes then db.unitframes.enable = v end
					end,
				},
				ufInterrupt = {
					order = 22,
					type = "color",
					name = "Interruptible",
					desc = "Cast bar color when interruptible (your kick is on cooldown).",
					disabled = ufDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.unitframes
						return (s and s.interruptR) or 0.70, (s and s.interruptG) or 0.40, (s and s.interruptB) or 0.90
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.unitframes
						if s then
							s.interruptR, s.interruptG, s.interruptB = r, g, b
						end
					end,
				},
				ufKickReady = {
					order = 23,
					type = "color",
					name = "Kick Ready",
					desc = "Cast bar color when interruptible and your kick is off cooldown.",
					disabled = ufDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.unitframes
						return (s and s.kickReadyR) or 0.20, (s and s.kickReadyG) or 0.85, (s and s.kickReadyB) or 0.20
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.unitframes
						if s then
							s.kickReadyR, s.kickReadyG, s.kickReadyB = r, g, b
						end
					end,
				},
				ufNoKick = {
					order = 24,
					type = "color",
					name = "Not Interruptible",
					desc = "Cast bar color when the spell cannot be interrupted.",
					disabled = ufDisabled,
					get = function()
						local db = GetDB()
						local s = db and db.unitframes
						return (s and s.noKickR) or 0.50, (s and s.noKickG) or 0.50, (s and s.noKickB) or 0.50
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local s = db and db.unitframes
						if s then
							s.noKickR, s.noKickG, s.noKickB = r, g, b
						end
					end,
				},

				-- Kick Tick ───────────────────────────────────────────────
				tickSection = { order = 30, type = "header", name = "Kick Tick" },
				tickDesc = {
					order = 31,
					type = "description",
					name = "Shows a colored vertical line on the cast bar marking exactly "
						.. "where your kick will come off cooldown.\n"
						.. "Visible only when the cast is interruptible and your kick is on CD.\n"
						.. "Requires UnitCastingDuration API (WoW 11.x+).\n",
				},
				tickEnable = {
					order = 32,
					type = "toggle",
					name = "Enable",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return db and db.kickTick and db.kickTick.enable
					end,
					set = function(_, v)
						local db = GetDB()
						if db and db.kickTick then db.kickTick.enable = v end
					end,
				},
				tickColor = {
					order = 33,
					type = "color",
					name = "Tick Color",
					desc = "Color of the kick-ready tick line.",
					disabled = tickDisabled,
					get = function()
						local db = GetDB()
						local k = db and db.kickTick
						return (k and k.r) or 1.0, (k and k.g) or 0.8, (k and k.b) or 0.0
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local k = db and db.kickTick
						if k then
							k.r, k.g, k.b = r, g, b
						end
					end,
				},
				tickWidth = {
					order = 34,
					type = "range",
					name = "Tick Width",
					desc = "Width of the tick line in pixels.",
					min = 1,
					max = 6,
					step = 1,
					disabled = tickDisabled,
					get = function()
						local db = GetDB()
						local k = db and db.kickTick
						return (k and k.width) or 2
					end,
					set = function(_, v)
						local db = GetDB()
						local k = db and db.kickTick
						if k then k.width = v end
					end,
				},
			},
		}
	end,
})
