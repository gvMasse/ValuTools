local E, L, V, _, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local floor = math.floor
local tostring = tostring
local pcall = pcall
local UnitPower = UnitPower
local UnitPowerMax = UnitPowerMax
local UnitClass = UnitClass
local UnitGroupRolesAssigned = UnitGroupRolesAssigned

-- Absorb APIs are retail-only; bail out on Classic.
if not UnitGetTotalAbsorbs then return end -- luacheck: ignore 113

local MANA = SPELL_POWER_MANA or 0 -- luacheck: ignore 113
local RUNIC_POWER = SPELL_POWER_RUNIC_POWER or 6 -- luacheck: ignore 113

-- In WoW 12.x, values from absorb/health APIs can be "secret" (tainted) when our
-- addon was loaded through a tainted chain (Masque/AceAddon).  Rules that apply:
--   == 0 / ~= 0  → THROWS  ("attempt to compare secret number")
--   > 0          → SAFE
--   arithmetic   → may throw  (division inside E:ShortValue etc.)
-- We use `not (x > 0)` for zero-checks and pcall E:ShortValue as a safety net.

local function SafeShortValue(n)
	local ok, result = pcall(E.ShortValue, E, n)
	-- If arithmetic inside ShortValue threw on a tainted value, fall back to the
	-- raw number and let FontString:SetText convert it to a plain string.
	return ok and result or n
end

----------------------------------------------------------------
-- vt:absorbs
-- Like ElvUI's [absorbs] but hides when the value is 0.
-- UNIT_HEALTH added as fallback event for reliability in instances.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local absorb = UnitGetTotalAbsorbs(unit) -- luacheck: ignore 113
	if not (absorb and absorb > 0) then return end
	return SafeShortValue(absorb)
end)
E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield amount, abbreviated. Hidden when 0.")

----------------------------------------------------------------
-- vt:healabsorbs
-- Like ElvUI's [healabsorbs] but hides when the value is 0.
----------------------------------------------------------------
E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local ha = UnitGetTotalHealAbsorbs(unit) -- luacheck: ignore 113
	if not (ha and ha > 0) then return end
	return SafeShortValue(ha)
end)
E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb amount, abbreviated. Hidden when 0.")

----------------------------------------------------------------
-- vt:power-smart
-- Healer     → mana as an integer percent, no % sign  (e.g. "85")
-- Blood DK   → current Runic Power as integer         (e.g. "72")
-- Everyone else → nil so the text element stays blank
----------------------------------------------------------------
E:AddTag("vt:power-smart", "UNIT_POWER_FREQUENT UNIT_MAXPOWER UNIT_DISPLAYPOWER", function(unit)
	local role = UnitGroupRolesAssigned(unit)

	if role == "HEALER" then
		local max = UnitPowerMax(unit, MANA)
		if not (max and max > 0) then return end
		local ok, result = pcall(function() return tostring(floor(UnitPower(unit, MANA) / max * 100)) end)
		return ok and result or nil
	end

	if role == "TANK" then
		local _, classFile = UnitClass(unit)
		if classFile == "DEATHKNIGHT" then return tostring(UnitPower(unit, RUNIC_POWER)) end
	end
end)
E:AddTagInfo("vt:power-smart", "ValuTools", "Healer: mana as integer percent (no sign). Blood DK tank: current Runic Power. Hidden for all others.")

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
VT:RegisterSubModule({
	options = function(args)
		args.tags = {
			order = 20,
			type = "group",
			name = "Tags",
			args = {
				header = { order = 0, type = "header", name = "Custom Tags" },
				desc = {
					order = 1,
					type = "description",
					name = "ValuTools registers the following custom tags for use in ElvUI unit frames.\n\n"
						.. "|cffffd100[vt:absorbs]|r\n"
						.. "Absorb shield amount, abbreviated. Hidden when 0 — use this instead of the built-in [absorbs].\n\n"
						.. "|cffffd100[vt:healabsorbs]|r\n"
						.. "Heal absorb amount, abbreviated. Hidden when 0 — use this instead of [healabsorbs].\n\n"
						.. "|cffffd100[vt:power-smart]|r\n"
						.. "Healers: mana as integer percent, no sign (e.g. 85).\n"
						.. "Blood DK tanks: current Runic Power as integer.\n"
						.. "Everyone else: blank.\n",
				},
			},
		}
	end,
})
