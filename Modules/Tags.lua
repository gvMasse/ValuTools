local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- TruncateWhenZero is a Blizzard C API: accepts tainted numbers, returns ""
-- when the value is 0, or the plain string representation when non-zero.
-- Checking `s == ""` (two plain strings) is taint-safe.
local TruncateWhenZero = C_StringUtil and C_StringUtil.TruncateWhenZero
local ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

VT:RegisterSubModule({
	init = function()
		----------------------------------------------------------------
		-- [vt:absorbs]
		-- Like [absorbs:shortvalue] (ElvUI) but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			if not TruncateWhenZero then return end
			local s = TruncateWhenZero(UnitGetTotalAbsorbs(unit))
			if not s or s == "" then return end
			return E:AbbreviateNumbers(tonumber(s), E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- Like [healabsorbs:shortvalue] (ElvUI) but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			if not TruncateWhenZero then return end
			local s = TruncateWhenZero(UnitGetTotalHealAbsorbs(unit))
			if not s or s == "" then return end
			return E:AbbreviateNumbers(tonumber(s), E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- Like [smart-power-nosign] (ElvUI WindTools) but hidden when value = 0.
		-- Mana users: percentage without the % sign (0-100).
		-- All other power types: raw current power value.
		----------------------------------------------------------------
		E:AddTag(
			"vt:smart-power-nosign",
			"UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE",
			function(unit)
				if not TruncateWhenZero then return end
				if UnitPowerType(unit) == Enum.PowerType.Mana then
					local s = TruncateWhenZero(UnitPowerPercent(unit, nil, true, ScaleTo100))
					if not s or s == "" then return end
					return format("%d", tonumber(s))
				end
				local s = TruncateWhenZero(UnitPower(unit))
				if not s or s == "" then return end
				return s
			end
		)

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
