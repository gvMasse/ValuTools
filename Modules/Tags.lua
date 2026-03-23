local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- oUF unit frames are SecureUnitButtonTemplate frames. ALL tag function calls
-- (both the initial render and event-driven updates) run in a tainted execution
-- context where any comparison on unit API return values throws.
--
-- Fix: tag functions guard with issecretvalue() and return nil silently when
-- called in tainted context. A plain CreateFrame event handler calls
-- frame:UpdateTags() from the guaranteed-clean plain-frame context immediately
-- after each relevant event, providing real display values. A ticker acts as
-- a fallback for the initial render and any missed events.

VT:RegisterSubModule({
	init = function()
		local unitFrames = {
			player = "ElvUF_Player",
			target = "ElvUF_Target",
			focus = "ElvUF_Focus",
		}

		local function ForceUpdate(unit)
			local f = unit and _G[unitFrames[unit]]
			if f and f.UpdateTags then pcall(f.UpdateTags, f) end
		end

		-- Plain frame: fires in clean context, triggers tag re-evaluation immediately.
		local cleanFrame = CreateFrame("Frame")
		cleanFrame:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
		cleanFrame:RegisterEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED")
		cleanFrame:RegisterEvent("UNIT_POWER_FREQUENT")
		cleanFrame:RegisterEvent("UNIT_DISPLAYPOWER")
		cleanFrame:RegisterEvent("UNIT_MAXPOWER")
		cleanFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
		cleanFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
		cleanFrame:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_TARGET_CHANGED" then
				ForceUpdate("target")
			elseif event == "PLAYER_FOCUS_CHANGED" then
				ForceUpdate("focus")
			elseif unit then
				ForceUpdate(unit)
			end
		end)

		-- Ticker: backup for initial display and any missed events.
		C_Timer.NewTicker(0.5, function()
			ForceUpdate("player")
			ForceUpdate("target")
			ForceUpdate("focus")
		end)

		----------------------------------------------------------------
		-- [vt:absorbs]
		-- absorbs:shortvalue but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "", function(unit)
			local v = UnitGetTotalAbsorbs(unit)
			if issecretvalue(v) then return end
			if v == 0 then return end
			return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- healabsorbs:shortvalue but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "", function(unit)
			local v = UnitGetTotalHealAbsorbs(unit)
			if issecretvalue(v) then return end
			if v == 0 then return end
			return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- smart-power-nosign (WindTools) but hidden when value = 0.
		-- Mana: percentage (0-100) without the % sign.
		-- Other power types: raw current value.
		----------------------------------------------------------------
		E:AddTag("vt:smart-power-nosign", "", function(unit)
			local pt = UnitPowerType(unit)
			if issecretvalue(pt) then return end
			local p = UnitPower(unit)
			if issecretvalue(p) then return end
			if p == 0 then return end
			if pt == Enum.PowerType.Mana then
				local pm = UnitPowerMax(unit)
				if issecretvalue(pm) then return end
				if pm == 0 then return end
				return format("%d", p / pm * 100)
			end
			return p
		end)

		----------------------------------------------------------------
		-- [vt:test]  ← DIAGNOSTIC: always returns "VT" to verify ForceUpdate works.
		-- Remove once confirmed working.
		----------------------------------------------------------------
		E:AddTag("vt:test", "", function() return "VT" end)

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
