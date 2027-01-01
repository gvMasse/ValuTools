local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway"))
	or E.media.normFont

local UnitExists = UnitExists
local UnitIsDeadOrGhost = UnitIsDeadOrGhost
local UnitIsConnected = UnitIsConnected -- luacheck: ignore 113
local UnitIsPlayer = UnitIsPlayer
local IsInRaid = IsInRaid
local UnitLevel = UnitLevel

local API = VT.API
local IsSpellKnown = API.IsSpellKnown
local IsPlayerSpell = API.IsPlayerSpell
local GetSpecialization = API.GetSpecialization
local GetSpecializationInfo = API.GetSpecializationInfo
local GetItemCount = API.GetItemCount
local GetTemporaryEnchantmentInfo = API.GetTemporaryEnchantmentInfo
local GetSpellCooldownDuration = C_Spell.GetSpellCooldownDuration
local GetUnitAuraBySpellID = C_UnitAuras.GetUnitAuraBySpellID
local GetAuraDataByIndex = C_UnitAuras.GetAuraDataByIndex

local PLAYER_CLASS = E.myclass

-- Group unit tokens, built once - "raid" .. i / "party" .. i in a per-refresh loop
-- allocates up to 40 strings every pass.
local RAID_UNITS, PARTY_UNITS = {}, {}
for i = 1, 40 do
	RAID_UNITS[i] = "raid" .. i
end
for i = 1, 4 do
	PARTY_UNITS[i] = "party" .. i
end

-- UNIT_AURA/UNIT_PET only matter for the player, its pet and the group; every
-- nameplate/target/focus/boss aura update in the game would otherwise arm a refresh.
local RELEVANT_AURA_UNITS = { player = true, pet = true }
for i = 1, 40 do
	RELEVANT_AURA_UNITS[RAID_UNITS[i]] = true
end
for i = 1, 4 do
	RELEVANT_AURA_UNITS[PARTY_UNITS[i]] = true
end

-- Temporary weapon enchants (imbues, oils, poisons applied to the weapon) by slot.
local function GetTempEnchantID(slot)
	local info = GetTemporaryEnchantmentInfo(slot)
	return info and info.enchantID
end

local function HasTempEnchant(slot) return GetTemporaryEnchantmentInfo(slot) ~= nil end

local function TempEnchantMatches(enchantID)
	return GetTempEnchantID(INVSLOT_MAINHAND) == enchantID
		or GetTempEnchantID(INVSLOT_OFFHAND) == enchantID
end

----------------------------------------------------------------
-- Pre-BUFF_DEFS helpers (referenced in customCheck closures)
----------------------------------------------------------------

local function HasOffHandWeapon()
	local itemID = GetInventoryItemID("player", INVSLOT_OFFHAND)
	if not itemID then return false end
	-- GetItemInfoInstant needs no item-cache round trip and returns the numeric
	-- classID, so unlike GetItemInfo's localized class name it works on every locale.
	local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
	return classID == Enum.ItemClass.Weapon
end

-- Rogue poison helpers —————————————————————————————————————
local poisonNonLethal = { 381637, 5761, 3408 } -- Atrophic, Numbing, Crippling
local poisonLethal = { 381664, 2823, 315584, 8679 } -- Amplifying, Deadly, Instant, Wound

local function CountPoisonsByType(poisons)
	local known, active, firstMissing = 0, 0, nil
	for _, id in ipairs(poisons) do
		if IsPlayerSpell(id) then
			known = known + 1
			local ok, data = pcall(C_UnitAuras.GetUnitAuraBySpellID, "player", id)
			if ok and data ~= nil then
				active = active + 1
			elseif not firstMissing then
				firstMissing = id
			end
		end
	end
	return known, active, firstMissing
end

local function CheckRoguePoisonsMissing()
	local knownNL, activeNL = CountPoisonsByType(poisonNonLethal)
	local knownL, activeL = CountPoisonsByType(poisonLethal)
	if knownNL == 0 and knownL == 0 then return nil end -- no poisons learned
	local hasDTB = IsPlayerSpell(381801) -- Dragon-Tempered Blades
	local reqL = math.min(knownL, hasDTB and 2 or 1)
	local reqNL = math.min(knownNL, hasDTB and 2 or 1)
	return (activeL < reqL or activeNL < reqNL)
end

-- Pet helpers ———————————————————————————————————————————————
local function IsPetOnPassive()
	if not UnitExists("pet") then return nil end
	local numSlots = NUM_PET_ACTION_SLOTS or 10
	for i = 1, numSlots do
		local ok, name, _, _, isActive = pcall(GetPetActionInfo, i)
		if ok and name == "PET_MODE_PASSIVE" and isActive then return true end
	end
	return nil
end

----------------------------------------------------------------
-- Buff definitions
-- Fields:
--   key           unique string
--   name          display name (options label)
--   spellID       table of aura IDs to check (or empty table)
--   buffIdOverride  use THESE IDs for aura check instead of spellID
--   castID        spell ID for click icon lookup (defaults to spellID[1])
--   castSpellID   alias for castID used by some entries
--   displayIcon   fileDataID (number) or table of IDs; bypasses spell icon lookup
--   class         required player class (nil = any)
--   section       "raid"|"group"|"personal"|"pet"|"consumable"
--   checkSelf     only player is checked; show if player missing own buff
--   checkAny      show if provider in group but nobody in group has it
--   checkPet      show if player (of correct class) has no pet
--   customCheck   function() → true=show / false=hide / nil=N/A; replaces HasBuff for checkSelf/checkPet
--   requireInstance  only show inside dungeons/raids
--   requireSpec   table of spec IDs — only show for these specs
--   requiresSpellID  only show if player knows this spell
--   excludeSpellID   hide if player knows any of these spells
--   levelRequired  minimum player level
--   enchantID     weapon enchant ID for shaman imbues / paladin rites
--   requiresBuffWithEnchant  need BOTH enchant AND buff aura (Paladin Rites)
--   casterBuffId  for checkAny: also check this buff on caster (player) as fallback
--   excludeIfBuff  table of buff IDs — hide if player has any (used for pet check)
--   readyCheckOnly  only visible while a ready check is active
--   checkWeaponEnchant   check if MH has any weapon enchant (consumable)
--   checkWeaponEnchantOH check if OH has any weapon enchant (consumable)
--   buffIconID    check any HELPFUL aura with this icon ID (food)
--   itemID        check if player has this item in bags (healthstone)
--   casterClass   require this class in group to show reminder to everyone (healthstone)
--   excludeIfSpellKnown  hide consumable if player knows any of these spells
--   visibilityCondition  function() → bool; hide entirely when false
--   defaultEnabled  false = disabled by default in options
----------------------------------------------------------------

----------------------------------------------------------------
-- Bloodlust / Heroism availability
-- Tracks the Sated-class LOCKOUT DEBUFF, deliberately - this feature's job is
-- "how long until lust is available again", and the debuff's own ~10 minute
-- duration IS that cooldown. This is a DIFFERENT job from SoundAlerts.lua's
-- Bloodlust sound alert, which tracks the BUFF itself instead (REWRITTEN
-- 2026-09-18 away from this same debuff table - see that file's own Bloodlust
-- section) since its job is "the instant someone calls it", not the cooldown
-- remaining. Two different jobs, deliberately different signals, so this is no
-- longer literally "the same table SoundAlerts.lua uses" - kept as its own
-- module-local copy regardless (this addon's own established convention - see
-- GroupInterrupts.lua's separate copy of interrupt spell IDs vs CastColors.lua's
-- own - small reference tables are duplicated per-module rather than shared).
----------------------------------------------------------------
local LUST_SATED_DEBUFFS = {
	[57723] = true, -- Exhaustion (Heroism, Drums)
	[57724] = true, -- Sated (Bloodlust)
	[80354] = true, -- Temporal Displacement (Time Warp)
	[95809] = true, -- Insanity (Ancient Hysteria)
	[160455] = true, -- Fatigued (Netherwinds)
	[264689] = true, -- Fatigued (Primal Rage)
	[390435] = true, -- Exhaustion (Fury of the Aspects)
}

-- Returns the active Sated-class aura info (duration/expirationTime included) if
-- lust is on cooldown, or nil if it's available to call.
local function GetSatedAura()
	for spellID in pairs(LUST_SATED_DEBUFFS) do
		local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
		if ok and aura then return aura end
	end
	return nil
end

local BUFF_DEFS = {
	-- ── Raid buffs ────────────────────────────────────────────────────
	{
		key = "stamina",
		name = "Power Word: Fortitude",
		spellID = { 21562 },
		class = "PRIEST",
		levelRequired = 10,
		section = "raid",
	},
	{
		key = "attackPower",
		name = "Battle Shout",
		spellID = { 6673 },
		class = "WARRIOR",
		levelRequired = 10,
		section = "raid",
		-- Benefits STR and AGI specs only - see SPEC_PRIMARY_STAT/SpecBenefitsFromStatGroup
		-- below (spec-keyed, never class-keyed: several classes mix an INT spec in
		-- with STR/AGI ones, e.g. Demon Hunter's Devourer vs Havoc/Vengeance).
		statGroup = "PHYSICAL",
	},
	{
		key = "intellect",
		name = "Arcane Intellect",
		spellID = { 1459, 432778 },
		class = "MAGE",
		levelRequired = 8,
		section = "raid",
		-- Benefits INT specs only - see SPEC_PRIMARY_STAT/SpecBenefitsFromStatGroup below.
		statGroup = "INT",
	},
	{
		key = "versatility",
		name = "Mark of the Wild",
		spellID = { 1126, 432661 },
		class = "DRUID",
		levelRequired = 10,
		section = "raid",
	},
	{
		key = "bronze",
		name = "Blessing of the Bronze",
		spellID = {
			381732,
			381741,
			381746,
			381748,
			381749,
			381750,
			381751,
			381752,
			381753,
			381754,
			381756,
			381757,
			381758,
		},
		castID = 364342,
		class = "EVOKER",
		levelRequired = 30,
		section = "raid",
	},
	{
		key = "skyfury",
		name = "Skyfury",
		spellID = { 462854 },
		class = "SHAMAN",
		levelRequired = 16,
		section = "raid",
	},
	-- ── Group / targeted buffs ────────────────────────────────────────
	{
		key = "soulstone",
		name = "Soulstone",
		spellID = { 20707 },
		class = "WARLOCK",
		levelRequired = 13,
		checkAny = true,
		readyCheckOnly = true,
		section = "group",
	},
	{
		key = "earthShieldOthers",
		name = "Earth Shield (Ally)",
		spellID = { 974 },
		class = "SHAMAN",
		checkAny = true,
		requiresGroup = true, -- no allies to buff when solo
		labelDefault = "Ally",
		section = "group",
	},
	{
		key = "sourceOfMagic",
		name = "Source of Magic",
		spellID = { 369459 },
		class = "EVOKER",
		checkAny = true,
		requiresGroup = true, -- cast on an ally; nothing to buff when solo
		requiresHealer = true, -- can only be placed on a healer
		section = "group",
	},
	{
		key = "blisteringScales",
		name = "Blistering Scales",
		spellID = { 360827 },
		class = "EVOKER",
		checkAny = true,
		requireSpec = { 1473 }, -- Augmentation
		section = "group",
	},
	{
		key = "symbioticRelationship",
		name = "Symbiotic Relationship",
		spellID = { 474750 },
		casterBuffId = 474754, -- combat-accessible buff on caster
		class = "DRUID",
		checkAny = true,
		section = "group",
	},
	{
		key = "beaconOfLight",
		name = "Beacon of Light",
		spellID = { 53563 },
		class = "PALADIN",
		checkAny = true,
		requireSpec = { 65 }, -- Holy
		excludeSpellID = { 200025 }, -- Hide when Beacon of Virtue is talented
		section = "group",
	},
	{
		key = "beaconOfFaith",
		name = "Beacon of Faith",
		spellID = { 156910 },
		class = "PALADIN",
		checkAny = true,
		requireSpec = { 65 }, -- Holy
		section = "group",
	},
	-- ── Personal buffs ────────────────────────────────────────────────
	-- Show only when no paladin aura is active at all (not just Devotion).
	-- Paladins may choose Concentration (19746), Crusader (32223), or Retribution (7294) instead.
	{
		key = "devotionAura",
		name = "Paladin Aura",
		spellID = { 465, 19746, 32223, 7294 },
		class = "PALADIN",
		checkSelf = true,
		requireInstance = true,
		section = "personal",
		-- In TWW, Paladin auras are passive talents (always active when known).
		-- They may not show as a buff icon on the caster's own bar, so fall back
		-- to IsPlayerSpell to detect if the Paladin is providing an aura.
		customCheck = function()
			local ids = { 465, 19746, 32223, 7294 }
			for _, id in ipairs(ids) do
				if C_UnitAuras then
					local ok, data = pcall(C_UnitAuras.GetUnitAuraBySpellID, "player", id)
					if ok and data ~= nil then return false end -- buff visible → no reminder
				end
				if IsPlayerSpell(id) then return false end -- passive talent → always active
			end
			return true -- no aura known or active → show reminder
		end,
	},
	-- Rogue poisons: lethal (Amplifying, Deadly, Instant, Wound) + non-lethal (Atrophic, Numbing, Crippling)
	-- With Dragon-Tempered Blades (381801): need 2 of each; without: 1 of each
	{
		key = "roguePoisons",
		name = "Rogue Poisons",
		spellID = {},
		castID = 315584, -- Instant Poison icon fallback
		displayIcon = 136242, -- Deadly Poison icon
		class = "ROGUE",
		checkSelf = true,
		section = "personal",
		customCheck = CheckRoguePoisonsMissing,
	},
	-- Shadowform: buffIdOverride also accepts Voidform (194249) as "active"
	{
		key = "shadowform",
		name = "Shadowform",
		spellID = { 232698 },
		buffIdOverride = { 232698, 194249 },
		class = "PRIEST",
		checkSelf = true,
		requireSpec = { 258 }, -- Shadow
		section = "personal",
	},
	{
		key = "arcaneFamiliar",
		name = "Arcane Familiar",
		spellID = { 205022 },
		buffIdOverride = { 210126 },
		class = "MAGE",
		checkSelf = true,
		requireSpec = { 62 }, -- Arcane
		defaultEnabled = false,
		section = "personal",
	},
	{
		key = "grimoireOfSacrifice",
		name = "Grimoire of Sacrifice",
		spellID = { 108503 },
		buffIdOverride = { 196099 },
		class = "WARLOCK",
		checkSelf = true,
		defaultEnabled = false,
		section = "personal",
	},
	-- Soulwell: show inside instances when spell is off cooldown AND the player
	-- doesn't already have a healthstone in hand. Purely personal — group size
	-- doesn't factor in, since this only tracks whether *you* still need one.
	{
		key = "soulwell",
		name = "Create Soulwell",
		spellID = { 29893 },
		class = "WARLOCK",
		checkSelf = true,
		requireInstance = true,
		section = "personal",
		customCheck = function()
			if not IsSpellKnown(29893) then return nil end
			local ok, info = pcall(C_Spell.GetSpellCooldown, 29893)
			if not ok or not info then return nil end
			local cmpOk, ready = pcall(function() return info.duration == 0 end)
			if not (cmpOk and ready) then return false end

			local hsOk, hsCount = pcall(GetItemCount, 5512) -- Healthstone
			local dhsOk, dhsCount = pcall(GetItemCount, 224464) -- Demonic Healthstone
			local hasHealthstone = (hsOk and hsCount and hsCount > 0)
				or (dhsOk and dhsCount and dhsCount > 0)
			return not hasHealthstone
		end,
	},
	-- Paladin Rites: enchant OR buff active = satisfied
	{
		key = "riteOfAdjuration",
		name = "Rite of Adjuration",
		spellID = { 433583 },
		buffIdOverride = { 433584 },
		castID = 433583,
		enchantID = 7144,
		class = "PALADIN",
		checkSelf = true,
		section = "personal",
	},
	{
		key = "riteOfSanctification",
		name = "Rite of Sanctification",
		spellID = { 433568 },
		buffIdOverride = { 433550 },
		castID = 433568,
		enchantID = 7143,
		class = "PALADIN",
		checkSelf = true,
		section = "personal",
	},
	-- Shaman imbues
	{
		key = "windfuryWeapon",
		name = "Windfury Weapon",
		spellID = { 33757 },
		enchantID = 5401,
		class = "SHAMAN",
		checkSelf = true,
		requireSpec = { 263 }, -- Enhancement
		section = "personal",
	},
	{
		key = "flametongueWeapon",
		name = "Flametongue Weapon",
		spellID = { 318038 },
		enchantID = 5400,
		class = "SHAMAN",
		checkSelf = true,
		requireSpec = { 262, 263 }, -- Elemental, Enhancement
		section = "personal",
	},
	{
		key = "earthlivingWeapon",
		name = "Earthliving Weapon",
		spellID = { 382021 },
		enchantID = 6498,
		class = "SHAMAN",
		checkSelf = true,
		requireSpec = { 264 }, -- Restoration
		section = "personal",
	},
	-- Shaman shields — split by Elemental Orbit talent (383010)
	-- With EO: need both Earth Shield (passive 383648) AND Lightning/Water Shield
	{
		key = "earthShieldSelfEO",
		name = "Earth Shield (Self)",
		spellID = { 974 },
		buffIdOverride = { 383648, 974 }, -- 383648 = EO passive (pre-TWW); 974 = self-copy of ES in TWW
		class = "SHAMAN",
		checkSelf = true,
		requiresSpellID = 383010, -- Only if EO is talented
		labelDefault = "Me",
		section = "personal",
	},
	{
		key = "waterLightningShieldEO",
		name = "Water/Lightning Shield",
		spellID = { 192106, 52127 },
		class = "SHAMAN",
		checkSelf = true,
		requiresSpellID = 383010,
		section = "personal",
	},
	-- Without EO: any shield (Earth, Lightning, or Water) is fine
	{
		key = "shamanShieldBasic",
		name = "Shaman Shield",
		spellID = { 974, 192106, 52127, 383648 }, -- 383648 = EO passive self-buff
		class = "SHAMAN",
		checkSelf = true,
		excludeSpellID = { 383010 }, -- Hide when EO is talented (use EO variants above)
		section = "personal",
	},
	-- ── Pet reminders ─────────────────────────────────────────────────
	-- No class gate — shows for any class whose pet is on passive
	{
		key = "petPassive",
		name = "Pet Passive",
		spellID = {},
		displayIcon = 132311, -- Passive stance icon
		checkSelf = true,
		section = "pet",
		customCheck = IsPetOnPassive,
	},
	{
		key = "hunterPet",
		name = "Hunter Pet",
		spellID = {},
		castID = 883, -- Call Pet 1
		class = "HUNTER",
		checkPet = true,
		requireSpec = { 253, 255 }, -- BM, Survival (MM without Unbreakable Bond needs no pet)
		section = "pet",
	},
	{
		key = "frostMagePet",
		name = "Water Elemental",
		spellID = { 31687 },
		class = "MAGE",
		requireSpec = { 64 }, -- Frost
		requiresSpellID = 31687,
		checkSelf = true,
		section = "pet",
		customCheck = function() return not UnitExists("pet") or nil end,
	},
	{
		key = "unholyGhoul",
		name = "Unholy Ghoul",
		spellID = {},
		castID = 46584, -- Raise Dead
		class = "DEATHKNIGHT",
		checkPet = true,
		requireSpec = { 252 }, -- Unholy
		section = "pet",
	},
	{
		key = "warlockDemon",
		name = "Warlock Demon",
		spellID = {},
		castID = 691, -- Summon Imp
		class = "WARLOCK",
		checkPet = true,
		excludeIfBuff = { 196099 }, -- Grimoire of Sacrifice active = no demon needed
		section = "pet",
	},
	-- Demonology: shows when pet exists but is the wrong demon (not Felguard)
	{
		key = "warlockWrongPet",
		name = "Wrong Demon",
		spellID = { 30146 }, -- Summon Felguard (icon)
		class = "WARLOCK",
		requireSpec = { 266 }, -- Demonology
		checkSelf = true,
		section = "pet",
		customCheck = function()
			if not UnitExists("pet") then return nil end -- nil = no pet, let warlockDemon handle it
			local ok, name = pcall(UnitCreatureFamily, "pet")
			if not ok or name == nil then return nil end
			local ok2, result = pcall(function() return name ~= "Felguard" end)
			return ok2 and result or nil
		end,
	},
	-- ── Consumables ───────────────────────────────────────────────────
	{
		key = "rune",
		name = "Augment Rune",
		spellID = {
			1264426, -- Void-Touched Augment Rune (Midnight)
			1234969, -- Ethereal Augment Rune (TWW permanent)
			1242347, -- Soulgorged Augment Rune (TWW raid drop)
			453250, -- Crystallized Augment Rune (TWW)
			393438, -- Draconic Augment Rune (Dragonflight)
			347901, -- Veiled Augment Rune (Shadowlands)
		},
		section = "consumable",
	},
	{
		key = "flask",
		name = "Flask",
		spellID = {
			-- TWW
			432021,
			431971,
			431972,
			431973,
			431974,
			432473,
			-- Midnight
			1235057,
			1235108,
			1235110,
			1235111,
			1239355,
		},
		section = "consumable",
	},
	{
		key = "food",
		name = "Food / Well Fed",
		spellID = {},
		buffIconID = 136000, -- All Well Fed buffs share this icon
		displayIcon = 136000,
		section = "consumable",
	},
	-- Weapon buff (oils, stones) — hidden for classes with their own imbues/rites
	{
		key = "weaponBuff",
		name = "Weapon Buff (MH)",
		spellID = {},
		checkWeaponEnchant = true,
		displayIcon = 7548987, -- Thalassian Phoenix Oil
		excludeIfSpellKnown = { 382021, 318038, 33757, 433583, 433568 }, -- shaman imbues + paladin rites
		section = "consumable",
	},
	{
		key = "weaponBuffOH",
		name = "Weapon Buff (OH)",
		spellID = {},
		checkWeaponEnchantOH = true,
		displayIcon = 7548987,
		excludeIfSpellKnown = { 382021, 318038, 33757, 433583, 433568 },
		visibilityCondition = HasOffHandWeapon,
		section = "consumable",
	},
	-- Healthstone: shown during ready check if Warlock is in group
	{
		key = "healthstone",
		name = "Healthstone",
		spellID = {},
		castID = 5512, -- Healthstone item for icon fallback
		displayIcon = 538745, -- Healthstone texture
		itemID = { 5512, 224464 }, -- Healthstone, Demonic Healthstone
		casterClass = "WARLOCK",
		readyCheckOnly = true,
		section = "consumable",
	},
}

-- Build lookup by key
local DefByKey = {}
for _, def in ipairs(BUFF_DEFS) do
	DefByKey[def.key] = def
end

----------------------------------------------------------------
-- Battle Resurrection
-- C_Spell.GetSpellCharges(20484) tracks the shared raid charge pool.
-- Icon: always Rebirth (20484) — shows whether any BR is available in the group.
----------------------------------------------------------------
-- Difficulties where the shared BR charge pool exists
local BR_DIFFICULTIES = {
	[14] = true, -- Normal (raid)
	[15] = true, -- Heroic (raid)
	[16] = true, -- Mythic (raid)
	[17] = true, -- Looking For Raid
	[33] = true, -- Timewalking (Raid)
	[8] = true, -- Mythic+
	[23] = true, -- Mythic (old classification)
}

-- Polling GetInstanceInfo every refresh crashes Wow.exe (null read, 12.1.0.69933); read it once per zone/difficulty change.
local instanceTypeCache, instanceDiffCache
local function InvalidateInstanceCache()
	instanceTypeCache, instanceDiffCache = nil, nil
end
local function GetCachedInstance()
	if instanceTypeCache == nil then
		local _, instanceType, diffID = GetInstanceInfo()
		instanceTypeCache, instanceDiffCache = instanceType or "none", diffID or 0
	end
	return instanceTypeCache, instanceDiffCache
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.buffReminders = {
	enable = false,
	testMode = false,
	iconSize = 36,
	growDirection = "RIGHT",
	perLine = 0, -- icons per row (per column when growing up / down); 0 = a single line
	wrapDirection = "DOWN", -- where the next row / column goes, see GrowDirections
	iconSpacing = 4,
	nudgeX = 0, -- screen pixels, on top of the mover position
	nudgeY = 0,
	stackAnchor = "BOTTOMRIGHT",
	stackOffsetX = -1,
	stackOffsetY = 1,
	buffs = {
		-- Raid
		stamina = true,
		attackPower = true,
		intellect = true,
		versatility = true,
		bronze = true,
		skyfury = true,
		-- Group / targeted
		soulstone = true,
		earthShieldOthers = true,
		sourceOfMagic = true,
		blisteringScales = true,
		symbioticRelationship = true,
		beaconOfLight = true,
		beaconOfFaith = true,
		-- Personal
		devotionAura = true,
		roguePoisons = true,
		shadowform = true,
		arcaneFamiliar = false,
		grimoireOfSacrifice = false,
		soulwell = true,
		riteOfAdjuration = true,
		riteOfSanctification = true,
		windfuryWeapon = true,
		flametongueWeapon = true,
		earthlivingWeapon = true,
		earthShieldSelfEO = true,
		waterLightningShieldEO = true,
		shamanShieldBasic = true,
		-- Pet
		petPassive = true,
		hunterPet = true,
		frostMagePet = true,
		unholyGhoul = true,
		warlockDemon = true,
		warlockWrongPet = true,
		-- Consumable
		rune = true,
		flask = true,
		food = true,
		weaponBuff = true,
		weaponBuffOH = false, -- off by default (many don't dual-wield)
		healthstone = true,
	},
	battleRes = {
		enable = true,
		showTimer = true,
		showStacks = true,
		brStackAnchor = "BOTTOMRIGHT",
		brStackOffsetX = -1,
		brStackOffsetY = 1,
	},
	bloodlust = {
		enable = true,
	},
	healerMana = {
		enable = false,
		attached = true, -- to the icons; false = its own mover
		barWidth = 150,
		barHeight = 8,
		barGap = 4,
		position = "ABOVE",
		barColor = { r = 0.0, g = 0.44, b = 0.87, a = 1.0 },
		bgAlpha = 0.5,
		showText = true,
		textSize = 11,
		textColor = { r = 1.0, g = 1.0, b = 1.0, a = 1.0 },
	},
	-- Optional label text per buff key (overrides def.labelDefault when set)
	buffLabels = {},
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function GetDB() return E.db.ValuTools and E.db.ValuTools.buffReminders end
local function GetBRDB()
	local db = GetDB()
	return db and db.battleRes
end

local function GetLustDB()
	local db = GetDB()
	return db and db.bloodlust
end

local function GetHealerManaDB()
	local db = GetDB()
	return db and db.healerMana
end

-- Read on every CheckBuff/CountMissingBuff; only changes on a spec swap, so it is
-- cached and dropped by PLAYER_SPECIALIZATION_CHANGED. 0 (not resolved yet) is never cached.
local playerSpecID
local function InvalidatePlayerSpec() playerSpecID = nil end
local function GetPlayerSpecID()
	if playerSpecID then return playerSpecID end
	local idx = GetSpecialization()
	if not idx or idx == 0 then return 0 end
	local specID = GetSpecializationInfo(idx)
	if not specID or specID == 0 then return 0 end
	playerSpecID = specID
	return specID
end

-- inReadyCheck: set on READY_CHECK, cleared on READY_CHECK_FINISHED
local inReadyCheck = false

-- inCombat: set on ENCOUNTER_START or PLAYER_REGEN_DISABLED.
-- C_UnitAuras returns nil for non-whitelisted spell IDs during combat/encounters,
-- indistinguishable from "buff missing". We gate aura checks on this flag.
local inCombat = false

-- Spell IDs Blizzard whitelists for C_UnitAuras during combat/encounter lockdown.
-- Source: confirmed via in-game testing.
local COMBAT_SAFE_SPELLS = {
	-- Raid buffs
	[1126] = true,
	[1459] = true,
	[6673] = true,
	[21562] = true,
	[369459] = true,
	[462854] = true,
	[474754] = true,
	-- Blessing of the Bronze (per-class variants)
	[381732] = true,
	[381741] = true,
	[381746] = true,
	[381748] = true,
	[381749] = true,
	[381750] = true,
	[381751] = true,
	[381752] = true,
	[381753] = true,
	[381754] = true,
	[381756] = true,
	[381757] = true,
	[381758] = true,
	-- Preservation/Aug Evoker
	[355941] = true,
	[363502] = true,
	[364343] = true,
	[366155] = true,
	[367364] = true,
	[373267] = true,
	[376788] = true,
	[360827] = true,
	[395152] = true,
	[410089] = true,
	[410263] = true,
	[410686] = true,
	[413984] = true,
	-- Resto Druid
	[774] = true,
	[8936] = true,
	[33763] = true,
	[48438] = true,
	[155777] = true,
	-- Disc Priest
	[17] = true,
	[194384] = true,
	[1253593] = true,
	-- Holy Priest
	[139] = true,
	[41635] = true,
	[77489] = true,
	-- Mistweaver Monk
	[115175] = true,
	[119611] = true,
	[124682] = true,
	[450769] = true,
	-- Resto Shaman
	[974] = true,
	[383648] = true,
	[61295] = true,
	-- Holy Paladin beacons
	[53563] = true,
	[156322] = true,
	[156910] = true,
	[1244893] = true,
	-- Paladin Rites (whitelisted spellIDs; buffIdOverride 433584/433550 are NOT)
	[433568] = true,
	[433583] = true,
	-- Rogue poisons
	[2823] = true,
	[3408] = true,
	[5761] = true,
	[8679] = true,
	[315584] = true,
	[381637] = true,
	[381664] = true,
	-- Shaman imbues
	[319773] = true,
	[319778] = true,
	[382021] = true,
	[382022] = true,
	[457481] = true,
	[457496] = true,
	[462742] = true,
	[462757] = true,
}

-- COMBAT_SAFE_SPELLS is static, so each ID list only needs scanning once.
local combatSafeByIDs = setmetatable({}, { __mode = "k" })
local function IsIDsCombatSafe(ids)
	local safe = combatSafeByIDs[ids]
	if safe ~= nil then return safe end
	safe = false
	for _, id in ipairs(ids) do
		if COMBAT_SAFE_SPELLS[id] then
			safe = true
			break
		end
	end
	combatSafeByIDs[ids] = safe
	return safe
end

-- Aura IDs HasBuff checks for a def, plus a lookup set of them for scanning
-- auras by spellId. Resolved once per def instead of rebuilding `{ id }` tables
-- and re-walking the lists on every refresh.
local function GetBuffIDs(def)
	local ids = def._buffIDs
	if not ids then
		local override = def.buffIdOverride
		ids = (override and (type(override) == "table" and override or { override }))
			or def.spellID
			or {}
		local set = {}
		for _, id in ipairs(ids) do
			set[id] = true
		end
		def._buffIDs, def._buffIDSet = ids, set
	end
	return ids, def._buffIDSet
end

----------------------------------------------------------------
-- HasBuff — checks if a unit has the buff defined by def
-- Supports: buffIdOverride, requiresBuffWithEnchant, enchantID
----------------------------------------------------------------
local function HasBuff(unit, def)
	-- Which IDs to check for the aura (buffIdOverride wins over spellID)
	local buffIDs, buffIDSet = GetBuffIDs(def)

	-- During combat/encounters, non-whitelisted spell IDs return nil (indistinguishable
	-- from "buff missing"). Skip the check and treat as present to avoid false reminders.
	if inCombat and not IsIDsCombatSafe(buffIDs) then return true end

	-- Non-player units (party/raid members). Blizzard whitelists the core raid buffs
	-- (COMBAT_SAFE_SPELLS) so they CAN be queried on group members during combat — this
	-- is what makes "so-and-so is missing Fortitude" work after a battle-rez mid-fight.
	-- The earlier IsIDsCombatSafe gate already returned true for defs with no queryable
	-- ID in combat, so any def reaching here in combat has at least one safe ID: query
	-- those, and treat the non-safe IDs as present (their nil result is ambiguous).
	if unit ~= "player" then
		for _, id in ipairs(buffIDs) do
			if not (inCombat and not COMBAT_SAFE_SPELLS[id]) then
				local ok, data = pcall(GetUnitAuraBySpellID, unit, id)
				if ok and data ~= nil then return true end
			end
		end
		-- Out-of-combat fallback: scan player-cast auras for a matching spellId.
		-- (GetAuraDataByIndex is unreliable under combat/encounter lockdown - and the
		-- `not inCombat` gate alone isn't sufficient: a party/raid member's own aura
		-- data can still be secret independent of the LOCAL player's inCombat flag,
		-- e.g. mid-M+ or right as the group re-engages. pcall-wrap the call itself,
		-- same as HasConsumable's identical scan below.)
		-- The spellId read is guarded with issecretvalue and looked up in the def's
		-- ID set - the old per-aura pcall(function() ... end) allocated a closure for
		-- every aura x every ID, for every group member, on every refresh.
		if not inCombat then
			local i = 1
			while true do
				local callOk, aura = pcall(GetAuraDataByIndex, unit, i, "HELPFUL|PLAYER")
				if not callOk or not aura then break end
				local spellId = aura.spellId
				if spellId ~= nil and not issecretvalue(spellId) and buffIDSet[spellId] then
					return true
				end
				i = i + 1
			end
		end
		return false
	end

	-- requiresBuffWithEnchant: need BOTH the weapon enchant AND the buff aura
	if def.requiresBuffWithEnchant and def.enchantID then
		if not TempEnchantMatches(def.enchantID) then return false end
		for _, id in ipairs(buffIDs) do
			local ok, data = pcall(GetUnitAuraBySpellID, unit, id)
			if ok and data ~= nil then return true end
		end
		return false
	end

	-- Player: use GetUnitAuraBySpellID (same as reference BuffReminders; GetAuraDataBySpellID
	-- may not exist / behaves differently in WoW 12.x).
	-- In combat, non-whitelisted IDs silently return nil (indistinguishable from "missing").
	-- Treat them as "present" to avoid false reminders for multi-ID defs (e.g. shamanShieldBasic
	-- where Lightning/Water Shield are active but not combat-safe to query).
	for _, id in ipairs(buffIDs) do
		if inCombat and not COMBAT_SAFE_SPELLS[id] then return true end
		local ok, data = pcall(GetUnitAuraBySpellID, unit, id)
		if ok and data ~= nil then return true end
	end

	-- Weapon enchant fallback (standard enchant-OR-buff logic)
	if def.enchantID and not def.requiresBuffWithEnchant and TempEnchantMatches(def.enchantID) then
		return true
	end

	return false
end

----------------------------------------------------------------
-- HasConsumable — checks if player has the consumable buff
----------------------------------------------------------------
local function HasConsumable(def)
	-- Food: detect by icon ID on any HELPFUL aura
	if def.buffIconID then
		local found = false
		local i = 1
		while true do
			local ok, aura = pcall(GetAuraDataByIndex, "player", i, "HELPFUL")
			if not ok or not aura then break end
			local icon = aura.icon
			if icon ~= nil and not issecretvalue(icon) and icon == def.buffIconID then
				found = true
				break
			end
			i = i + 1
		end
		if found then return true end
	end

	-- Buff aura (flask, rune, etc.)
	-- In combat, non-whitelisted IDs return nil — skip to avoid false "missing" reminders.
	if def.spellID and #def.spellID > 0 and not (inCombat and not IsIDsCombatSafe(def.spellID)) then
		for _, id in ipairs(def.spellID) do
			local ok, data = pcall(GetUnitAuraBySpellID, "player", id)
			if ok and data ~= nil then return true end
		end
	end

	-- Main-hand weapon enchant (any enchant)
	if def.checkWeaponEnchant and HasTempEnchant(INVSLOT_MAINHAND) then return true end

	-- Off-hand weapon enchant (any enchant)
	if def.checkWeaponEnchantOH and HasTempEnchant(INVSLOT_OFFHAND) then return true end

	-- Inventory check
	local itemID = def.itemID
	if itemID then
		if type(itemID) == "table" then
			for _, iid in ipairs(itemID) do
				if GetItemCount(iid) > 0 then return true end
			end
		elseif GetItemCount(itemID) > 0 then
			return true
		end
	end

	return false
end

----------------------------------------------------------------
-- Spec primary stat — SPEC-KEYED, never class-keyed, on purpose: several
-- classes mix a differently-stated spec in with the rest of their kit
-- (Demon Hunter's Havoc/Vengeance are Agility, but its third spec Devourer
-- is Intellect; Paladin/Druid/Shaman/Monk each split the same way). A
-- class-level allow-list with a spec-level exception list layered on top
-- (this file's OLD design) requires the two tables to independently agree
-- for every spec - exactly the kind of thing that silently drifts, or gets
-- a new spec added to only one side, without ever throwing an error. One
-- table, one spec ID per entry, verified against the current (Midnight
-- 12.1) spec roster - warcraft.wiki.gg/wiki/SpecID.
local SPEC_PRIMARY_STAT = {
	[62] = "INT",
	[63] = "INT",
	[64] = "INT", -- Mage: Arcane, Fire, Frost
	[65] = "INT", -- Paladin: Holy
	[66] = "STR", -- Paladin: Protection
	[70] = "STR", -- Paladin: Retribution
	[71] = "STR",
	[72] = "STR",
	[73] = "STR", -- Warrior: Arms, Fury, Protection
	[102] = "INT", -- Druid: Balance
	[103] = "AGI", -- Druid: Feral
	[104] = "AGI", -- Druid: Guardian
	[105] = "INT", -- Druid: Restoration
	[250] = "STR",
	[251] = "STR",
	[252] = "STR", -- Death Knight: Blood, Frost, Unholy
	[253] = "AGI",
	[254] = "AGI",
	[255] = "AGI", -- Hunter: Beast Mastery, Marksmanship, Survival
	[256] = "INT",
	[257] = "INT",
	[258] = "INT", -- Priest: Discipline, Holy, Shadow
	[259] = "AGI",
	[260] = "AGI",
	[261] = "AGI", -- Rogue: Assassination, Outlaw, Subtlety
	[262] = "INT", -- Shaman: Elemental
	[263] = "AGI", -- Shaman: Enhancement
	[264] = "INT", -- Shaman: Restoration
	[265] = "INT",
	[266] = "INT",
	[267] = "INT", -- Warlock: Affliction, Demonology, Destruction
	[268] = "AGI", -- Monk: Brewmaster
	[269] = "AGI", -- Monk: Windwalker
	[270] = "INT", -- Monk: Mistweaver
	[577] = "AGI", -- Demon Hunter: Havoc
	[581] = "AGI", -- Demon Hunter: Vengeance
	[1480] = "INT", -- Demon Hunter: Devourer (Midnight 12.1 - Intellect void caster)
	[1467] = "INT",
	[1468] = "INT",
	[1473] = "INT", -- Evoker: Devastation, Preservation, Augmentation
}

-- REWRITTEN (2026-09-23): the unknown-spec fallback above ("doesn't benefit")
-- fixed a real false positive (Holy Paladin nagged for Battle Shout) but
-- created the mirror-image false negative, reported next: a Rogue in group,
-- on a Warrior, never got nagged to cast Battle Shout on them even standing
-- right next to them with no buff up. Root cause is the SAME fragility in
-- both reports - C_PlayerInfo.GetPlayerSpecializationID(unit) for a GROUP
-- MEMBER (not the local player) can apparently take a while to resolve, or
-- possibly never resolve at all this session - and neither a "benefits when
-- unknown" nor a "doesn't benefit when unknown" default is correct while
-- spec is genuinely unresolved; whichever way it's flipped, some real case
-- reads wrong.
--
-- FIX: stop depending on spec resolution AT ALL for classes where it can
-- never change the answer. Warrior/Rogue/Hunter/Death Knight/Mage/Priest/
-- Warlock/Evoker each have EVERY spec on the SAME primary stat - class alone
-- already fully determines PHYSICAL-vs-INT for these 8 classes, with zero
-- ambiguity, so there's nothing for a spec lookup to ever resolve. Only
-- Paladin/Druid/Shaman/Monk/Demon Hunter genuinely mix stats across their
-- own specs (this is the whole reason this file went spec-based in the
-- first place - see the REWRITTEN 2026-09-19 entry in CLAUDE.md) and
-- actually need a real spec ID to answer correctly. Checking class first
-- makes the common case (8 of 13 classes) instant and deterministic
-- regardless of how slowly or unreliably spec info syncs for OTHER group
-- members, and shrinks the genuinely-ambiguous "spec still unknown" case
-- down to only the 5 classes where it's unavoidable.
local CLASS_UNIFORM_STAT = {
	WARRIOR = "STR",
	DEATHKNIGHT = "STR",
	ROGUE = "AGI",
	HUNTER = "AGI",
	MAGE = "INT",
	PRIEST = "INT",
	WARLOCK = "INT",
	EVOKER = "INT",
}

local function StatMatchesGroup(stat, statGroup)
	if statGroup == "INT" then return stat == "INT" end
	if statGroup == "PHYSICAL" then return stat == "STR" or stat == "AGI" end
	return true
end

-- def.statGroup: "INT" (Arcane Intellect) or "PHYSICAL" (Battle Shout -
-- Strength AND Agility both benefit from Attack Power). class is checked
-- FIRST (see CLASS_UNIFORM_STAT above); specID only matters for the 5
-- classes that actually mix stats across specs. For those, an unknown spec
-- (0, or an ID not yet in SPEC_PRIMARY_STAT - e.g. a brand new spec this
-- file hasn't been updated for) defaults to "doesn't benefit" - a
-- deliberately narrower blast radius than the OLD addon-wide default this
-- replaces, now that the 8 uniform classes never reach this fallback at all.
--
-- No API returns ANOTHER player's spec (C_PlayerInfo.GetPlayerSpecializationID,
-- which an older revision of this file called, does not exist - grep of Blizzard's
-- live source and every installed addon finds nothing; ElvUI itself scans the unit
-- tooltip for it, and the only real API, C_SpecializationInfo.GetInspectSpecialization,
-- needs a completed inspect). So a group member's specID is always 0 and the
-- group ROLE (UnitGroupRolesAssigned, set by LFG/the leader) is what narrows the
-- 5 mixed classes down. Only combinations where the role alone fixes the primary
-- stat are listed; anything else stays "doesn't benefit" exactly as before.
local ROLE_PRIMARY_STAT = {
	PALADIN = { HEALER = "INT", TANK = "STR", DAMAGER = "STR" },
	MONK = { HEALER = "INT", TANK = "AGI", DAMAGER = "AGI" },
	DRUID = { HEALER = "INT", TANK = "AGI" }, -- DAMAGER: Balance (INT) or Feral (AGI)
	SHAMAN = { HEALER = "INT" }, -- DAMAGER: Elemental (INT) or Enhancement (AGI)
	DEMONHUNTER = { TANK = "AGI" }, -- DAMAGER: Havoc (AGI) or Devourer (INT)
}

local function SpecBenefitsFromStatGroup(class, specID, statGroup, role)
	if not statGroup then return true end -- buff has no stat requirement at all
	local uniform = class and CLASS_UNIFORM_STAT[class]
	if uniform then return StatMatchesGroup(uniform, statGroup) end
	local stat = specID and SPEC_PRIMARY_STAT[specID]
	if not stat then
		local byRole = class and ROLE_PRIMARY_STAT[class]
		stat = byRole and role and byRole[role]
	end
	if not stat then return false end
	return StatMatchesGroup(stat, statGroup)
end

----------------------------------------------------------------
-- IterateGroup — calls fn("player") + all party/raid members
----------------------------------------------------------------
-- fn may return false to stop iteration early (performance optimization).
local function IterateGroup(fn)
	if fn("player") == false then return end
	if IsInRaid() then
		-- Iterate all 40 raid slots directly; GetNumGroupMembers() can return the
		-- sub-group size in some WoW contexts, missing members in other raid groups.
		for i = 1, 40 do
			local unit = RAID_UNITS[i]
			if UnitExists(unit) then
				if fn(unit) == false then return end
			end
		end
	else
		for i = 1, 4 do
			local unit = PARTY_UNITS[i]
			if UnitExists(unit) then
				if fn(unit) == false then return end
			end
		end
	end
end

----------------------------------------------------------------
-- Group unit cache — rebuilt once per UpdateAllIcons call.
-- Separates "who is in the group" from "does the buff scan" so that
-- the caster-presence check is never short-circuited by the buff scan.
----------------------------------------------------------------
-- Each entry: { unit = string, class = string }
local currentValidUnits = {}
local classMaxLevels = {} -- class → max player level among group members

-- BUG (fixed): BuildValidUnitCache required UnitIsVisible(unit) for a group member
-- to enter the cache at all - a 3D-render-distance check, not a group-membership or
-- aura-readability one. A Shaman's Earth Shield target (usually the tank) routinely
-- falls outside it while pulling ahead in M+, silently dropping them from the cache
-- entirely; every checkAny scan below then finds nobody to check and reports the
-- buff "missing" forever, regardless of whether it's actually placed and active.
-- Aura reads only need UnitExists/UnitIsConnected/alive: aura data syncs to the
-- client regardless of whether a unit is currently rendered. Git history shows UnitIsVisible was removed
-- from the per-unit isCheckable filters elsewhere in this file in the same commit
-- that added it here (07d1dd68) - the intent was clearly to stop gating on
-- visibility, this one call site was just missed. Affected every checkAny def
-- (Soulstone, Source of Magic, Blistering Scales, Symbiotic Relationship, both
-- Beacons), not just Earth Shield.

-- Entry tables are reused between passes (this runs on every refresh); `count`
-- is the live length, anything past it is trimmed so ipairs/# stay correct.
local function PushValidUnit(count, unit, class, spec, role)
	local entry = currentValidUnits[count]
	if not entry then
		entry = {}
		currentValidUnits[count] = entry
	end
	entry.unit, entry.class, entry.spec, entry.role = unit, class, spec, role
end

local function BuildValidUnitCache()
	wipe(classMaxLevels)
	local count = 0
	local inRaid = IsInRaid()
	local groupSize = GetNumGroupMembers()
	if groupSize == 0 then
		-- Solo
		count = 1
		PushValidUnit(1, "player", PLAYER_CLASS, GetPlayerSpecID())
		classMaxLevels[PLAYER_CLASS] = UnitLevel("player")
	else
		for i = 1, groupSize do
			local unit = inRaid and RAID_UNITS[i] or (i == 1 and "player" or PARTY_UNITS[i - 1])
			if
				UnitExists(unit)
				and (
					unit == "player"
					or (
						UnitIsPlayer(unit)
						and UnitIsConnected(unit)
						and UnitCanAssist("player", unit)
						and UnitPhaseReason(unit) == nil
					)
				)
			then
				local _, cls = UnitClass(unit)
				if cls then
					-- Spec (exact, player only) or group role (everyone else) for
					-- SpecBenefitsFromStatGroup filtering in CountMissingBuff - see
					-- ROLE_PRIMARY_STAT for why other members have no spec.
					local spec, role = 0, nil
					if unit == "player" then
						spec = GetPlayerSpecID()
					else
						role = UnitGroupRolesAssigned(unit)
					end
					count = count + 1
					PushValidUnit(count, unit, cls, spec, role)
					local level = UnitLevel(unit)
					if not classMaxLevels[cls] or level > classMaxLevels[cls] then
						classMaxLevels[cls] = level
					end
				end
			end
		end
	end

	for i = #currentValidUnits, count + 1, -1 do
		currentValidUnits[i] = nil
	end
end

-- Returns true if any group member of requiredClass meets the level requirement.
local function HasCasterForBuff(requiredClass, levelRequired)
	if not requiredClass then return true end
	local maxLevel = classMaxLevels[requiredClass]
	if not maxLevel then return false end
	return not levelRequired or maxLevel >= levelRequired
end

-- Count group members who are missing buff def and benefit from it.
-- playerOnly=true: only check the local player (non-provider receiver perspective).
local function CountMissingBuff(def, playerOnly)
	local missing = 0
	if playerOnly or #currentValidUnits <= 1 then
		local playerClass = PLAYER_CLASS
		if not SpecBenefitsFromStatGroup(playerClass, GetPlayerSpecID(), def.statGroup) then
			return 0
		end
		if not UnitIsDeadOrGhost("player") and not HasBuff("player", def) then missing = 1 end
		return missing
	end
	for _, data in ipairs(currentValidUnits) do
		if SpecBenefitsFromStatGroup(data.class, data.spec, def.statGroup, data.role) then
			-- Exclude dead units. For live non-player units, check connected status
			-- (UnitIsConnected is nil-safe: if the API doesn't exist, skip the check)
			-- AND range (UnitIsVisible - the established safe proxy for spell range
			-- in this codebase, see the top-level Secret Value Taint "Key patterns"
			-- section: UnitInRange returns a secret bool, UnitIsVisible doesn't).
			--
			-- BUG (fixed 2026-09-06), regression from the 2026-08-31 Earth Shield
			-- fix: removing UnitIsVisible from BuildValidUnitCache's own membership
			-- gate (correct - that gate feeds checkAny buffs like Earth Shield,
			-- which must NOT be range-gated per that fix's own reasoning) also
			-- removed the ONLY range check anywhere in this file - it turns out
			-- CountMissingBuff (THIS raid-buff "someone needs a rebuff" scan) had
			-- been implicitly range-filtered by the very same cache the whole time.
			-- Reported: "I should not be asked to apply buffs with no one in range" -
			-- confirmed, since currentValidUnits now includes far-away group members
			-- unconditionally, CountMissingBuff started counting them as legitimately
			-- "missing" a buff there's no way to actually cast on them right now.
			--
			-- FIX: add the range check back, but scoped to exactly this function -
			-- not the shared cache - so it can never again silently affect checkAny
			-- defs that must stay range-agnostic (Earth Shield, Soulstone, etc.).
			-- This is the OTHER, legitimate UnitIsVisible use case the top-level
			-- pattern note already distinguishes from group-roster membership.
			local isCheckable = not UnitIsDeadOrGhost(data.unit)
				and (data.unit == "player" or (not UnitIsConnected or UnitIsConnected(data.unit)))
				and (data.unit == "player" or UnitIsVisible(data.unit))
			if isCheckable and not HasBuff(data.unit, def) then missing = missing + 1 end
		end
	end
	return missing
end

----------------------------------------------------------------
-- FindHealer — find the healer unit in a party (dungeon) group.
-- Returns the unit token ("party1"–"party4") or nil.
-- Roles are assigned by LFG; returns nil for solo/raid/unassigned groups.
----------------------------------------------------------------
local function FindHealer()
	if IsInRaid() then return nil end
	if GetNumGroupMembers() < 1 then return nil end
	for i = 1, 4 do
		local unit = PARTY_UNITS[i]
		if UnitExists(unit) and UnitGroupRolesAssigned(unit) == "HEALER" then return unit end
	end
	return nil
end

----------------------------------------------------------------
-- GroupHasHealer — true when a group member (party or raid) other than the
-- player is assigned the HEALER role. Used to gate ally buffs that can only be
-- placed on a healer (e.g. Source of Magic), so they never nag when there is no
-- healer to receive them.
----------------------------------------------------------------
local function GroupHasHealer()
	if GetNumGroupMembers() < 1 then return false end
	if IsInRaid() then
		for i = 1, 40 do
			local unit = RAID_UNITS[i]
			if
				UnitExists(unit)
				and not UnitIsUnit(unit, "player")
				and UnitGroupRolesAssigned(unit) == "HEALER"
			then
				return true
			end
		end
	else
		for i = 1, 4 do
			local unit = PARTY_UNITS[i]
			if UnitExists(unit) and UnitGroupRolesAssigned(unit) == "HEALER" then return true end
		end
	end
	return false
end

----------------------------------------------------------------
-- CheckBuff — compute (providerInGroup, buffMissing) for a def
----------------------------------------------------------------
local function CheckBuff(def)
	-- Instance gate
	if def.requireInstance then
		local _, instanceType = IsInInstance()
		if instanceType == "none" then return false, false end
	end

	-- Group gate: hide when solo (no group members present)
	if def.requiresGroup and GetNumGroupMembers() < 1 then return false, false end

	-- Healer gate: hide when there is no healer in the group to place it on.
	if def.requiresHealer and not GroupHasHealer() then return false, false end

	-- Spec gate
	if def.requireSpec then
		local specID = GetPlayerSpecID()
		local valid = false
		for _, s in ipairs(def.requireSpec) do
			if s == specID then
				valid = true
				break
			end
		end
		if not valid then return false, false end
	end

	-- Level gate
	if def.levelRequired and UnitLevel("player") < def.levelRequired then return false, false end

	-- excludeSpellID: hide if player knows any of these
	if def.excludeSpellID then
		local ids = type(def.excludeSpellID) == "table" and def.excludeSpellID
			or { def.excludeSpellID }
		for _, sid in ipairs(ids) do
			if IsSpellKnown(sid) then return false, false end
		end
	end

	-- requiresSpellID: only show if player knows this spell
	if def.requiresSpellID and not IsSpellKnown(def.requiresSpellID) then return false, false end

	-- readyCheckOnly
	if def.readyCheckOnly and not inReadyCheck then return false, false end

	local playerClass = PLAYER_CLASS

	-- checkSelf: only check the local player
	if def.checkSelf then
		if def.class and playerClass ~= def.class then return false, false end

		-- customCheck replaces HasBuff entirely
		if def.customCheck then
			local result = def.customCheck()
			if result == nil then return false, false end
			return true, result == true
		end

		local castID = def.castID or (def.spellID and def.spellID[1])
		if castID and not IsSpellKnown(castID) then return false, false end
		local missing = not UnitIsDeadOrGhost("player") and not HasBuff("player", def)
		return true, missing
	end

	-- checkPet: show when player has no pet
	if def.checkPet then
		if def.class and playerClass ~= def.class then return false, false end

		if def.customCheck then
			local result = def.customCheck()
			if result == nil then return false, false end
			return true, result == true
		end

		if def.excludeIfBuff then
			for _, buffID in ipairs(def.excludeIfBuff) do
				local ok, data = pcall(C_UnitAuras.GetUnitAuraBySpellID, "player", buffID)
				if ok and data then return true, false end -- buff present → no pet needed
			end
		end
		local missing = not UnitIsDeadOrGhost("player") and not UnitExists("pet")
		return true, missing
	end

	-- checkAny / raid buff: use pre-built unit cache for correct caster detection.
	-- BuildValidUnitCache() is called once per UpdateAllIcons — classMaxLevels is
	-- fully populated before any per-buff check runs, so the caster-presence test
	-- is never short-circuited by the buff scan (the previous single-pass approach
	-- would early-return when the player was missing the buff, stopping iteration
	-- before the actual caster unit was reached).
	--
	-- Scope:
	--   No caster of def.class in group          → hide entirely
	--   Player IS the caster (knows the spell)   → scan full group (provider view)
	--   Player is NOT the caster, caster present → check player only (receiver view)
	--   checkAny buffs                           → only shown to the provider

	if not HasCasterForBuff(def.class, def.levelRequired) then return false, false end

	local isProvider = false
	if def.class and playerClass == def.class then
		local castID = def.castID or (def.spellID and def.spellID[1])
		if not castID or IsSpellKnown(castID) then isProvider = true end
	end

	if def.checkAny then
		-- checkAny (targeted group buffs): only shown to the provider.
		if not isProvider then return false, false end
		local anyHas = false
		for _, data in ipairs(currentValidUnits) do
			local isCheckable = not UnitIsDeadOrGhost(data.unit)
				and (data.unit == "player" or (not UnitIsConnected or UnitIsConnected(data.unit)))
			if isCheckable and HasBuff(data.unit, def) then
				anyHas = true
				break
			end
		end
		-- casterBuffId: combat-accessible fallback (e.g. symbioticRelationship)
		if not anyHas and def.casterBuffId then
			local ok, data = pcall(C_UnitAuras.GetUnitAuraBySpellID, "player", def.casterBuffId)
			if ok and data then anyHas = true end
		end
		return true, not anyHas
	else
		-- Raid buff: provider scans the whole group; non-provider checks only themselves.
		-- CountMissingBuff applies SpecBenefitsFromStatGroup filtering, spec by spec (e.g.
		-- Havoc/Vengeance Demon Hunters don't count as "missing intellect", but their own
		-- Devourer spec does; Fury Warriors don't count as "missing Arcane Intellect").
		local missing = CountMissingBuff(def, not isProvider)
		return true, missing > 0
	end
end

----------------------------------------------------------------
-- CheckConsumable — compute (show, missing) for a consumable def
----------------------------------------------------------------
local function CheckConsumable(def)
	if def.readyCheckOnly and not inReadyCheck then return false, false end
	if def.visibilityCondition and not def.visibilityCondition() then return false, false end
	if def.levelRequired and UnitLevel("player") < def.levelRequired then return false, false end

	if def.excludeIfSpellKnown then
		for _, sid in ipairs(def.excludeIfSpellKnown) do
			if IsSpellKnown(sid) then return false, false end
		end
	end

	-- casterClass: require this class in group (e.g. healthstone needs Warlock)
	-- unit == "player" is always a real player; other units need UnitIsPlayer since
	-- group NPCs (Delve companions, etc.) can otherwise pass a UnitClass() check.
	if def.casterClass then
		local found = false
		IterateGroup(function(unit)
			if unit ~= "player" and not UnitIsPlayer(unit) then return end
			local _, cls = UnitClass(unit)
			if cls == def.casterClass then
				found = true
				return false
			end
		end)
		if not found then return false, false end
	end

	-- During combat/encounters, icon scans (buffIconID) and non-whitelisted aura checks
	-- are restricted and return nil — indistinguishable from "missing". Don't show these
	-- consumables during combat to avoid permanent false reminders. (Matches reference approach.)
	-- Weapon enchant and inventory checks (checkWeaponEnchant/checkWeaponEnchantOH/itemID)
	-- are always safe and bypass this gate.
	if inCombat then
		local safeAlways = def.checkWeaponEnchant or def.checkWeaponEnchantOH or def.itemID
		if not safeAlways then
			local hasIconCheck = def.buffIconID ~= nil
			local hasUnsafeSpell = def.spellID
				and #def.spellID > 0
				and not IsIDsCombatSafe(def.spellID)
			if hasIconCheck or hasUnsafeSpell then
				return false, false -- hide during combat; can't safely query
			end
		end
	end

	return true, not HasConsumable(def)
end

----------------------------------------------------------------
-- GetRemindIcon — resolve the texture/coords for a reminder icon
----------------------------------------------------------------
local function GetRemindIcon(def)
	if def.displayIcon then
		local t = type(def.displayIcon) == "table" and def.displayIcon[1] or def.displayIcon
		return t, true -- true = use raw coords (0,1,0,1)
	end
	local castID = def.castSpellID or def.castID or (def.spellID and def.spellID[1])
	if castID then return C_Spell.GetSpellTexture(castID), false end
	return nil, false
end

-- MakeToggleLabel — options toggle label with icon + class-colored class name
local function MakeToggleLabel(def)
	local tex = GetRemindIcon(def)
	local iconStr = tex and ("|T" .. tostring(tex) .. ":16:16:0:0|t ") or ""

	local cls = def.class and (def.class:sub(1, 1) .. def.class:sub(2):lower()) or nil
	local clsStr = ""
	if cls then
		local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[def.class]
		local hex = c and string.format("%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) or "ffffff"
		clsStr = " |cff" .. hex .. "(" .. cls .. ")|r"
	end

	return iconStr .. def.name .. clsStr
end

----------------------------------------------------------------
-- Battle Resurrection helpers
----------------------------------------------------------------
-- Returns the shared-pool charge table from Rebirth (20484), which Blizzard
-- uses as the authoritative source for all BR charges.
local function GetBRChargesInfo()
	return C_Spell.GetSpellCharges and C_Spell.GetSpellCharges(20484) or nil
end

----------------------------------------------------------------
-- Icon grid
--
-- Icons fill a line in the grow direction, then start the next line in the wrap direction.
-- The first icon never moves, so the grid only grows away from the mover.
----------------------------------------------------------------
local STEP_X = { LEFT = -1, RIGHT = 1, UP = 0, DOWN = 0 }
local STEP_Y = { LEFT = 0, RIGHT = 0, UP = 1, DOWN = -1 }
local ONE_LINE = 1000

local function GrowsVertically(db) return (STEP_Y[db.growDirection] or 0) ~= 0 end

-- The saved wrap direction only counts when it is across the grow direction.
local function GrowDirections(db)
	local grow, wrap = db.growDirection or "RIGHT", db.wrapDirection
	if GrowsVertically(db) then return grow, wrap == "LEFT" and "LEFT" or "RIGHT" end
	return grow, wrap == "UP" and "UP" or "DOWN"
end

local function GridRows(count, perLine, vertical)
	local rows = vertical and math.min(count, perLine) or math.ceil(count / perLine)
	return math.max(rows, 1)
end

local grid = {} -- reused on every pass
local function UpdateGrid(db, count)
	local grow, wrap = GrowDirections(db)
	local perLine = db.perLine > 0 and db.perLine or ONE_LINE
	local vertical = GrowsVertically(db)
	grid.size = E:Scale(db.iconSize or 36)
	grid.pitch = grid.size + E:Scale(db.iconSpacing or 4)
	grid.perLine = perLine
	grid.growX, grid.growY = STEP_X[grow], STEP_Y[grow]
	grid.wrapX, grid.wrapY = STEP_X[wrap], STEP_Y[wrap]
	grid.up = grid.growY + grid.wrapY > 0
	grid.left = grid.growX + grid.wrapX < 0
	grid.singleColumn = vertical and perLine == ONE_LINE
	-- a hidden grid still keeps the room of one icon, so the mana bar has a steady place
	grid.extraHeight = (GridRows(count, perLine, vertical) - 1) * grid.pitch
end

local function GridOffset(index)
	local pos = (index - 1) % grid.perLine
	local line = floor((index - 1) / grid.perLine)
	return (pos * grid.growX + line * grid.wrapX) * grid.pitch,
		(pos * grid.growY + line * grid.wrapY) * grid.pitch
end

----------------------------------------------------------------
-- Module state
----------------------------------------------------------------
local anchorFrame -- what ElvUI's mover drags
local content -- pixel-aligned copy of it; icons and mana bar hang off this one
local iconSlots = {}
local manaAnchor -- what the detached mana bar's mover drags
local manaBarFrame
local manaBar
local manaText
local healerUnit

----------------------------------------------------------------
-- Icon skinning
----------------------------------------------------------------
local function SkinIcon(frame)
	if not frame then return end
	if frame.tex then
		local tc = E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }
		frame.tex:SetTexCoord(unpack(tc))
	end
	if not frame._vtBorderDone then
		local function MakeLine(parent)
			local t = parent:CreateTexture(nil, "OVERLAY", nil, 7)
			t:SetColorTexture(0, 0, 0, 1)
			return t
		end
		local px = E:Scale(1)
		local bTop = MakeLine(frame)
		bTop:SetHeight(px)
		bTop:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
		bTop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
		local bBot = MakeLine(frame)
		bBot:SetHeight(px)
		bBot:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
		bBot:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		local bL = MakeLine(frame)
		bL:SetWidth(px)
		bL:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
		bL:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
		local bR = MakeLine(frame)
		bR:SetWidth(px)
		bR:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
		bR:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
		frame._vtBorderDone = true
	end
	VT:ApplySegmentStyle(frame)
end

-- The three Apply*/Set* helpers below write to every icon on every refresh; they
-- remember what they last applied (fields on our own icon frames) and skip the
-- ClearAllPoints/SetPoint/SetTexture churn when nothing changed.
local function SetStackTextPoint(frame, anchor, ox, oy)
	if frame._vtStackAnchor == anchor and frame._vtStackX == ox and frame._vtStackY == oy then
		return
	end
	frame._vtStackAnchor, frame._vtStackX, frame._vtStackY = anchor, ox, oy
	frame.stackText:ClearAllPoints()
	frame.stackText:SetPoint(anchor, frame, anchor, ox, oy)
end

local function ApplyStackTextPos(frame)
	if not frame or not frame.stackText then return end
	local db = GetDB()
	local anchor = (db and db.stackAnchor) or "BOTTOMRIGHT"
	local ox, oy = -1, 1
	if db then
		if db.stackOffsetX ~= nil then ox = db.stackOffsetX end
		if db.stackOffsetY ~= nil then oy = db.stackOffsetY end
	end
	SetStackTextPoint(frame, anchor, ox, oy)
end

local function ApplyBRStackTextPos(frame)
	if not frame or not frame.stackText then return end
	local brdb = GetBRDB()
	local anchor = (brdb and brdb.brStackAnchor) or "BOTTOMRIGHT"
	local ox = (brdb and brdb.brStackOffsetX ~= nil) and brdb.brStackOffsetX or -1
	local oy = (brdb and brdb.brStackOffsetY ~= nil) and brdb.brStackOffsetY or 1
	SetStackTextPoint(frame, anchor, ox, oy)
end

local TEXCOORDS = E.TexCoords or { 0.08, 0.92, 0.08, 0.92 }

local function SetSlotIcon(frame, texture, rawCoords)
	if frame._vtIcon == texture and frame._vtIconRaw == rawCoords then return end
	frame._vtIcon, frame._vtIconRaw = texture, rawCoords
	frame.tex:SetTexture(texture)
	if rawCoords then
		frame.tex:SetTexCoord(0, 1, 0, 1)
	else
		frame.tex:SetTexCoord(unpack(TEXCOORDS))
	end
end

local function SetSlotLabel(frame, text)
	if text == nil or text == "" then
		if frame._vtLabel ~= false then
			frame._vtLabel = false
			frame.labelText:Hide()
		end
	elseif frame._vtLabel ~= text then
		frame._vtLabel = text
		frame.labelText:SetText(text)
		frame.labelText:Show()
	end
end

-- Cooldown swipe of the spell this reminder asks you to cast. ignoreGCD keeps the
-- swipe from flashing on every global cooldown; the duration object (rather than
-- start/duration numbers) is what stays usable when the cooldown is secret.
local function SetSlotSpellCooldown(cooldown, spellID)
	local duration = spellID and IsSpellKnown(spellID) and GetSpellCooldownDuration(spellID, true)
	if duration then
		cooldown:SetCooldownFromDurationObject(duration, true)
	else
		cooldown:Clear()
	end
end

local function CreateIconFrame(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(36, 36)

	local tex = f:CreateTexture(nil, "ARTWORK")
	tex:SetAllPoints()
	f.tex = tex

	local cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
	cd:SetAllPoints()
	cd:SetSwipeColor(0, 0, 0, 0.8)
	cd:SetDrawEdge(false)
	cd:SetSwipeTexture("Interface\\Buttons\\WHITE8X8")
	f.cooldown = cd

	-- Stack text must be above the cooldown sweep (child frames render above
	-- parent textures/fontstrings).  Put it on a holder frame with higher level.
	local stHolder = CreateFrame("Frame", nil, f)
	stHolder:SetAllPoints()
	stHolder:SetFrameLevel(cd:GetFrameLevel() + 2)
	local st = stHolder:CreateFontString(nil, "OVERLAY")
	st:SetFont(VT_FONT or "Fonts\\FRIZQT__.TTF", 12, "OUTLINE")
	st:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
	f.stackText = st

	-- Label text: small identifying text shown at the top of the icon (e.g. "Me" / "Ally")
	local lt = stHolder:CreateFontString(nil, "OVERLAY")
	lt:SetFont(VT_FONT or "Fonts\\FRIZQT__.TTF", 9, "OUTLINE")
	lt:SetPoint("TOP", f, "TOP", 0, -1)
	lt:SetTextColor(1, 1, 1, 1)
	lt:Hide()
	f.labelText = lt

	SkinIcon(f)
	return f
end

----------------------------------------------------------------
-- Layout
--
-- Sizes and gaps go through E:Scale() once (whole screen pixels, floored like
-- ElvUI's own frames). Offsets are then plain sums of those numbers, all measured
-- from content's TOPLEFT corner: rounding each edge separately is what used to put
-- the mana bar's top 1px below where the icons' top was.
----------------------------------------------------------------
local function PlaceSlot(frame, idx, oYBase)
	local sz = grid.size
	local x, y = GridOffset(idx)
	y = y + oYBase
	if frame._vtSize ~= sz then
		frame._vtSize = sz
		frame:SetSize(sz, sz)
	end
	if frame._vtX ~= x or frame._vtY ~= y then
		frame._vtX, frame._vtY = x, y
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
	end
end

-- Offset that moves an edge at v (UI units) onto the nearest screen pixel. Exact halves
-- always go down, so float noise can't flip them between refreshes.
local function PixelOffset(v)
	local m = E.mult
	return floor(v / m + 0.499) * m - v
end

-- ElvUI movers store whole UI units, which fall between screen pixels on most UI scales
-- (1 unit = 1.5px at 4K / 0.533): every edge then rounds on its own and sizes/gaps come
-- out a pixel off. content sits at the same place, moved onto the pixel grid, plus the
-- user's own nudge (the only way to reach the pixels the mover skips).
local function SnappedOffset(anchor, nudgeX, nudgeY)
	local left, top = anchor:GetLeft(), anchor:GetTop()
	if not left or not top then return nil end

	-- A drag leaves the mover at a fractional offset but saves the rounded one: use the
	-- saved one right away, so nothing moves at the next reload.
	local dx, dy = 0, 0
	if anchor.mover then
		local _, _, _, mx, my = anchor.mover:GetPoint()
		if mx and my then
			dx, dy = E:Round(mx) - mx, E:Round(my) - my
		end
	end
	return dx + PixelOffset(left + dx) + nudgeX * E.mult,
		dy + PixelOffset(top + dy) + nudgeY * E.mult
end

local function AlignContent()
	local db = GetDB()
	if not db then return end
	local dx, dy = SnappedOffset(anchorFrame, db.nudgeX or 0, db.nudgeY or 0)
	if not dx or (content._vtX == dx and content._vtY == dy) then return end
	content._vtX, content._vtY = dx, dy
	content:ClearAllPoints()
	content:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", dx, dy)
end

-- ElvUI's mover only follows the anchor through a SetSize hook that bails out in combat
-- (Movers.lua SizeChanged), and it is created at whatever size the anchor has at that
-- moment. With a hard-coded 36x36 at creation the mover and the saved BOTTOM point were
-- off from the real icon size after every reload until the first layout pass - and
-- for good if that pass happened in combat. Size both explicitly, defer in combat.
local pendingMovers = {} -- anchors whose mover still has the old size
local moverSizeFrame = CreateFrame("Frame")
moverSizeFrame:SetScript("OnEvent", function(self)
	self:UnregisterEvent("PLAYER_REGEN_ENABLED")
	for anchor in pairs(pendingMovers) do
		anchor.mover:SetSize(anchor._vtW, anchor._vtH)
	end
	wipe(pendingMovers)
end)

local function SyncAnchorSize(anchor, w, h)
	if anchor._vtW ~= w or anchor._vtH ~= h then
		anchor._vtW, anchor._vtH = w, h
		anchor:SetSize(w, h)
	end
	local mover = anchor.mover
	if not mover then return end
	local mw, mh = mover:GetSize()
	if mw == w and mh == h then return end
	if InCombatLockdown() then
		pendingMovers[anchor] = true
		moverSizeFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	else
		mover:SetSize(w, h)
	end
end

-- Battle res first, then Bloodlust, then the buffs: a hidden one leaves no hole.
local function SlotRank(slot)
	if slot.isBR then return 1 end
	return slot.isBloodlust and 2 or 3
end

local function CountShown(slots)
	local count = 0
	for _, slot in ipairs(slots) do
		if slot.frame:IsShown() then count = count + 1 end
	end
	return count
end

local function LayoutVisible(slots, extraOY)
	local sz = grid.size
	-- The mover highlights anchorFrame, so it has to have the real icon size.
	SyncAnchorSize(anchorFrame, sz, sz)
	if content._vtSize ~= sz then
		content._vtSize = sz
		content:SetSize(sz, sz)
	end
	AlignContent()
	local idx = 0
	for rank = 1, 3 do
		for _, slot in ipairs(slots) do
			if SlotRank(slot) == rank and slot.frame:IsShown() then
				idx = idx + 1
				PlaceSlot(slot.frame, idx, extraOY)
			end
		end
	end
end

----------------------------------------------------------------
-- Mana bar placement. Detached, it sits on its own mover. Attached, it is always outside the
-- whole grid, on the side chosen in the options.
-- ABOVE a grid growing down, the bar takes over the icons' top edge and the icons move down
-- by barH + gap (ManaBarShift), so the block's top never moves. In the other cases the first
-- icon stays put and the bar follows the last row.
-- The bar lines up with the first icon's outer edge, or is centered on a single column.
----------------------------------------------------------------
local function GetManaBarSize(mdb)
	return E:Scale(mdb.barWidth or 150), E:Scale(mdb.barHeight or 8), E:Scale(mdb.barGap or 4)
end

local function IsManaBarAbove(mdb) return (mdb.position or "ABOVE") == "ABOVE" end

local function ManaBarShift()
	local mdb = GetHealerManaDB()
	if not mdb or not mdb.attached then return 0 end
	if not manaBarFrame or not manaBarFrame:IsShown() then return 0 end
	if grid.up or not IsManaBarAbove(mdb) then return 0 end
	local _, h, gap = GetManaBarSize(mdb)
	return -(h + gap)
end

local function ManaBarX(w)
	if grid.singleColumn then
		local x = (grid.size - w) / 2
		return x + PixelOffset(x)
	end
	return grid.left and grid.size - w or 0
end

local function ManaBarY(above, h, gap)
	if above then return grid.up and grid.extraHeight + gap + h or 0 end
	return -(grid.size + gap) - (grid.up and 0 or grid.extraHeight)
end

-- The detached bar's mover only shows up in /moveui while it has something to move.
local MANA_MOVER = "VTHealerManaBarMover"
local function IsManaBarLoose(mdb) return GetDB().enable and mdb.enable and not mdb.attached end

local function UpdateManaMover()
	local mdb = GetHealerManaDB()
	if not manaAnchor or not mdb then return end
	local w, h = GetManaBarSize(mdb)
	SyncAnchorSize(manaAnchor, w, h)
	local wanted = IsManaBarLoose(mdb)
	if wanted and E.DisabledMovers[MANA_MOVER] then
		E:EnableMover(MANA_MOVER)
	elseif not wanted and E.CreatedMovers[MANA_MOVER] then
		E:DisableMover(MANA_MOVER)
	end
end

local function ManaBarPoint(mdb, w, h, gap)
	if not mdb.attached then return manaAnchor, SnappedOffset(manaAnchor, 0, 0) end
	return content, ManaBarX(w), ManaBarY(IsManaBarAbove(mdb), h, gap)
end

local manaPos = {} -- last values PositionManaBar applied
local function PositionManaBar()
	local mdb = GetHealerManaDB()
	if not mdb or not manaBarFrame or not grid.size then return end
	local w, h, gap = GetManaBarSize(mdb)
	local anchor, x, y = ManaBarPoint(mdb, w, h, gap)
	if not x then return end

	if manaPos.w ~= w or manaPos.h ~= h then
		manaPos.w, manaPos.h = w, h
		manaBarFrame:SetSize(w, h)
	end
	-- Nothing about the placement changed (the common case on every aura refresh).
	if manaPos.anchor == anchor and manaPos.x == x and manaPos.y == y then return end
	manaPos.anchor, manaPos.x, manaPos.y = anchor, x, y
	manaBarFrame:ClearAllPoints()
	manaBarFrame:SetPoint("TOPLEFT", anchor, "TOPLEFT", x, y)
end

----------------------------------------------------------------
-- Healer tracking - UNIT_POWER_UPDATE fires constantly for every unit in the
-- game (raid frames, nameplates, ...), so it is only registered for the one
-- healer unit being shown, and dropped again the moment there isn't one.
----------------------------------------------------------------
local manaEvents -- event frame, created in init
local function SetHealerUnit(unit)
	if healerUnit == unit then return end
	healerUnit = unit
	if not manaEvents then return end
	manaEvents:UnregisterEvent("UNIT_POWER_UPDATE")
	if unit then manaEvents:RegisterUnitEvent("UNIT_POWER_UPDATE", unit) end
end

-- Styling that only changes with the options; remembered so a refresh doesn't
-- re-issue SetFont/SetBackdropColor/... for every aura event.
local manaStyle = {}
local function ApplyManaStyle(mdb)
	local bgAlpha = mdb.bgAlpha or 0.5
	if manaStyle.bgAlpha ~= bgAlpha then
		manaStyle.bgAlpha = bgAlpha
		manaBarFrame:SetBackdropColor(0, 0, 0, bgAlpha)
	end

	local bc = mdb.barColor
	local r, g, b, a =
		bc and bc.r or 0.0, bc and bc.g or 0.44, bc and bc.b or 0.87, bc and bc.a or 1.0
	if
		manaBar and (manaStyle.r ~= r or manaStyle.g ~= g or manaStyle.b ~= b or manaStyle.a ~= a)
	then
		manaStyle.r, manaStyle.g, manaStyle.b, manaStyle.a = r, g, b, a
		manaBar:SetStatusBarColor(r, g, b, a)
	end

	if not manaText then return end
	if mdb.showText == false then
		if manaStyle.showText ~= false then
			manaStyle.showText = false
			manaText:Hide()
		end
		return
	end
	local tc = mdb.textColor
	local tr, tg, tb, ta =
		tc and tc.r or 1.0, tc and tc.g or 1.0, tc and tc.b or 1.0, tc and tc.a or 1.0
	local textSize = mdb.textSize or 11
	if
		manaStyle.showText ~= true
		or manaStyle.tr ~= tr
		or manaStyle.tg ~= tg
		or manaStyle.tb ~= tb
		or manaStyle.ta ~= ta
	then
		manaStyle.tr, manaStyle.tg, manaStyle.tb, manaStyle.ta = tr, tg, tb, ta
		manaText:SetTextColor(tr, tg, tb, ta)
	end
	if manaStyle.showText ~= true or manaStyle.textSize ~= textSize then
		manaStyle.textSize = textSize
		manaText:SetFont(VT_FONT or "Fonts\\FRIZQT__.TTF", textSize, "OUTLINE")
	end
	if manaStyle.showText ~= true then
		manaStyle.showText = true
		manaText:Show()
	end
end

----------------------------------------------------------------
-- UpdateManaBar — show/update the healer mana bar, or hide it.
-- valuesOnly: just refresh the bar value/text (the UNIT_POWER_UPDATE path);
-- styling and placement are skipped while the bar is already up.
----------------------------------------------------------------
local function UpdateManaBar(valuesOnly)
	if not manaBarFrame then return end
	local db = GetDB()
	local mdb = GetHealerManaDB()
	if not db or not db.enable or not mdb or not mdb.enable then
		SetHealerUnit(nil)
		manaBarFrame:Hide()
		return
	end

	local testMode = db.testMode
	local unit, power, maxPower, pct100

	if testMode then
		-- No real dungeon/healer required - fake a partially-drained mana pool so
		-- the bar and its text are visible for positioning anywhere.
		power, maxPower, pct100 = 65, 100, 65
		SetHealerUnit(nil)
	else
		if valuesOnly and healerUnit and manaBarFrame:IsShown() then
			-- A power tick can't change the instance or who the healer is; the full
			-- refresh (roster/zone/role events) re-validates both.
			unit = healerUnit
		else
			-- Only show inside party instances (dungeons / M+)
			local _, instanceType = IsInInstance()
			if instanceType ~= "party" then
				SetHealerUnit(nil)
				manaBarFrame:Hide()
				return
			end

			unit = FindHealer()
			SetHealerUnit(unit)
			if not unit then
				manaBarFrame:Hide()
				return
			end
		end

		power = UnitPower(unit, 0)
		maxPower = UnitPowerMax(unit, 0)
		-- Values may be tainted in our context. Guard comparisons with issecretvalue.
		-- SetMinMaxValues/SetValue are Blizzard C calls and accept tainted args.
		if not maxPower or (not issecretvalue(maxPower) and maxPower == 0) then
			manaBarFrame:Hide()
			return
		end

		-- UnitPowerPercent with ScaleTo100 returns 0–100 via Blizzard C.
		pct100 = UnitPowerPercent(unit, 0, false, CurveConstants.ScaleTo100)
	end

	local wasShown = manaBarFrame:IsShown()
	if not (valuesOnly and wasShown) then ApplyManaStyle(mdb) end

	-- Bar fill — Blizzard C calls accept tainted values
	if manaBar then
		manaBar:SetMinMaxValues(0, maxPower)
		manaBar:SetValue(power or 0)
	end

	-- Text: avoid Lua arithmetic operators (throw on tainted numbers).
	-- string.format is a C call — propagates taint silently, never throws.
	-- SetText is a Blizzard C call — accepts tainted strings fine.
	if manaText and mdb.showText ~= false and pct100 ~= nil then
		manaText:SetText(string.format("%.0f", pct100))
	end

	if not (valuesOnly and wasShown) then PositionManaBar() end
	if not wasShown then manaBarFrame:Show() end
end

----------------------------------------------------------------
-- UpdateAllIcons
----------------------------------------------------------------
local function UpdateAllIcons()
	UpdateManaMover()
	local db = GetDB()
	if not db or not db.enable or not anchorFrame then
		if anchorFrame then anchorFrame:Hide() end
		if manaBarFrame then manaBarFrame:Hide() end
		return
	end
	anchorFrame:Show()

	local testMode = db.testMode

	-- Build group unit cache once per refresh so CheckBuff's caster-presence check
	-- (HasCasterForBuff) is complete before any per-buff scan runs.
	BuildValidUnitCache()

	local buffDB = db.buffs or {}
	local brdb = db.battleRes

	-- Icon size/position are set once per pass in LayoutVisible, not here.
	local anyVisible = false
	for _, slot in ipairs(iconSlots) do
		if slot.isBR then
			ApplyBRStackTextPos(slot.frame)
		else
			ApplyStackTextPos(slot.frame)
		end

		if slot.isBR then
			-- Show in raid/M+ difficulties for ALL classes — icon indicates whether
			-- a battle res is available in the group.
			-- Also match any instanceType=="raid" to cover new Midnight difficulty IDs.
			local inBRDiff = testMode
			if not inBRDiff and brdb and brdb.enable then
				local instanceType, diffID = GetCachedInstance()
				inBRDiff = BR_DIFFICULTIES[diffID] or instanceType == "raid"
			end
			if not brdb or not brdb.enable or not inBRDiff then
				slot.frame:Hide()
			else
				-- Use Rebirth (20484) as the icon — consistent across all classes.
				SetSlotIcon(
					slot.frame,
					C_Spell.GetSpellTexture(20484) or [[Interface\Icons\Spell_Nature_Reincarnation]]
				)
				slot.frame:Show()
				anyVisible = true

				-- Cooldown shows the charge REGEN timer:
				-- C_Spell.GetSpellCharges(20484) tracks the shared raid charge pool.
				local chargesInfo = GetBRChargesInfo()
				if testMode then
					-- Fake a partial-cooldown state so the timer swipe is visible for
					-- positioning, even outside a real raid/M+ charge pool.
					slot.frame.cooldown:SetCooldown(GetTime() - 60, 300)
				elseif brdb.showTimer and chargesInfo and chargesInfo.cooldownDuration > 0 then
					slot.frame.cooldown:SetCooldown(
						chargesInfo.cooldownStartTime,
						chargesInfo.cooldownDuration
					)
				else
					slot.frame.cooldown:SetCooldown(0, 0)
				end

				-- Stack count = current available charges
				if brdb.showStacks then
					local cur = testMode and 2 or (chargesInfo and chargesInfo.currentCharges or 0)
					if cur > 0 then
						slot.frame.stackText:SetText(cur)
						slot.frame.stackText:Show()
					else
						slot.frame.stackText:Hide()
					end
				else
					slot.frame.stackText:Hide()
				end
			end
		elseif slot.isBloodlust then
			-- Stays visible the whole pull whenever in a group, rather than hiding
			-- once used - desaturated with a countdown (the Sated-class lockout
			-- debuff's own remaining time) while on cooldown, full color the moment
			-- it's available again.
			local lustdb = GetLustDB()
			local inGroup = testMode or GetNumGroupMembers() > 0
			if not lustdb or not lustdb.enable or not inGroup then
				slot.frame:Hide()
			else
				SetSlotIcon(
					slot.frame,
					C_Spell.GetSpellTexture(2825) or [[Interface\Icons\Spell_Nature_BloodLust]]
				)
				slot.frame.stackText:Hide()

				if testMode then
					-- Fake a partial-cooldown state so the desaturated/countdown look is
					-- visible for positioning, matching the BR slot's own convention above.
					slot.frame.tex:SetDesaturated(true)
					slot.frame.cooldown:SetCooldown(GetTime() - 200, 600)
				else
					local sated = GetSatedAura()
					if sated then
						slot.frame.tex:SetDesaturated(true)
						-- duration/expirationTime on an AuraData table have been secret
						-- even for the player's own debuff elsewhere in this addon (see
						-- CooldownManagerSkin's button.texture bug in CLAUDE.md) - guard
						-- before comparing, per this codebase's established pattern.
						local dur, exp = sated.duration, sated.expirationTime
						if
							dur
							and exp
							and not issecretvalue(dur)
							and not issecretvalue(exp)
							and dur > 0
							and exp > 0
						then
							slot.frame.cooldown:SetCooldown(exp - dur, dur)
						else
							slot.frame.cooldown:SetCooldown(0, 0)
						end
					else
						slot.frame.tex:SetDesaturated(false)
						slot.frame.cooldown:SetCooldown(0, 0)
					end
				end

				slot.frame:Show()
				anyVisible = true
			end
		else
			local def = DefByKey[slot.key]
			if not def or not buffDB[slot.key] then
				slot.frame:Hide()
			else
				local visible, missing
				if testMode then
					-- Pretend every enabled reminder is currently missing, so the whole
					-- configured layout shows at once for positioning/testing.
					visible, missing = true, true
				elseif def.section == "consumable" then
					visible, missing = CheckConsumable(def)
				else
					visible, missing = CheckBuff(def)
				end

				if visible and missing then
					local tex, rawCoords = GetRemindIcon(def)
					if tex then
						SetSlotIcon(slot.frame, tex, rawCoords)
						SetSlotSpellCooldown(
							slot.frame.cooldown,
							def.castSpellID or def.castID or (def.spellID and def.spellID[1])
						)
						slot.frame.stackText:Hide()
						-- Label text
						local lbl = db.buffLabels and db.buffLabels[slot.key]
						if lbl == nil then lbl = def.labelDefault end
						SetSlotLabel(slot.frame, lbl)
						slot.frame:Show()
						anyVisible = true
					else
						slot.frame:Hide()
					end
				else
					slot.frame:Hide()
				end
			end
		end
	end

	-- The bar needs the grid's height, and the icons need to know whether the bar is shown.
	UpdateGrid(db, CountShown(iconSlots))
	UpdateManaBar()
	LayoutVisible(iconSlots, ManaBarShift())
	if not anyVisible then anchorFrame:Hide() end
end

----------------------------------------------------------------
-- Full refresh
----------------------------------------------------------------
local function RefreshAll() UpdateAllIcons() end

----------------------------------------------------------------
-- Encounter event frame — file-load time registration.
-- ENCOUNTER_START/END are non-restricted events.
-- BR charge display uses C_Spell.GetSpellCharges(20484) read on every
-- UpdateAllIcons() call (triggered by ENCOUNTER_START/END and UNIT_AURA).
----------------------------------------------------------------
local brLogFrame = CreateFrame("Frame")
brLogFrame:RegisterEvent("ENCOUNTER_START")
brLogFrame:RegisterEvent("ENCOUNTER_END")
brLogFrame:SetScript("OnEvent", function(_, event)
	local ok, err = pcall(function()
		if event == "ENCOUNTER_START" then
			inCombat = true -- encounter restricts aura API before PLAYER_REGEN_DISABLED
			UpdateAllIcons()
		elseif event == "ENCOUNTER_END" then
			inCombat = false
			UpdateAllIcons()
		end
	end)
	if not ok then
		VT:DebugPrint("buffReminders", "|cffff0000VT BuffReminders:|r " .. tostring(err))
	end
end)

----------------------------------------------------------------
-- Event handling
--
-- NOTE: C_Timer.After returns nothing, so a "timer pending" handle can never be
-- stored from it - the old `auraTimer = C_Timer.After(...)` was always nil, which
-- meant the guard never held and EVERY UNIT_AURA/BAG_UPDATE (any unit in the game)
-- queued its own full refresh. The pending state is a plain boolean flag now.
----------------------------------------------------------------
local mainRefreshQueued, auraRefreshQueued, manaRefreshQueued = false, false, false

local function RunRefresh()
	local ok, err = pcall(UpdateAllIcons)
	if not ok then
		VT:DebugPrint("buffReminders", "|cffff0000VT BuffReminders:|r " .. tostring(err))
	end
end

local function RunMainRefresh()
	mainRefreshQueued = false
	RunRefresh()
end

local function RunAuraRefresh()
	auraRefreshQueued = false
	RunRefresh()
end

local function RunManaRefresh()
	manaRefreshQueued = false
	local ok, err = pcall(UpdateManaBar, true)
	if not ok then
		VT:DebugPrint("buffReminders", "|cffff0000VT HealerMana:|r " .. tostring(err))
	end
end

-- Roster/zone/combat events can arrive in bursts (a raid forming, a loading screen);
-- one refresh on the next frame covers all of them.
local function RequestRefresh()
	if mainRefreshQueued then return end
	mainRefreshQueued = true
	C_Timer.After(0, RunMainRefresh)
end

local function OnMainEvent(_, event)
	if
		event == "PLAYER_ENTERING_WORLD"
		or event == "PLAYER_DIFFICULTY_CHANGED"
		or event == "ZONE_CHANGED_NEW_AREA"
	then
		InvalidateInstanceCache()
	end
	if event == "PLAYER_SPECIALIZATION_CHANGED" then InvalidatePlayerSpec() end

	if event == "PLAYER_REGEN_DISABLED" then
		inCombat = true
	elseif event == "PLAYER_REGEN_ENABLED" then
		inCombat = false
	elseif event == "READY_CHECK" then
		inReadyCheck = true
	elseif event == "READY_CHECK_FINISHED" or event == "READY_CHECK_CONFIRM" then
		inReadyCheck = false
	end

	RequestRefresh()

	-- Delayed refresh: on zone-in group members may not be loaded yet.
	if event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(3, function()
			InvalidateInstanceCache()
			RequestRefresh()
		end)
	end
end

local function OnAuraEvent(_, event, unit)
	if event == "UNIT_AURA" then
		if unit == nil or issecretvalue(unit) or not RELEVANT_AURA_UNITS[unit] then return end
	elseif not inReadyCheck then
		return -- BAG_UPDATE_DELAYED: only the ready-check healthstone icon reads the bags
	end

	local db = GetDB()
	if not (db and db.enable) or auraRefreshQueued then return end
	auraRefreshQueued = true
	C_Timer.After(0.5, RunAuraRefresh)
end

local function OnManaPower(_, _, unit, powerType)
	if
		unit ~= healerUnit
		or issecretvalue(powerType)
		or powerType ~= "MANA"
		or manaRefreshQueued
	then
		return
	end
	manaRefreshQueued = true
	C_Timer.After(0.15, RunManaRefresh)
end

local function CreateManaAnchor()
	manaAnchor = CreateFrame("Frame", "VT_HealerManaBarAnchor", E.UIParent)
	local w, h = GetManaBarSize(GetHealerManaDB())
	manaAnchor:SetSize(w, h)
	manaAnchor._vtW, manaAnchor._vtH = w, h
	manaAnchor:SetPoint("TOPLEFT", E.UIParent, "CENTER", -75, 160)
	E:CreateMover(
		manaAnchor,
		MANA_MOVER,
		"ValuTools: Healer Mana Bar",
		nil,
		nil,
		nil,
		"ALL,GENERAL,VALUTOOLS"
	)
	hooksecurefunc(manaAnchor.mover, "SetPoint", PositionManaBar)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "buffReminders",
	debugLabel = "Buff Reminders",
	init = function()
		anchorFrame = CreateFrame("Frame", "VT_BuffRemindersAnchor", E.UIParent)
		local initDB = GetDB()
		local initSz = E:Scale(initDB and initDB.iconSize or 36)
		anchorFrame:SetSize(initSz, initSz)
		anchorFrame._vtW, anchorFrame._vtH = initSz, initSz
		anchorFrame:SetPoint("CENTER", E.UIParent, "CENTER", 0, 200)
		anchorFrame:Hide()
		E:CreateMover(
			anchorFrame,
			"VTBuffRemindersMover",
			"ValuTools: Buff Reminders",
			nil,
			nil,
			nil,
			"ALL,GENERAL,VALUTOOLS"
		)

		content = CreateFrame("Frame", nil, anchorFrame)
		content:SetSize(initSz, initSz)
		content:SetPoint("TOPLEFT", anchorFrame, "TOPLEFT", 0, 0)
		AlignContent()
		-- Dragging, nudging, resets and profile changes all end in mover:SetPoint.
		if anchorFrame.mover then hooksecurefunc(anchorFrame.mover, "SetPoint", AlignContent) end

		-- Healer mana bar
		-- BUG (fixed): same unscaled-pixel issue as GlobalStyle's VT_BACKDROP and
		-- the icon/mana-bar layout offsets fixed earlier this session - edgeSize
		-- and the inner statusbar's inset were raw values (1), never run through
		-- E:Scale(). This frame doesn't go through VT:ApplySegmentStyle at all (its
		-- own separate SetBackdrop call), so it needed its own fix. The inner
		-- manaBar's TOPLEFT/BOTTOMRIGHT inset has to match the border's own
		-- E:Scale(1), or the statusbar fill sits at the wrong distance from the
		-- edge even once the border itself is pixel-correct.
		local manaEdge = E:Scale(1)
		manaBarFrame = CreateFrame("Frame", "VT_HealerManaBar", E.UIParent, "BackdropTemplate")
		manaBarFrame:Hide()
		manaBarFrame:SetBackdrop({
			bgFile = E.media.blankTex,
			edgeFile = E.media.blankTex,
			edgeSize = manaEdge,
			insets = { left = 0, right = 0, top = 0, bottom = 0 },
		})
		manaBarFrame:SetBackdropColor(0, 0, 0, 0.7)
		manaBarFrame:SetBackdropBorderColor(0, 0, 0, 1)

		manaBar = CreateFrame("StatusBar", nil, manaBarFrame)
		manaBar:SetPoint("TOPLEFT", manaBarFrame, "TOPLEFT", manaEdge, -manaEdge)
		manaBar:SetPoint("BOTTOMRIGHT", manaBarFrame, "BOTTOMRIGHT", -manaEdge, manaEdge)
		manaBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
		manaBar:SetStatusBarColor(0.0, 0.44, 0.87, 1.0)
		manaBar:SetMinMaxValues(0, 100)
		manaBar:SetValue(100)

		CreateManaAnchor()

		local manaTextHolder = CreateFrame("Frame", nil, manaBarFrame)
		manaTextHolder:SetAllPoints()
		manaTextHolder:SetFrameLevel(manaBar:GetFrameLevel() + 2)
		manaText = manaTextHolder:CreateFontString(nil, "OVERLAY")
		manaText:SetFont(VT_FONT or "Fonts\\FRIZQT__.TTF", 11, "OUTLINE")
		manaText:SetPoint("CENTER", manaBarFrame, "CENTER", 0, 0)
		manaText:SetTextColor(1, 1, 1, 1)

		-- One slot per buff def
		for _, def in ipairs(BUFF_DEFS) do
			local slot = { key = def.key, frame = CreateIconFrame(content) }
			slot.frame:Hide()
			iconSlots[#iconSlots + 1] = slot
		end

		-- BR slot last so it appears at the end of the icon row, not first
		local brSlot = { isBR = true, frame = CreateIconFrame(content) }
		brSlot.frame:Hide()
		iconSlots[#iconSlots + 1] = brSlot

		local lustSlot = { isBloodlust = true, frame = CreateIconFrame(content) }
		lustSlot.frame:Hide()
		iconSlots[#iconSlots + 1] = lustSlot

		-- brLogFrame events registered at file-load time (see comment above)

		-- Main event frame
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("GROUP_ROSTER_UPDATE")
		ef:RegisterEvent("PLAYER_ROLES_ASSIGNED") -- re-evaluate healer-gated reminders on role changes
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
		ef:RegisterUnitEvent("UNIT_PET", "player") -- pet reminders: a pet dying/dismissed/summoned never touches the player's auras
		ef:RegisterEvent("SPELLS_CHANGED")
		ef:RegisterEvent("READY_CHECK")
		ef:RegisterEvent("READY_CHECK_FINISHED")
		ef:RegisterEvent("READY_CHECK_CONFIRM")
		ef:RegisterEvent("PLAYER_REGEN_DISABLED") -- combat start (after ENCOUNTER_START)
		ef:RegisterEvent("PLAYER_REGEN_ENABLED") -- combat end
		ef:RegisterEvent("PLAYER_DEAD")
		ef:RegisterEvent("PLAYER_ALIVE")
		ef:RegisterEvent("PLAYER_UNGHOST")
		ef:RegisterEvent("PLAYER_DIFFICULTY_CHANGED")
		ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		ef:SetScript("OnEvent", OnMainEvent)

		-- Aura / bag updates → throttled refresh
		local auraFrame = CreateFrame("Frame")
		auraFrame:RegisterEvent("UNIT_AURA")
		auraFrame:RegisterEvent("BAG_UPDATE_DELAYED") -- healthstone check; one event per batch of bag changes
		auraFrame:SetScript("OnEvent", OnAuraEvent)

		-- Healer mana: UNIT_POWER_UPDATE is registered by SetHealerUnit for the tracked
		-- healer only (see there). All other triggers (GROUP_ROSTER_UPDATE,
		-- PLAYER_ENTERING_WORLD) already reach UpdateManaBar via UpdateAllIcons.
		manaEvents = CreateFrame("Frame")
		manaEvents:SetScript("OnEvent", OnManaPower)

		C_Timer.After(1, RefreshAll)
	end,

	update = RefreshAll,

	options = function(args)
		local function isOff() return not (GetDB() and GetDB().enable) end
		local function isHealerManaOff()
			return isOff() or not (GetHealerManaDB() and GetHealerManaDB().enable)
		end

		local function isHealerManaLoose()
			return isHealerManaOff() or not GetHealerManaDB().attached
		end

		local ANCHORS9 = {
			TOPLEFT = "Top Left",
			TOP = "Top",
			TOPRIGHT = "Top Right",
			LEFT = "Left",
			CENTER = "Center",
			RIGHT = "Right",
			BOTTOMLEFT = "Bottom Left",
			BOTTOM = "Bottom",
			BOTTOMRIGHT = "Bottom Right",
		}

		local function buffGet(key)
			return function()
				local db = GetDB()
				local buffs = db and db.buffs
				if not buffs then
					local def = DefByKey[key]
					return not (def and def.defaultEnabled == false)
				end
				if buffs[key] == nil then
					local def = DefByKey[key]
					return not (def and def.defaultEnabled == false)
				end
				return buffs[key]
			end
		end
		local function buffSet(key)
			return function(_, v)
				local db = GetDB()
				if not db then return end
				if not db.buffs then db.buffs = {} end
				db.buffs[key] = v
				RefreshAll()
			end
		end

		args.buffReminders = {
			order = 30,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon(
				"Buff Reminders",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Bell.tga"
			),
			args = {
				-- Restructured into tabs (2026-09-08, options revamp): General
				-- (shared display/stack settings), Battle Resurrection,
				-- Bloodlust, one tab per buff category (Raid/Group/Personal/Pet/
				-- Consumable), and Healer Mana Bar - every entry's content is
				-- unchanged, just regrouped from one flat page into tabs.
				general = {
					order = 1,
					type = "group",
					name = "General",
					args = {
						header = { order = 0, type = "header", name = "Buff Reminders" },
						desc = {
							order = 1,
							type = "description",
							name = "Show reminder icons for missing buffs and consumables.\n"
								.. "Position the anchor with /moveui → ValuTools: Buff Reminders.\n",
						},
						enable = {
							order = 2,
							type = "toggle",
							name = "Enable",
							get = function()
								local d = GetDB()
								return d and d.enable
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.enable = v end
								RefreshAll()
							end,
						},
						testMode = {
							order = 2.5,
							type = "toggle",
							name = "Test Mode",
							desc = "Force-shows every enabled reminder icon (with its real icon), a sample "
								.. "Battle Res charge, and a fake Healer Mana Bar — regardless of whether "
								.. "anything is actually missing or you're in a real dungeon with a healer. "
								.. "Use this to position everything with /moveui, then turn it back off.",
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.testMode
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.testMode = v end
								RefreshAll()
							end,
						},
						iconSize = {
							order = 3,
							type = "range",
							name = "Icon Size",
							min = 12,
							max = 64,
							step = 0.1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.iconSize or 36
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.iconSize = v end
								RefreshAll()
							end,
						},
						iconSpacing = {
							order = 4,
							type = "range",
							name = "Icon Spacing",
							min = 0,
							max = 20,
							step = 0.1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.iconSpacing or 4
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.iconSpacing = v end
								RefreshAll()
							end,
						},
						growDirection = VT:OptSelect(
							"Grow Direction",
							"Where the next icon goes, then where the next row or column goes once a line is full. "
								.. "The first icon always stays on the mover.",
							5,
							{
								RIGHT_DOWN = "Right, then Down",
								RIGHT_UP = "Right, then Up",
								LEFT_DOWN = "Left, then Down",
								LEFT_UP = "Left, then Up",
								DOWN_RIGHT = "Down, then Right",
								DOWN_LEFT = "Down, then Left",
								UP_RIGHT = "Up, then Right",
								UP_LEFT = "Up, then Left",
							},
							function()
								local grow, wrap = GrowDirections(GetDB())
								return grow .. "_" .. wrap
							end,
							function(_, v)
								local db = GetDB()
								db.growDirection, db.wrapDirection = strsplit("_", v)
								RefreshAll()
							end,
							{
								disabled = isOff,
								sorting = {
									"RIGHT_DOWN",
									"RIGHT_UP",
									"LEFT_DOWN",
									"LEFT_UP",
									"DOWN_RIGHT",
									"DOWN_LEFT",
									"UP_RIGHT",
									"UP_LEFT",
								},
							}
						),
						perLine = VT:OptSlider(
							function()
								return GrowsVertically(GetDB()) and "Icons per Column"
									or "Icons per Row"
							end,
							"How many icons before a new row starts (a new column when growing up or down). 0 keeps them all on one line.",
							5.1,
							0,
							20,
							1,
							function() return GetDB().perLine end,
							function(_, v)
								GetDB().perLine = v
								RefreshAll()
							end,
							{ disabled = isOff }
						),
						nudgeX = {
							order = 6,
							type = "range",
							name = "Fine Position X",
							desc = "Moves the icons (and the healer mana bar while it is attached) by exact screen pixels, on top of the mover position.",
							min = -10,
							max = 10,
							step = 1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.nudgeX or 0
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.nudgeX = v end
								RefreshAll()
							end,
						},
						nudgeY = {
							order = 7,
							type = "range",
							name = "Fine Position Y",
							desc = "Moves the icons (and the healer mana bar while it is attached) by exact screen pixels, on top of the mover position.",
							min = -10,
							max = 10,
							step = 1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.nudgeY or 0
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.nudgeY = v end
								RefreshAll()
							end,
						},
						stackHeader = { order = 9, type = "header", name = "Stack Count Text" },
						stackAnchor = {
							order = 10,
							type = "select",
							name = "Stack Text Anchor",
							values = ANCHORS9,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.stackAnchor or "BOTTOMRIGHT"
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.stackAnchor = v end
								RefreshAll()
							end,
						},
						stackOffsetX = {
							order = 11,
							type = "range",
							name = "Stack Text X Offset",
							min = -20,
							max = 20,
							step = 0.1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.stackOffsetX or -1
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.stackOffsetX = v end
								RefreshAll()
							end,
						},
						stackOffsetY = {
							order = 12,
							type = "range",
							name = "Stack Text Y Offset",
							min = -20,
							max = 20,
							step = 0.1,
							disabled = isOff,
							get = function()
								local d = GetDB()
								return d and d.stackOffsetY or 1
							end,
							set = function(_, v)
								local d = GetDB()
								if d then d.stackOffsetY = v end
								RefreshAll()
							end,
						},
					},
				},
				battleRes = {
					order = 2,
					type = "group",
					name = "Battle Resurrection",
					args = {
						brHeader = { order = 20, type = "header", name = "Battle Resurrection" },
						brDesc = {
							order = 21,
							type = "description",
							name = "Tracks raid battle resurrection charges. Stack count = charges remaining this encounter.\n"
								.. "Cooldown overlay = your personal BR spell cooldown.\n",
						},
						brEnable = {
							order = 22,
							type = "toggle",
							name = "Enable",
							disabled = isOff,
							get = function()
								local d = GetBRDB()
								return d and d.enable
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.enable = v end
								RefreshAll()
							end,
						},
						brShowTimer = {
							order = 23,
							type = "toggle",
							name = "Show Cooldown Overlay",
							disabled = function()
								return isOff() or not (GetBRDB() and GetBRDB().enable)
							end,
							get = function()
								local d = GetBRDB()
								return d and d.showTimer
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.showTimer = v end
								UpdateAllIcons()
							end,
						},
						brShowStacks = {
							order = 24,
							type = "toggle",
							name = "Show Charge Count",
							disabled = function()
								return isOff() or not (GetBRDB() and GetBRDB().enable)
							end,
							get = function()
								local d = GetBRDB()
								return d and d.showStacks
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.showStacks = v end
								UpdateAllIcons()
							end,
						},
						brStackAnchor = {
							order = 25,
							type = "select",
							name = "Charge Count Position",
							disabled = function()
								return isOff()
									or not (GetBRDB() and GetBRDB().enable and GetBRDB().showStacks)
							end,
							values = {
								TOPLEFT = "Top Left",
								TOP = "Top",
								TOPRIGHT = "Top Right",
								LEFT = "Left",
								RIGHT = "Right",
								BOTTOMLEFT = "Bottom Left",
								BOTTOM = "Bottom",
								BOTTOMRIGHT = "Bottom Right",
							},
							get = function()
								local d = GetBRDB()
								return (d and d.brStackAnchor) or "BOTTOMRIGHT"
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.brStackAnchor = v end
								UpdateAllIcons()
							end,
						},
						brStackOffsetX = {
							order = 26,
							type = "range",
							name = "Charge Count X",
							min = -30,
							max = 30,
							step = 0.1,
							disabled = function()
								return isOff()
									or not (GetBRDB() and GetBRDB().enable and GetBRDB().showStacks)
							end,
							get = function()
								local d = GetBRDB()
								return (d and d.brStackOffsetX ~= nil) and d.brStackOffsetX or -1
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.brStackOffsetX = v end
								UpdateAllIcons()
							end,
						},
						brStackOffsetY = {
							order = 27,
							type = "range",
							name = "Charge Count Y",
							min = -30,
							max = 30,
							step = 0.1,
							disabled = function()
								return isOff()
									or not (GetBRDB() and GetBRDB().enable and GetBRDB().showStacks)
							end,
							get = function()
								local d = GetBRDB()
								return (d and d.brStackOffsetY ~= nil) and d.brStackOffsetY or 1
							end,
							set = function(_, v)
								local d = GetBRDB()
								if d then d.brStackOffsetY = v end
								UpdateAllIcons()
							end,
						},
					},
				},
				bloodlust = {
					order = 3,
					type = "group",
					name = "Bloodlust / Heroism",
					args = {
						lustHeader = { order = 28, type = "header", name = "Bloodlust / Heroism" },
						lustDesc = {
							order = 28.5,
							type = "description",
							name = "Shows an icon while in a group and lust is available to call - hidden once "
								.. "someone's used it this pull (tracked via the lockout debuff, which lasts the "
								.. "full ~10 minute cooldown - the Bloodlust sound alert tracks the buff itself "
								.. "instead, since that's the moment someone actually calls it, not how long "
								.. "until it's available again).\n",
						},
						lustEnable = {
							order = 29,
							type = "toggle",
							name = "Enable",
							disabled = function() return isOff() end,
							get = function()
								local d = GetLustDB()
								return d and d.enable
							end,
							set = function(_, v)
								local d = GetLustDB()
								if d then d.enable = v end
								RefreshAll()
							end,
						},
					},
				},
				raid = {
					order = 4,
					type = "group",
					name = "Raid Buffs",
					args = {
						raidHeader = { order = 30, type = "header", name = "Raid Buffs" },
						raidDesc = {
							order = 31,
							type = "description",
							name = "Show when the provider class is in your group and the buff is missing.\n",
						},
					},
				},
				group = {
					order = 5,
					type = "group",
					name = "Group / Targeted Buffs",
					args = {
						groupHeader = {
							order = 50,
							type = "header",
							name = "Group / Targeted Buffs",
						},
						groupDesc = {
							order = 51,
							type = "description",
							name = "Show when the provider is in your group but nobody in the group has the buff.\n"
								.. "Soulstone and Healthstone only appear during a ready check.\n",
						},
					},
				},
				personal = {
					order = 6,
					type = "group",
					name = "Personal Buffs",
					args = {
						personalHeader = { order = 70, type = "header", name = "Personal Buffs" },
						personalDesc = {
							order = 71,
							type = "description",
							name = "Show when YOU are the provider class (and spec) and are missing your own buff.\n",
						},
					},
				},
				pet = {
					order = 7,
					type = "group",
					name = "Pet Reminders",
					args = {
						petHeader = { order = 90, type = "header", name = "Pet Reminders" },
						petDesc = {
							order = 91,
							type = "description",
							name = "Show when your pet is missing, dead, or wrong type.\n"
								.. "Pet Passive shows for any class with a pet on passive stance.\n",
						},
					},
				},
				consumable = {
					order = 8,
					type = "group",
					name = "Consumables",
					args = {
						consumableHeader = { order = 110, type = "header", name = "Consumables" },
						consumableDesc = {
							order = 111,
							type = "description",
							name = "Show when you are missing flasks, food, runes, or weapon buffs.\n"
								.. "Weapon Buff hides for classes with their own imbues/rites.\n"
								.. "Healthstone only appears during a ready check when a Warlock is in group.\n",
						},
					},
				},
				healerMana = {
					order = 9,
					type = "group",
					name = "Healer Mana Bar",
					args = {
						healerManaHeader = {
							order = 130,
							type = "header",
							name = "Healer Mana Bar",
						},
						healerManaDesc = {
							order = 131,
							type = "description",
							name = "Shows the healer's mana % in your dungeon group.\n"
								.. "Only visible inside party instances when a healer is present.\n"
								.. "Attached, it stays outside the whole icon grid. Detached, it has its own mover: /moveui > ValuTools: Healer Mana Bar.\n",
						},
						healerManaEnable = {
							order = 132,
							type = "toggle",
							name = "Enable",
							disabled = isOff,
							get = function()
								local d = GetHealerManaDB()
								return d and d.enable
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.enable = v end
								RefreshAll()
							end,
						},
						healerManaAttached = VT:OptToggle(
							"Attach to the Icons",
							"Off: the bar gets its own mover and the icons no longer make room for it.",
							132.5,
							function() return GetHealerManaDB().attached end,
							function(_, v)
								GetHealerManaDB().attached = v
								RefreshAll()
							end,
							{ disabled = isHealerManaOff }
						),
						healerManaPosition = {
							order = 133,
							type = "select",
							name = "Position",
							values = { ABOVE = "Above Buffs", BELOW = "Below Buffs" },
							disabled = isHealerManaLoose,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.position) or "ABOVE"
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.position = v end
								RefreshAll()
							end,
						},
						healerManaBarWidth = {
							order = 134,
							type = "range",
							name = "Bar Width",
							min = 30,
							max = 400,
							step = 0.1,
							disabled = isHealerManaOff,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.barWidth) or 150
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.barWidth = v end
								RefreshAll()
							end,
						},
						healerManaBarHeight = {
							order = 135,
							type = "range",
							name = "Bar Height",
							min = 4,
							max = 40,
							step = 0.1,
							disabled = isHealerManaOff,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.barHeight) or 8
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.barHeight = v end
								RefreshAll()
							end,
						},
						healerManaBarGap = {
							order = 136,
							type = "range",
							name = "Gap",
							min = 0,
							max = 30,
							step = 0.1,
							disabled = isHealerManaLoose,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.barGap) or 4
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.barGap = v end
								RefreshAll()
							end,
						},
						healerManaBarColor = {
							order = 137,
							type = "color",
							name = "Bar Color",
							hasAlpha = true,
							disabled = isHealerManaOff,
							get = function()
								local d = GetHealerManaDB()
								local c = d and d.barColor
								if c then return c.r, c.g, c.b, c.a end
								return 0.0, 0.44, 0.87, 1.0
							end,
							set = function(_, r, g, b, a)
								local d = GetHealerManaDB()
								if d then
									if not d.barColor then d.barColor = {} end
									d.barColor.r, d.barColor.g, d.barColor.b, d.barColor.a =
										r, g, b, a
								end
								UpdateManaBar()
							end,
						},
						healerManaBgAlpha = {
							order = 138,
							type = "range",
							name = "Background Alpha",
							min = 0.0,
							max = 1.0,
							step = 0.01,
							disabled = isHealerManaOff,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.bgAlpha) or 0.5
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.bgAlpha = v end
								UpdateManaBar()
							end,
						},
						healerManaShowText = {
							order = 139,
							type = "toggle",
							name = "Show Text",
							disabled = isHealerManaOff,
							get = function()
								local d = GetHealerManaDB()
								return d == nil or d.showText ~= false
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.showText = v end
								UpdateManaBar()
							end,
						},
						healerManaTextSize = {
							order = 140,
							type = "range",
							name = "Text Size",
							min = 8,
							max = 24,
							step = 0.1,
							disabled = function()
								local d = GetHealerManaDB()
								return isHealerManaOff() or not d or d.showText == false
							end,
							get = function()
								local d = GetHealerManaDB()
								return (d and d.textSize) or 11
							end,
							set = function(_, v)
								local d = GetHealerManaDB()
								if d then d.textSize = v end
								UpdateManaBar()
							end,
						},
						healerManaTextColor = {
							order = 141,
							type = "color",
							name = "Text Color",
							hasAlpha = true,
							disabled = function()
								local d = GetHealerManaDB()
								return isHealerManaOff() or not d or d.showText == false
							end,
							get = function()
								local d = GetHealerManaDB()
								local c = d and d.textColor
								if c then return c.r, c.g, c.b, c.a end
								return 1.0, 1.0, 1.0, 1.0
							end,
							set = function(_, r, g, b, a)
								local d = GetHealerManaDB()
								if d then
									if not d.textColor then d.textColor = {} end
									d.textColor.r, d.textColor.g, d.textColor.b, d.textColor.a =
										r, g, b, a
								end
								UpdateManaBar()
							end,
						},
					},
				},
			},
		}

		-- Build per-section toggle args (and optional label inputs for defs with labelDefault).
		-- Each def's own tab is its `section` field - matches the tab keys
		-- created above one-to-one (raid/group/personal/pet/consumable).
		local orders = { raid = 32, group = 52, personal = 72, pet = 92, consumable = 112 }
		for _, def in ipairs(BUFF_DEFS) do
			local k = def.key
			local sect = def.section or "raid"
			local ord = orders[sect] or 200
			orders[sect] = ord + 2 -- reserve 2 slots (toggle + optional label)
			local tab = args.buffReminders.args[sect]
			if tab and tab.args then
				tab.args[k] = {
					order = ord,
					type = "toggle",
					name = function() return MakeToggleLabel(def) end,
					disabled = isOff,
					get = buffGet(k),
					set = buffSet(k),
				}

				if def.labelDefault ~= nil then
					local lk = k -- capture
					local ld = def.labelDefault -- capture default
					tab.args[k .. "_label"] = {
						order = ord + 1,
						type = "input",
						name = def.name .. " Label",
						desc = "Short text shown on the icon. Leave blank to hide.",
						disabled = isOff,
						get = function()
							local d = GetDB()
							if not d then return ld or "" end
							local v = d.buffLabels and d.buffLabels[lk]
							return v ~= nil and v or (ld or "")
						end,
						set = function(_, v)
							local d = GetDB()
							if not d then return end
							if not d.buffLabels then d.buffLabels = {} end
							d.buffLabels[lk] = v or ""
							RefreshAll()
						end,
					}
				end
			end
		end
	end,
})
