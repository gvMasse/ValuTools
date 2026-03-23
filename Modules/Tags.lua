local E, L, V, _, G = unpack(ElvUI) -- luacheck: ignore 211/G 211/V 211/L
local VT = E:GetModule("ValuTools")

-- Tags are registered once at init and persist for the session.
-- All three tags are zero-aware: they return "" when the underlying value is 0,
-- letting ElvUI hide any surrounding color/text wrappers cleanly.
--
-- WoW 12.x taint: oUF unit frames are SecureUnitButtonTemplate frames.
-- Event callbacks on secure frames run in a tainted context, so ALL unit API
-- calls from tag functions return secret values that cannot be compared.
--
-- Solution: populate caches from plain CreateFrame() event handlers that run
-- in a clean context. Tag functions read plain Lua numbers from the caches —
-- table lookups are never tainted — and compare them safely.

local absorbCache = {} -- [unit] = number
local healAbsorbCache = {} -- [unit] = number
local powerCache = {} -- [unit] = {power, powerType, powerMax}

local function CacheAbsorbs(unit)
	if not unit then return end
	local v = UnitGetTotalAbsorbs(unit)
	if v and not issecretvalue(v) then absorbCache[unit] = v end
	local hv = UnitGetTotalHealAbsorbs(unit)
	if hv and not issecretvalue(hv) then healAbsorbCache[unit] = hv end
end

local function CachePower(unit)
	if not unit then return end
	local p = UnitPower(unit)
	if not p or issecretvalue(p) then return end
	local pt = UnitPowerType(unit)
	if issecretvalue(pt) then return end
	local pm = UnitPowerMax(unit)
	if issecretvalue(pm) then return end
	powerCache[unit] = { power = p, powerType = pt, powerMax = pm }
end

VT:RegisterSubModule({
	init = function()
		----------------------------------------------------------------
		-- Absorb cache frame (plain frame = clean context)
		----------------------------------------------------------------
		local absorbFrame = CreateFrame("Frame")
		absorbFrame:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
		absorbFrame:RegisterEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED")
		absorbFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
		absorbFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
		absorbFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
		absorbFrame:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_TARGET_CHANGED" then
				CacheAbsorbs("target")
			elseif event == "PLAYER_FOCUS_CHANGED" then
				CacheAbsorbs("focus")
			elseif event == "GROUP_ROSTER_UPDATE" then
				for i = 1, 5 do
					CacheAbsorbs("party" .. i)
				end
			elseif unit then
				CacheAbsorbs(unit)
			end
		end)

		----------------------------------------------------------------
		-- Power cache frame (plain frame = clean context)
		----------------------------------------------------------------
		local powerFrame = CreateFrame("Frame")
		powerFrame:RegisterEvent("UNIT_POWER_FREQUENT")
		powerFrame:RegisterEvent("UNIT_DISPLAYPOWER")
		powerFrame:RegisterEvent("UNIT_MAXPOWER")
		powerFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
		powerFrame:RegisterEvent("PLAYER_FOCUS_CHANGED")
		powerFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
		powerFrame:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_TARGET_CHANGED" then
				CachePower("target")
				-- Fire after all PLAYER_TARGET_CHANGED handlers so cache is fresh
				-- when ElvUI's delayed tag update runs.
				C_Timer.After(0, function()
					local f = _G.ElvUF_Target
					if f and E.UpdateTags then pcall(E.UpdateTags, E, f) end
				end)
			elseif event == "PLAYER_FOCUS_CHANGED" then
				CachePower("focus")
				C_Timer.After(0, function()
					local f = _G.ElvUF_Focus
					if f and E.UpdateTags then pcall(E.UpdateTags, E, f) end
				end)
			elseif event == "GROUP_ROSTER_UPDATE" then
				for i = 1, 5 do
					CachePower("party" .. i)
				end
			elseif unit then
				CachePower(unit)
			end
		end)

		----------------------------------------------------------------
		-- [vt:absorbs]
		-- Like [absorbs:shortvalue] (ElvUI) but hidden when absorb = 0.
		----------------------------------------------------------------
		E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = absorbCache[unit]
			if not v or v == 0 then return "" end
			return E:AbbreviateNumbers(v, E.Abbreviate and E.Abbreviate.short)
		end)

		----------------------------------------------------------------
		-- [vt:healabsorbs]
		-- Like [healabsorbs:shortvalue] (ElvUI) but hidden when value = 0.
		----------------------------------------------------------------
		E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED GROUP_ROSTER_UPDATE", function(unit)
			local v = healAbsorbCache[unit]
			if not v or v == 0 then return "" end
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
				local c = powerCache[unit]
				if not c or c.power == 0 then return "" end
				if c.powerType == Enum.PowerType.Mana then
					if c.powerMax == 0 then return "" end
					return format("%d", c.power / c.powerMax * 100)
				end
				return tostring(c.power)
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
