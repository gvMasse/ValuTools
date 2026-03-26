local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- WoW 12.x taint — SecureStateDriver context (frame Show → UpdateAllElements →
-- tag fn) is the most restricted path. Only WoW-specific C fns are exempt:
--   SAFE:   TruncateWhenZero, AbbreviateNumbers, issecretvalue, E:AbbreviateNumbers
--   THROWS: floor, tonumber, format, math.*, arithmetic ops, comparisons
--
-- UnitPowerType returns a plain (non-secret) integer — safe to compare in all
-- contexts including SecureStateDriver.
--
-- TruncateWhenZero(n): returns nil when 0 (hidden); tainted number-string when
-- non-zero. Returned directly to oUF SetText — no comparison needed.

local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero

-- UPDATE_SHAPESHIFT_FORM has no unit arg so oUF won't fire it for unit tags by
-- default. Register it as a unitless (SharedEvents) event so all frames refresh
-- when a druid (or any shapeshifter) switches form.
local ElvUF = E.oUF
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true end

-- AbsorbStr: zero-hides, abbreviates non-zero via Blizzard C fns (taint-safe).
-- TruncateWhenZero returns "" (plain empty string) for zero, numeric string otherwise.
-- "" is truthy in Lua, so we must check explicitly rather than rely on `and` chaining.
-- AbbreviateNumbers(v, cfg) formats with the original value; E:AbbreviateNumbers
-- calls tonumber() internally which THROWS in SecureStateDriver context.
local function AbsorbStr(v)
	if not TruncateWhenZero then return nil end
	local t = TruncateWhenZero(v)
	if not t or t == "" then return nil end -- v is zero; hide
	local cfg = E.Abbreviate and E.Abbreviate.short and E.Abbreviate.short.config
	if AbbreviateNumbers and cfg then return AbbreviateNumbers(v, cfg) end
	return t -- fallback: plain numeric string from TruncateWhenZero
end

----------------------------------------------------------------
-- [vt:absorbs]
-- Absorb shield value, hidden when 0, abbreviated (e.g. "50k").
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit) return AbsorbStr(UnitGetTotalAbsorbs(unit)) end)

----------------------------------------------------------------
-- [vt:healabsorbs]
-- Heal absorb value, hidden when 0, abbreviated.
----------------------------------------------------------------
E:AddTag(
	"vt:healabsorbs",
	"UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
	function(unit) return AbsorbStr(UnitGetTotalHealAbsorbs(unit)) end
)

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana: integer % (0-100) via UnitPowerPercent, hidden when 0.
-- Other power types: raw current value.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS = "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:smart-power-nosign", VT_POWER_EVENTS, function(unit)
	if not TruncateWhenZero then return nil end
	if UnitPowerType(unit) == Enum.PowerType.Mana then return TruncateWhenZero(UnitPowerPercent(unit)) end
	return TruncateWhenZero(UnitPower(unit))
end)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield (hidden when 0, abbreviated).")
	E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb (hidden when 0, abbreviated).")
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
elseif E.TagInfo then
	E.TagInfo["vt:absorbs"] = { category = "ValuTools", description = "Absorb shield (hidden when 0, abbreviated)." }
	E.TagInfo["vt:healabsorbs"] = { category = "ValuTools", description = "Heal absorb (hidden when 0, abbreviated)." }
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
end
