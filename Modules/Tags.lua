local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- WoW 12.x taint: UnitPower, UnitGetTotalAbsorbs etc. always return secret
-- values when called from addon code — any Lua comparison throws. The only
-- safe operation is passing them to Blizzard C functions.
--
-- C_StringUtil.TruncateWhenZero(n): Blizzard C fn that inspects the numeric
-- value of a tainted number, returns "" when 0 or a (possibly tainted) number
-- string when non-zero. No comparison needed, hide-at-zero works.
--
-- Abbreviation: TruncateWhenZero → tonumber (nil when "") → nil-guard (safe
-- because nil and tainted-number are both evaluated via truthiness only) →
-- E:AbbreviateNumbers(taintedNum) uses the global AbbreviateNumbers C fn.
--
-- Mana %: UnitPowerPercent(unit,nil,true,CurveConstants.ScaleTo100) returns
-- 0-100 float without Lua arithmetic. floor() is a C fn call (safe in
-- SecureStateDriver context); TruncateWhenZero hides at 0.

-- ── Power-type cache ──────────────────────────────────────────────────────────
-- UnitPowerType returns a plain integer (power-type enum), not secret.
-- Safe to compare; used to decide mana% vs raw value in smart-power-nosign.
local isMana = {} -- unit → true if power type is Mana

local function updPowType(unit)
	if not unit then return end
	local pt = UnitPowerType(unit)
	if issecretvalue(pt) then return end
	isMana[unit] = (pt == Enum.PowerType.Mana)
end

local cf = CreateFrame("Frame")
cf:RegisterEvent("PLAYER_ENTERING_WORLD")
cf:RegisterEvent("PLAYER_TARGET_CHANGED")
cf:RegisterEvent("PLAYER_FOCUS_CHANGED")
cf:RegisterEvent("UNIT_DISPLAYPOWER")
cf:SetScript("OnEvent", function(_, event, unit)
	if event == "PLAYER_ENTERING_WORLD" then
		updPowType("player")
		updPowType("target")
		updPowType("focus")
	elseif event == "PLAYER_TARGET_CHANGED" then
		updPowType("target")
	elseif event == "PLAYER_FOCUS_CHANGED" then
		updPowType("focus")
	elseif unit then
		updPowType(unit)
	end
end)

local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero
local CurveConstants_ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

-- Abbreviate a tainted absorb/heal-absorb value to e.g. "50k", hidden when 0.
-- tonumber("") == nil (plain nil, safe for truthiness check).
-- tonumber(taintedString) == tainted number; AbbreviateNumbers is a Blizzard C fn.
local function AbbrevOrNil(v)
	if not TruncateWhenZero then return nil end
	local num = tonumber(TruncateWhenZero(v)) -- nil when 0, tainted number when non-zero
	if not num then return nil end
	return E:AbbreviateNumbers(num, E.Abbreviate and E.Abbreviate.short)
end

----------------------------------------------------------------
-- [vt:absorbs]
-- Absorb shield value, abbreviated (e.g. "50k"), hidden when 0.
----------------------------------------------------------------
E:AddTag(
	"vt:absorbs",
	"UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
	function(unit) return AbbrevOrNil(UnitGetTotalAbsorbs(unit)) end
)

----------------------------------------------------------------
-- [vt:healabsorbs]
-- Heal absorb value, abbreviated, hidden when 0.
----------------------------------------------------------------
E:AddTag(
	"vt:healabsorbs",
	"UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
	function(unit) return AbbrevOrNil(UnitGetTotalHealAbsorbs(unit)) end
)

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana: integer % via UnitPowerPercent (no Lua arithmetic), hidden when 0.
-- Other power types: raw current value via TruncateWhenZero.
----------------------------------------------------------------
E:AddTag("vt:smart-power-nosign", "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit)
	if not TruncateWhenZero then return nil end
	if isMana[unit] then return TruncateWhenZero(floor(UnitPowerPercent(unit, nil, true, CurveConstants_ScaleTo100))) end
	return TruncateWhenZero(UnitPower(unit))
end)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield (hidden when 0).")
	E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb (hidden when 0).")
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
elseif E.TagInfo then
	E.TagInfo["vt:absorbs"] = { category = "ValuTools", description = "Absorb shield (hidden when 0)." }
	E.TagInfo["vt:healabsorbs"] = { category = "ValuTools", description = "Heal absorb (hidden when 0)." }
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
end
