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

-- WoW 12.x taint note: from a tainted addon (loaded through Masque/AceAddon),
-- UnitGetTotalAbsorbs() returns a "secret number tainted by addon". In this state:
--   ANY comparison (==, ~=, >, <, >=, <=) → throws
--   ANY arithmetic  (+, -, *, /)           → throws
--   nil-check via `not value`              → SAFE
--   passing to C functions (SetText etc.)  → SAFE
-- We therefore nil-check only and return the raw value.
-- UnitGetTotalAbsorbs returns nil (not 0) when no shield is present in retail,
-- so `if not absorb then return end` correctly hides the element when unused.

----------------------------------------------------------------
-- vt:absorbs
-- Like ElvUI's [absorbs] but hides when no shield is present (nil return).
-- UNIT_HEALTH added as fallback event for reliability in instances.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local absorb = UnitGetTotalAbsorbs(unit) -- luacheck: ignore 113
	if not absorb then return end
	return absorb -- raw value; FontString:SetText accepts secret numbers
end)
E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield amount. Hidden when no shield is present.")

----------------------------------------------------------------
-- vt:healabsorbs
-- Like ElvUI's [healabsorbs] but hides when no heal absorb is present.
----------------------------------------------------------------
E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local ha = UnitGetTotalHealAbsorbs(unit) -- luacheck: ignore 113
	if not ha then return end
	return ha
end)
E:AddTagInfo("vt:healabsorbs", "ValuTools", "Heal absorb amount. Hidden when none present.")

----------------------------------------------------------------
-- vt:power-smart
-- Healer     → mana as an integer percent, no % sign  (e.g. "85")
-- Blood DK   → current Runic Power as integer         (e.g. "72")
-- Everyone else → nil so the text element stays blank
-- UnitPower/UnitPowerMax appear to return plain values (not secret),
-- so arithmetic is pcall-protected as a safety net.
----------------------------------------------------------------
E:AddTag("vt:power-smart", "UNIT_POWER_FREQUENT UNIT_MAXPOWER UNIT_DISPLAYPOWER", function(unit)
	local role = UnitGroupRolesAssigned(unit)

	if role == "HEALER" then
		local max = UnitPowerMax(unit, MANA)
		if not max then return end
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
						.. "Absorb shield amount. Hidden when no shield is present.\n\n"
						.. "|cffffd100[vt:healabsorbs]|r\n"
						.. "Heal absorb amount. Hidden when none present.\n\n"
						.. "|cffffd100[vt:power-smart]|r\n"
						.. "Healers: mana as integer percent, no sign (e.g. 85).\n"
						.. "Blood DK tanks: current Runic Power as integer.\n"
						.. "Everyone else: blank.\n",
				},
			},
		}
	end,
})
