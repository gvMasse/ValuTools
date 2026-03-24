local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- oUF calls tag functions from a tainted execution context (the event handler
-- frames it creates during frame setup are themselves tainted). Any Lua
-- comparison on unit API values throws ("secret value") there.
--
-- Solution: a plain CreateFrame handler runs in guaranteed-clean context and
-- populates per-unit caches with pre-formatted strings. Tag functions are pure
-- cache reads — zero Lua operations on unit API values — so they are safe to
-- call from any context. oUF drives the tag updates via its normal event system
-- and reads the already-formatted cache entry.
--
-- Timing: oUF batches events with a 100 ms waiter before calling tag functions.
-- Our plain frame fires synchronously on the same events, so the cache is
-- always populated before oUF reads it.

VT:RegisterSubModule({
	init = function()
		-- Cache: unit → formatted display string, or nil when value is zero.
		local absorbCache = {}
		local healAbsorbCache = {}
		local powerCache = {}

		-- ── Cache updaters (called only from clean OnEvent context) ──────────

		local function updAbs(unit)
			if not unit then return end
			local v = UnitGetTotalAbsorbs(unit)
			if issecretvalue(v) then return end
			local ab = E.Abbreviate and E.Abbreviate.short
			absorbCache[unit] = (v ~= 0) and E:AbbreviateNumbers(v, ab) or nil
		end

		local function updHeal(unit)
			if not unit then return end
			local v = UnitGetTotalHealAbsorbs(unit)
			if issecretvalue(v) then return end
			local ab = E.Abbreviate and E.Abbreviate.short
			healAbsorbCache[unit] = (v ~= 0) and E:AbbreviateNumbers(v, ab) or nil
		end

		local function updPow(unit)
			if not unit then return end
			local pt = UnitPowerType(unit)
			if issecretvalue(pt) then return end
			local p = UnitPower(unit)
			if issecretvalue(p) then return end
			if p == 0 then
				powerCache[unit] = nil
				return
			end
			if pt == Enum.PowerType.Mana then
				local pm = UnitPowerMax(unit)
				if issecretvalue(pm) or pm == 0 then return end
				powerCache[unit] = format("%d", p / pm * 100)
			else
				powerCache[unit] = tostring(p)
			end
		end

		local function updAll(unit)
			updAbs(unit)
			updHeal(unit)
			updPow(unit)
		end

		-- ── Plain frame: fires in clean context, populates caches ────────────
		local cf = CreateFrame("Frame")
		cf:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
		cf:RegisterEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED")
		cf:RegisterEvent("UNIT_POWER_FREQUENT")
		cf:RegisterEvent("UNIT_DISPLAYPOWER")
		cf:RegisterEvent("UNIT_MAXPOWER")
		cf:RegisterEvent("PLAYER_TARGET_CHANGED")
		cf:RegisterEvent("PLAYER_FOCUS_CHANGED")
		cf:RegisterEvent("PLAYER_ENTERING_WORLD")
		cf:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_TARGET_CHANGED" then
				updAll("target")
			elseif event == "PLAYER_FOCUS_CHANGED" then
				updAll("focus")
			elseif event == "PLAYER_ENTERING_WORLD" then
				updAll("player")
				updAll("target")
				updAll("focus")
			elseif event == "UNIT_ABSORB_AMOUNT_CHANGED" then
				updAbs(unit)
			elseif event == "UNIT_HEAL_ABSORB_AMOUNT_CHANGED" then
				updHeal(unit)
			elseif unit then
				updPow(unit)
			end
		end)

		-- ── Tags: pure cache reads, safe in any execution context ────────────

		----------------------------------------------------------------
		-- [vt:absorbs]
		-- absorbs:shortvalue but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED", function(unit) return absorbCache[unit] end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- healabsorbs:shortvalue but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag(
			"vt:healabsorbs",
			"UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
			function(unit) return healAbsorbCache[unit] end
		)

		----------------------------------------------------------------
		-- [vt:smart-power-nosign]
		-- smart-power-nosign (WindTools) but hidden when value = 0.
		-- Mana: percentage (0-100) without the % sign.
		-- Other power types: raw current value.
		----------------------------------------------------------------
		E:AddTag(
			"vt:smart-power-nosign",
			"UNIT_POWER_FREQUENT UNIT_DISPLAYPOWER UNIT_MAXPOWER PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED",
			function(unit) return powerCache[unit] end
		)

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
	end,
})
