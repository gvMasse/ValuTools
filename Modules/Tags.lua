local E, L, V, _, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local floor = math.floor
local tostring = tostring
local UnitPower = UnitPower
local UnitPowerMax = UnitPowerMax
local UnitClass = UnitClass
local UnitGroupRolesAssigned = UnitGroupRolesAssigned

-- Absorb APIs are retail-only; bail out on Classic.
if not UnitGetTotalAbsorbs then return end -- luacheck: ignore 113

local MANA = SPELL_POWER_MANA or 0 -- luacheck: ignore 113
local RUNIC_POWER = SPELL_POWER_RUNIC_POWER or 6 -- luacheck: ignore 113

----------------------------------------------------------------
-- vt:absorbs
-- Like ElvUI's [absorbs] but hides when the value is 0.
-- UNIT_HEALTH is added as a secondary event so the tag refreshes
-- on shield consumption in instances where UNIT_ABSORB_AMOUNT_CHANGED
-- can sometimes fire late.
----------------------------------------------------------------
E:AddTag("vt:absorbs", "UNIT_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local absorb = UnitGetTotalAbsorbs(unit) or 0 -- luacheck: ignore 113
	if absorb == 0 then return end
	return E:ShortValue(absorb)
end)
E:AddTagInfo("vt:absorbs", "ValuTools", "Absorb shield amount, abbreviated. Hidden when 0.")

----------------------------------------------------------------
-- vt:healabsorbs
-- Like ElvUI's [healabsorbs] but hides when the value is 0.
----------------------------------------------------------------
E:AddTag("vt:healabsorbs", "UNIT_HEAL_ABSORB_AMOUNT_CHANGED UNIT_HEALTH", function(unit)
	local ha = UnitGetTotalHealAbsorbs(unit) or 0 -- luacheck: ignore 113
	if ha == 0 then return end
	return E:ShortValue(ha)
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
		if not max or max == 0 then return end
		return tostring(floor(UnitPower(unit, MANA) / max * 100))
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
