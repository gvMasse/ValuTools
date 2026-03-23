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
		-- In WoW 12.x, ALL unit API calls made from our addon's tag functions return
		-- addon-tainted secret numbers when the call chain originated from Blizzard's
		-- SecureStateDriver (e.g. oUF frame Show on target/focus change).  Both ==
		-- and > throw on these values; the only safe check is issecretvalue().
		-- When tainted we return "" so the display is blank rather than showing "0".
		-- A subsequent clean event (UNIT_POWER_FREQUENT, PLAYER_TARGET_CHANGED, etc.)
		-- fires outside the tainted chain and fills in the correct value.

		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local absorb = UnitGetTotalAbsorbs(unit)
			if not absorb or issecretvalue(absorb) then return "" end
			if absorb == 0 then return "" end
			return E:AbbreviateNumbers(absorb, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- Like [healabsorbs:shortvalue] (ElvUI) but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local healAbsorb = UnitGetTotalHealAbsorbs(unit)
			if not healAbsorb or issecretvalue(healAbsorb) then return "" end
			if healAbsorb == 0 then return "" end
			return E:AbbreviateNumbers(healAbsorb, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- Like [smart-power-nosign] (ElvUI WindTools) but hidden when value = 0.
		-- Mana users: percentage without the % sign (0-100).
		-- All other power types: raw current power value.
		----------------------------------------------------------------
		E:AddTag(
			"vt:smart-power-nosign",
			"UNIT_DISPLAYPOWER UNIT_POWER_FREQUENT UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE",
			function(unit)
				local power = UnitPower(unit)
				if not power or issecretvalue(power) then return "" end
				if power == 0 then return "" end
				local powerType = UnitPowerType(unit)
				if issecretvalue(powerType) then return "" end
				if powerType == Enum.PowerType.Mana then
					local max = UnitPowerMax(unit)
					if not max or issecretvalue(max) or max == 0 then return "" end
					return format("%d", power / max * 100)
				end
				return tostring(power)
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
