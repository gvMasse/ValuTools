local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- WoW 12.x taint — all tag functions run in a tainted context (called from
-- ElvUI/oUF's UpdateAllElements C chain). Unit API return values are tainted
-- by 'ElvUI_ValuTools'. Rules:
--   SAFE:   not/and/or, issecretvalue(), TruncateWhenZero(), AbbreviateNumbers()
--   THROWS: == != < > comparisons, arithmetic (+/-*/) on tainted values
--
-- UnitPowerType returns a plain (non-secret) integer — safe to compare.
-- UnitPowerPercent returns a 0.0–1.0 fraction in WoW 12.x (NOT 0–100).
--
-- TruncateWhenZero behaviour with tainted input:
--   plain 0   → nil   (oUF hides the tag)
--   tainted 0 → tainted ""  (SetText("") = blank, visually hidden)
--   non-zero  → tainted/plain numeric string

local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero
-- Makes UnitPowerPercent return 0-100 integer instead of 0.0-1.0 fraction.
local ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

-- UPDATE_SHAPESHIFT_FORM has no unit arg so oUF won't fire it for unit tags by
-- default. Register it as a unitless (SharedEvents) event so all frames refresh
-- when a druid (or any shapeshifter) switches form.
local ElvUF = E.oUF
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true end

-- ShortValue: short-form abbreviation (e.g. 81200 -> "81k") via ElvUI's own
-- wrapper. E:AbbreviateNumbers is secret-safe: it only calls C fns
-- (AbbreviateNumbers, BreakUpLargeNumbers) plus tonumber and and/or logic — no
-- Lua comparison or arithmetic on the value. E.Abbreviate.short is the config
-- *table* the wrapper expects (NOT E.Abbreviate.short.config, raw userdata that
-- errors as a direct AbbreviateNumbers arg).
local function ShortValue(v)
	local data = E.Abbreviate and E.Abbreviate.short
	if E.AbbreviateNumbers and data then return E:AbbreviateNumbers(v, data) end
	return v
end

-- NOTE: no numeric absorb / heal-absorb tags.
-- In 12.x absorb values are secret (even for the player), so a Lua tag can't do
-- BOTH "abbreviate (81k)" AND "hide when 0": AbbreviateNumbers turns a secret 0
-- into "0", TruncateWhenZero hides 0 but won't abbreviate, and you can't branch
-- on a secret value to combine them. EllesmereUI hits the same wall and renders
-- absorbs as the health-bar OVERLAY instead of text — do the same here (enable
-- ElvUI's unitframe absorb overlay). Kept out on purpose.

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana: integer % (0-100) via UnitPowerPercent+ScaleTo100 — avoids arithmetic
--   on tainted values (UnitPower/UnitPowerMax are tainted in the tag context).
-- Other power types: raw current value via TruncateWhenZero.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS = "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:smart-power-nosign", VT_POWER_EVENTS, function(unit)
	if not TruncateWhenZero then return nil end
	if UnitPowerType(unit) == Enum.PowerType.Mana then
		if not ScaleTo100 then return nil end
		return TruncateWhenZero(UnitPowerPercent(unit, nil, true, ScaleTo100))
	end
	return TruncateWhenZero(UnitPower(unit))
end)

----------------------------------------------------------------
-- [vt:perhp]
-- Health percent (0-100 integer), hidden when 0 (and when dead/ghost).
-- Mirrors [perhp] but routes through TruncateWhenZero so the tag blanks at 0
-- instead of showing "0". UnitHealthPercent+ScaleTo100 gives an integer % and
-- avoids arithmetic on tainted/secret health (enemy health is secret in 12.x).
-- Ghosts keep a non-zero health percent, so TruncateWhenZero won't blank them —
-- gate dead/ghost explicitly (UnitIsDeadOrGhost is a plain, safe boolean).
----------------------------------------------------------------
local VT_HP_EVENTS = "UNIT_HEALTH UNIT_MAXHEALTH PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:perhp", VT_HP_EVENTS, function(unit)
	if not TruncateWhenZero or not ScaleTo100 then return nil end
	if UnitIsDeadOrGhost(unit) then return nil end
	return TruncateWhenZero(UnitHealthPercent(unit, true, ScaleTo100))
end)

----------------------------------------------------------------
-- [vt:curhp]
-- Current health in short form (e.g. "81k"), but shows the localized "Dead"
-- label instead of 0. Mirrors [health:current:short] formatting.
-- UnitIsDeadOrGhost is a plain boolean API (safe to test); the health value is
-- abbreviated via AbbreviateNumbers (a safe C fn that accepts tainted/secret
-- input) rather than E:ShortValue, which does arithmetic that throws on secret
-- enemy health in 12.x.
----------------------------------------------------------------
E:AddTag("vt:curhp", VT_HP_EVENTS, function(unit)
	if UnitIsDeadOrGhost(unit) then return DEAD end
	return ShortValue(UnitHealth(unit))
end)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
	E:AddTagInfo("vt:perhp", "ValuTools", "Health percent (hidden when 0).")
	E:AddTagInfo("vt:curhp", "ValuTools", "Current health, short form e.g. 81k ('Dead' instead of 0).")
elseif E.TagInfo then
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign (hidden when 0); mana as %, others as raw value.",
	}
	E.TagInfo["vt:perhp"] = { category = "ValuTools", description = "Health percent (hidden when 0)." }
	E.TagInfo["vt:curhp"] = { category = "ValuTools", description = "Current health, short form e.g. 81k ('Dead' instead of 0)." }
end
