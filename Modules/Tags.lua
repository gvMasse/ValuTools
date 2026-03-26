local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set.
--
-- WoW 12.x taint: our tag functions run in ValuTools' tainted context when called
-- from ElvUI's UpdateAllElements/ConfigureFrame chain. Values from Blizzard APIs
-- (UnitGetTotalAbsorbs, UnitPower, UnitPowerPercent) are tainted by ValuTools.
-- Comparisons and arithmetic on tainted values throw errors.
--
-- Tainted path: use issecretvalue() guard + TruncateWhenZero() for zero-gating.
--   TruncateWhenZero(plain 0)   → nil   (oUF hides tag)
--   TruncateWhenZero(tainted 0) → tainted ""  (SetText("") = blank, visually hidden)
--   TruncateWhenZero(non-zero)  → numeric string
-- Plain path (normal events): use the same logic as ElvUI's equivalent tags.
--
-- UnitPowerType returns a plain integer — safe to compare in all contexts.
-- UnitPowerPercent(u, nil, true, ScaleTo100) returns 0–100 (not 0–1 fraction).

local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero
local ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

-- UPDATE_SHAPESHIFT_FORM has no unit arg so oUF won't fire it for unit tags by
-- default. Register it as a unitless (SharedEvents) event so all frames refresh
-- when a druid (or any shapeshifter) switches form.
local ElvUF = E.oUF
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true end

-- AbsorbStr: zero-hides and abbreviates absorb values for both plain and tainted contexts.
-- UnitGetTotalAbsorbs is always tainted (ValuTools context), so we cannot use
-- comparisons or E:ShortValue directly.
--
-- Zero-gate via TruncateWhenZero + string.byte:
--   plain  0  → TruncateWhenZero → nil        → `not t` = true  → hide ✓
--   tainted 0 → TruncateWhenZero → tainted ""  → string.byte("",1) = nil → hide ✓
--   non-zero  → TruncateWhenZero → string      → string.byte(s,1) = num  → show ✓
-- Then AbbreviateNumbers(v, cfg) formats the non-zero value (safe Blizzard C fn,
-- accepts tainted input).
local function AbsorbStr(v)
	if not v then return nil end
	if not TruncateWhenZero then return nil end
	local t = TruncateWhenZero(v)
	if not t then return nil end -- plain 0 → nil
	if not string.byte(t, 1) then return nil end -- tainted 0 → tainted ""
	local cfg = E.Abbreviate and E.Abbreviate.short and E.Abbreviate.short.config
	if AbbreviateNumbers and cfg then return AbbreviateNumbers(v, cfg) end -- luacheck: ignore 113
	return t
end

----------------------------------------------------------------
-- [vt:absorbs]
-- Absorb shield value, hidden when 0, abbreviated (e.g. "50k").
-- Mirrors ElvUI's [absorbs] tag body + hide-zero condition.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit) return AbsorbStr(UnitGetTotalAbsorbs(unit)) end)

----------------------------------------------------------------
-- [vt:healabsorbs]
-- Heal absorb value, hidden when 0, abbreviated.
-- Mirrors ElvUI's [healabsorbs] tag body + hide-zero condition.
----------------------------------------------------------------
E:AddTag(
	"vt:healabsorbs",
	"UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
	function(unit) return AbsorbStr(UnitGetTotalHealAbsorbs(unit)) end
)

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- Power value, hidden when 0.
-- Mana  → perpp  style: integer % via UnitPowerPercent(…ScaleTo100) — hides at 0 and 100%.
-- Other → currpp style: raw current value via UnitPower — hides at 0.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS = "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:smart-power-nosign", VT_POWER_EVENTS, function(unit)
	local powerType = UnitPowerType(unit)
	if powerType == Enum.PowerType.Mana then
		-- perpp path: UnitPowerPercent with ScaleTo100 → 0–100 float
		local pct = UnitPowerPercent(unit, nil, true, ScaleTo100)
		if not pct then return nil end
		if issecretvalue and issecretvalue(pct) then -- luacheck: ignore 113
			return TruncateWhenZero and TruncateWhenZero(pct)
		end
		if pct == 0 or pct == 100 then return nil end
		return string.format("%d", pct)
	end
	-- currpp path: raw current power
	local cur = UnitPower(unit, powerType)
	if not cur then return nil end
	if issecretvalue and issecretvalue(cur) then -- luacheck: ignore 113
		return TruncateWhenZero and TruncateWhenZero(cur)
	end
	if cur == 0 then return nil end
	return E:ShortValue(cur)
end)

-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
if E.AddTagInfo then
	E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield (hidden when 0, abbreviated).")
	E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb (hidden when 0, abbreviated).")
	E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign, hidden when 0; mana as %, others as raw value.")
elseif E.TagInfo then
	E.TagInfo["vt:absorbs"] = { category = "ValuTools", description = "Absorb shield (hidden when 0, abbreviated)." }
	E.TagInfo["vt:healabsorbs"] = { category = "ValuTools", description = "Heal absorb (hidden when 0, abbreviated)." }
	E.TagInfo["vt:smart-power-nosign"] = {
		category = "ValuTools",
		description = "Power value without sign, hidden when 0; mana as %, others as raw value.",
	}
end
