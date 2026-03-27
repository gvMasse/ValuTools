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

-- UPDATE_SHAPESHIFT_FORM has no unit arg so oUF won't fire it for unit tags by
-- default. Register it as a unitless (SharedEvents) event so all frames refresh
-- when a druid (or any shapeshifter) switches form.
local ElvUF = E.oUF
if ElvUF and ElvUF.Tags and ElvUF.Tags.SharedEvents then ElvUF.Tags.SharedEvents.UPDATE_SHAPESHIFT_FORM = true end

-- AbsorbStr: zero-hides, abbreviates non-zero.
-- For tainted values we can't compare, so we route through TruncateWhenZero
-- which returns tainted "" for 0 (SetText("") = blank) or a string for non-zero.
-- AbbreviateNumbers is a safe Blizzard C fn and accepts tainted input.
local function AbsorbStr(v)
	if not v then return nil end
	if issecretvalue and issecretvalue(v) then -- luacheck: ignore 113
		-- tainted path: TruncateWhenZero gates zero (→ ""), non-zero gets formatted
		local t = TruncateWhenZero and TruncateWhenZero(v)
		if not t then return nil end
		local cfg = E.Abbreviate and E.Abbreviate.short and E.Abbreviate.short.config
		if AbbreviateNumbers and cfg then return AbbreviateNumbers(v, cfg) end -- luacheck: ignore 113
		return t
	end
	-- plain value: safe to compare
	if v == 0 then return nil end
	local cfg = E.Abbreviate and E.Abbreviate.short and E.Abbreviate.short.config
	if AbbreviateNumbers and cfg then return AbbreviateNumbers(v, cfg) end -- luacheck: ignore 113
	return TruncateWhenZero and TruncateWhenZero(v)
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
-- Mana: integer % (0-100), computed from UnitPower/UnitPowerMax to avoid the
--   0.0-1.0 fraction that UnitPowerPercent returns in WoW 12.x.
-- Other power types: raw current value via TruncateWhenZero.
-- UnitPowerType returns a plain integer — safe to compare directly.
----------------------------------------------------------------
local VT_POWER_EVENTS = "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER UPDATE_SHAPESHIFT_FORM PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED"
E:AddTag("vt:smart-power-nosign", VT_POWER_EVENTS, function(unit)
	if not TruncateWhenZero then return nil end
	if UnitPowerType(unit) == Enum.PowerType.Mana then
		local mp = UnitPower(unit)
		local mmax = UnitPowerMax(unit)
		if not mp or not mmax then return nil end
		if issecretvalue and (issecretvalue(mp) or issecretvalue(mmax)) then return nil end -- luacheck: ignore 113
		if mmax == 0 then return nil end
		return TruncateWhenZero(math.floor(mp / mmax * 100))
	end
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
