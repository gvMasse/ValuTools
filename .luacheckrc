-- luacheck configuration for ElvUI_ValuTools
-- Install luacheck: brew install luacheck
-- Run: luacheck .

-- WoW addons run on Lua 5.1 (with Blizzard extensions)
std = "lua51"

-- Show warning codes in output (useful for targeted ignores)
codes = true

-- stylua wraps code at 100; this is the cap for what it cannot wrap (long option texts and messages)
max_line_length = 160

-- Unused function arguments are common in WoW event callbacks
-- (e.g. OnEvent(self, event, ...) where event is unused)
unused_args = false

-- Allow _ as a throwaway variable (common in WoW Lua)
-- L, V, G are part of the ElvUI unpack pattern in every file even if unused locally
ignore = {
    "212/_",    -- unused argument named _
    "211/_",    -- unused variable named _
    "211/L",    -- ElvUI unpack: L (locale table, rarely used per-module)
    "211/V",    -- ElvUI unpack: V (private vars, rarely used per-module)
    "211/G",    -- ElvUI unpack: G (global vars, rarely used per-module)
}

-- ── Read-only globals (WoW API + Blizzard frame globals) ─────────────────────
read_globals = {
	"GuildControlGetRankName", "GuildControlGetNumRanks", "ItemLocation", "GetUnitName", "SecondsToClock", "GetClassAtlas", "CreateAtlasMarkup", "strcmputf8i", "C_Texture", "SecureCmdOptionParse", "GetBonusBarOffset",
    -- Lua extras available in WoW (not in lua51 std)
    "bit",
    -- Loot Council
    "C_Container", "C_EncodingUtil", "GetServerTime", "date", "NUM_BAG_SLOTS", "ClearCursor", "C_FriendList", "C_DateAndTime", "C_ChatInfo",
    "SendChatMessage", "MenuUtil", "LE_GAME_ERR_TRADE_COMPLETE", "GetTradePlayerItemLink", "GetPlayerInfoByGUID",
    "GetNumGuildMembers", "GetGuildRosterInfo", "GetCursorInfo", "ClickTradeButton",
    "GetSpecializationInfoForClassID", "C_TransmogCollection", "UnitIsGroupAssistant", "CancelTrade",
    "Ambiguate", "C_PartyInfo", "C_TooltipInfo", "GetAverageItemLevel", "GetGuildInfo", "GetInventoryItemLink",
    "GetInventorySlotInfo", "GetLootRollItemInfo", "GetLootRollItemLink", "GetNormalizedRealmName",
    "GetNumSubgroupMembers", "GetProfessionInfo", "GetProfessions", "HandleModifiedItemClick", "IsInGroup", "IsInGuild",
    "IsModifiedClick", "LE_PARTY_CATEGORY_HOME", "LE_PARTY_CATEGORY_INSTANCE", "RandomRoll", "RollOnLoot",
    "UnitIsGroupLeader", "time",
    "wipe",
    "tinsert",
    "tremove",
    "tContains",
    "strtrim",
    "strsplit",
    "strfind",
    "strmatch",
    "gsub",
    "format",

    -- WoW core
    "_G",
    "CreateFrame", "CreateColor",
    "UIParent",
    "hooksecurefunc",
    "GetTime",
    "GetLocale",
    "IsAddOnLoaded",
    "PlaySound",
    "PlaySoundFile",
    "RegisterStateDriver",
    "UnregisterStateDriver",
    "RegisterUnitWatch",
    "UnregisterUnitWatch",
    "SetCVar",
    "GetCVar",
    "InCombatLockdown",
    "issecurevariable",

    -- Lua math aliases available as globals in WoW
    "floor",
    "rad",

    -- Portrait
    "SetPortraitTexture",

    -- String utilities
    "C_StringUtil",

    -- Curve constants (scaling helpers)
    "CurveConstants",

    -- Number abbreviation (Blizzard C fn, used by ElvUI and Tags.lua)
    "AbbreviateNumbers",
    "CreateAbbreviateConfig",

    -- Unit query
    "UnitExists",
    "UnitHealth",
    "UnitHealthPercent",
    "UnitName",
    "UnitFullName",
    "UnitIsUnit",
    "UnitClass",
    "UnitPowerType",
    "UnitGetTotalAbsorbs",
    "UnitGetTotalHealAbsorbs",
    "UnitGUID",
    "UnitIsPlayer",
    "UnitIsDeadOrGhost",
    "UnitIsDead",
    "UnitIsGhost",
    "GetRaidTargetIndex",
    "DEAD",
    "PLAYER_OFFLINE",
    "IsInRaid",
    "GetNumGroupMembers",
    "UnitIsFriend",
    "UnitIsEnemy",
    "UnitReaction",
    "UnitAffectingCombat",
    "UnitInParty",
    "UnitInRaid",
    "UnitInVehicle",
    "UnitHasVehicleUI",
    "UnitGroupRolesAssigned",
    "IsMounted",
    "UnitPower",
    "UnitPowerMax",
    "UnitPowerPercent",
    "UnitStagger",
    "UnitHealthMax",
    "GetRuneCooldown",
    "GetPowerRegenForPowerType",
    "GetShapeshiftForm",
    "GetSpecialization",
    "GetSpecializationInfo",
    "GetSpecializationInfoByID",
    "GetInspectSpecialization",
    "GetWeaponEnchantInfo",
    "GetInstanceInfo",
    "IsInInstance",

    -- Auras
    "UnitBuff",
    "UnitDebuff",
    "UnitAura",
    "AuraUtil",

    -- Spells / items
    "GetSpellInfo",
    "GetSpellTexture",
    "IsSpellKnown",
    "GetItemInfo",
    "PlaySoundKitID",
    "MuteSoundFile",
    "UnmuteSoundFile",

    -- Cooldowns
    "GetSpellCooldown",

    -- Tooltip helper
    "GameTooltip_Hide",

    -- Frames / fonts
    "GameFontHighlight",
    "NumberFontNormal",
    "WorldMapFrame",
    "Minimap",

    -- Encounter Journal
    "EJ_GetEncounterInfo",
    "EJ_SelectEncounter",

    -- Encounter timeline
    "C_EncounterTimeline",

    -- Unit auras / private auras
    "C_UnitAuras",
    "C_Secrets",

    -- Timers
    "C_Timer",

    -- AddOn loading
    "C_AddOns",

    -- Action bars
    "C_ActionBar",

    -- Nameplate
    "C_NamePlate",
    "NamePlateUnitFrameMixin",

    -- LFG / queue
    "C_LFG",

    -- Quest
    "C_QuestLog",
    "QuestUtils_IsQuestWorldQuest",
    "QuestUtil",

    -- CVars
    "C_CVar",
    "C_Cursor",
    "Enum",

    -- Text to speech / voice chat
    "C_VoiceChat",
    "C_TTSSettings",

    -- Content tracking
    "C_ContentTracking",

    -- Super tracking
    "C_SuperTrack",

    -- Mythic+ keystone
    "C_MythicPlus",

    -- Item / spell info
    "C_Item",
    "C_Spell", "C_Scenario", "C_ScenarioInfo", "C_WeeklyRewards", "DifficultyUtil", "GetWorldElapsedTimers", "GetWorldElapsedTime", "GetNumSavedInstances", "GetSavedInstanceInfo", "GetSavedInstanceEncounterInfo", "RequestRaidInfo", "SecondsToTime", "UnitCanAttack",
    "C_DeathRecap",
    "C_SpellBook",
    "C_SpecializationInfo",
    "C_PaperDollInfo",
    "C_InstanceEncounter",
    "C_LootHistory",

    -- Group kicks (damage meter data, inspect)
    "C_DamageMeter",
    "C_ChallengeMode",
    "C_Traits",
    "Constants",
    "InspectFrame",
    "PlayerSpellsFrame",
    "ClearInspectPlayer",
    "CanInspect",
    "NotifyInspect",

    -- Merchant
    "C_MerchantFrame",
    "C_CooldownViewer",
    "GetMerchantNumItems",
    "GetMerchantItemCostInfo",
    "GetMerchantItemCostItem",
    "GetMerchantItemLink",
    "GetMerchantItemMaxStack",
    "BuyMerchantItem",
    "CanAffordMerchantItem",
    "SetCursor",
    "GameTooltip_ShowCompareItem",
    "ResetCursor",
    "C_CurrencyInfo",
    "GetMoney",
    "GetCoinTextureString",
    "IsShiftKeyDown",
    "IsControlKeyDown",
    "IsAltKeyDown",
    "CANCEL",

    -- Toy box
    "C_ToyBox",

    "CastingBarType",

    -- Edit Mode
    "C_EditMode", "EditModeManagerFrame", "EditModePresetLayoutManager", "Constants",

    -- Blizzard Cooldown Manager viewer globals
    "CooldownViewerSettings",
    "EssentialCooldownViewer",
    "UtilityCooldownViewer",
    "BuffIconCooldownViewer",
    "BuffBarCooldownViewer",
    "CooldownViewerLayoutManagerMixin", "CooldownViewerSettingsDataProviderMixin",
    "CooldownViewerDataStoreSerializationMixin", "CooldownViewerItemDataMixin", "CooldownViewerUtil",
    "CooldownManagerLayout_GetClassAndSpecTag", "CooldownManagerLayout_GetName",
    "GetCursorPosition", "IsMouseButtonDown", "tAppendAll",
    "CreateFromMixins", "tIndexOf", "C_UI", "GetInventoryItemTexture",

    -- Shapeshift / stance
    "GetShapeshiftForm",
    "GetShapeshiftFormInfo",

    -- Combat resurrection (now tracked via C_Spell.GetSpellCharges — no separate global needed)

    -- PvP queue
    "PVPReadyDialog",

    -- Raid warning
    "RaidWarningFrame",

    -- Blizzard UI globals
    "UIWidgetBelowMinimapFrame",
    "WQBannerFrame",
    "CompactRaidFrameContainer",

    -- ElvUI (read from global)
    "ElvUI",
    "LibStub",

    -- Blizzard utility tables
    "TableUtil",
    "EventRegistry",
    "RAID_CLASS_COLORS",

    -- Blizzard secure frame templates
    "SecureHandlerStateTemplate",

    -- Bag / inventory
    "GetContainerNumSlots",
    "GetContainerItemInfo",
    "GetInventoryItemID",
    "PixelUtil", "tCompare",
    "INVSLOT_HEAD",
    "INVSLOT_SHOULDER",
    "INVSLOT_CHEST",
    "INVSLOT_HAND",
    "INVSLOT_LEGS",
    "INVSLOT_MAINHAND",
    "INVSLOT_OFFHAND",
    "GetItemCount",

    -- Unit query (extended)
    "UnitLevel",
    "UnitCreatureFamily",
    "UnitCastingInfo",
    "UnitChannelInfo",
    "UnitIsConnected",
    "IsUnitModelReadyForUI",

    -- Key bindings (override bindings for MacroBinds)
    "ClearOverrideBindings",
    "SetOverrideBindingClick",

    -- Spells (extended)
    "IsPlayerSpell",

    -- Pet actions
    "GetPetActionInfo",
    "NUM_PET_ACTION_SLOTS",

    -- Encounter state
    "IsEncounterInProgress",

    -- Misc Blizzard
    "EvalBool",
    "issecretvalue",
    "CopyTable",
    "C_CurveUtil",
    "CombatLogGetCurrentEventInfo",

    -- Combat log / unit query (extended)
    "UnitCanAssist",
    "UnitIsVisible",
    "UnitPhaseReason",
    "C_PlayerInfo",

    -- Combat logging
    "LoggingCombat",

    -- BigWigs message bus (loaded as a separate addon)
    "BigWigsLoader",
    "DBM",
    "C_DurationUtil",
    "LFGDungeonReadyPopup",
}

-- ── Writable globals (frames and tables our addon creates) ────────────────────
globals = {
    -- ElvUI profile/vars tables assigned at module load
    "P",

    -- Named frames created by our modules
    "VT_ClassResourcesFrame",
    "VT_VehicleBarFrame",
    "VT_PrivateAurasAnchor",
    "VT_PrivateAurasTanksAnchor",

    -- Blizzard combat text global we wrap for battle-text suppression
    "CombatText_OnEvent",

    -- Blizzard frames we read and annotate/mutate (custom vt* fields, method overrides)
    "GameTooltip",
    "ChallengesFrame",
    "LossOfControlFrame",
    "StaticPopupDialogs",
    "StaticPopup_Show",
    "UIWidgetContainerMixin",

    -- WoW slash command registration (write pattern required by the game)
    "SlashCmdList",
    "SLASH_VTLOGGER1",
}

-- ── Exclude paths ─────────────────────────────────────────────────────────────
exclude_files = {
    "node_modules/**",
    "Libs/**",
    "**/._*",
    ".release/**",
}
