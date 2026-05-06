local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- UnitCastingInfo / UnitChannelInfo are NOT called from addon code:
-- they return secret values in tainted contexts (12.x), causing all arithmetic
-- and comparisons to throw even inside pcall.  Cast timing is tracked from
-- UNIT_SPELLCAST_START/CHANNEL_START events + GetSpellInfo base durations instead.

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.castColors = {
	enable = false,
	kickDownR = 0.80, kickDownG = 0.10, kickDownB = 0.10,
	kickComingR = 1.00, kickComingG = 0.55, kickComingB = 0.00,
	kickTick = {
		enable = true,
		r = 1.0, g = 0.8, b = 0.0,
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

-- Per-unit cast tracking — all plain numbers, zero secret values.
-- Populated by event handlers; ticker reads these instead of calling UnitCastingInfo.
local castActive   = {}  -- [unit] = true while cast is in flight
local castStartSec = {}  -- [unit] = GetTime() when cast started
local castEndSec   = {}  -- [unit] = estimated GetTime() when cast ends
local castIsChannel = {} -- [unit] = true if channeling

local function GetSpellBaseDuration(spellID)
	if not spellID then return 3 end
	-- castTime is a secret number in 12.x; wrap comparison + arithmetic in inner pcall.
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
		if ok and info then
			local ok2, dur = pcall(function()
				if info.castTime and info.castTime > 0 then return info.castTime / 1000 end
			end)
			if ok2 and dur then return dur end
		end
	end
	if GetSpellInfo then
		local ok, _, _, _, ct = pcall(GetSpellInfo, spellID)
		if ok and ct then
			local ok2, dur = pcall(function()
				if ct > 0 then return ct / 1000 end
			end)
			if ok2 and dur then return dur end
		end
	end
	return nil  -- unknown; caller treats as duration-unknown cast
end

local function RecordCastStart(unit, spellID, isChannel)
	local dur = GetSpellBaseDuration(spellID)  -- may be nil if castTime is secret
	local now = GetTime() -- luacheck: ignore 113
	castActive[unit]    = true
	castStartSec[unit]  = now
	castEndSec[unit]    = dur and (now + dur) or nil  -- nil = active cast, unknown duration
	castIsChannel[unit] = isChannel
end

local function RecordCastEnd(unit)
	castActive[unit]    = false
	castStartSec[unit]  = nil
	castEndSec[unit]    = nil
	castIsChannel[unit] = nil
end

-- Returns (isChannel, startSec, endSec) for an active cast.
-- startSec == nil means no cast.  endSec == nil means duration unknown (still active).
local function GetCastInfo(unit)
	if not castActive[unit] then return nil, nil, nil end
	local endSec = castEndSec[unit]
	local now = GetTime() -- luacheck: ignore 113
	if endSec and now >= endSec then
		-- Estimated duration elapsed with no STOP event — treat as expired.
		castActive[unit] = false
		return nil, nil, nil
	end
	return castIsChannel[unit], castStartSec[unit] or now, endSec
end

----------------------------------------------------------------
-- Kick abilities by class + base cooldowns for event-based tracking.
-- GetSpellCooldown returns secret values (arithmetic throws even inside pcall),
-- so we track kick state by recording when the player casts their kick and
-- decrementing with plain GetTime() arithmetic — no secret values needed.
----------------------------------------------------------------
local KICK_SPELLS = {
	DEATHKNIGHT = { 47528 },
	DEMONHUNTER = { 183752 },
	DRUID       = { 38675, 78675, 106839 },
	EVOKER      = { 351338 },
	HUNTER      = { 187707, 147362 },
	MAGE        = { 2139 },
	MONK        = { 116705 },
	PALADIN     = { 96231 },
	PRIEST      = { 15487 },
	ROGUE       = { 1766 },
	SHAMAN      = { 57994 },
	WARLOCK     = { 19647, 89766, 119910, 132409 },
	WARRIOR     = { 6552 },
}

-- Seconds before kick CD expires to show "kick coming" color when cast duration is
-- unavailable (castTime is a restricted value in 12.x, making castRem always nil).
local KICK_COMING_WINDOW = 3.0

-- Approximate base CDs in seconds (without haste). Close enough for the tick indicator.
local KICK_BASE_CD = {
	[47528]  = 15, [183752] = 15, [38675]  = 15, [78675]  = 15, [106839] = 15,
	[351338] = 40, [187707] = 15, [147362] = 24, [2139]   = 24, [116705] = 15,
	[96231]  = 15, [15487]  = 45, [1766]   = 15, [57994]  = 12,
	[19647]  = 24, [89766]  = 24, [119910] = 24, [132409] = 24, [6552]   = 15,
}

local activeKickSpell
local kickCooldownEndTime = 0  -- 0 = ready; set to GetTime()+CD when kick is cast

-- Returns (isReady, remaining) — all plain GetTime() math, zero secret values.
local function GetKickState()
	if not activeKickSpell then return nil, nil end
	if kickCooldownEndTime == 0 then return true, 0 end
	local remaining = kickCooldownEndTime - GetTime() -- luacheck: ignore 113
	if remaining <= 0 then
		kickCooldownEndTime = 0
		return true, 0
	end
	return false, remaining
end

-- Set activeKickSpell from the class table. All specs have their class interrupt,
-- so we don't need to verify via IsSpellKnown (which returns unreliable values in 12.x).
-- UNIT_SPELLCAST_SUCCEEDED will update to the exact spell ID when they actually kick.
local function RefreshKickAbility()
	local playerClass = UnitClassBase("player") -- luacheck: ignore 113
	local classKicks = KICK_SPELLS[playerClass]
	activeKickSpell = classKicks and classKicks[1] or nil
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
-- Per-castbar color override.
-- The hook re-applies our color immediately when ElvUI overwrites it,
-- so there is no visible flicker even if ElvUI calls SetStatusBarColor every frame.
----------------------------------------------------------------
local function HookCastbarIfNeeded(castbar)
	if castbar._vtHooked then return end
	castbar._vtHooked = true
	castbar._vtBaseR, castbar._vtBaseG, castbar._vtBaseB = 1, 1, 1
	castbar._vtApplying = false
	hooksecurefunc(castbar, "SetStatusBarColor", function(self, r, g, b)
		if self._vtApplying then return end
		if self._vtHasOverride then
			-- ElvUI is trying to overwrite our color — put it back immediately.
			self._vtApplying = true
			self:SetStatusBarColor(self._vtOverrideR, self._vtOverrideG, self._vtOverrideB)
			self._vtApplying = false
		else
			-- No active override; track ElvUI's color so we can restore it later.
			self._vtBaseR, self._vtBaseG, self._vtBaseB = r, g, b
		end
	end)
end

local function SetCastbarColor(castbar, r, g, b)
	HookCastbarIfNeeded(castbar)
	castbar._vtOverrideR, castbar._vtOverrideG, castbar._vtOverrideB = r, g, b
	castbar._vtHasOverride = true
	castbar._vtApplying = true
	castbar:SetStatusBarColor(r, g, b)
	castbar._vtApplying = false
end

local function ClearCastbarColor(castbar)
	if not castbar._vtHasOverride then return end
	castbar._vtHasOverride = false
	castbar._vtApplying = true
	castbar:SetStatusBarColor(castbar._vtBaseR or 1, castbar._vtBaseG or 1, castbar._vtBaseB or 1)
	castbar._vtApplying = false
end

----------------------------------------------------------------
-- Kick tick — vertical line showing where kick comes off CD.
----------------------------------------------------------------
local function EnsureTickFrames(castbar)
	if castbar.vtKickTick then return end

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

local function HideTickOnCastbar(castbar)
	if castbar.vtKickTick then castbar.vtKickTick:Hide() end
end

local function UpdateTickPosition(castbar, unit, isChannel, startSec, endSec, kickRemaining)
	local db = GetDB()
	local ktdb = db and db.kickTick
	if not ktdb or not ktdb.enable then HideTickOnCastbar(castbar); return end

	local barW = castbar:GetWidth()
	local barH = castbar:GetHeight()
	if barW <= 0 then HideTickOnCastbar(castbar); return end

	EnsureTickFrames(castbar)

	local positioner = castbar.vtKickPositioner
	local marker     = castbar.vtKickMarker
	local tick       = castbar.vtKickTick

	tick:SetColorTexture(ktdb.r or 1.0, ktdb.g or 0.8, ktdb.b or 0.0, 1)
	tick:SetWidth(ktdb.width or 2)

	local totalDur = endSec - startSec
	local elapsed  = GetTime() - startSec -- luacheck: ignore 113

	positioner:SetSize(barW, barH)
	marker:SetSize(barW, barH)
	positioner:SetMinMaxValues(0, totalDur)
	marker:SetMinMaxValues(0, totalDur)
	positioner:SetValue(elapsed)
	marker:SetValue(kickRemaining or 0)

	if isChannel then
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
end

----------------------------------------------------------------
-- Core update — apply correct color + tick state for one castbar.
-- Called from ticker every 0.2s and from cast-start hooks.
----------------------------------------------------------------
local function UpdateCastbar(castbar, unit)
	local db = GetDB()
	if not db or not db.enable then
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	local isChannel, startSec, endSec = GetCastInfo(unit)
	if not startSec then
		-- No active cast.
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	if not activeKickSpell then
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	local kickReady, kickRemaining = GetKickState()
	if kickReady == nil then
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	if kickReady then
		-- Kick is ready: no override.
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	-- endSec is nil when cast duration is unknown (castTime was a secret value).
	-- In that case we cannot compare kick remaining vs cast remaining, so we
	-- conservatively show kickDown only — never a false kickComing.
	local castRem = endSec and (endSec - GetTime()) or nil -- luacheck: ignore 113
	if castRem and castRem <= 0 then
		ClearCastbarColor(castbar)
		HideTickOnCastbar(castbar)
		return
	end

	if castRem and kickRemaining and kickRemaining < castRem then
		-- Precise: kick comes off CD before cast ends.
		SetCastbarColor(castbar, db.kickComingR or 1, db.kickComingG or 0.55, db.kickComingB or 0)
		UpdateTickPosition(castbar, unit, isChannel, startSec, endSec, kickRemaining)
	elseif kickRemaining and kickRemaining <= KICK_COMING_WINDOW then
		-- Kick expires soon — show "coming" color even if it won't make this exact cast.
		-- Also covers the castRem=nil case (castTime restricted in 12.x).
		SetCastbarColor(castbar, db.kickComingR or 1, db.kickComingG or 0.55, db.kickComingB or 0)
		HideTickOnCastbar(castbar)
	else
		-- Kick on CD, won't come up in time (or duration unknown): kickDown color.
		SetCastbarColor(castbar, db.kickDownR or 0.8, db.kickDownG or 0.1, db.kickDownB or 0.1)
		HideTickOnCastbar(castbar)
	end
end

local function ResetCastbar(castbar)
	if not castbar then return end
	ClearCastbarColor(castbar)
	HideTickOnCastbar(castbar)
end

local function ResetCastbarForUnit(unit)
	ResetCastbar(GetCastbarForUnit(unit))
end

----------------------------------------------------------------
-- Active plate tracking + 0.2s ticker
----------------------------------------------------------------
local activePlateUnits = {}
local castColorTicker

local function StopTicker()
	if castColorTicker then castColorTicker:Cancel(); castColorTicker = nil end
end

local function TickBody()
	if not IsEnabled() then StopTicker(); return end
	for unit in pairs(activePlateUnits) do
		pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
	end
	for _, unit in ipairs(UF_UNITS) do
		pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
	end
end

local function StartTickerIfNeeded()
	if castColorTicker then return end
	if not IsEnabled() then return end
	castColorTicker = C_Timer.NewTicker(0.2, TickBody)
end

----------------------------------------------------------------
-- Event handler
----------------------------------------------------------------
local function OnEventBody(event, unit, ...)
	if not IsEnabled() then return end
	if event == "PLAYER_LOGIN" then
		kickCooldownEndTime = 0
		RefreshKickAbility()
		StartTickerIfNeeded()
	elseif event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_FOCUS_CHANGED" then
		StartTickerIfNeeded()
	elseif event == "NAME_PLATE_UNIT_ADDED" then
		activePlateUnits[unit] = true
		StartTickerIfNeeded()
	elseif event == "NAME_PLATE_UNIT_REMOVED" then
		activePlateUnits[unit] = nil
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		-- Auto-discover the player's kick and start CD tracking.
		-- Do NOT gate on activeKickSpell — if IsSpellKnown APIs fail in 12.x,
		-- activeKickSpell may be nil even though the player has their interrupt.
		-- Matching the cast spellID against KICK_BASE_CD is the reliable source of truth.
		if unit == "player" then
			local _, spellID = ...
			if spellID and KICK_BASE_CD[spellID] then
				activeKickSpell = spellID
				kickCooldownEndTime = GetTime() + (KICK_BASE_CD[spellID] or 15) -- luacheck: ignore 113
			end
		end
	elseif event == "UNIT_SPELLCAST_START" then
		local _, spellID = ...
		RecordCastStart(unit, spellID, false)
		pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
	elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
		local _, spellID = ...
		RecordCastStart(unit, spellID, true)
		pcall(function()
			local cb = GetCastbarForUnit(unit)
			if cb then UpdateCastbar(cb, unit) end
		end)
	elseif event == "UNIT_SPELLCAST_STOP"
		or event == "UNIT_SPELLCAST_INTERRUPTED"
		or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
		RecordCastEnd(unit)
		pcall(ResetCastbarForUnit, unit)
	elseif event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_USABLE" then
		for u in pairs(activePlateUnits) do
			pcall(function()
				local cb = GetCastbarForUnit(u)
				if cb then UpdateCastbar(cb, u) end
			end)
		end
		for _, u in ipairs(UF_UNITS) do
			pcall(function()
				local cb = GetCastbarForUnit(u)
				if cb then UpdateCastbar(cb, u) end
			end)
		end
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_LOGIN")
		ef:RegisterEvent("PLAYER_TARGET_CHANGED")
		ef:RegisterEvent("PLAYER_FOCUS_CHANGED")
		ef:RegisterEvent("NAME_PLATE_UNIT_ADDED")
		ef:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
		-- UNIT_SPELLCAST_SUCCEEDED is a unit event; RegisterUnitEvent ensures it fires
		-- for "player" in 12.x where general RegisterEvent may skip the player unit.
		ef:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
		ef:RegisterEvent("UNIT_SPELLCAST_START")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
		ef:RegisterEvent("UNIT_SPELLCAST_STOP")
		ef:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
		ef:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
		ef:RegisterEvent("SPELL_UPDATE_COOLDOWN")
		ef:RegisterEvent("SPELL_UPDATE_USABLE")

		ef:SetScript("OnEvent", function(_, event, ...)
			local ok, err = pcall(OnEventBody, event, ...)
			if not ok then E:Print("|cffff0000ValuTools CastColors:|r " .. tostring(err)) end
		end)

		-- Hook ElvUI PostCast so our color fires AFTER ElvUI colors the bar.
		-- These are UF module methods; hook receives (castbar, unit).
		local UF_mod = E:GetModule("UnitFrames")
		if UF_mod then
			local function HookUFMethod(name, fn)
				if type(UF_mod[name]) == "function" then
					hooksecurefunc(UF_mod, name, fn)
				end
			end
			HookUFMethod("PostCastStart", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				pcall(UpdateCastbar, castbar, unit)
			end)
			HookUFMethod("PostCastChannelStart", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				pcall(UpdateCastbar, castbar, unit)
			end)
			HookUFMethod("PostCastStop", function(castbar, unit)
				if not IsEnabled() then return end
				if unit ~= "target" and unit ~= "focus" then return end
				pcall(ResetCastbar, castbar)
			end)
		end

		-- Hook NP Castbar_CheckInterrupt (fires when ElvUI re-evaluates interruptibility).
		-- Receives (castbar, unit) directly.
		local NP_mod = E:GetModule("NamePlates", true)
		if NP_mod and NP_mod.Castbar_CheckInterrupt then
			hooksecurefunc(NP_mod, "Castbar_CheckInterrupt", function(castbar, unit)
				if not IsEnabled() then return end
				pcall(UpdateCastbar, castbar, unit)
			end)
		end
	end,

	options = function(args)
		local function isDisabled() return not IsEnabled() end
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
					name = "Colors enemy cast bars based on your kick cooldown state.\n"
						.. "Applies to enemy nameplates and Target / Focus unit frames.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return IsEnabled() and true or false end,
					set = function(_, v)
						local db = GetDB()
						if db then db.enable = v end
						if v then
							RefreshKickAbility(true)
							StartTickerIfNeeded()
						else
							StopTicker()
						end
					end,
				},

				colorSection = { order = 10, type = "header", name = "Bar Colors" },
				kickDownColor = {
					order = 11,
					type = "color",
					name = "Kick Down",
					desc = "Cast bar color when your kick is on cooldown (won't be ready before cast ends).",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.kickDownR) or 0.80,
						       (db and db.kickDownG) or 0.10,
						       (db and db.kickDownB) or 0.10
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						if db then db.kickDownR, db.kickDownG, db.kickDownB = r, g, b end
					end,
				},
				kickComingColor = {
					order = 12,
					type = "color",
					name = "Kick Coming",
					desc = "Cast bar color when your kick will come off cooldown before the cast ends. Shown alongside the kick tick.",
					disabled = isDisabled,
					get = function()
						local db = GetDB()
						return (db and db.kickComingR) or 1.00,
						       (db and db.kickComingG) or 0.55,
						       (db and db.kickComingB) or 0.00
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						if db then db.kickComingR, db.kickComingG, db.kickComingB = r, g, b end
					end,
				},

				tickSection = { order = 20, type = "header", name = "Kick Tick" },
				tickDesc = {
					order = 21,
					type = "description",
					name = "A vertical line on the cast bar marking when your kick comes off cooldown.\n"
						.. "Only visible when kick will be ready before the cast ends.\n",
				},
				tickEnable = {
					order = 22,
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
					order = 23,
					type = "color",
					name = "Tick Color",
					disabled = tickDisabled,
					get = function()
						local db = GetDB()
						local k = db and db.kickTick
						return (k and k.r) or 1.0, (k and k.g) or 0.8, (k and k.b) or 0.0
					end,
					set = function(_, r, g, b)
						local db = GetDB()
						local k = db and db.kickTick
						if k then k.r, k.g, k.b = r, g, b end
					end,
				},
				tickWidth = {
					order = 24,
					type = "range",
					name = "Tick Width",
					min = 1, max = 6, step = 1,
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
				debugHeader = { order = 98, type = "header", name = "Debug" },
				debugState = {
					order = 99,
					type = "execute",
					name = "Print State",
					desc = "Print kick tracking state to chat.",
					func = function()
						local kick = activeKickSpell and tostring(activeKickSpell) or "nil"
						local cd = kickCooldownEndTime > 0 and string.format("%.1fs", kickCooldownEndTime - GetTime()) or "ready" -- luacheck: ignore 113
						local ticker = castColorTicker and "running" or "stopped"
						local cb = GetCastbarForUnit("target")
						local tCast = castActive["target"] and string.format("%.1fs rem", (castEndSec["target"] or 0) - GetTime()) or "none" -- luacheck: ignore 113
						E:Print("CastColors: kick=" .. kick .. " cd=" .. cd .. " ticker=" .. ticker .. " targetCB=" .. tostring(cb ~= nil) .. " targetCast=" .. tCast)
					end,
				},
			},
		}
	end,
})
