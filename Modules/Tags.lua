local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- Taint: tag functions run in oUF's call chain where unit API return values are
-- addon-tainted — any Lua comparison on them throws. Fix: pre-compute display
-- strings in the standalone cf frame (clean event context, plain values) and
-- have tag functions just do a table lookup (no API calls, no comparisons).

-- ── Power-type cache ──────────────────────────────────────────────────────────
local isMana = {} -- unit → true if power type is Mana

local function updPowType(unit)
	if not unit then return end
	local pt = UnitPowerType(unit)
	if issecretvalue(pt) then return end
	isMana[unit] = (pt == Enum.PowerType.Mana)
end

-- ── Display-value caches (formatted strings or nil = zero/hide) ───────────────
local absorbCache = {} -- unit → abbreviated absorb string, or nil
local healAbsCache = {} -- unit → abbreviated heal-absorb string, or nil
local powerCache = {} -- unit → power display string, or nil

local function updateAbsorb(unit)
	if not unit then return end
	local v = UnitGetTotalAbsorbs(unit)
	if issecretvalue(v) then return end
	if not v or v == 0 then
		absorbCache[unit] = nil
	else
		absorbCache[unit] = E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
	end
end

local function updateHealAbs(unit)
	if not unit then return end
	local v = UnitGetTotalHealAbsorbs(unit)
	if issecretvalue(v) then return end
	if not v or v == 0 then
		healAbsCache[unit] = nil
	else
		healAbsCache[unit] = E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
	end
end

local function updatePower(unit)
	if not unit then return end
	local v = UnitPower(unit)
	if issecretvalue(v) then return end
	if not v or v == 0 then
		powerCache[unit] = nil
		return
	end
	if isMana[unit] then
		local mv = UnitPowerMax(unit)
		if issecretvalue(mv) then return end
		if not mv or mv == 0 then
			powerCache[unit] = nil
			return
		end
		powerCache[unit] = format("%d", v / mv * 100)
	else
		powerCache[unit] = tostring(v)
	end
end

-- ── Event frame (clean context — unit API values are plain here) ──────────────
local cf = CreateFrame("Frame")
cf:RegisterEvent("PLAYER_ENTERING_WORLD")
cf:RegisterEvent("PLAYER_TARGET_CHANGED")
cf:RegisterEvent("PLAYER_FOCUS_CHANGED")
cf:RegisterEvent("UNIT_DISPLAYPOWER")
cf:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
cf:RegisterEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED")
cf:RegisterEvent("UNIT_POWER_FREQUENT")
cf:RegisterEvent("UNIT_MAXPOWER")
cf:SetScript("OnEvent", function(_, event, unit)
	if event == "PLAYER_ENTERING_WORLD" then
		for _, u in ipairs({ "player", "target", "focus" }) do
			updPowType(u)
			updateAbsorb(u)
			updateHealAbs(u)
			updatePower(u)
		end
	elseif event == "PLAYER_TARGET_CHANGED" then
		updPowType("target")
		updateAbsorb("target")
		updateHealAbs("target")
		updatePower("target")
	elseif event == "PLAYER_FOCUS_CHANGED" then
		updPowType("focus")
		updateAbsorb("focus")
		updateHealAbs("focus")
		updatePower("focus")
	elseif event == "UNIT_ABSORB_AMOUNT_CHANGED" and unit then
		updateAbsorb(unit)
	elseif event == "UNIT_HEAL_ABSORB_AMOUNT_CHANGED" and unit then
		updateHealAbs(unit)
	elseif event == "UNIT_DISPLAYPOWER" and unit then
		updPowType(unit)
		updatePower(unit)
	elseif (event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER") and unit then
		updatePower(unit)
	end
end)

----------------------------------------------------------------
-- [vt:absorbs]
-- Abbreviated absorb shield, hidden when 0.
-- Cache lookup only — no WoW API calls, no comparisons.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit) return absorbCache[unit] end)

----------------------------------------------------------------
-- [vt:healabsorbs]
-- Abbreviated heal absorb, hidden when 0.
----------------------------------------------------------------
E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit) return healAbsCache[unit] end)

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0. Mana: integer %, others: raw value.
----------------------------------------------------------------
E:AddTag(
	"vt:smart-power-nosign",
	"UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
	function(unit) return powerCache[unit] end
)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield (short format, hidden when 0).")
	E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb (short format, hidden when 0).")
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
elseif E.TagInfo then
	E.TagInfo["vt:absorbs"] = { category = "ValuTools", description = "Absorb shield (short format, hidden when 0)." }
	E.TagInfo["vt:healabsorbs"] = { category = "ValuTools", description = "Heal absorb (short format, hidden when 0)." }
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
end
