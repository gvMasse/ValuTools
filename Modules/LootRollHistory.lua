local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.lootRollHistory = {
	enable = false,
}

----------------------------------------------------------------
-- The loot roll window is _G.GroupLootHistoryFrame.
--
-- CORRECTED (2026-08-30, via Blizzard's actual live source, not a guess): this
-- file previously assumed GroupLootHistoryFrame lived in a lazy addon
-- ("Blizzard_GroupLootHistoryFrame") that had to be C_AddOns.LoadAddOn()'d on
-- demand - that lazy addon never existed in the current client at all. Fetched
-- Blizzard_FrameXML/Mainline/LootHistory.lua directly: GroupLootHistoryFrame,
-- ToggleLootHistoryFrame(), and SetLootHistoryFrameToEncounter() are all defined
-- there, in base FrameXML, always loaded from login - there was never anything
-- to lazy-load. The old LoadAddOn call was a harmless no-op (the addon name
-- doesn't exist, so it just silently failed) that happened to never matter
-- because the frame was already there regardless. Removed the dead lazy-load
-- code entirely rather than leave it as confusing, load-bearing-looking dead
-- weight.
----------------------------------------------------------------
local HISTORY_FRAME = "GroupLootHistoryFrame"

local function GetDB() return E.db.ValuTools and E.db.ValuTools.lootRollHistory end

-- When true the next Show() call is allowed through (set by OpenLootHistory).
-- Reverts to false automatically so subsequent auto-shows are blocked again.
local allowShow = false
-- GetTime() of the last chat hyperlink click while the block is enabled.
--
-- CONFIRMED in-game (via temporary debug prints): a [Loot]/[View Loot Rolls] click
-- Shows the frame SYNCHRONOUSLY, NESTED INSIDE Blizzard's own SetItemRef execution -
-- our OnShow hook fired BEFORE a hooksecurefunc("SetItemRef", ...) post-hook ever got
-- a chance to update lastLinkClick (post-hooks only run after the ENTIRE original
-- call, including anything nested inside it, returns). Every OnShow saw a stale
-- lastLinkClick from long before the actual click, so the "recent window" check
-- always failed and every manual click got hidden as if it were an auto-open -
-- confirmed by the print order itself: "OnShow fired" printed BEFORE "SetItemRef
-- fired" for the SAME click. No amount of window-tuning could fix an ordering bug.
-- Fix: wrap SetItemRef directly (not hooksecurefunc) so lastLinkClick updates BEFORE
-- the original runs, and therefore before anything Show()n inside it. SetItemRef is
-- a plain, addon-extensible global (the standard hyperlink-click entry point, not a
-- secure/protected widget method) - wrapping it directly is the established, safe
-- pattern many addons already use for chat-link interception, unlike overriding an
-- actual secure method on a protected frame.
local lastLinkClick = 0
local RECENT_CLICK_WINDOW = 1 -- seconds
local hooked = false

local function HookHistoryFrame()
	if hooked then return end
	local frame = _G[HISTORY_FRAME]
	if not frame then return end
	hooked = true
	frame:HookScript("OnShow", function(self)
		local db = GetDB()
		if not (db and db.enable) then return end
		if allowShow then
			allowShow = false -- consume the one-time allow
		elseif GetTime() - lastLinkClick <= RECENT_CLICK_WINDOW then
			return -- a chat link click just asked for this — let it stay open
		else
			self:Hide()
		end
	end)
end

-- Supplementary hardening (2026-09-06), added alongside the OnShow-block above, not
-- replacing it. Confirmed via Blizzard's real source
-- (Blizzard_FrameXML/Mainline/LootHistory.lua, fetched via `gh api`, not guessed):
--   local LootHistoryFrameAlwaysListenEvents = {
--       "LOOT_HISTORY_GO_TO_ENCOUNTER", "LOOT_HISTORY_CLEAR_HISTORY",
--   };
--   -- registered once in OnLoad, independent of Show/Hide
--   function LootHistoryFrameMixin:OnEvent(event, ...)
--       if event == "LOOT_HISTORY_GO_TO_ENCOUNTER" then
--           local encounterID = ...;
--           self:Show();
--           self:OpenToEncounter(encounterID);
-- This is THE dedicated "auto-show and jump to this encounter" trigger - structurally
-- separate from both manual paths already handled above (ToggleLootHistoryFrame, only
-- ever called by a real [View Loot Rolls] click; SetLootHistoryFrameToEncounter, only
-- ever called by a lootHistory:<id> link) - unregistering it can't affect either.
-- Idea surfaced by comparing against LuckyoneUI (a separate addon the user downloaded
-- to cross-reference), which uses the identical technique on this same event -
-- verified independently against Blizzard's own source before adopting, not copied
-- blind. LOOT_HISTORY_CLEAR_HISTORY is left untouched (unrelated to auto-open).
local function SetGoToEncounterEventRegistered(registered)
	local frame = _G[HISTORY_FRAME]
	if not frame then return end
	if registered then
		frame:RegisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER")
	else
		frame:UnregisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER")
	end
end

----------------------------------------------------------------
-- Public: open the loot roll window, bypassing the auto-open block.
-- Works whether or not the block is enabled. Called by /vtloot and the
-- [Loot] chat-link handler.
----------------------------------------------------------------
function VT.OpenLootHistory()
	allowShow = true -- let it through our OnShow block (harmless when block is off)
	local f = _G[HISTORY_FRAME]
	if f then
		pcall(f.Show, f)
	else
		allowShow = false -- nothing to show — don't leave the one-shot allow armed
	end
end

----------------------------------------------------------------
-- Wrap ToggleLootHistoryFrame - the OPEN_LOOT_HISTORY slash command's handler,
-- fired by the "[View Loot Rolls]" chat link - so it's recognised as a manual
-- open, not an auto-open.
----------------------------------------------------------------
local toggleWrapped = false
local function EnsureToggleWrapped()
	if toggleWrapped then return end
	if not _G.ToggleLootHistoryFrame then return end
	toggleWrapped = true
	local origToggle = _G.ToggleLootHistoryFrame -- luacheck: ignore 113
	_G.ToggleLootHistoryFrame = function(...) -- luacheck: ignore 111 113 122
		local db = GetDB()
		if db and db.enable then lastLinkClick = GetTime() end
		return origToggle(...)
	end
end

----------------------------------------------------------------
-- Wrap SetLootHistoryFrameToEncounter - the handler for a "lootHistory:<id>"
-- style chat link (a DIFFERENT mechanism from the OPEN_LOOT_HISTORY slash
-- command above - confirmed live, both are in active use).
--
-- CONFIRMED live (2026-08-30, via temporary diagnostic prints since removed):
-- "already selected" fires on repeated real-world clicks. Blizzard's own function:
--   function SetLootHistoryFrameToEncounter(encounterID)
--       if GroupLootHistoryFrame.selectedEncounterID == encounterID then return end
--       -- ... only calls Show() if encounterID is found in
--       -- C_LootHistory.GetAllEncounterInfos()
--   end
-- returns immediately when the encounter is already selected - Show() only ever
-- happens as a side effect of the OpenToEncounter path that early return skips.
-- If the panel is genuinely hidden right now (Block Auto-Open closed it, or the
-- user closed it manually) that guard leaves it hidden even though the click
-- was an unambiguous request to see it - a real, fixable gap, not just a data
-- point. Force it open in that one case.
--
-- Deliberately NOT forcing a DoFullRefresh alongside it: if the encounter has
-- ALSO aged out of the current history buffer ("found in current history:
-- false" - confirmed happening in practice too, separately from "already
-- selected"), its underlying data may be gone, and DoFullRefresh indexes
-- self.encounterInfo fields directly with no nil guard on Blizzard's side.
-- Revealing whatever the panel already has cached is safe; forcing a refresh
-- against missing data is not - and there is nothing this addon can do to
-- resurrect data Blizzard's own client has already discarded.
----------------------------------------------------------------
local setEncounterWrapped = false
local function EnsureSetEncounterWrapped()
	if setEncounterWrapped then return end
	if not _G.SetLootHistoryFrameToEncounter then return end
	setEncounterWrapped = true
	local origSetEncounter = _G.SetLootHistoryFrameToEncounter -- luacheck: ignore 113
	_G.SetLootHistoryFrameToEncounter = function(encounterID, ...) -- luacheck: ignore 111 113 122
		local frame = _G[HISTORY_FRAME]
		local alreadySelected = frame and frame.selectedEncounterID == encounterID
		local result = origSetEncounter(encounterID, ...)
		if alreadySelected and frame and not frame:IsShown() then
			allowShow = true
			pcall(frame.Show, frame)
		end
		return result
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		HookHistoryFrame()
		EnsureToggleWrapped()
		EnsureSetEncounterWrapped()
		SetGoToEncounterEventRegistered(not (GetDB() and GetDB().enable))

		-- GroupLootHistoryFrame is base FrameXML (always loaded), but retry once
		-- on PLAYER_ENTERING_WORLD anyway as cheap insurance against any load-
		-- order edge case, matching this addon's own established caution for
		-- exactly this class of "global not there yet at init()" bug.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function()
			pcall(HookHistoryFrame)
			pcall(EnsureToggleWrapped)
			pcall(EnsureSetEncounterWrapped)
			pcall(SetGoToEncounterEventRegistered, not (GetDB() and GetDB().enable))
		end)

		-- Record chat hyperlink clicks so the OnShow hook above can recognise a
		-- manual open and let the resulting Show() through instead of blocking it
		-- as an auto-open. This is link-type-agnostic (no fragile string matching
		-- that breaks between WoW versions) and harmless for ordinary item/spell
		-- links, which never Show the loot window anyway.
		-- Direct wrap, not hooksecurefunc - see the comment on lastLinkClick above for
		-- why a post-hook can't work here.
		local origSetItemRef = _G.SetItemRef -- luacheck: ignore 113
		_G.SetItemRef = function(link, ...) -- luacheck: ignore 111 113 122
			local db = GetDB()
			if db and db.enable then lastLinkClick = GetTime() end
			return origSetItemRef(link, ...)
		end
	end,

	-- Options live under Tweaks > Blizzard (blizzardTweaks loads first in the TOC,
	-- so its group already exists when this runs - moved one level deeper in the
	-- 2026-09-07 options revamp, args.blizzardTweaks -> args.tweaks.args.blizzardTweaks).
	options = function(args)
		local bt = args.tweaks and args.tweaks.args and args.tweaks.args.blizzardTweaks
		if not (bt and bt.args) then return end

		bt.args.lootHeader = { order = 40, type = "header", name = "Loot Roll Window" }
		bt.args.lootDesc = {
			order = 41,
			type = "description",
			name = "Stop the loot roll window — who rolled on what, and who won — from popping up "
				.. "automatically after a boss kill.\n"
				.. "You can still open it any time with |cffffd100/vtloot|r or by clicking a "
				.. "|cff00ccff[Loot]|r link in chat.\n",
		}
		bt.args.lootRollBlock = {
			order = 42,
			type = "toggle",
			name = "Block Auto-Open",
			desc = "Prevent the loot roll window from opening on its own. Manual opening still works.",
			get = function() return E.db.ValuTools.lootRollHistory.enable end,
			set = function(_, v)
				E.db.ValuTools.lootRollHistory.enable = v
				SetGoToEncounterEventRegistered(not v)
			end,
		}
	end,
})
