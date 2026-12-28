local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- Loot Council: a personal loot council client. The lead can run RCLootCouncil or SimpleLootCouncil;
-- this module speaks their protocols so neither addon has to be installed, and it can lead a session
-- itself in either protocol.
-- This file holds what every protocol shares: settings, the session model (items, candidates,
-- votes), item/gear helpers, auto-pass, the lead side (item list, award, trade help), loot history,
-- restrictions, and the version log. Protocols live in LootCouncil<Name>.lua and register with
-- LC:RegisterAdapter; the window is LootCouncilWindow.lua. Plan and notes: docs/loot-council-plan.md.

local LC = {}
VT.LootCouncil = LC

local MAX_BUTTONS = 7 -- SimpleLootCouncil's limit (RCLootCouncil allows 10)

-- Lead settings use RCLootCouncil's own key names, so a settings sync with an RCLootCouncil user
-- maps one to one. Defaults match RCLootCouncil 3.26.4's Core/Defaults.lua.
local function DefaultButtons()
	local b = {
		{ text = _G.NEED, requireNotes = false, whisperKey = "need, mainspec, ms, 1" },
		{ text = _G.GREED, requireNotes = false, whisperKey = "greed, offspec, os, 2" },
		{ text = "Minor Upgrade", requireNotes = false, whisperKey = "minorupgrade, minor, 3" },
	}
	for i = 4, MAX_BUTTONS do
		b[i] = { text = "Button", requireNotes = false, whisperKey = tostring(i) }
	end
	return b
end

local function DefaultResponses()
	local r = {
		{ text = "Mainspec/Need", color = { 0, 1, 0, 1 } },
		{ text = "Offspec/Greed", color = { 1, 0.5, 0, 1 } },
		{ text = "Minor Upgrade", color = { 0, 0.7, 0.7, 1 } },
	}
	for i = 4, MAX_BUTTONS do
		r[i] = { text = "Button " .. i, color = { 1, 1, 1, 1 } }
	end
	return r
end

-- Award reasons (RCLootCouncil awardReasons): used instead of an answer when awarding.
local MAX_REASONS = 10
local function DefaultReasons()
	local r = {
		{
			text = _G.ROLL_DISENCHANT or "Disenchant",
			color = { 1, 1, 1, 1 },
			disenchant = true,
			log = true,
		},
		{ text = "Banking", color = { 1, 1, 1, 1 }, log = true },
		{ text = "Free", color = { 1, 1, 1, 1 }, log = false },
	}
	for i = 4, MAX_REASONS do
		r[i] = { text = "Reason " .. i, color = { 1, 1, 1, 1 }, log = true }
	end
	return r
end

-- Item groups that can get their own buttons (RCLootCouncil enabledButtons / type codes).
local TYPE_CODES = {
	"INVTYPE_HEAD",
	"INVTYPE_NECK",
	"INVTYPE_SHOULDER",
	"INVTYPE_CLOAK",
	"INVTYPE_CHEST",
	"INVTYPE_WRIST",
	"INVTYPE_HAND",
	"INVTYPE_WAIST",
	"INVTYPE_LEGS",
	"INVTYPE_FEET",
	"INVTYPE_FINGER",
	"INVTYPE_TRINKET",
	"WEAPON",
	"TOKEN",
	"PETS",
	"MOUNTS",
	"BAGSLOT",
	"RECIPE",
	"SPECIAL",
}

LC.MAX_BUTTONS = MAX_BUTTONS
LC.MAX_REASONS = MAX_REASONS
LC.DefaultReasons = DefaultReasons
LC.TYPE_CODES = TYPE_CODES
LC.DefaultButtons = DefaultButtons
LC.DefaultResponses = DefaultResponses

P.ValuTools.lootCouncil = {
	enable = true,
	rclc = true,
	slc = true,
	autoPass = true,
	autoPassBoE = false,
	autoPassTrinket = true, -- trinkets no spec of my class can use
	autoPassWeapons = true, -- weapons without a primary stat my class uses
	autoPassTransmog = true, -- false: keep items whose appearance I don't have
	autoPassTransmogSource = true, -- with autoPassTransmog off: count the exact item source, not just the look
	silentAutoPass = false,
	minimizeInCombat = false,
	blockTradesInVoting = false,
	moreInfo = true, -- recent awards when hovering a candidate
	historyPruneDays = 0, -- 0 = keep forever
	recordAttendance = false, -- who was there for each boss kill (raids)
	autoGroupLoot = true, -- pass on Blizzard group loot when the lead asks for it
	printResponse = true,
	autoOpen = true,
	autoClose = true,
	versionWarning = true,
	allowSync = true,
	scale = 1,
	point = { "CENTER", "CENTER", 0, 120 },
	activeRules = { rclc = 0, slc = 0 }, -- active rule set ids (LootCouncilRules.lua), 0 = none picked yet
	-- The rule keys here are the defaults of a rule set, and where they were saved before rule sets.
	lead = {
		enable = true,
		protocol = "rclc",
		raidOnly = true,
		numButtons = 3,
		buttons = DefaultButtons(),
		responses = DefaultResponses(),
		timeout = 60,
		selfVote = true,
		multiVote = true,
		anonymousVoting = false,
		hideVotes = false,
		observe = false,
		rejectTrade = false,
		outOfRaid = false,
		autoGroupLoot = true,
		council = {}, -- [Name-Realm or GUID] = GUID or true
		councilRank = 0, -- guild ranks up to this index are on the council (0 = off)
		autoAddLoot = true,
		minQuality = 4,
		announceAward = true,
		awardText = "&p was awarded with &i for &r!",
		sendHistory = true,
		councilQueue = "off", -- SimpleLootCouncil start requests: "off", "request" (ask me) or "start"
		shareCouncilBags = true, -- SimpleLootCouncil: council members share their tradeable loot
		autoTrade = false,
		usage = "ask", -- "always" | "ask" | "never": use the loot council when leading a raid
		-- Buttons per item group (RCLootCouncil enabledButtons): [code] = true, with
		-- typeButtons[code] = { numButtons, [i] = { text, requireNotes, whisperKey } } and
		-- typeResponses[code] = { [i] = { text, color } }
		enabledButtons = {},
		typeButtons = {},
		typeResponses = {},
		acceptWhispers = true,
		numAwardReasons = 3,
		awardReasons = DefaultReasons(),
		autoAward = false,
		autoAwardLowerThreshold = 2,
		autoAwardUpperThreshold = 3,
		autoAwardTo = "",
		autoAwardReason = 1,
		autoAwardBoE = false,
		autoAwardBoETo = "",
		autoAwardBoEReason = 2,
		awardLater = false, -- loot goes to "Award later" instead of the loot list
		awardChannel = "group",
		awardText2 = "",
		awardChannel2 = "NONE",
		announceItems = false,
		announceText = "Items under consideration:",
		announceChannel = "group",
		announceItemString = "&s: &i",
		autoStart = false,
		autoEnd = true,
		sortItems = true,
		autoAddRolls = false,
		printCompletedTrades = true,
		noteMaxLength = 64,
		ignoredItems = { [213089] = true, [245510] = true, [246727] = true },
	},
}

LC.LeadDefaults = CopyTable(P.ValuTools.lootCouncil.lead)

G.ValuTools = G.ValuTools or {}
G.ValuTools.lootCouncil = { history = {}, trade = {}, later = {}, attendance = {} }

LC.adapters = {}
LC.versions = {} -- [source] = { [name] = { version = "x.y.z", seen = time() } }
LC.conflict = nil -- name of a loot council addon that is loaded, if any

-- Addons that would answer the lead too: if one is loaded, every protocol here stays off.
local CONFLICTS = {
	{ addon = "RCLootCouncil", source = "rclc" },
	{ addon = "SimpleLootCouncil", source = "slc" },
	{ addon = "EllesmereUISimpleLootCouncil", source = "slc" },
}

function LC:DB() return E.db.ValuTools.lootCouncil end

function LC:GlobalDB()
	E.global.ValuTools = E.global.ValuTools or {}
	local g = E.global.ValuTools
	g.lootCouncil = g.lootCouncil or {}
	g.lootCouncil.history = g.lootCouncil.history or {}
	g.lootCouncil.trade = g.lootCouncil.trade or {}
	g.lootCouncil.later = g.lootCouncil.later or {}
	g.lootCouncil.attendance = g.lootCouncil.attendance or {}
	return g.lootCouncil
end

function LC:Print(msg) E:Print("|cff52dccdLoot Council:|r " .. msg) end

---------------------------------------------------------------------------
-- Names: "Name-Realm", first letter upper-cased, the form both protocols use
---------------------------------------------------------------------------
local myRealm

function LC:MyRealm()
	if not myRealm or myRealm == "" then
		myRealm = select(2, UnitFullName("player")) or GetNormalizedRealmName() or ""
	end
	return myRealm
end

function LC:NormalizeName(name)
	if not name or issecretvalue(name) or name == "" then return nil end
	name = name:gsub(" ", "")
	local short, realm = strsplit("-", name, 2)
	if not realm or realm == "" then realm = self:MyRealm() end
	short = short:lower():gsub("^%l", string.upper)
	return short .. "-" .. realm
end

function LC:UnitFullName(unit)
	local name, realm = UnitFullName(unit)
	if not name or issecretvalue(name) then return nil end
	if realm and issecretvalue(realm) then realm = nil end
	return self:NormalizeName(realm and realm ~= "" and (name .. "-" .. realm) or name)
end

function LC:PlayerName()
	if not self.playerName then self.playerName = self:UnitFullName("player") end
	return self.playerName
end

function LC:ShortName(name) return name and (strsplit("-", name)) or "?" end

-- Iterates the group as (normalized name, unit token).
function LC:GroupIterator()
	local units = {}
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do
			units[#units + 1] = "raid" .. i
		end
	else
		units[1] = "player"
		for i = 1, GetNumSubgroupMembers() do
			units[#units + 1] = "party" .. i
		end
	end
	local i = 0
	return function()
		while true do
			i = i + 1
			local unit = units[i]
			if not unit then return nil end
			local name = UnitExists(unit) and self:UnitFullName(unit)
			if name then return name, unit end
		end
	end
end

function LC:UnitOf(name)
	for member, unit in self:GroupIterator() do
		if member == name then return unit end
	end
end

function LC:ClassOf(name)
	local unit = self:UnitOf(name)
	return unit and select(2, UnitClass(unit))
end

-- Player GUID without "Player-", as both protocols send it.
function LC:ShortGUID(unit)
	local guid = UnitGUID(unit)
	if not guid or issecretvalue(guid) then return nil end
	return (guid:gsub("^Player%-", ""))
end

function LC:NameFromGUID(guid)
	if type(guid) ~= "string" then return nil end
	local full = guid:find("^Player%-") and guid or ("Player-" .. guid)
	for name, unit in self:GroupIterator() do
		local g = UnitGUID(unit)
		if g and not issecretvalue(g) and g == full then return name end
	end
	local ok, _, _, _, _, _, name, realm = pcall(GetPlayerInfoByGUID, full)
	if ok and name and not issecretvalue(name) and name ~= "" then
		return self:NormalizeName(realm and realm ~= "" and (name .. "-" .. realm) or name)
	end
end

function LC:ClassColoredName(name, class)
	class = class or self:ClassOf(name)
	local color = class and E:ClassColor(class)
	local short = self:ShortName(name)
	if not color then return short end
	return ("|cff%02x%02x%02x%s|r"):format(color.r * 255, color.g * 255, color.b * 255, short)
end

function LC:GroupChannel()
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
		return "INSTANCE_CHAT"
	end
	if IsInRaid() then return "RAID" end
	if IsInGroup() then return "PARTY" end
end

---------------------------------------------------------------------------
-- Items and gear
---------------------------------------------------------------------------
-- Equipment slots an item type is compared against. [2] = second slot (rings, trinkets, 1H),
-- `alt` = slot used when the first one is empty.
local SLOTS = {
	INVTYPE_HEAD = { "HeadSlot" },
	INVTYPE_NECK = { "NeckSlot" },
	INVTYPE_SHOULDER = { "ShoulderSlot" },
	INVTYPE_CLOAK = { "BackSlot" },
	INVTYPE_CHEST = { "ChestSlot" },
	INVTYPE_ROBE = { "ChestSlot" },
	INVTYPE_WRIST = { "WristSlot" },
	INVTYPE_HAND = { "HandsSlot" },
	INVTYPE_WAIST = { "WaistSlot" },
	INVTYPE_LEGS = { "LegsSlot" },
	INVTYPE_FEET = { "FeetSlot" },
	INVTYPE_FINGER = { "Finger0Slot", "Finger1Slot" },
	INVTYPE_TRINKET = { "Trinket0Slot", "Trinket1Slot" },
	INVTYPE_SHIELD = { "SecondaryHandSlot" },
	INVTYPE_2HWEAPON = { "MainHandSlot", "SecondaryHandSlot" },
	INVTYPE_WEAPONMAINHAND = { "MainHandSlot" },
	INVTYPE_WEAPONOFFHAND = { "SecondaryHandSlot", alt = "MainHandSlot" },
	INVTYPE_WEAPON = { "MainHandSlot", "SecondaryHandSlot" },
	INVTYPE_HOLDABLE = { "SecondaryHandSlot", alt = "MainHandSlot" },
	INVTYPE_RANGED = { "MainHandSlot", alt = "SecondaryHandSlot" },
	INVTYPE_RANGEDRIGHT = { "MainHandSlot", alt = "SecondaryHandSlot" },
	INVTYPE_THROWN = { "MainHandSlot", alt = "SecondaryHandSlot" },
}

local function SlotLink(slotName)
	local slot = GetInventorySlotInfo(slotName)
	return slot and GetInventoryItemLink("player", slot)
end

-- The equipped item(s) an item would replace.
function LC:GetGear(equipLoc)
	local slots = SLOTS[equipLoc or ""]
	if not slots then return nil, nil end
	local g1 = SlotLink(slots[1])
	if not g1 and slots.alt then g1 = SlotLink(slots.alt) end
	local g2 = slots[2] and SlotLink(slots[2]) or nil
	return g1, g2
end

local function ItemLevel(link) return link and C_Item.GetDetailedItemLevelInfo(link) end

local function ItemID(link) return link and tonumber(link:match("item:(%d+)")) end

LC.ItemID = ItemID

-- Item level difference with the equipped item(s): against the lower of two, or against the same
-- ring/trinket if that one is equipped.
function LC:IlvlDiff(link, ilvl, g1, g2)
	if not (g1 or g2) then return 0 end
	ilvl = ilvl or ItemLevel(link)
	if not ilvl then return -1 end
	local id = ItemID(link)
	if id and id == ItemID(g1) then return ilvl - (ItemLevel(g1) or ilvl) end
	if id and id == ItemID(g2) then return ilvl - (ItemLevel(g2) or ilvl) end
	local l1, l2 = ItemLevel(g1), ItemLevel(g2)
	if l1 and l2 then return ilvl - math.min(l1, l2) end
	return ilvl - (l1 or l2 or ilvl)
end

-- Item string without "item:" and trailing colons, the form RCLC sends.
function LC:CleanItemString(link)
	local str = link and link:match("item:[%d:-]+")
	if not str then return nil end
	str = str:gsub(":*$", "")
	return (str:gsub("^item:", ""))
end

-- Fills the display fields of an item from its cached info. False if the item isn't cached yet.
function LC:PrepareItem(item)
	local itemString = item.link or ("item:" .. (item.string or "0"))
	local name, link, quality, _, _, _, _, _, equipLoc, texture, _, classID, subclassID, bindType =
		C_Item.GetItemInfo(itemString)
	if not name then return false end
	item.link = link
	item.string = item.string or self:CleanItemString(link)
	item.itemID = ItemID(link)
	item.quality = quality
	item.ilvl = ItemLevel(link)
	item.equipLoc = equipLoc
	item.texture = texture
	item.classID = classID
	item.subclassID = subclassID
	item.boe = bindType == Enum.ItemBind.OnEquip
	return true
end

-- Requests every item of a list from the server and calls `done` once all are cached (or after 10s).
function LC:WhenCached(items, done)
	local tries = 0
	local function check()
		local ready = true
		for _, item in pairs(items) do
			if not self:PrepareItem(item) then ready = false end
		end
		tries = tries + 1
		if ready or tries > 40 then
			done()
		else
			C_Timer.After(0.25, check)
		end
	end
	check()
end

---------------------------------------------------------------------------
-- Auto-pass: armor of another type, and items restricted to other classes
---------------------------------------------------------------------------
local CLASS_ARMOR = {
	WARRIOR = 4,
	PALADIN = 4,
	DEATHKNIGHT = 4,
	HUNTER = 3,
	SHAMAN = 3,
	EVOKER = 3,
	ROGUE = 2,
	DRUID = 2,
	MONK = 2,
	DEMONHUNTER = 2,
	MAGE = 1,
	PRIEST = 1,
	WARLOCK = 1,
}
-- "Classes: %s" as a pattern, with the locale's other magic characters escaped.
local CLASSES_PATTERN = _G.ITEM_CLASSES_ALLOWED
	and (
		"^"
		.. _G.ITEM_CLASSES_ALLOWED:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)")
		.. "$"
	)

local function ClassRestricted(link)
	if not (CLASSES_PATTERN and C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return false end
	local data = C_TooltipInfo.GetHyperlink(link)
	if not (data and data.lines) then return false end
	local myClass = UnitClass("player")
	for _, line in ipairs(data.lines) do
		local text = line.leftText
		local list = text and not issecretvalue(text) and text:match(CLASSES_PATTERN)
		if list then
			for class in list:gmatch("[^,]+") do
				if strtrim(class) == myClass then return false end
			end
			return true
		end
	end
	return false
end

-- Primary stats each class can use (weapons with only other primary stats are passed).
local CLASS_STATS = {
	WARRIOR = { ITEM_MOD_STRENGTH_SHORT = true },
	PALADIN = { ITEM_MOD_STRENGTH_SHORT = true, ITEM_MOD_INTELLECT_SHORT = true },
	DEATHKNIGHT = { ITEM_MOD_STRENGTH_SHORT = true },
	HUNTER = { ITEM_MOD_AGILITY_SHORT = true },
	ROGUE = { ITEM_MOD_AGILITY_SHORT = true },
	MONK = { ITEM_MOD_AGILITY_SHORT = true, ITEM_MOD_INTELLECT_SHORT = true },
	DRUID = { ITEM_MOD_AGILITY_SHORT = true, ITEM_MOD_INTELLECT_SHORT = true },
	SHAMAN = { ITEM_MOD_AGILITY_SHORT = true, ITEM_MOD_INTELLECT_SHORT = true },
	DEMONHUNTER = { ITEM_MOD_AGILITY_SHORT = true, ITEM_MOD_INTELLECT_SHORT = true },
	EVOKER = { ITEM_MOD_INTELLECT_SHORT = true },
	MAGE = { ITEM_MOD_INTELLECT_SHORT = true },
	PRIEST = { ITEM_MOD_INTELLECT_SHORT = true },
	WARLOCK = { ITEM_MOD_INTELLECT_SHORT = true },
}
local PRIMARY_STATS =
	{ "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_INTELLECT_SHORT" }

-- Weapon types each class can equip (Enum.ItemWeaponSubclass).
local W = Enum.ItemWeaponSubclass or {}
local CLASS_WEAPONS = {
	WARRIOR = {
		W.Axe1H,
		W.Axe2H,
		W.Bows,
		W.Crossbow,
		W.Dagger,
		W.Guns,
		W.Mace1H,
		W.Mace2H,
		W.Polearm,
		W.Sword1H,
		W.Sword2H,
		W.Staff,
		W.Unarmed,
	},
	PALADIN = { W.Axe1H, W.Axe2H, W.Mace1H, W.Mace2H, W.Polearm, W.Sword1H, W.Sword2H },
	DEATHKNIGHT = { W.Axe1H, W.Axe2H, W.Mace1H, W.Mace2H, W.Polearm, W.Sword1H, W.Sword2H },
	HUNTER = {
		W.Axe1H,
		W.Axe2H,
		W.Bows,
		W.Crossbow,
		W.Dagger,
		W.Guns,
		W.Polearm,
		W.Sword1H,
		W.Sword2H,
		W.Staff,
		W.Unarmed,
	},
	ROGUE = { W.Axe1H, W.Bows, W.Crossbow, W.Dagger, W.Guns, W.Mace1H, W.Sword1H, W.Unarmed },
	MONK = { W.Axe1H, W.Mace1H, W.Polearm, W.Sword1H, W.Staff, W.Unarmed },
	DRUID = { W.Dagger, W.Mace1H, W.Mace2H, W.Polearm, W.Staff, W.Unarmed },
	SHAMAN = { W.Axe1H, W.Axe2H, W.Dagger, W.Mace1H, W.Mace2H, W.Staff, W.Unarmed },
	DEMONHUNTER = { W.Axe1H, W.Dagger, W.Sword1H, W.Warglaive, W.Unarmed },
	EVOKER = {
		W.Axe1H,
		W.Axe2H,
		W.Dagger,
		W.Mace1H,
		W.Mace2H,
		W.Sword1H,
		W.Sword2H,
		W.Staff,
		W.Unarmed,
	},
	MAGE = { W.Dagger, W.Sword1H, W.Staff, W.Wand },
	PRIEST = { W.Dagger, W.Mace1H, W.Staff, W.Wand },
	WARLOCK = { W.Dagger, W.Sword1H, W.Staff, W.Wand },
}
local CLASS_WEAPON_SET = {}
for class, list in pairs(CLASS_WEAPONS) do
	CLASS_WEAPON_SET[class] = {}
	for _, sub in pairs(list) do
		CLASS_WEAPON_SET[class][sub] = true
	end
end
local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }

local function WeaponUseless(item)
	if item.classID ~= Enum.ItemClass.Weapon then return false end
	local allowed = CLASS_WEAPON_SET[E.myclass]
	if allowed and item.subclassID and next(allowed) and not allowed[item.subclassID] then
		return true
	end
	local stats = C_Item.GetItemStats(item.link)
	if not stats then return false end
	local any = false
	for _, stat in ipairs(PRIMARY_STATS) do
		if stats[stat] then
			any = true
			if CLASS_STATS[E.myclass] and CLASS_STATS[E.myclass][stat] then return false end
		end
	end
	return any
end

-- Trinkets: the game lists which specs an item is for. Pass if none is one of my class's specs.
local function TrinketUseless(item)
	if item.equipLoc ~= "INVTYPE_TRINKET" or not C_Item.GetItemSpecInfo then return false end
	local specs = C_Item.GetItemSpecInfo(item.link)
	if type(specs) ~= "table" or #specs == 0 then return false end
	local classID = select(3, UnitClass("player"))
	for i = 1, C_SpecializationInfo.GetNumSpecializationsForClassID(classID) or 0 do
		local mySpec = GetSpecializationInfoForClassID(classID, i)
		for _, spec in ipairs(specs) do
			if spec == mySpec then return false end
		end
	end
	return true
end

-- An appearance I don't have yet (and could learn): kept when autoPassTransmog is off.
local function UnknownTransmog(item)
	if not (C_TransmogCollection and C_TransmogCollection.GetItemInfo) then return false end
	local appearanceID, sourceID = C_TransmogCollection.GetItemInfo(item.link)
	if not appearanceID then return false end
	local sources = C_TransmogCollection.GetAllAppearanceSources(appearanceID)
	for _, id in ipairs(sources or {}) do
		local info = C_TransmogCollection.GetAppearanceSourceInfo(id)
		if
			type(info) == "table"
			and info.isCollected
			and (not LC:DB().autoPassTransmogSource or id == sourceID)
		then
			return false
		end
	end
	local _, canCollect = C_TransmogCollection.PlayerCanCollectSource(sourceID or 0)
	return canCollect or item.boe or false
end

function LC:ShouldAutoPass(item)
	local db = self:DB()
	if not db.autoPass or item.noAutopass or not item.link then return false end
	if item.boe and not db.autoPassBoE then return false end
	if
		not db.autoPassTransmog
		and (item.classID == Enum.ItemClass.Armor or item.classID == Enum.ItemClass.Weapon)
		and UnknownTransmog(item)
	then
		return false
	end
	if item.classID == Enum.ItemClass.Armor and item.equipLoc ~= "INVTYPE_CLOAK" then
		local mine = CLASS_ARMOR[E.myclass]
		local sub = item.subclassID
		if mine and sub and sub >= 1 and sub <= 4 and sub ~= mine then return true end
		if sub == Enum.ItemArmorSubclass.Shield and not SHIELD_CLASSES[E.myclass] then
			return true
		end
	end
	if db.autoPassWeapons and WeaponUseless(item) then return true end
	if db.autoPassTrinket and TrinketUseless(item) then return true end
	return ClassRestricted(item.link)
end

---------------------------------------------------------------------------
-- Encounter and challenge mode restrictions: messages wait until they lift (bits 0x6 of
-- ADDON_RESTRICTION_STATE_CHANGED, the same rule RCLootCouncil uses).
---------------------------------------------------------------------------
LC.restricted = false
local restrictionBits = 0
local onLifted = {}

function LC:WhenUnrestricted(fn) onLifted[#onLifted + 1] = fn end

local function OnRestriction(restrictionType, restrictionState)
	local active = Enum.AddOnRestrictionState
		and (
			restrictionState == Enum.AddOnRestrictionState.Active
			or restrictionState == Enum.AddOnRestrictionState.Activating
		)
	local bitValue = bit.lshift(1, restrictionType or 0)
	if active then
		restrictionBits = bit.bor(restrictionBits, bitValue)
	else
		restrictionBits = bit.band(restrictionBits, bit.bnot(bitValue))
	end
	local was = LC.restricted
	LC.restricted = bit.band(restrictionBits, 0x6) ~= 0
	if was and not LC.restricted then
		for _, fn in ipairs(onLifted) do
			pcall(fn)
		end
	end
end

---------------------------------------------------------------------------
-- Session model. One session at a time; items are keyed by session index.
--   item: string, link, texture, ilvl, equipLoc, typeCode, isRoll, autopass, owner,
--         response (ours), note, rolled, awarded, candidates[name] = { class, response, note,
--         roll, ilvl, diff, gear1, gear2, votes, voters = { [voter] = true } }, myVotes[name] = true
---------------------------------------------------------------------------
LC.session = nil

-- Answers "TIMEOUT" for items whose answer time ran out (the lead's timeout setting), like
-- RCLootCouncil's own loot frame does. Runs while a session has items with a deadline.
local timeoutTicker

local function CheckTimeouts()
	local session = LC.session
	if not session or session.ended then
		if timeoutTicker then timeoutTicker:Cancel() end
		timeoutTicker = nil
		return
	end
	local now = GetTime()
	for ses, item in pairs(session.items) do
		if item.expires and not item.rolled and item.expires <= now then
			LC:Respond(ses, "TIMEOUT")
		end
	end
end

function LC:StartSession(adapter, items)
	self.session = { adapter = adapter, items = {} }
	self:AddItems(items)
	if not timeoutTicker then timeoutTicker = C_Timer.NewTicker(1, CheckTimeouts) end
end

function LC:AddItems(items)
	local session = self.session
	if not session then return end
	for ses, item in pairs(items) do
		item.session = item.session or ses
		item.candidates = item.candidates or {}
		item.myVotes = item.myVotes or {}
		session.items[item.session] = item
		for name, unit in self:GroupIterator() do
			if not item.candidates[name] then
				item.candidates[name] = {
					class = select(2, UnitClass(unit)),
					response = "ANNOUNCED",
					votes = 0,
					voters = {},
				}
			end
		end
	end
	self:Refresh(true)
end

function LC:EndSession()
	if not self.session then return end
	self.session.ended = true
	if self:DB().autoClose and self.window and not self:IsLead() then self.window:Hide() end
	self:Refresh()
end

function LC:Candidate(ses, name)
	local item = self.session and self.session.items[ses]
	if not (item and name) then return nil end
	local c = item.candidates[name]
	if not c then
		c = { class = self:ClassOf(name), response = "ANNOUNCED", votes = 0, voters = {} }
		item.candidates[name] = c
	end
	return c
end

-- Items still waiting for our answer.
function LC:PendingItems()
	local list = {}
	if not self.session then return list end
	for ses, item in pairs(self.session.items) do
		if not item.rolled and not item.autopass and not item.awarded and not item.removed then
			list[#list + 1] = ses
		end
	end
	table.sort(list)
	return list
end

function LC:Refresh(newItems)
	if self.window then self.window:Refresh(newItems) end
end

-- Called by the window. Buttons come from the adapter (lead's settings).
function LC:Respond(ses, response, note)
	local item = self.session and self.session.items[ses]
	if not item or item.rolled then return end
	local adapter = self.session.adapter
	if response ~= "PASS" and not item.isRoll then
		local button = adapter:GetButtons(item)[response]
		if button and button.requireNotes and (not note or note == "") then
			self:Print("The loot master wants a note with this answer.")
			return
		end
	end
	item.note = note
	item.rolled = true
	item.response = response
	adapter:Respond(item, response, note)
	if self:DB().printResponse and item.link then
		local info = adapter:GetResponseInfo(item, response)
		self:Print(
			("Answered %s for %s"):format(info and info.text or tostring(response), item.link)
		)
	end
	self:Refresh()
end

-- The lead's vote rules (self vote, one vote per item) apply here so every protocol gets them.
function LC:CanVoteFor(item, name)
	local adapter = self.session and self.session.adapter
	if not (adapter and adapter:CanVote()) or item.awarded or self.session.ended then
		return false
	end
	if item.myVotes[name] then return true end
	local rules = adapter.VoteRules and adapter:VoteRules() or {}
	if rules.selfVote == false and name == self:PlayerName() then return false end
	if rules.multiVote == false and next(item.myVotes) then return false end
	return true
end

function LC:Vote(ses, name)
	local item = self.session and self.session.items[ses]
	if not item then return end
	if not item.myVotes[name] and not self:CanVoteFor(item, name) then return end
	local delta = item.myVotes[name] and -1 or 1
	item.myVotes[name] = delta == 1 or nil
	self.session.adapter:Vote(item, name, delta)
	self:Refresh()
end

---------------------------------------------------------------------------
-- Lead side: the list of items to hand out, award, trade
---------------------------------------------------------------------------
LC.leadItems = {} -- { link, owner, boss }, before a session starts
LC.lastBoss = nil

-- A session runs in one protocol. `leadProtocol` is the one picked in the usage prompt for this
-- group; without a pick, the Lead tab's default protocol applies.
LC.leadProtocol = nil

function LC:LeadAdapter()
	return self.adapters[self.leadProtocol or self:LeadDB().protocol] or self.adapters.rclc
end

local function LeadSettingsAllow()
	local db = LC:LeadDB()
	if not (LC:DB().enable and db.enable) or LC.conflict then return false end
	return not (db.raidOnly and not IsInRaid())
end

-- Protocols we could lead this group in (enabled, and they see us as the lead), the default first.
function LC:LeadableAdapters()
	local list = {}
	if not LeadSettingsAllow() then return list end
	local default = self:LeadDB().protocol
	for key, adapter in pairs(self.adapters) do
		if
			not adapter.isTest
			and adapter.IsPlayerLead
			and self:IsSourceEnabled(adapter.source)
			and adapter:IsPlayerLead()
		then
			if key == default then
				tinsert(list, 1, key)
			else
				list[#list + 1] = key
			end
		end
	end
	return list
end

-- True when we would lead the group in the current lead protocol (before the usage prompt).
function LC:IsLeadCandidate()
	if not LeadSettingsAllow() then return false end
	local adapter = self:LeadAdapter()
	return adapter and self:IsSourceEnabled(adapter.source) and adapter:IsPlayerLead() or false
end

-- True when we lead: a candidate, and the "use when leading" setting (or its prompt) says yes.
-- With `adapter`, also that it is the lead protocol: only that one acts as the lead.
function LC:IsLead(adapter)
	if adapter and adapter ~= self:LeadAdapter() then return false end
	return self:IsLeadCandidate() and (not self.LeadAllowed or self:LeadAllowed())
end

-- Whether the running session is one we lead.
function LC:LeadsSession()
	local session = self.session
	if not session or session.ended then return false end
	if session.adapter.isTest then return true end -- the Test Window: award for show, nothing is sent
	return session.adapter.IsPlayerLead
		and session.adapter:IsPlayerLead()
		and session.adapter == self:LeadAdapter()
end

-- A council member who may ask the lead to start a session with their own items (SLC start requests).
function LC:StartRequestAdapter()
	for _, adapter in pairs(self.adapters) do
		if
			adapter.CanRequestStart
			and self:IsSourceEnabled(adapter.source)
			and adapter:CanRequestStart()
		then
			return adapter
		end
	end
end

function LC:AddLeadItem(link, owner, quiet)
	if type(link) ~= "string" or not link:find("|Hitem:") then return end
	local item = { link = link, owner = owner, boss = self.lastBoss }
	self.leadItems[#self.leadItems + 1] = item
	if not quiet then self:Print(("Added %s to the loot list."):format(link)) end
	self:Refresh()
	return item
end

function LC:RemoveLeadItem(index)
	tremove(self.leadItems, index)
	self:Refresh()
end

function LC:StartLeadSession()
	if not self:IsLead() then
		local requester = self:StartRequestAdapter()
		if requester and #self.leadItems > 0 then
			requester:RequestStart(self.leadItems)
			return
		end
		self:Print("You aren't the loot master of this group.")
		return
	end
	if #self.leadItems == 0 then
		self:Print("The loot list is empty: drop items on the Lead tab first.")
		return
	end
	local items = self.leadItems
	self.leadItems = {}
	if self.SortLeadItems then self:SortLeadItems(items) end
	for _, item in ipairs(items) do
		item.typeCode = self.TypeCodeFor and self:TypeCodeFor(item.link) or "default"
	end
	local running = self:LeadsSession()
	local first = 1
	if running then
		for ses in pairs(self.session.items) do
			first = math.max(first, ses + 1)
		end
	end
	if self.AnnounceItems then self:AnnounceItems(items, first) end
	self:LeadAdapter():StartLeadSession(items)
	if self:LeadDB().autoAddRolls and self.RandomRolls then
		C_Timer.After(2, function()
			if not self:LeadsSession() then return end
			for ses, item in pairs(self.session.items) do
				if ses >= first and not item.awarded then self:RandomRolls(ses) end
			end
		end)
	end
	self:Refresh()
end

function LC:EndLeadSession()
	if not self:LeadsSession() then return end
	self.session.adapter:EndLeadSession()
end

-- Award an item of the running session. `reasonIndex` picks an award reason (Disenchant,
-- Banking...) used instead of the winner's answer; a reason with log = false stays out of history.
function LC:Award(ses, winner, reasonIndex)
	if not self:LeadsSession() then return end
	local item = self.session.items[ses]
	if not (item and winner) then return end
	local adapter = self.session.adapter
	local c = item.candidates[winner]
	local reason = reasonIndex and self:LeadDB().awardReasons[reasonIndex]
	local info = reason
			and { text = reason.text, color = reason.color, noLog = reason.log == false }
		or adapter:GetResponseInfo(item, c and c.response)
	adapter:Award(item, winner, info, c, reason and reason.text)
	item.awarded = winner
	if adapter.isTest then
		self:Print(
			("Test: %s awarded to %s (%s). Nothing was sent."):format(
				item.link or "?",
				self:ClassColoredName(winner),
				info and info.text or "?"
			)
		)
		self:Refresh()
		return
	end
	if item.link then
		self:AnnounceAward(
			winner,
			item.link,
			info and info.text,
			ses,
			c and c.note,
			c and c.roll,
			item.owner
		)
	end
	-- The item is in our bags (or someone else's if it has an owner): queue it for the trade.
	if (not item.owner or item.owner == self:PlayerName()) and winner ~= self:PlayerName() then
		local trade = self:GlobalDB().trade
		trade[#trade + 1] = {
			link = item.link,
			winner = winner,
			time = time(),
			ses = ses,
			runId = adapter.RunId and adapter:RunId(),
		}
	end
	self:Refresh()
	local allDone = true
	for _, other in pairs(self.session.items) do
		if not other.awarded and not other.removed then allDone = false end
	end
	if allDone and self:LeadDB().autoEnd then
		self:Print("Every item is awarded, the session ends.")
		C_Timer.After(1, function() self:EndLeadSession() end)
	end
end

-- Items looted by the lead in a raid are added to the loot list.
local LOOT_PATTERNS = {}
for _, key in ipairs({
	"LOOT_ITEM_SELF",
	"LOOT_ITEM_PUSHED_SELF",
	"LOOT_ITEM_SELF_MULTIPLE",
	"LOOT_ITEM_PUSHED_SELF_MULTIPLE",
}) do
	local s = _G[key]
	if s then
		LOOT_PATTERNS[#LOOT_PATTERNS + 1] = "^"
			.. s:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "%%d+")
			.. "$"
	end
end

local ReportTradeable -- below, with the bag helpers

local function OnLootMessage(msg)
	local lead = LC:LeadDB()
	if not msg or issecretvalue(msg) then return end
	local _, instanceType = IsInInstance()
	if instanceType ~= "raid" then return end
	if not LC:IsLead() then
		-- Raider: tell the lead about loot we can trade (both addons do this for personal loot).
		for _, pattern in ipairs(LOOT_PATTERNS) do
			local link = msg:match(pattern)
			if link then return ReportTradeable(link:match("|c.-|h|r") or link) end
		end
		return
	end
	if not lead.autoAddLoot then return end
	for _, pattern in ipairs(LOOT_PATTERNS) do
		local link = msg:match(pattern)
		if link then
			link = link:match("|c.-|h|r") or link
			local _, _, quality, _, _, _, _, _, _, _, _, classID = C_Item.GetItemInfo(link)
			if
				quality
				and quality >= lead.minQuality
				and (C_Item.IsEquippableItem(link) or classID == Enum.ItemClass.Miscellaneous)
			then
				if not LC:TakeLeadLoot(link) then LC:AddLeadItem(link, nil) end
			end
			return
		end
	end
end

-- Lead on group loot: roll Need (or transmog / greed) so the items come to us, like RCLootCouncil's ML.
local function OnStartLootRoll(rollID)
	local lead = LC:LeadDB()
	if not (lead.autoGroupLoot and LC:IsLead()) or GetNumGroupMembers() <= 1 then return end
	local link = GetLootRollItemLink(rollID)
	local _, _, _, quality, _, canNeed, canGreed, _, _, _, _, _, canTransmog =
		GetLootRollItemInfo(rollID)
	if not link or (quality and quality >= Enum.ItemQuality.Legendary) then return end
	local roll = canNeed and 1 or canTransmog and 4 or canGreed and 2 or nil
	if roll then C_Timer.After(0.05, function() RollOnLoot(rollID, roll) end) end
end

---------------------------------------------------------------------------
-- Trade help: when trading a winner, offer to put their awarded items in the trade window
---------------------------------------------------------------------------
local TRADE_TIME = 2 * 60 * 60
local tradeTarget, tradeLinks = nil, {}

local function PruneTrade()
	local trade = LC:GlobalDB().trade
	for i = #trade, 1, -1 do
		if time() - (trade[i].time or 0) > TRADE_TIME then tremove(trade, i) end
	end
	return trade
end

function LC:TradeQueue() return PruneTrade() end

local function FindInBags(link)
	local id = ItemID(link)
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local bagLink = C_Container.GetContainerItemLink(bag, slot)
			if bagLink == link then return bag, slot end
		end
	end
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local bagLink = C_Container.GetContainerItemLink(bag, slot)
			if bagLink and ItemID(bagLink) == id then return bag, slot end
		end
	end
end

-- Seconds left to trade a bag item (0 if it can't be traded), read from its tooltip.
local TRADE_PATTERN = _G.BIND_TRADE_TIME_REMAINING
	and _G.BIND_TRADE_TIME_REMAINING:gsub("([%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"):gsub("%%s", "(.+)")

local function DurationSeconds(text)
	local total = 0
	for amount, unit in text:gmatch("(%d+)%s*(%a+)") do
		unit = unit:lower()
		local mult = unit:find("^h") and 3600
			or unit:find("^m") and 60
			or unit:find("^s") and 1
			or unit:find("^d") and 86400
			or 60
		total = total + tonumber(amount) * mult
	end
	return total
end

function LC:TradeTimeLeft(bag, slot)
	if not TRADE_PATTERN or not C_TooltipInfo then return 0 end
	local data = C_TooltipInfo.GetBagItem(bag, slot)
	for _, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		local left = text and not issecretvalue(text) and text:match(TRADE_PATTERN)
		if left then return DurationSeconds(left) end
	end
	return 0
end

-- Tradeable items in our bags: { link, secondsLeft } (equippable, rare or better).
function LC:TradeableItems()
	local list = {}
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local link = info and info.hyperlink
			if link and (info.quality or 0) >= 3 and C_Item.IsEquippableItem(link) then
				local left = self:TradeTimeLeft(bag, slot)
				if left > 0 then list[#list + 1] = { link = link, secondsLeft = left } end
			end
		end
	end
	return list
end

ReportTradeable = function(link, tries)
	tries = tries or 0
	local bag, slot = FindInBags(link)
	if not bag then
		if tries < 5 then C_Timer.After(1, function() ReportTradeable(link, tries + 1) end) end
		return
	end
	local left = LC:TradeTimeLeft(bag, slot)
	for _, adapter in pairs(LC.adapters) do
		if adapter.ReportTradeable and LC:IsSourceEnabled(adapter.source) then
			local location = ItemLocation and ItemLocation:CreateFromBagAndSlot(bag, slot)
			local guid = location
					and C_Item.DoesItemExist(location)
					and C_Item.GetItemGUID(location)
				or nil
			adapter:ReportTradeable(link, left > 0, guid)
		end
	end
end

local function AddToTrade(entries)
	for i, entry in ipairs(entries) do
		if i > 6 then break end
		C_Timer.After(0.1 * i, function()
			local bag, slot = FindInBags(entry.link)
			if not bag then
				LC:Print(("%s isn't in your bags."):format(entry.link))
				return
			end
			ClearCursor()
			C_Container.PickupContainerItem(bag, slot)
			ClickTradeButton(i)
		end)
	end
end

E.PopupDialogs.VT_LOOTCOUNCIL_TRADE = {
	text = "Add %s awarded item(s) for %s to the trade?",
	button1 = _G.YES,
	button2 = _G.NO,
	OnAccept = function(_, data) AddToTrade(data) end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

local function OnTradeShow()
	tradeTarget = LC:UnitFullName("NPC")
	wipe(tradeLinks)
	if not tradeTarget then return end
	if LC:BlockTrade(tradeTarget) then return end
	local entries = {}
	for _, entry in ipairs(PruneTrade()) do
		if entry.winner == tradeTarget then entries[#entries + 1] = entry end
	end
	if #entries == 0 then return end
	if LC:LeadDB().autoTrade then
		AddToTrade(entries)
	else
		E:StaticPopup_Show("VT_LOOTCOUNCIL_TRADE", #entries, LC:ShortName(tradeTarget), entries)
	end
end

local function OnTradeAcceptUpdate()
	wipe(tradeLinks)
	for i = 1, 6 do
		local link = GetTradePlayerItemLink(i)
		if link then tradeLinks[#tradeLinks + 1] = link end
	end
end

local function OnTradeComplete()
	if not tradeTarget then return end
	local trade = PruneTrade()
	for _, link in ipairs(tradeLinks) do
		for i = #trade, 1, -1 do
			if trade[i].winner == tradeTarget and ItemID(trade[i].link) == ItemID(link) then
				local entry = tremove(trade, i)
				if LC:LeadDB().printCompletedTrades then
					LC:Print(("Traded %s to %s."):format(link, LC:ClassColoredName(tradeTarget)))
				end
				for _, adapter in pairs(LC.adapters) do
					if adapter.OnTradeComplete then
						adapter:OnTradeComplete(link, tradeTarget, entry)
					end
				end
				break
			end
		end
	end
	wipe(tradeLinks)
	LC:Refresh()
end

---------------------------------------------------------------------------
-- Loot history, kept in RCLootCouncil's format: [winner] = { entry, ... }, entries keyed by `id`.
---------------------------------------------------------------------------
function LC:History() return self:GlobalDB().history end

function LC:AddHistory(winner, entry)
	if type(winner) ~= "string" or type(entry) ~= "table" or not entry.lootWon then return false end
	local history = self:History()
	history[winner] = history[winner] or {}
	if entry.id then
		for _, old in ipairs(history[winner]) do
			if old.id == entry.id then return false end
		end
	end
	entry.SR = nil
	tinsert(history[winner], entry)
	self:Refresh()
	return true
end

function LC:DeleteHistory(id)
	for _, list in pairs(self:History()) do
		for i = #list, 1, -1 do
			if list[i].id == id then tremove(list, i) end
		end
	end
	self:Refresh()
end

-- Merges a whole history table (a sync or an import). Returns how many entries were new.
function LC:MergeHistory(data)
	local added = 0
	if type(data) ~= "table" then return 0 end
	for name, list in pairs(data) do
		if type(name) == "string" and type(list) == "table" then
			for _, entry in pairs(list) do
				if type(entry) == "table" and self:AddHistory(name, entry) then
					added = added + 1
				end
			end
		end
	end
	return added
end

local historyCounter = 0

-- An entry in RCLootCouncil's history format (ml_core.lua TrackAndLogLoot).
function LC:BuildHistoryEntry(item, winner, info, c, isReason)
	local name, _, difficultyID, difficultyName, groupSize, _, _, mapID = GetInstanceInfo()
	local now = C_DateAndTime.GetServerTimeLocal and C_DateAndTime.GetServerTimeLocal() or time()
	historyCounter = historyCounter + 1
	return {
		lootWon = item.link,
		date = date("!%Y/%m/%d", now),
		time = date("!%H:%M:%S", now),
		instance = (name or "") .. "-" .. (difficultyName or ""),
		boss = item.boss or _G.UNKNOWN,
		votes = c and c.votes,
		itemReplaced1 = c and c.gear1 and select(2, C_Item.GetItemInfo(c.gear1)) or nil,
		itemReplaced2 = c and c.gear2 and select(2, C_Item.GetItemInfo(c.gear2)) or nil,
		response = info and info.text or "",
		responseID = (not isReason and c and type(c.response) == "number") and c.response or 0,
		color = info and info.color or { 1, 1, 1, 1 },
		class = (c and c.class) or self:ClassOf(winner),
		isAwardReason = isReason and true or false,
		difficultyID = difficultyID,
		mapID = mapID,
		groupSize = groupSize,
		note = c and c.note,
		id = GetServerTime() .. "-" .. historyCounter,
		owner = item.owner or winner,
		typeCode = item.typeCode,
	}
end

---------------------------------------------------------------------------
-- Lead council list
---------------------------------------------------------------------------
-- Members of the group who are on our council (names), the lead always included.
function LC:CouncilInGroup()
	local db = self:LeadDB()
	local list = {}
	for name, unit in self:GroupIterator() do
		local guid = UnitGUID(unit)
		local short = guid and not issecretvalue(guid) and guid:gsub("^Player%-", "")
		local entry = db.council[name]
			or (short and (db.council[short] or db.council["Player-" .. short]))
		if entry and short and db.council[name] then db.council[name] = "Player-" .. short end
		local guild, _, rank = GetGuildInfo(unit)
		if db.councilRank == 0 or not guild or guild ~= GetGuildInfo("player") then rank = nil end
		if entry or name == self:PlayerName() or (rank and rank + 1 <= db.councilRank) then
			list[#list + 1] = { name = name, unit = unit, guid = short }
		end
	end
	return list
end

---------------------------------------------------------------------------
-- Adapters and version log
---------------------------------------------------------------------------
function LC:RegisterAdapter(adapter) self.adapters[adapter.source] = adapter end

function LC:IsSourceEnabled(source)
	local db = self:DB()
	return db.enable and db[source] ~= false and not self.conflict
end

local warned = {}

-- Records a version seen on the wire; warns once per session when it is newer than the one the
-- module was written against (the protocol may have changed).
function LC:RecordVersion(source, name, version)
	if not (name and version) then return end
	self.versions[source] = self.versions[source] or {}
	self.versions[source][name] = { version = version, seen = time() }
	local adapter = self.adapters[source]
	if not (adapter and self:DB().versionWarning) then return end
	if adapter:IsNewer(version) and not warned[source .. version] then
		warned[source .. version] = true
		self:Print(
			("%s runs %s %s, this module was written for %s. Check the protocol for changes."):format(
				self:ShortName(name),
				adapter.label,
				version,
				adapter.targetVersion
			)
		)
	end
end

-- Version string compare: true if a > b ("3.27.0" > "3.26.3").
function LC.VersionGreater(a, b)
	local a1, a2, a3 = strsplit(".", a or "")
	local b1, b2, b3 = strsplit(".", b or "")
	a1, a2, a3 = tonumber(a1) or 0, tonumber(a2) or 0, tonumber(a3) or 0
	b1, b2, b3 = tonumber(b1) or 0, tonumber(b2) or 0, tonumber(b3) or 0
	if a1 ~= b1 then return a1 > b1 end
	if a2 ~= b2 then return a2 > b2 end
	return a3 > b3
end

local function DetectConflict()
	for _, c in ipairs(CONFLICTS) do
		if C_AddOns.IsAddOnLoaded(c.addon) then return c.addon end
	end
end

local function VersionListText()
	local lines = {}
	for source, list in pairs(LC.versions) do
		local adapter = LC.adapters[source]
		local names = {}
		for name in pairs(list) do
			names[#names + 1] = name
		end
		table.sort(names)
		lines[#lines + 1] = ("|cffffd100%s|r (module written for %s)"):format(
			adapter and adapter.label or source,
			adapter and adapter.targetVersion or "?"
		)
		for _, name in ipairs(names) do
			local entry = list[name]
			local newer = adapter and adapter:IsNewer(entry.version)
			lines[#lines + 1] = ("  %s  %s%s|r"):format(
				LC:ShortName(name),
				newer and "|cffff5050" or "|cffffffff",
				entry.version
			)
		end
	end
	if #lines == 0 then return "No versions seen yet this session." end
	return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Events shared by every protocol
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_RESTRICTION_STATE_CHANGED" then return OnRestriction(...) end
	if not LC:DB().enable or LC.conflict then return end
	if event == "CHAT_MSG_LOOT" then
		OnLootMessage(...)
	elseif event == "START_LOOT_ROLL" then
		OnStartLootRoll(...)
	elseif event == "ENCOUNTER_END" then
		local _, name, _, _, success = ...
		if success == 1 and name and not issecretvalue(name) then LC.lastBoss = name end
	elseif event == "TRADE_SHOW" then
		OnTradeShow()
	elseif event == "TRADE_ACCEPT_UPDATE" then
		OnTradeAcceptUpdate()
	elseif event == "UI_INFO_MESSAGE" then
		local messageType = ...
		if messageType == LE_GAME_ERR_TRADE_COMPLETE then OnTradeComplete() end
	elseif event == "TRADE_CLOSED" then
		C_Timer.After(1, function() tradeTarget = nil end)
	end
end)

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
-- Options only one of the addons has.
local function NotRCLC() return LC:EditProtocol() ~= "rclc" end

local function NotSLC() return LC:EditProtocol() ~= "slc" end

local function LeadOptions(get, set)
	local function lget(key)
		return function() return LC:EditDB()[key] end
	end
	local function lset(key)
		return function(_, v)
			LC:EditDB()[key] = v
			for _, adapter in pairs(LC.adapters) do
				if adapter.OnLeadSettingsChanged then adapter:OnLeadSettingsChanged() end
			end
			LC:Refresh()
		end
	end
	local args = {
		header = VT:OptHeader("When You Lead", 0),
		desc = VT:OptDesc(
			"When you are the group leader (or the loot master), you can run the loot council yourself: "
				.. "items you loot in a raid go to the loot list on the window's Lead tab, you start the session, the "
				.. "group answers with their own addon (RCLootCouncil, SimpleLootCouncil or this one), and you award "
				.. "from the Council tab. This first section is yours, whatever the group. Everything below it belongs to "
				.. "the active rule set of the addon you pick (see the Rule Sets tab).\n",
			1
		),
		enable = VT:OptToggle("Run Sessions When I Lead", nil, 2, lget("enable"), lset("enable")),
		protocol = VT:OptSelect(
			"Default Protocol",
			"Which addon your raiders use. They must run that addon (or this module) to answer. A session runs in "
				.. "one protocol: when both could be used, the Ask popup offers this one first. Changing it here also "
				.. "switches the current group.",
			3,
			{ rclc = "RCLootCouncil", slc = "SimpleLootCouncil" },
			lget("protocol"),
			function(info, v)
				LC.leadProtocol = nil
				lset("protocol")(info, v)
			end
		),
		raidOnly = VT:OptToggle("Only in Raids", nil, 4, lget("raidOnly"), lset("raidOnly")),
		rulesHeader = VT:OptHeader("Rules", 6),
		editProtocol = VT:OptSelect(
			"Edit the Rules For",
			"Each addon has its own rule sets: changes below only touch the active set of this one.",
			7,
			{ rclc = "RCLootCouncil", slc = "SimpleLootCouncil" },
			function() return LC:EditProtocol() end,
			function(_, v) LC.editProtocol = v end
		),
		editInfo = {
			order = 8,
			type = "description",
			fontSize = "medium",
			name = function()
				return ("Editing the rule set |cffffd100%s|r.\n"):format(
					LC:ActiveRuleSet(LC:EditProtocol()).name
				)
			end,
		},
		lootHeader = VT:OptHeader("Loot", 10),
		autoAddLoot = VT:OptToggle(
			"Add My Raid Loot",
			"Add items you loot in a raid to the loot list.",
			5.1,
			lget("autoAddLoot"),
			lset("autoAddLoot")
		),
		minQuality = VT:OptSelect("Minimum Quality", nil, 5.2, {
			[2] = _G.ITEM_QUALITY2_DESC,
			[3] = _G.ITEM_QUALITY3_DESC,
			[4] = _G.ITEM_QUALITY4_DESC,
			[5] = _G.ITEM_QUALITY5_DESC,
		}, lget("minQuality"), lset("minQuality")),
		autoGroupLoot = VT:OptToggle(
			"Collect Group Loot",
			"Raiders pass on Blizzard's group loot rolls and you roll Need, so the items come to you.",
			13,
			lget("autoGroupLoot"),
			lset("autoGroupLoot")
		),
		autoTrade = VT:OptToggle(
			"Add Items to Trades",
			"When you trade a winner, put their items in the trade window without asking.",
			5.3,
			lget("autoTrade"),
			lset("autoTrade")
		),
		votingHeader = VT:OptHeader("Voting", 20),
		timeout = VT:OptSlider(
			"Answer Time",
			"Seconds raiders have to answer (0 = no limit).",
			21,
			0,
			200,
			5,
			lget("timeout"),
			lset("timeout")
		),
		selfVote = VT:OptToggle(
			"Self Vote",
			"Council members may vote for themselves.",
			22,
			lget("selfVote"),
			lset("selfVote")
		),
		multiVote = VT:OptToggle(
			"Multi Vote",
			"Council members may vote for more than one player.",
			23,
			lget("multiVote"),
			lset("multiVote")
		),
		anonymousVoting = VT:OptToggle(
			"Anonymous Votes",
			nil,
			24,
			lget("anonymousVoting"),
			lset("anonymousVoting"),
			{ hidden = NotRCLC }
		),
		hideVotes = VT:OptToggle(
			"Hide Votes",
			"Votes are hidden until you have voted.",
			25,
			lget("hideVotes"),
			lset("hideVotes")
		),
		observe = VT:OptToggle(
			"Open to Everyone",
			"Everyone sees the council window, only the council votes.",
			26,
			lget("observe"),
			lset("observe"),
			{ hidden = NotRCLC }
		),
		outOfRaid = VT:OptToggle(
			"Not in Instance",
			'Raiders outside the instance answer "Not in the instance".',
			27,
			lget("outOfRaid"),
			lset("outOfRaid"),
			{ hidden = NotRCLC }
		),
		councilHeader = VT:OptHeader("Council", 30),
		councilRank = VT:OptSlider(
			"Guild Ranks",
			"Guild members up to this rank (1 = Guild Master) are on the council. 0 = by name only.",
			31,
			0,
			10,
			1,
			lget("councilRank"),
			lset("councilRank")
		),
		councilNames = {
			order = 32,
			type = "input",
			multiline = 4,
			width = "full",
			name = "Council Members",
			desc = "One name per line (Name or Name-Realm). You are always on it.",
			get = function()
				local names = {}
				for key in pairs(LC:EditDB().council) do
					names[#names + 1] = key:find("^Player%-") and (LC:NameFromGUID(key) or key)
						or key
				end
				table.sort(names)
				return table.concat(names, "\n")
			end,
			set = function(_, v)
				local council = {}
				for line in v:gmatch("[^\n,]+") do
					line = strtrim(line)
					if line:find("^Player%-") then
						council[line] = line
					elseif line ~= "" then
						local name = LC:NormalizeName(line)
						if name then council[name] = true end
					end
				end
				LC:EditDB().council = council
				lset("council")(nil, council)
			end,
		},
		announceHeader = VT:OptHeader("Announce and History", 40),
		announceAward = VT:OptToggle(
			"Announce Awards",
			nil,
			41,
			lget("announceAward"),
			lset("announceAward")
		),
		awardText = {
			order = 42,
			type = "input",
			width = "double",
			name = "Award Message",
			desc = "&p = player, &i = item, &r = answer or reason.",
			get = lget("awardText"),
			set = lset("awardText"),
		},
		sendHistory = VT:OptToggle(
			"Send History to the Group",
			"Raiders keep the award in their own loot history (RCLootCouncil only).",
			43,
			lget("sendHistory"),
			lset("sendHistory")
		),
		councilQueue = VT:OptSelect(
			"Council Start Requests",
			"Council members may ask you to start a session with their own tradeable items.",
			44,
			{ off = "Off", request = "Ask me first", start = "Start right away" },
			lget("councilQueue"),
			lset("councilQueue"),
			{ hidden = NotSLC }
		),
		shareCouncilBags = VT:OptToggle(
			"Council Shares Bags",
			"Council members show their tradeable loot to the council.",
			45,
			lget("shareCouncilBags"),
			lset("shareCouncilBags"),
			{ hidden = NotSLC }
		),
		buttonsHeader = VT:OptHeader("Answer Buttons", 50),
		numButtons = VT:OptSlider(
			"Buttons",
			nil,
			51,
			1,
			MAX_BUTTONS,
			1,
			lget("numButtons"),
			lset("numButtons")
		),
		resetButtons = VT:OptExecute("Reset Buttons", nil, 52, function()
			local db = LC:EditDB()
			db.buttons, db.responses, db.numButtons = DefaultButtons(), DefaultResponses(), 3
			lset("numButtons")(nil, 3)
		end),
	}
	for i = 1, MAX_BUTTONS do
		local hidden = function() return i > LC:EditDB().numButtons end
		local order = 52 + i * 5
		args["button" .. i] = {
			order = order,
			type = "input",
			name = ("Button %d"):format(i),
			hidden = hidden,
			get = function() return LC:EditDB().buttons[i].text end,
			set = function(_, v)
				LC:EditDB().buttons[i].text = v
				lset("buttons")(nil, LC:EditDB().buttons)
			end,
		}
		args["response" .. i] = {
			order = order + 1,
			type = "input",
			name = "Answer Text",
			hidden = hidden,
			get = function() return LC:EditDB().responses[i].text end,
			set = function(_, v)
				LC:EditDB().responses[i].text = v
				lset("responses")(nil, LC:EditDB().responses)
			end,
		}
		args["color" .. i] = VT:OptColor("Color", nil, order + 2, function()
			local c = LC:EditDB().responses[i].color
			return c[1], c[2], c[3]
		end, function(_, r, g, b)
			LC:EditDB().responses[i].color = { r, g, b, 1 }
			lset("responses")(nil, LC:EditDB().responses)
		end, { hidden = hidden, width = "half" })
		args["key" .. i] = {
			order = order + 4,
			type = "input",
			name = "Whisper Words",
			desc = "Words raiders can whisper for this answer, separated by commas.",
			hidden = hidden,
			get = function() return LC:EditDB().buttons[i].whisperKey or "" end,
			set = function(_, v)
				LC:EditDB().buttons[i].whisperKey = v
				lset("buttons")(nil, LC:EditDB().buttons)
			end,
		}
		args["notes" .. i] = VT:OptToggle(
			"Note Required",
			nil,
			order + 3,
			function() return LC:EditDB().buttons[i].requireNotes end,
			function(_, v)
				LC:EditDB().buttons[i].requireNotes = v
				lset("buttons")(nil, LC:EditDB().buttons)
			end,
			{ hidden = function() return NotRCLC() or hidden() end }
		)
	end
	LC:ExtraLeadOptions(args)
	return LC.LayoutOptions(args)
end

-- Online group, guild and friends, for the sync target list.
local function SyncTargets()
	local list = {}
	local me = LC:PlayerName()
	for name in LC:GroupIterator() do
		if name ~= me then list[name] = LC:ShortName(name) end
	end
	if IsInGuild() then
		for i = 1, GetNumGuildMembers() do
			local name, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
			name = online and LC:NormalizeName(name)
			if name and name ~= me then list[name] = LC:ShortName(name) end
		end
	end
	for i = 1, C_FriendList.GetNumOnlineFriends() do
		local info = C_FriendList.GetFriendInfoByIndex(i)
		local name = info and info.connected and LC:NormalizeName(info.name)
		if name and name ~= me then list[name] = LC:ShortName(name) end
	end
	return list
end

local syncTarget, syncType = nil, "rclc"
local syncSet = nil -- rule set id to send, nil = the active one
local HIDE_FOR_HISTORY = { hidden = function() return syncType == "history" end }

local function HistoryCount()
	local n, names = 0, 0
	for _, list in pairs(LC:History()) do
		names = names + 1
		n = n + #list
	end
	return n, names
end

VT:RegisterSubModule({
	debugKey = "lootCouncil",
	debugLabel = "Loot Council",

	init = function()
		LC.conflict = DetectConflict()
		if LC.conflict and LC:DB().enable then
			LC:Print(
				("%s is loaded, so the Loot Council module stays off. Disable one of the two."):format(
					LC.conflict
				)
			)
		end
		for _, event in ipairs({
			"CHAT_MSG_LOOT",
			"START_LOOT_ROLL",
			"ENCOUNTER_END",
			"TRADE_SHOW",
			"TRADE_CLOSED",
			"TRADE_ACCEPT_UPDATE",
			"UI_INFO_MESSAGE",
		}) do
			events:RegisterEvent(event)
		end
		pcall(events.RegisterEvent, events, "ADDON_RESTRICTION_STATE_CHANGED")
		LC:InitExtras()
		for _, adapter in pairs(LC.adapters) do
			adapter:Init()
		end
	end,

	update = function()
		for _, adapter in pairs(LC.adapters) do
			if adapter.Update then adapter:Update() end
		end
	end,

	options = function(args)
		local function get(key)
			return function() return LC:DB()[key] end
		end
		local function set(key)
			return function(_, v)
				LC:DB()[key] = v
				LC:Refresh()
			end
		end

		args.lootCouncil = {
			order = 106,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon(
				"Loot Council",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\LootCouncil.tga"
			),
			args = {
				general = {
					order = 1,
					type = "group",
					name = "General",
					args = {
						header = VT:OptHeader("Loot Council", 0),
						desc = VT:OptDesc(
							"Your own loot council window. It talks to the raid lead's RCLootCouncil or SimpleLootCouncil, "
								.. "so you don't need either installed: you answer for your items, and if you are on the council "
								.. "you see everyone's answers and vote. When you lead, you can run the session and award items "
								.. "(see the Lead tab).\n\n"
								.. "Turns itself off if RCLootCouncil or SimpleLootCouncil is loaded, so the lead never gets two "
								.. "answers from you.\n",
							1
						),
						conflict = VT:OptDesc("", 2),
						enable = VT:OptToggle("Enable", nil, 3, get("enable"), set("enable")),
						rclc = VT:OptToggle(
							"Work with RCLootCouncil",
							"Answer a lead who runs RCLootCouncil.",
							4,
							get("rclc"),
							set("rclc")
						),
						slc = VT:OptToggle(
							"Work with SimpleLootCouncil",
							"Answer a lead who runs SimpleLootCouncil.",
							5,
							get("slc"),
							set("slc")
						),
						open = VT:OptExecute("Open Window", nil, 6, function()
							if LC.window then LC.window:Toggle() end
						end),
						test = VT:OptExecute(
							"Test Window",
							"Fills the window with a few of your equipped items, as if a lead had started a session. "
								.. "Nothing is sent.",
							7,
							function()
								if LC.window then LC.window:ShowTest() end
							end
						),
						responsesHeader = VT:OptHeader("Answers", 10),
						autoPass = VT:OptToggle(
							"Auto Pass",
							"Pass on armor of another armor type and on items restricted to other classes.",
							11,
							get("autoPass"),
							set("autoPass")
						),
						autoPassBoE = VT:OptToggle(
							"Auto Pass BoE",
							"Also auto pass on Bind on Equip items.",
							12,
							get("autoPassBoE"),
							set("autoPassBoE")
						),
						silentAutoPass = VT:OptToggle(
							"Silent Auto Pass",
							"Don't print auto passes in chat.",
							13,
							get("silentAutoPass"),
							set("silentAutoPass")
						),
						printResponse = VT:OptToggle(
							"Print Answers",
							"Print your answers in chat.",
							14,
							get("printResponse"),
							set("printResponse")
						),
						autoGroupLoot = VT:OptToggle(
							"Pass Group Loot Rolls",
							"When the lead asks for it, pass on Blizzard's group loot rolls so the items go to the lead, "
								.. "like RCLootCouncil and SimpleLootCouncil do for their users.",
							15,
							get("autoGroupLoot"),
							set("autoGroupLoot"),
							{ width = "full" }
						),
						windowHeader = VT:OptHeader("Window", 20),
						autoOpen = VT:OptToggle(
							"Open on New Session",
							nil,
							21,
							get("autoOpen"),
							set("autoOpen")
						),
						autoClose = VT:OptToggle(
							"Close When the Session Ends",
							nil,
							22,
							get("autoClose"),
							set("autoClose")
						),
						scale = VT:OptSlider(
							"Scale",
							nil,
							23,
							0.5,
							2,
							0.05,
							get("scale"),
							function(_, v)
								LC:DB().scale = v
								if LC.window then LC.window:ApplyScale() end
							end
						),
					},
				},
				lead = {
					order = 2,
					type = "group",
					name = "Lead",
					args = LeadOptions(get, set),
				},
				rules = {
					order = 3,
					type = "group",
					name = "Rule Sets",
					args = LC:RuleSetOptions(),
				},
				sync = {
					order = 4,
					type = "group",
					name = "Sync",
					args = {
						header = VT:OptHeader("Sync", 0),
						desc = VT:OptDesc(
							"Send one of your rule sets or your loot history to another player. ValuTools users can receive "
								.. "everything.\n\n|cffffd100RCLootCouncil|r: they must have their sync window open (/rc sync), and the "
								.. "rules replace those of their current RCLootCouncil profile.\n|cffffd100SimpleLootCouncil|r: only the "
								.. "council and the answers are sent. In a group, it only takes them from the lead, a raid assistant "
								.. "or a council member.\n\nWhat you receive is saved as a new rule set, next to yours.\n",
							1
						),
						allowSync = VT:OptToggle(
							"Accept Sync Requests",
							"Ask me when someone wants to send me their rules or history.",
							2,
							get("allowSync"),
							set("allowSync"),
							{ width = "full" }
						),
						what = VT:OptSelect("Send", nil, 3, {
							rclc = "RCLootCouncil rules",
							slc = "SimpleLootCouncil rules",
							history = "Loot History (RCLootCouncil)",
						}, function() return syncType end, function(_, v)
							syncType, syncSet = v, nil
						end),
						set = VT:OptSelect(
							"Rule Set",
							nil,
							3.5,
							function() return LC:RuleSetNames(syncType) end,
							function() return syncSet or select(2, LC:ActiveRuleSet(syncType)) end,
							function(_, v) syncSet = v end,
							HIDE_FOR_HISTORY
						),
						target = VT:OptSelect(
							"To",
							nil,
							4,
							SyncTargets,
							function() return syncTarget end,
							function(_, v) syncTarget = v end
						),
						send = VT:OptExecute("Sync", nil, 5, function()
							if not syncTarget then return LC:Print("Pick a player first.") end
							if syncType == "history" then
								return LC.adapters.rclc:SendSyncRequest(
									syncTarget,
									"history",
									LC:History()
								)
							end
							LC:SendRules(syncType, syncSet, syncTarget)
						end),
						statusHeader = {
							order = 6,
							type = "header",
							name = "Who Has This Rule Set",
							hidden = HIDE_FOR_HISTORY.hidden,
						},
						status = {
							order = 7,
							type = "description",
							fontSize = "medium",
							name = function() return LC:SyncStatusText(syncType, syncSet) end,
							hidden = HIDE_FOR_HISTORY.hidden,
						},
						statusInfo = {
							order = 8,
							type = "description",
							name = "Your group members, going by the syncs you sent or received here. Rules shared "
								.. "another way, or changed on their side, don't show. SimpleLootCouncil never "
								.. "says if an offer was accepted, so it counts as synced once sent.\n",
							hidden = HIDE_FOR_HISTORY.hidden,
						},
						historyHeader = VT:OptHeader("Loot History", 10),
						historyInfo = {
							order = 11,
							type = "description",
							fontSize = "medium",
							name = function()
								local n, names = HistoryCount()
								return ("%d awards for %d players. The window's History tab lists them.\n"):format(
									n,
									names
								)
							end,
						},
						clearHistory = VT:OptExecute("Clear History", nil, 12, function()
							wipe(LC:History())
							LC:Refresh()
						end, { confirm = true }),
					},
				},
				versions = {
					order = 5,
					type = "group",
					name = "Versions",
					args = {
						header = VT:OptHeader("Versions Seen", 0),
						desc = VT:OptDesc(
							"Loot council versions announced by your guild and group this session. Red means newer than the "
								.. "one this module was written for: its messages may have changed, so the module may need an "
								.. "update.\n",
							1
						),
						warn = VT:OptToggle(
							"Warn About Newer Versions",
							"Print a line in chat the first time a newer version is seen.",
							2,
							get("versionWarning"),
							set("versionWarning"),
							{ width = "full" }
						),
						list = {
							order = 3,
							type = "description",
							fontSize = "medium",
							name = VersionListText,
						},
					},
				},
			},
		}
		LC:ExtraGeneralOptions(args.lootCouncil.args.general.args, get, set)
		LC:ExtraHistoryOptions(args.lootCouncil.args.sync.args, get, set)
		args.lootCouncil.args.general.args.conflict.name = function()
			if LC.conflict then
				return ("|cffff5050%s is loaded: this module is off.|r\n"):format(LC.conflict)
			end
			return ""
		end
		args.lootCouncil.args.general.args.conflict.hidden = function() return not LC.conflict end
		for _, tabKey in ipairs({ "general", "sync", "versions" }) do
			local tabArgs = args.lootCouncil.args[tabKey]
			tabArgs.args = LC.LayoutOptions(tabArgs.args)
		end
	end,
})
