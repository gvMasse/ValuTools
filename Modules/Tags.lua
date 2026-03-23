local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- issecretvalue(v) detects tainted values before any comparison is attempted.
-- In the initial render (SecureStateDriver context) unit APIs return secret values;
-- we bail out silently. On all subsequent event-driven updates the values are
-- plain, so the == 0 comparison is safe and zero-hiding works correctly.
local ScaleTo100 = CurveConstants and CurveConstants.ScaleTo100

VT:RegisterSubModule({
	init = function()
		----------------------------------------------------------------
		-- [vt:absorbs]
		-- Like [absorbs:shortvalue] (ElvUI) but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = UnitGetTotalAbsorbs(unit)
			if issecretvalue(v) then return end
			if v == 0 then return end
			return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- Like [healabsorbs:shortvalue] (ElvUI) but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = UnitGetTotalHealAbsorbs(unit)
			if issecretvalue(v) then return end
			if v == 0 then return end
			return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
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
				local pt = UnitPowerType(unit)
				if issecretvalue(pt) then return end
				if pt == Enum.PowerType.Mana then
					local pct = UnitPowerPercent(unit, nil, true, ScaleTo100)
					if issecretvalue(pct) then return end
					if pct == 0 then return end
					return format("%d", pct)
				end
				local p = UnitPower(unit)
				if issecretvalue(p) then return end
				if p == 0 then return end
				return p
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
