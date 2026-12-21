local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Interrupt data for Group Kicks (patch 12.1.5): which interrupt a group member has, and how long
-- its cooldown is for them. Only data and pure lookups live here.
local KD = {}
VT.KickData = KD

-- Base cooldown of every interrupt, in seconds.
local BASE_COOLDOWN = {
	[1766] = 15, -- Kick
	[2139] = 25, -- Counterspell
	[6552] = 15, -- Pummel
	[15487] = 30, -- Silence
	[19647] = 24, -- Spell Lock (Felhunter)
	[89766] = 30, -- Axe Toss (Felguard)
	[132409] = 24, -- Spell Lock (Grimoire of Sacrifice)
	[47528] = 15, -- Mind Freeze
	[57994] = 12, -- Wind Shear
	[78675] = 60, -- Solar Beam
	[106839] = 15, -- Skull Bash
	[96231] = 15, -- Rebuke
	[116705] = 15, -- Spear Hand Strike
	[147362] = 24, -- Counter Shot
	[187707] = 15, -- Muzzle
	[183752] = 15, -- Disrupt
	[351338] = 20, -- Quell
}

-- A class maps to one interrupt for every spec, or to a table of spec ID -> interrupt. In a table,
-- `fallback` is used while the spec is unknown, unless the member is a healer; a spec missing from
-- the table has no interrupt. Warlocks depend on their demon (WarlockInterrupt).
local CLASS_INTERRUPT = {
	WARRIOR = 6552,
	ROGUE = 1766,
	MAGE = 2139,
	DEATHKNIGHT = 47528,
	DEMONHUNTER = 183752,
	SHAMAN = 57994,
	PRIEST = { [258] = 15487, fallback = 15487 },
	DRUID = { [102] = 78675, [103] = 106839, [104] = 106839, fallback = 106839 },
	PALADIN = { [66] = 96231, [70] = 96231, fallback = 96231 },
	MONK = { [268] = 116705, [269] = 116705, fallback = 116705 },
	HUNTER = { [253] = 147362, [254] = 147362, [255] = 187707, fallback = 147362 },
	EVOKER = { [1467] = 351338, [1473] = 351338, fallback = 351338 },
}

local RESTORATION_SHAMAN = 264
local GRIMOIRE_OF_SACRIFICE = 108503

-- Demon NPC ID -> the interrupt it brings. Demons listed in NO_INTERRUPT_DEMONS bring none; an
-- unidentified demon is taken as a Felhunter, the usual choice.
local DEMON_INTERRUPT = { [417] = 19647, [17252] = 89766, [58965] = 89766, [110397] = 89766 }
local NO_INTERRUPT_DEMONS = { [416] = true, [1860] = true, [1863] = true, [184600] = true }

-- These are used by the demon, so Blizzard's meter credits them to the pet's GUID.
local PET_INTERRUPTS = { [19647] = true, [89766] = true }

-- Your own casts that start an interrupt's cooldown: the interrupts, and the warlock's command spells.
local OWN_CAST = { [119910] = 19647, [119914] = 89766 }
for spellID in pairs(BASE_COOLDOWN) do
	OWN_CAST[spellID] = spellID
end

-- Cooldown changes. `talent` (talent spell ID) or `spec` says who has it; `scale` multiplies the base,
-- `add` is added after it, `onHit` is added only after an interrupt that stopped a cast - which is
-- every kick seen from another member (the meter only counts those).
local CHANGES = {
	{ spell = 2139, talent = 382297, add = -5 }, -- Quick Witted
	{ spell = 6552, talent = 391271, scale = 0.9 }, -- Honed Reflexes
	{ spell = 47528, talent = 378848, onHit = -3 }, -- Coldthirst
	{ spell = 78675, talent = 202918, onHit = -15 }, -- Light of the Sun
	{ spell = 57994, spec = RESTORATION_SHAMAN, add = 18 }, -- Restoration Shaman
}

-- Talents worth reading when inspecting a member.
KD.TALENTS = { [GRIMOIRE_OF_SACRIFICE] = true }
for _, change in ipairs(CHANGES) do
	if change.talent then KD.TALENTS[change.talent] = true end
end

-- petNpc: nil with no demon out, 0 for a demon we could not identify, else its NPC ID.
local function WarlockInterrupt(petNpc, talents)
	if petNpc and petNpc ~= 0 then
		if DEMON_INTERRUPT[petNpc] then return DEMON_INTERRUPT[petNpc] end
		if NO_INTERRUPT_DEMONS[petNpc] then return nil end
		return 19647
	end
	if petNpc == 0 then return 19647 end
	if talents and talents[GRIMOIRE_OF_SACRIFICE] then return 132409 end
	return 19647 -- no demon out right now: expect the Felhunter back
end

-- The member's interrupt and the spec it was picked for (nil when unknown). The only healer with an
-- interrupt is the Restoration Shaman, so a healing Shaman of unknown spec is taken as one.
function KD.ForMember(class, specID, role, talents, petNpc)
	if not class then return nil end
	local healer = role == "HEALER"
	if class == "SHAMAN" and healer and not specID then specID = RESTORATION_SHAMAN end
	if class == "WARLOCK" then return WarlockInterrupt(petNpc, talents), specID end
	local entry = CLASS_INTERRUPT[class]
	if type(entry) == "number" then
		if healer and class ~= "SHAMAN" then return nil, specID end
		return entry, specID
	end
	if not entry then return nil, specID end
	if specID then return entry[specID], specID end
	if healer then return nil, specID end
	return entry.fallback, specID
end

-- Cooldown of a normal use, and of a use that interrupted something.
function KD.Cooldowns(spellID, specID, talents)
	local base = BASE_COOLDOWN[spellID]
	if not base then return nil end
	local scale, add, onHit = 1, 0, 0
	for _, change in ipairs(CHANGES) do
		if change.spell == spellID then
			local has = (change.talent and talents and talents[change.talent])
				or (change.spec and change.spec == specID)
			if has then
				scale = scale * (change.scale or 1)
				add = add + (change.add or 0)
				onHit = onHit + (change.onHit or 0)
			end
		end
	end
	local cd = base * scale + add
	return cd, cd + onHit
end

function KD.IsPetInterrupt(spellID) return PET_INTERRUPTS[spellID] == true end

-- The interrupt one of your own casts puts on cooldown, or nil.
function KD.FromOwnCast(spellID) return OWN_CAST[spellID] end
