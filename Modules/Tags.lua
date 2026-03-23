local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- Pattern mirrors ElvUI's own absorbs tag (Shared/Tags/Tags.lua) which uses
-- `~= 0` for the zero-guard — the same pattern ElvUI ships for all users.
-- Mana % uses plain arithmetic (p / pm * 100) to avoid UnitPowerPercent /
-- CurveConstants dependencies that may not be available at tag call time.

VT:RegisterSubModule({
	init = function()
		----------------------------------------------------------------
		-- [vt:absorbs]
		-- absorbs:shortvalue but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = UnitGetTotalAbsorbs(unit) or 0
			if v ~= 0 then return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short) end
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- healabsorbs:shortvalue but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = UnitGetTotalHealAbsorbs(unit) or 0
			if v ~= 0 then return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short) end
		end)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- smart-power-nosign (WindTools) but hidden when value = 0.
		-- Mana: percentage (0-100) without the % sign.
		-- Other power types: raw current value.
		----------------------------------------------------------------
		E:AddTag(
			"vt:smart-power-nosign",
			"UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE",
			function(unit)
				local pt = UnitPowerType(unit)
				if pt ~= Enum.PowerType.Mana then
					local p = UnitPower(unit)
					if p ~= 0 then return p end
				else
					local p = UnitPower(unit)
					local pm = UnitPowerMax(unit)
					if p ~= 0 and pm ~= 0 then return format("%d", p / pm * 100) end
				end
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
