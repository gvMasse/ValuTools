local E, L, V, P, G = unpack(ElvUI)
local VT = E:NewModule("ValuTools", "AceEvent-3.0")
local EP = LibStub("LibElvUIPlugin-1.0")

local addonName = ...

-- Root defaults table (sub-modules add their own keys)
P.ValuTools = {}
P.ValuTools.debugMode = false

----------------------------------------------------------------
-- Sub-module registry
----------------------------------------------------------------
VT.subModules = {}

-- debugModules: ordered list of { key, label } for every sub-module that has
-- opted into the per-module debug checklist below (info.debugKey/debugLabel).
-- Built automatically from each module's own RegisterSubModule call instead
-- of a separately hand-maintained list, so it can never drift out of sync
-- with which modules actually exist.
VT.debugModules = {}

function VT:RegisterSubModule(info)
	VT.subModules[#VT.subModules + 1] = info
	if info.debugKey then VT.debugModules[#VT.debugModules + 1] = { key = info.debugKey, label = info.debugLabel or info.debugKey } end
end

----------------------------------------------------------------
-- Debug print gate
----------------------------------------------------------------
-- Most modules pcall-wrap their event/hook callback bodies and print on a
-- caught error so a bug can be root-caused instead of silently vanishing
-- (see CLAUDE.md's "Common Patterns"). Left unconditional, this floods chat
-- during completely normal play with catches that are benign and
-- self-healing (a single missed tick, an already-mitigated Blizzard-side
-- taint that recovers on its own). Those call sites route through here
-- instead of E:Print directly, gated on E.db.ValuTools.debugMode (the
-- ValuTools options tab's Developer > Debug Mode toggle).
--
-- REWORKED (2026-09-17, direct user request): a single global on/off used to
-- mean turning Debug Mode on printed EVERY module's trace at once - noisy
-- when only one module is actually being investigated. Every call site now
-- names the module it belongs to (moduleKey, matching the key it registered
-- via RegisterSubModule's debugKey), and prints only while BOTH the master
-- switch AND that module's own checkbox (Developer tab, built from
-- VT.debugModules above) are on. A module with no entry in
-- E.db.ValuTools.debugModules yet (a fresh profile) defaults to ON, so
-- turning on the master switch alone still traces everything until the user
-- narrows it down - same net behavior as before for anyone who never opens
-- the per-module list.
--
-- A one-time setup failure that leaves a whole feature dead for the rest of
-- the session (a sub-module failing init entirely, a hard dependency
-- missing) is a real, always-visible loss regardless of this toggle - those
-- call sites keep calling E:Print directly, not this.
function VT:DebugPrint(moduleKey, msg)
	if not E.db.ValuTools.debugMode then return end
	local dbgModules = E.db.ValuTools.debugModules
	if dbgModules and dbgModules[moduleKey] == false then return end
	E:Print(msg)
end

----------------------------------------------------------------
-- Native API aliases
----------------------------------------------------------------
-- Blizzard moved these out of the global namespace in 11.x/12.x. The old globals
-- only exist while Blizzard_Deprecated* is loaded (CVar loadDeprecationFallbacks,
-- "removed at the next expansion"), and GetSpellCooldown is already gone for good.
-- ElvUI 16 dropped its own fallbacks to them, so modules take the native function
-- from here instead of probing for a global.
local SpellBank = Enum.SpellBookSpellBank

-- GetTemporaryEnchantmentInfo arrived with 12.1.0's GetWeaponEnchantInfo deprecation. A client
-- without it still has the old call, so rebuild the same TemporaryItemEnchantInfo from that.
local function LegacyTemporaryEnchantmentInfo(slot)
	local hasMain, mainMs, mainCharges, mainID, hasOff, offMs, offCharges, offID = _G.GetWeaponEnchantInfo()
	if slot == INVSLOT_MAINHAND and hasMain then return { enchantID = mainID, remainingTimeMs = mainMs, chargesRemaining = mainCharges } end
	if slot == INVSLOT_OFFHAND and hasOff then return { enchantID = offID, remainingTimeMs = offMs, chargesRemaining = offCharges } end
end

-- This table is built at file load: a nil here would take the whole addon down, so the two
-- functions that are newest (and absent from ElvUI's own Retail code paths) keep a fallback.
VT.API = {
	-- Same result as the removed IsSpellKnown(spellID, isPet): a spellbook entry, no overrides.
	IsSpellKnown = function(spellID, isPet) return C_SpellBook.IsSpellInSpellBook(spellID, isPet and SpellBank.Pet or SpellBank.Player, false) end,
	-- Same result as the removed IsPlayerSpell(spellID): known, including spells not in the book.
	IsPlayerSpell = function(spellID) return C_SpellBook.IsSpellKnown(spellID, SpellBank.Player) end,
	GetSpecialization = C_SpecializationInfo.GetSpecialization,
	GetSpecializationInfo = C_SpecializationInfo.GetSpecializationInfo,
	GetItemCount = C_Item.GetItemCount,
	IsEncounterInProgress = (C_InstanceEncounter and C_InstanceEncounter.IsEncounterInProgress) or _G.IsEncounterInProgress,
	-- Replaces GetWeaponEnchantInfo (deprecated 12.1.0): TemporaryItemEnchantInfo or nil per inventory slot.
	GetTemporaryEnchantmentInfo = C_PaperDollInfo.GetTemporaryEnchantmentInfo or LegacyTemporaryEnchantmentInfo,
}

----------------------------------------------------------------
-- Options helpers
----------------------------------------------------------------
-- Every module's options() function has always hand-written full AceConfig
-- table literals for each entry - 6-8 lines apiece, repeated hundreds of
-- times across 20+ modules (see CLAUDE.md's own canonical Sub-Module
-- Pattern). These collapse the common shapes (header/description/toggle/
-- slider/execute) into one-line constructors. Adopted INCREMENTALLY -
-- existing modules keep working completely unchanged; new or touched
-- options can switch to these, and the rest migrate over time rather than
-- in one risky pass across every module at once.
--
-- Modeled after LuckyoneUI's own internal options-helper library (a
-- separate ElvUI-plugin addon compared against this one for UI/options
-- conventions), but reimplemented against how THIS codebase actually
-- writes get/set - plain functions reading E.db.ValuTools.<module>.<key>
-- directly, matching every existing module - not LuckyoneUI's own
-- info[#info]-path-walking approach, which would require every option's
-- widget key to exactly match its DB key and isn't a safe blanket
-- assumption across this addon's existing, inconsistently-named options.
--
-- `extra`, where present, is a plain table of additional AceConfig fields
-- merged in as-is (width, disabled, dialogControl, values, hidden, etc.) -
-- covers the common exceptions without turning this into its own DSL.
function VT:OptHeader(name, order) return { order = order, type = "header", name = name } end

function VT:OptDesc(text, order) return { order = order, type = "description", name = text } end

function VT:OptToggle(name, desc, order, getFn, setFn, extra)
	local t = { order = order, type = "toggle", name = name, desc = desc, get = getFn, set = setFn }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

function VT:OptSlider(name, desc, order, minV, maxV, step, getFn, setFn, extra)
	local t = { order = order, type = "range", name = name, desc = desc, min = minV, max = maxV, step = step, get = getFn, set = setFn }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

-- Prefixes a module's top-level tab name with a small inline icon, so the
-- ValuTools tree reads as a designed panel (like ElvUI's own tree, or
-- LuckyoneUI's icon-prefixed groups - a separate ElvUI-plugin addon compared
-- against this one) instead of a flat list of plain-text module names. Uses
-- real, well-known Blizzard icon paths (no custom art shipped by this addon -
-- ValuTools' own Media folder only has its logo) - a wrong/missing path just
-- renders a blank/question-mark glyph, never a functional break, so this is
-- low-risk to apply broadly.
function VT:TabIcon(name, iconPath, size)
	size = size or 16
	return string.format("|T%s:%d:%d:0:0|t %s", iconPath, size, size, name)
end

function VT:OptSelect(name, desc, order, valuesFn, getFn, setFn, extra)
	local t = { order = order, type = "select", name = name, desc = desc, values = valuesFn, get = getFn, set = setFn }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

function VT:OptColor(name, desc, order, getFn, setFn, extra)
	local t = { order = order, type = "color", name = name, desc = desc, get = getFn, set = setFn }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

function VT:OptExecute(name, desc, order, func, extra)
	local t = { order = order, type = "execute", name = name, desc = desc, func = func }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

function VT:OptInput(name, desc, order, getFn, setFn, extra)
	local t = { order = order, type = "input", name = name, desc = desc, get = getFn, set = setFn }
	if extra then
		for k, v in pairs(extra) do
			t[k] = v
		end
	end
	return t
end

----------------------------------------------------------------
-- Initialization
----------------------------------------------------------------
function VT:Initialize()
	-- Register this addon's config mode filter so /moveui → ValuTools only shows VT movers.
	if E.ConfigModeLayouts and E.ConfigModeLocalizedStrings then
		tinsert(E.ConfigModeLayouts, "VALUTOOLS")
		E.ConfigModeLocalizedStrings["VALUTOOLS"] = "|cff52dccdValu|r|cffffd100Tools|r"
	end

	-- Register plugin FIRST so the options tab always appears,
	-- even if a sub-module init errors.
	EP:RegisterPlugin(addonName, VT.InsertOptions, VT)

	-- Let each sub-module create its frames / movers (pcall-protected)
	for _, mod in ipairs(VT.subModules) do
		if mod.init then
			local ok, err = pcall(mod.init)
			if not ok then E:Print("|cffff0000ValuTools:|r sub-module init error: " .. tostring(err)) end
		end
	end

	-- Delayed update after the player frame is fully ready
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		C_Timer.After(1, function()
			for _, mod in ipairs(VT.subModules) do
				if mod.update then
					local ok, err = pcall(mod.update)
					if not ok then E:Print("|cffff0000ValuTools:|r sub-module update error: " .. tostring(err)) end
				end
			end
		end)
	end)
end

----------------------------------------------------------------
-- Main slash command: /vt  →  open ValuTools config tab
----------------------------------------------------------------
SLASH_VT1 = "/vt" -- luacheck: ignore 111
SlashCmdList["VT"] = function(msg)
	-- /vt lc: bring back the Loot Council window (our own frame, fine in combat)
	local arg = strtrim(msg or ""):lower()
	if arg == "lc" or arg == "loot" or arg == "council" then
		local LC = VT.LootCouncil
		if not (LC and LC.window) then return end
		if not LC:DB().enable then
			E:Print("Loot Council is turned off (ValuTools > Loot Council).")
			return
		end
		LC.window:Show()
		return
	end
	-- /vt saved: the per-character lockouts panel (our own frame, fine in combat)
	if arg == "saved" or arg == "lockouts" or arg == "si" then
		if VT.ToggleLockouts then VT.ToggleLockouts() end
		return
	end
	if InCombatLockdown() then return end
	E:ToggleOptions()
	E.Libs["AceConfigDialog"]:SelectGroup("ElvUI", "ValuTools")
end

----------------------------------------------------------------
-- Real-feature quick-access slash commands (2026-09-17: every PURE debug
-- one-shot probe/toggle that used to live below this point - /vtdebug,
-- /vtcdmextdef, /vtdebuffs, /vtpartydebuffs, /vtauraraw, plus /vtcastcolors
-- and /vtping in their own module files - was removed outright per direct
-- user request: "I DON'T WANT ANY /VTWHATEVER AS COMMANDS ANYMORE... every
-- /vt should be replaced by event triggered print... that shows without me
-- doing /vtping or /vtcastcolor or whatever." Debug Mode is now activated
-- ONLY from the Developer options tab (the checkbox already there), which
-- also carries the new per-module checklist (see VT.debugModules above) -
-- there is no slash-command equivalent left, by design. Live tracing that
-- used to require a manual command now happens automatically via
-- VT:DebugPrint the moment the relevant event fires, same as any other log.
-- The two commands below are genuine feature shortcuts (open a real window,
-- toggle a real preview mode), not diagnostics, and are unaffected by any of
-- this - see CLAUDE.md's PingIndicator/CastColors/CooldownManagerCenter
-- history for what each removed probe used to show, if a fresh one is ever
-- needed for a NEW investigation.
----------------------------------------------------------------
SLASH_VTLOOT1 = "/vtloot" -- luacheck: ignore 111
SlashCmdList["VTLOOT"] = function()
	if VT.OpenLootHistory then VT.OpenLootHistory() end
end

-- Toggles BuffReminders' Test Mode: force-shows every enabled reminder icon,
-- a sample Battle Res charge, and a fake Healer Mana Bar, so the whole layout
-- can be positioned via /moveui without needing real missing buffs or a real
-- dungeon/healer. Real feature (options-panel toggle mirrors this), not debug.
SLASH_VTBUFFTEST1 = "/vtbufftest" -- luacheck: ignore 111
SlashCmdList["VTBUFFTEST"] = function()
	if not VT.ToggleBuffRemindersTestMode then return end
	local on = VT.ToggleBuffRemindersTestMode()
	print("|cff52dccdValu|r|cffffd100Tools|r Buff Reminders test mode: " .. (on and "|cff00ff00ON|r" or "|cffff0000OFF|r"))
end

----------------------------------------------------------------
-- Options (tabbed layout)
----------------------------------------------------------------
-- The left-hand TREE (childGroups="tree" below) is kept sorted A-Z by each
-- entry's own display NAME (2026-09-09 request), using order values in
-- multiples of 10 - _logo/_title stay at 0/1 (fixed header, not part of the
-- sort), then every top-level entry (both the ones pre-created directly
-- below and every module's own args.<key> written from its own options()
-- callback elsewhere in this addon) follows in alphabetical order:
--   10 Ability Timeline   90  Healer Layout
--   20 Appearance         110 Macro Binds
--   30 Buff Reminders     120 Misc
--   40 Cast Colors        130 Player Debuffs
--   60 Class Resources    150 Sound Alerts
--   70 Cooldown Manager   160 Vehicle Bar
--   80 Developer
-- Adding a NEW top-level entry: pick the gap it alphabetically belongs in
-- (e.g. a module starting with "B" gets order 25, between Appearance=20 and
-- Buff Reminders=30) - do NOT just append at the end with the next round
-- number, that defeats the whole point of this scheme.
----------------------------------------------------------------
function VT:InsertOptions()
	E.Options.args.ValuTools = {
		order = 1000,
		type = "group",
		name = "|TInterface\\AddOns\\ElvUI_ValuTools\\Media\\logo:16:16|t |cff52dccdValu|r|cffffd100Tools|r",
		childGroups = "tree",
		args = {
			_logo = {
				order = 0,
				type = "execute",
				name = "",
				image = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\logo",
				imageWidth = 96,
				imageHeight = 96,
				func = function() end,
				width = "full",
			},
			_title = {
				order = 1,
				type = "header",
				name = "|cff52dccdValu|r|cffffd100Tools|r",
			},
			-- Grouping containers (2026-09-07 revamp) - each module that fits one of
			-- these THEMES nests itself under here (args.tweaks.args.<key> etc.)
			-- instead of the addon's top-level args, the same way LootRollHistory.lua
			-- has always nested into BlizzardTweaks' own args (bt.args.lootRollBlock)
			-- - not a new pattern, just applied one level higher. Frequently-tuned
			-- gameplay modules (BuffReminders, CastColors, GroupInterrupts, etc.) stay
			-- at the top level, unchanged - this only consolidates the peripheral,
			-- set-and-forget categories (fixes for other addons/Blizzard UI, pure
			-- visual skinning, debug/utility tools), matching a real ElvUI-plugin
			-- addon's own sidebar (LuckyoneUI, compared against this one) grouping
			-- "Addon Profiles"/"Skins"/"Developer" the same way rather than listing
			-- every single sub-feature flat.
			-- Internal key stays "tweaks" (every sub-module already writes into
			-- args.tweaks.args.* by that key) - only the user-facing label changed
			-- to "Misc" per explicit request, to avoid a much larger, purely
			-- cosmetic rename touching every file that references this group.
			tweaks = {
				order = 120,
				type = "group",
				childGroups = "tab",
				name = VT:TabIcon("Misc", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Wrench.tga"),
				args = {
					-- Quality-of-life sub-tab: small, "set and forget" gameplay safety
					-- nets that don't warrant their own top-level tab. Created here so
					-- it exists before ReleaseGuard/BonusRollConfirm/FriendlyNameplates'
					-- own options() functions run and write into it.
					qol = {
						order = 5,
						type = "group",
						childGroups = "tab",
						-- Deliberately plain text, no icon (explicit request) - unlike
						-- every other tab/sub-tab group in this file.
						name = "QoL",
						args = {},
					},
				},
			},
			appearance = {
				order = 20,
				type = "group",
				childGroups = "tab",
				name = VT:TabIcon("Appearance", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Palette.tga"),
				args = {},
			},
			developer = {
				order = 80,
				type = "group",
				childGroups = "tab",
				name = VT:TabIcon("Developer", "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Code.tga"),
				args = {
					debugMode = {
						order = 1,
						type = "toggle",
						name = "Debug Mode",
						desc = "Shows diagnostic messages from caught, self-recovering errors throughout ValuTools "
							.. "(rare edge cases, already-mitigated Blizzard-side quirks, etc). Leave this off for "
							.. "normal play - a feature that's actually broken still prints regardless of this "
							.. "setting. Prints happen automatically as the relevant event fires - there is no "
							.. "slash command for this anymore.",
						get = function() return E.db.ValuTools.debugMode end,
						set = function(_, v) E.db.ValuTools.debugMode = v end,
						width = "full",
					},
					-- Per-module narrowing (2026-09-17, direct user request): turning on
					-- Debug Mode alone still traces every module at once, which is noisy
					-- when only one is actually being investigated. Built from
					-- VT.debugModules (populated automatically by each module's own
					-- RegisterSubModule debugKey/debugLabel) rather than a hand-maintained
					-- list here, so it can't silently fall out of sync with which modules
					-- actually exist.
					debugModulesDesc = {
						order = 2,
						type = "description",
						name = "Which modules print while Debug Mode is on. Unchecked modules stay silent even "
							.. "with the master switch above enabled. Everything defaults to checked.\n",
					},
					debugModules = {
						order = 3,
						type = "multiselect",
						name = "Modules to Debug",
						values = function()
							local t = {}
							for _, entry in ipairs(VT.debugModules) do
								t[entry.key] = entry.label
							end
							return t
						end,
						get = function(_, key)
							local dbgModules = E.db.ValuTools.debugModules
							return not (dbgModules and dbgModules[key] == false)
						end,
						set = function(_, key, v)
							E.db.ValuTools.debugModules = E.db.ValuTools.debugModules or {}
							E.db.ValuTools.debugModules[key] = v
						end,
						disabled = function() return not E.db.ValuTools.debugMode end,
						width = "full",
					},
				},
			},
		},
	}

	-- Each sub-module adds its own tab
	for _, mod in ipairs(VT.subModules) do
		if mod.options then
			local ok, err = pcall(mod.options, E.Options.args.ValuTools.args)
			if not ok then E:Print("|cffff0000ValuTools:|r options error: " .. tostring(err)) end
		end
	end
end

----------------------------------------------------------------
-- Bootstrap
----------------------------------------------------------------
E:RegisterModule(VT:GetName(), function() VT:Initialize() end)
