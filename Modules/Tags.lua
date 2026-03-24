local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L

-- Tags must be registered at FILE LOAD TIME (before PLAYER_LOGIN) so that when
-- ElvUI creates unit frames during PLAYER_LOGIN, our tagFuncs and tagEvents are
-- already set. If E:AddTag runs after Tag(frame, fs, ts), oUF's broken
-- RefreshEvents (passes self=oUF.Tags as the frame arg) silently fails to
-- register our events for existing font strings.
--
-- C_StringUtil.TruncateWhenZero accepts tainted/secret values (WoW 12.x) and
-- returns a plain string: "" when value is 0, numeric string otherwise. This
-- allows safe zero-detection without Lua comparisons on secret values.

-- ── Power-type cache (mana vs non-mana) ──────────────────────────────────────
-- Populated from clean non-combat events (PLAYER_ENTERING_WORLD, target/focus
-- changes, UNIT_DISPLAYPOWER). issecretvalue() guards the UnitPowerType call.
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

-- Taint-safe zero-detection barrier (nil-guarded in case API is unavailable).
local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero

----------------------------------------------------------------
-- [vt:absorbs]
-- absorbs:shortvalue but hidden when absorb = 0.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit)
	if not TruncateWhenZero then return nil end
	local s = TruncateWhenZero(UnitGetTotalAbsorbs(unit))
	if not s or s == "" then return nil end
	local n = tonumber(s)
	if not n then return nil end
	return E:AbbreviateNumbers(n, E.Abbreviate and E.Abbreviate.short)
end)

----------------------------------------------------------------
-- [vt:healabsorbs]
-- healabsorbs:shortvalue but hidden when value = 0.
----------------------------------------------------------------
E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit)
	if not TruncateWhenZero then return nil end
	local s = TruncateWhenZero(UnitGetTotalHealAbsorbs(unit))
	if not s or s == "" then return nil end
	local n = tonumber(s)
	if not n then return nil end
	return E:AbbreviateNumbers(n, E.Abbreviate and E.Abbreviate.short)
end)

----------------------------------------------------------------
-- [vt:smart-power-nosign]
-- smart-power-nosign (WindTools) but hidden when value = 0.
-- Mana: percentage (0-100) without the % sign.
-- Other power types: raw current value.
----------------------------------------------------------------
E:AddTag("vt:smart-power-nosign", "UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit)
	if not TruncateWhenZero then return nil end
	local s = TruncateWhenZero(UnitPower(unit))
	if not s or s == "" then return nil end
	local p = tonumber(s)
	if not p then return nil end
	if isMana[unit] then
		local ms = TruncateWhenZero(UnitPowerMax(unit))
		local m = tonumber(ms)
		if not m or m == 0 then return nil end
		return format("%d", p / m * 100)
	end
	return tostring(p)
end)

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
