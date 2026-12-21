local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.lootRollHistory = {
	enable = false,
}

----------------------------------------------------------------
-- The loot roll window is _G.GroupLootHistoryFrame (base FrameXML, Blizzard_FrameXML/
-- Mainline/LootHistory.lua - always loaded, there is no lazy addon).
--
-- Blocking the auto-open is ONE thing: unregistering LOOT_HISTORY_GO_TO_ENCOUNTER on the
-- frame. That event is the only automatic opener (LootHistoryFrameMixin:OnEvent ->
-- self:Show(); self:OpenToEncounter(id)); the other two Show() sites are the manual ones,
-- ToggleLootHistoryFrame() ("[View Loot Rolls]" slash link) and
-- SetLootHistoryFrameToEncounter() ("lootHistory:<id>" link).
--
-- Nothing else may sit in the way of those manual paths (2026-10-14). This file used to
-- wrap SetItemRef, ToggleLootHistoryFrame and SetLootHistoryFrameToEncounter, hook the
-- frame's OnShow to Hide() unrecognised opens, and force-Show() it in an "already
-- selected" corner case. Each of those puts addon code in the call path of Blizzard's own
-- open logic, so DoFullRefresh/ScrollBox Init ran tainted by ElvUI_ValuTools and every
-- table it stored (dropInfo, rollInfos, encounterInfo) carried that taint. Hovering a row
-- later reads those tables from secure code -> LootHistoryElementMixin:SetTooltip runs
-- tainted -> GameTooltip_InsertFrame / LayoutFrame:Layout compare secret widths and throw:
--   SharedTooltipTemplates.lua:213  (36x)   FrameUtil.lua:223  (176x)
-- With the event unregistered there is nothing to detect, so none of it is needed. The
-- "already selected while hidden" state it patched only existed because the OnShow gate's
-- Hide() fired before the event handler's OpenToEncounter(); OnHide resets
-- selectedEncounterID, so natively a hidden frame never has one selected.
----------------------------------------------------------------
local HISTORY_FRAME = "GroupLootHistoryFrame"

local function GetDB() return E.db.ValuTools and E.db.ValuTools.lootRollHistory end

local function SetGoToEncounterEventRegistered(registered)
	local frame = _G[HISTORY_FRAME]
	if not frame then return end
	if registered then
		frame:RegisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER")
	else
		frame:UnregisterEvent("LOOT_HISTORY_GO_TO_ENCOUNTER")
	end
end

local function ApplyBlock()
	local db = GetDB()
	SetGoToEncounterEventRegistered(not (db and db.enable))
end

----------------------------------------------------------------
-- /vt rolls. Opening the frame from our own code would run Blizzard's
-- OnShow/DoFullRefresh tainted (see above), so point at Blizzard's own slash command,
-- which opens it securely, and only fall back to a direct Show() when that command isn't
-- available.
----------------------------------------------------------------
local function OpenLootHistory()
	local slash = _G.SLASH_OPEN_LOOT_HISTORY1
	if slash then
		E:Print(
			"Loot rolls: use |cffffd100"
				.. slash
				.. "|r (Blizzard's own command) or a chat |cff00ccff[View Loot Rolls]|r link - opening the window from addon code taints its roll tooltips."
		)
		return
	end

	local frame = _G[HISTORY_FRAME]
	if frame then pcall(frame.Show, frame) end
end

VT:RegisterCommand({
	name = "rolls",
	desc = "show how to open Blizzard's loot roll window",
	inCombat = true,
	func = OpenLootHistory,
})

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		ApplyBlock()

		-- GroupLootHistoryFrame is base FrameXML (always loaded), but retry once on
		-- PLAYER_ENTERING_WORLD anyway as cheap insurance against a load-order edge case.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function() pcall(ApplyBlock) end)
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
				.. "You can still open it any time by clicking a |cff00ccff[View Loot Rolls]|r link in chat "
				.. "or with Blizzard's own command (|cffffd100/vt rolls|r tells you which).\n",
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
