local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Interrupts of patch 12.1.5 and the cooldown each one has for a given player. Pure data and
-- lookups: nothing is registered here. `specs` limits a kick to those specializations (nil = every
-- spec of the class), `main` marks the class's usual kick when nothing more is known, `pet` and
-- `sacrifice` are the warlock variants, `tracked = false` keeps a spell out of everything.
local KD = {}
VT.KickData = KD

local INTERRUPTS = {
	[1766] = { class = "ROGUE", cd = 15, main = true }, -- Kick
	[2139] = { class = "MAGE", cd = 25, main = true }, -- Counterspell
	[6552] = { class = "WARRIOR", cd = 15, main = true }, -- Pummel
	[15487] = { class = "PRIEST", cd = 30, specs = { [258] = true }, main = true }, -- Silence (Shadow)
	[19647] = { class = "WARLOCK", cd = 24, pet = "Felhunter", main = true }, -- Spell Lock (Felhunter)
	[89766] = { class = "WARLOCK", cd = 30, pet = "Felguard" }, -- Axe Toss (Felguard)
	[132409] = { class = "WARLOCK", cd = 24, sacrifice = true }, -- Spell Lock (Grimoire of Sacrifice)
	[47528] = { class = "DEATHKNIGHT", cd = 15, main = true }, -- Mind Freeze
	[57994] = { class = "SHAMAN", cd = 12, main = true }, -- Wind Shear
	[78675] = { class = "DRUID", cd = 60, specs = { [102] = true } }, -- Solar Beam (Balance)
	[106839] = { class = "DRUID", cd = 15, specs = { [103] = true, [104] = true }, main = true }, -- Skull Bash (Feral, Guardian)
	[96231] = { class = "PALADIN", cd = 15, specs = { [66] = true, [70] = true }, main = true }, -- Rebuke (Protection, Retribution)
	[116705] = { class = "MONK", cd = 15, specs = { [268] = true, [269] = true }, main = true }, -- Spear Hand Strike (Brewmaster, Windwalker)
	[147362] = { class = "HUNTER", cd = 24, specs = { [253] = true, [254] = true }, main = true }, -- Counter Shot (Beast Mastery, Marksmanship)
	[187707] = { class = "HUNTER", cd = 15, specs = { [255] = true } }, -- Muzzle (Survival)
	[183752] = { class = "DEMONHUNTER", cd = 15, main = true }, -- Disrupt
	[351338] = { class = "EVOKER", cd = 20, specs = { [1467] = true, [1473] = true }, main = true }, -- Quell (Devastation, Augmentation)
}
KD.INTERRUPTS = INTERRUPTS

-- Cast spell -> interrupt it starts the cooldown of: the interrupts themselves and the warlock's
-- demon command versions.
local COMMAND_CASTS = { [119910] = 19647, [119914] = 89766 }
local CAST_IDS = {}
for id, kick in pairs(COMMAND_CASTS) do
	CAST_IDS[id] = kick
end
for id, k in pairs(INTERRUPTS) do
	if k.tracked ~= false then CAST_IDS[id] = id end
end
KD.CAST_IDS = CAST_IDS

-- What changes a cooldown: `pct` and `flat` apply to every use (percent on the base first, then the
-- flat amount), `landed` only after a successful interrupt - which is every kick seen from others.
-- `talent` is the talent's spell ID, `spec` a specialization passive.
local MODS = {
	[2139] = { { talent = 382297, flat = -5 } }, -- Quick Witted
	[6552] = { { talent = 391271, pct = -10 } }, -- Honed Reflexes
	[47528] = { { talent = 378848, landed = -3 } }, -- Coldthirst
	[78675] = { { talent = 202918, landed = -15 } }, -- Light of the Sun
	[57994] = { { spec = 264, flat = 18 } }, -- Restoration Shaman
}

local GRIMOIRE_OF_SACRIFICE = 108503

-- Every talent the inspect read looks for.
local WATCHED_TALENTS = { [GRIMOIRE_OF_SACRIFICE] = true }
for _, list in pairs(MODS) do
	for _, mod in ipairs(list) do
		if mod.talent then WATCHED_TALENTS[mod.talent] = true end
	end
end
KD.WATCHED_TALENTS = WATCHED_TALENTS

local function SpecAllows(k, specID, role)
	if not k.specs then return true end
	if specID then return k.specs[specID] == true end
	return k.main == true and role ~= "HEALER"
end

-- The warlock's kick follows the demon out ("Other" is a demon with no interrupt; nil is none out).
local function WarlockKick(pet, talents)
	if pet == "Felguard" then return 89766 end
	if pet == "Felhunter" then return 19647 end
	if talents and talents[GRIMOIRE_OF_SACRIFICE] then return 132409 end
	if pet == "Other" then return nil end
	return 19647
end

-- A member's interrupt from what is known of them, with the spec it was resolved for (a healing
-- Shaman with no read spec is taken as Restoration). Healers have none in 12.1 but Restoration Shaman.
function KD.KickSpell(class, specID, role, talents, pet)
	if role == "HEALER" and class ~= "SHAMAN" then return nil end
	local spec = specID
	if not spec and role == "HEALER" and class == "SHAMAN" then spec = 264 end
	if class == "WARLOCK" then return WarlockKick(pet, talents), spec end
	local best, bestMain
	for id, k in pairs(INTERRUPTS) do
		if k.class == class and k.tracked ~= false and SpecAllows(k, spec, role) then
			local main = k.main == true
			if not best or (main and not bestMain) or (main == bestMain and id < best) then
				best, bestMain = id, main
			end
		end
	end
	return best, spec
end

-- Base cooldown and the cooldown after a landed kick, with the cooldown modifiers the member is
-- known to have. Without a talent read the base is all that is known.
function KD.Cooldown(spellID, specID, talents)
	local k = INTERRUPTS[spellID]
	if not k then return nil end
	local pct, flat, landed = 0, 0, 0
	local mods = MODS[spellID]
	if mods then
		for _, mod in ipairs(mods) do
			if (mod.talent and talents and talents[mod.talent]) or (mod.spec and specID == mod.spec) then
				pct = pct + (mod.pct or 0)
				flat = flat + (mod.flat or 0)
				landed = landed + (mod.landed or 0)
			end
		end
	end
	local cd = k.cd * (1 + pct / 100) + flat
	return cd, cd + landed
end
