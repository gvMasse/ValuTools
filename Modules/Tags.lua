local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- Tags are registered once at init and persist for the session.
-- All three tags are zero-aware: they return "" when the underlying value is 0,
-- letting ElvUI hide any surrounding color/text wrappers cleanly.

VT:RegisterSubModule({
	init = function()
		----------------------------------------------------------------
		-- [vt:absorbs]
		-- Like [absorbs:shortvalue] (ElvUI) but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED", function(unit)
			local absorb = UnitGetTotalAbsorbs(unit)
			-- Use EvalBool(v > 0) instead of v == 0: the > operator on secret numbers
			-- returns a secret boolean (no throw), EvalBool converts it to a plain bool.
			if not absorb or EvalBool(absorb > 0, false, true) then return "" end
			return E:AbbreviateNumbers(absorb, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- Like [healabsorbs:shortvalue] (ElvUI) but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED", function(unit)
			local healAbsorb = UnitGetTotalHealAbsorbs(unit)
			if not healAbsorb or EvalBool(healAbsorb > 0, false, true) then return "" end
			return E:AbbreviateNumbers(healAbsorb, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- Like [smart-power-nosign] (ElvUI WindTools) but hidden when value = 0.
		-- Mana users: percentage without the % sign (0-100).
		-- All other power types: raw current power value.
		----------------------------------------------------------------
		E:AddTag("vt:smart-power-nosign", "UNIT_DISPLAYPOWER UNIT_POWER_FREQUENT UNIT_MAXPOWER", function(unit)
			local power = UnitPower(unit)
			if EvalBool(power > 0, false, true) then return "" end
			if UnitPowerType(unit) == Enum.PowerType.Mana then
				local max = UnitPowerMax(unit)
				if EvalBool(max > 0, false, true) then return "" end
				return format("%d", power / max * 100)
			end
			return tostring(power)
		end)

		-- Register tag metadata so the tags appear in ElvUI's tag selector UI.
		if E.AddTagInfo then
			E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield (short format, hidden when 0).")
			E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb (short format, hidden when 0).")
			E:AddTagInfo("vt:smart-power-nosign", "ValuTools", "Power value without sign (hidden when 0); mana as %, others as raw value.")
		elseif E.TagInfo then
			E.TagInfo["vt:absorbs"] = { category = "ValuTools", description = "Absorb shield (short format, hidden when 0)." }
			E.TagInfo["vt:healabsorbs"] = { category = "ValuTools", description = "Heal absorb (short format, hidden when 0)." }
			E.TagInfo["vt:smart-power-nosign"] =
				{ category = "ValuTools", description = "Power value without sign (hidden when 0); mana as %, others as raw value." }
		end
	end,
})
