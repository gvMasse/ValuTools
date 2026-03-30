local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Pre-localize hot-path APIs (ellesmereUI optimization pattern).
local EvalColor = C_CurveUtil and C_CurveUtil.EvaluateColorValueFromBoolean
local GetSpellCDDur = C_Spell and C_Spell.GetSpellCooldownDuration
local IsKnownOrInBook = C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook -- luacheck: ignore 113
local UnitCastingInfo = UnitCastingInfo -- luacheck: ignore 431
local UnitChannelInfo = UnitChannelInfo -- luacheck: ignore 431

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
	PALADIN = { 31935, 96231 },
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

	if not EvalColor then
		-- API unavailable: cannot safely branch on secret bool — return noKick gray.
		return nr, ng, nb
	end

	-- Blend: interruptible-base vs kick-ready (three-state when kick ability known).
	local blendR, blendG, blendB = ir, ig, ib
	if activeKickSpell and GetSpellCDDur then
		local cdDur = GetSpellCDDur(activeKickSpell)
		if cdDur and cdDur.IsZero then
			-- cdDur:IsZero() is a secret bool; only safe inside EvalColor.
			local kickReady = cdDur:IsZero()
			blendR = EvalColor(kickReady, kr, ir)
			blendG = EvalColor(kickReady, kg, ig)
			blendB = EvalColor(kickReady, kb, ib)
		end
	end

	-- Apply non-interruptible mask over the blend.
	local r = EvalColor(notInterruptible, nr, blendR)
	local g = EvalColor(notInterruptible, ng, blendG)
	local b = EvalColor(notInterruptible, nb, blendB)
	return r, g, b
end

----------------------------------------------------------------
-- Read notInterruptible from the unit's active cast or channel.
-- Returns nil when no cast/channel is active.
-- UnitCastingInfo: pos 8 = notInterruptible.
-- UnitChannelInfo: pos 7 = notInterruptible.
----------------------------------------------------------------
local function GetNotInterruptible(unit)
	local castName, _, _, _, _, _, _, castNI = UnitCastingInfo(unit)
	if castName ~= nil then return castNI end
	local _, _, _, _, _, _, chanNI = UnitChannelInfo(unit)
	return chanNI
end

----------------------------------------------------------------
-- Apply to nameplate cast bar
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
-- Apply to target / focus unit frame cast bar
----------------------------------------------------------------
local UF_UNITS = { "target", "focus" }
local UF_NAMES = { target = "ElvUF_Target", focus = "ElvUF_Focus" }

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
-- Active plate tracking + 0.2 s ticker (safety net for CD changes)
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
	end
	for _, unit in ipairs(UF_UNITS) do
		pcall(ApplyUFColorBody, unit)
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
-- Event handler body (named — no per-call closure allocation)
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
	elseif
		event == "UNIT_SPELLCAST_START"
		or event == "UNIT_SPELLCAST_CHANNEL_START"
		or event == "UNIT_SPELLCAST_INTERRUPTIBLE"
		or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE"
	then
		-- Both functions guard internally (NP checks GetNamePlateForUnit, UF checks UF_NAMES).
		pcall(ApplyNPColorBody, unit)
		pcall(ApplyUFColorBody, unit)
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
						.. "Applies to enemy nameplates and Target / Focus unit frames.\n",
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
			},
		}
	end,
})
