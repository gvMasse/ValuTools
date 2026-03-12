-- luacheck configuration for ElvUI_ValuTools
-- Install luacheck: brew install luacheck
-- Run: luacheck .

-- WoW addons run on Lua 5.1 (with Blizzard extensions)
std = "lua51"

-- Show warning codes in output (useful for targeted ignores)
codes = true

-- Line length: WoW addon code with ElvUI API chains can be long
max_line_length = 160

-- Unused function arguments are common in WoW event callbacks
-- (e.g. OnEvent(self, event, ...) where event is unused)
unused_args = false

-- Allow _ as a throwaway variable (common in WoW Lua)
ignore = {
    "212/_",    -- unused argument named _
    "211/_",    -- unused variable named _
}

-- ── Read-only globals (WoW API + Blizzard frame globals) ─────────────────────
read_globals = {
    -- Lua extras available in WoW (not in lua51 std)
    "bit",
    "wipe",
    "tinsert",
    "tremove",
    "tContains",
    "strtrim",
    "strsplit",
    "strfind",
    "format",

    -- WoW core
    "_G",
    "CreateFrame",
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

    -- Unit query
    "UnitExists",
    "UnitName",
    "UnitClass",
    "UnitGUID",
    "UnitIsPlayer",
    "UnitIsFriend",
    "UnitIsEnemy",
    "UnitReaction",
    "UnitAffectingCombat",
    "UnitInParty",
    "UnitInRaid",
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

    -- Cooldowns
    "GetSpellCooldown",

    -- Frames / fonts
    "GameFontHighlight",
    "NumberFontNormal",
    "GameTooltip",
    "WorldMapFrame",

    -- Encounter Journal
    "EJ_GetEncounterInfo",
    "EJ_SelectEncounter",

    -- Encounter timeline
    "C_EncounterTimeline",

    -- Unit auras / private auras
    "C_UnitAuras",

    -- Timers
    "C_Timer",

    -- AddOn loading
    "C_AddOns",

    -- Action bars
    "C_ActionBar",

    -- Nameplate
    "C_NamePlate",

    -- LFG / queue
    "C_LFG",

    -- CVars
    "C_CVar",

    -- Content tracking
    "C_ContentTracking",

    -- Super tracking
    "C_SuperTrack",

    -- Item / spell info
    "C_Item",
    "C_Spell",

    -- Merchant
    "C_MerchantFrame",
    "GetMerchantNumItems",
    "GetMerchantItemCostInfo",
    "GetMerchantItemCostItem",

    -- Toy box
    "C_ToyBox",

    -- Blizzard Cooldown Manager viewer globals
    "CooldownViewerSettings",
    "EssentialCooldownViewer",
    "UtilityCooldownViewer",
    "BuffIconCooldownViewer",
    "BuffBarCooldownViewer",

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

    -- Blizzard secure frame templates
    "SecureHandlerStateTemplate",
    "SecureHandlerClickTemplate",

    -- Bag / inventory
    "GetContainerNumSlots",
    "GetContainerItemInfo",

    -- Misc Blizzard
    "EvalBool",
    "issecretvalue",
    "CopyTable",
    "C_CurveUtil",
}

-- ── Writable globals (frames and tables our addon creates) ────────────────────
globals = {
    -- ElvUI profile/vars tables assigned at module load
    "P",

    -- Named frames created by our modules
    "VT_ClassResourcesFrame",
    "VT_VehicleBarFrame",
    "VT_PrivateAurasAnchor",

    -- Legacy debug globals (slash command artifacts)
    "VT_VendorListFrame",
    "VT_VendorListScrollFrame",
}

-- ── Exclude paths ─────────────────────────────────────────────────────────────
exclude_files = {
    "node_modules/**",
    ".release/**",
}
