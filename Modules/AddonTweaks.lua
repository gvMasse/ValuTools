local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.addonTweaks = {
	immersionFix = true,
	waypointUITooltipFix = true,
	trueStatValuesFix = true,
	windToolsFix = true,
	playerDebuffGroupingFix = true,
	auraLineSpacingFix = true,
	detailsDebugPrintFix = true,
	gameTooltipWidgetSetFix = true,
	powerPredictionAlphaFix = true,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.addonTweaks end
local function IsEnabled(key)
	local db = GetDB()
	return db and db[key]
end

----------------------------------------------------------------
-- GameTooltip_ClearWidgetSet: guard against a Blizzard-side secret-number bug
-- that can leave GameTooltip's OnHide cleanup half-run.
--
-- CONFIRMED live via BugSack (2026-09-01, 776x in one session, "tooltips just
-- stop showing, no error" after a M+ run): Blizzard_SharedXML/LayoutFrame.lua:491
-- does an unguarded comparison on a widget-layout number that can be SECRET in
-- 12.x, reached via GameTooltip_ClearWidgetSet -> UnregisterForWidgetSet ->
-- UpdateWidgetLayout -> DefaultWidgetLayout -> LayoutFrame. This session's error
-- was tainted by 'Immersion' - confirmed via Immersion's own installed source
-- (Components/Tooltip.lua's Tooltip:SetFocus -> GameTooltip_ShowCompareItem,
-- using its own pool of GameTooltip-template clones, Logic/Inspector.lua) - but
-- this is a Blizzard-side bug, not an Immersion-only one: this file's own
-- TrueStatValues fix already reasoned about NOT causing this exact same throw
-- itself (see that section's "NB: we deliberately do NOT override GameTooltip.
-- GetFrameLevel" comment, which names HandyNotes map pins as another possible
-- trigger). Any addon that shows/hides a tooltip with secret widget data at the
-- wrong moment can hit this.
--
-- MECHANISM (confirmed via Blizzard's own live source, Blizzard_GameTooltip/
-- Mainline/GameTooltip.lua): GameTooltip_ClearWidgetSet(self) is called from
-- GameTooltip_OnHide(self) - the shared OnHide script for EVERY GameTooltip-type
-- frame, including the MAIN _G.GameTooltip itself, not just a private clone:
--   GameTooltip_ClearMoney(self); GameTooltip_ClearStatusBars(self);
--   GameTooltip_ClearProgressBars(self); GameTooltip_ClearWidgetSet(self); -- <- throws here, uncaught
--   TooltipComparisonManager:Clear(self); GameTooltip_HideBattlePetTooltip();
--   if self.ItemTooltip then EmbeddedItemTooltip_Hide(self.ItemTooltip) end
--   self:ClearPadding(); ...
-- An uncaught throw here ABORTS every line after it in OnHide, every single
-- time it fires - comparison-manager clear, embedded item tooltip cleanup,
-- padding reset all silently skipped. Happening 776x in one session plausibly
-- leaves GameTooltip's internal bookkeeping accumulating inconsistent state
-- until it simply fails to lay out/render correctly on a later Show() - no new
-- error needed for that, which matches the reported "no tooltips, no error"
-- symptom better than a candidate that would need to throw again to matter.
--
-- FIX: pcall-wrap GameTooltip_ClearWidgetSet itself, not any specific
-- triggering addon - it's the outermost point in the chain that is a plain,
-- addon-extensible global function (the same safe category as the print()/
-- SetItemRef/ToggleLootHistoryFrame wraps elsewhere in this file), NOT the
-- "NEVER override a secure C method on GameTooltip" category the TrueStatValues
-- comment warns about (we are replacing a bare global function, not a method ON
-- a frame object). Scoped specifically to widget-set clearing, not a broad
-- UIWidget hook. NEVER inspects or compares the arguments - just calls the
-- original inside pcall - so this can't repeat the exact mistake the Details!
-- print() wrapper made (comparing a possibly-secret value directly).
local origGameTooltipClearWidgetSet = _G.GameTooltip_ClearWidgetSet
local lastGTWidgetSetErrorPrint = 0
local function SafeGameTooltipClearWidgetSet(...)
	if not IsEnabled("gameTooltipWidgetSetFix") then return origGameTooltipClearWidgetSet(...) end
	local ok, err = pcall(origGameTooltipClearWidgetSet, ...)
	if ok then return end
	local now = GetTime() -- luacheck: ignore 113
	if now - lastGTWidgetSetErrorPrint > 10 then
		lastGTWidgetSetErrorPrint = now
		VT:DebugPrint("addonTweaks", "|cffff0000VT AddonTweaks:|r GameTooltip_ClearWidgetSet threw (suppressed): " .. tostring(err))
	end
end
-- Installed at FILE LOAD TIME, not deferred to init() - tooltips (and therefore
-- this OnHide path) can fire before VT:Initialize() ever runs, e.g. hovering
-- something during the loading-screen-to-world transition.
_G.GameTooltip_ClearWidgetSet = SafeGameTooltipClearWidgetSet -- luacheck: ignore 122

----------------------------------------------------------------
-- GameTooltip.widgetContainer:UnregisterForWidgetSet — repair the state
-- corruption a throw leaves behind, not just suppress the throw itself.
--
-- Blizzard's own UnregisterForWidgetSet (Blizzard_UIWidgetManager.lua,
-- fetched via `gh api`, not guessed) runs in this order:
--   self:RemoveAllWidgets(); self:UpdateWidgetLayout();  -- <- can throw here
--   self.widgetSetID = nil; self.layoutFunc = nil; self.initFunc = nil
--   self.dirtyLayout = nil
--   self:UnregisterEvent("UPDATE_ALL_UI_WIDGETS"); ...UPDATE_UI_WIDGET...
--   UIWidgetManager:OnWidgetContainerUnregistered(self)
-- SafeGameTooltipClearWidgetSet below stops an UpdateWidgetLayout throw from
-- propagating into GameTooltip_OnHide (so the rest of OnHide - comparison
-- manager clear, embedded item tooltip, padding - still runs), but it does
-- NOT undo the fact that UnregisterForWidgetSet itself died BEFORE reaching
-- its own cleanup tail: self.widgetSetID is left pointing at the OLD,
-- already-hidden widget set forever.
--
-- That stale ID is load-bearing: RegisterForWidgetSet (called the next time
-- ANY tooltip needs a DIFFERENT widget set) checks `if self.widgetSetID then
-- ... self:UnregisterForWidgetSet() end` BEFORE it will ever set the new ID
-- or call ProcessAllWidgets - and THAT internal call is a raw, unwrapped
-- `self:UnregisterForWidgetSet()`, completely unprotected by the
-- GameTooltip_ClearWidgetSet wrap (which only ever sees the call made from
-- GameTooltip_OnHide, not this reentrant one from inside RegisterForWidgetSet).
-- If the underlying secret-value condition is still present, this second call
-- throws too, this time aborting RegisterForWidgetSet before it ever sets the
-- new widgetSetID or populates the container - the tooltip's widget data
-- silently never shows. No NEW error is needed to explain that, and nothing
-- prints unless Debug Mode is on (VT:DebugPrint's default), which plausibly
-- explains "no errors, tooltip just doesn't show right, needs a reload" better
-- than the existing suppression-only fix: a reload is the only thing that
-- recreates GameTooltip.widgetContainer with a fresh, non-stale widgetSetID.
--
-- FIX: wrap UnregisterForWidgetSet directly on GameTooltip's OWN
-- widgetContainer INSTANCE - never the shared UIWidgetContainerMixin table.
-- This is deliberately narrower than the UIWidgetContainerMixin:
-- UpdateWidgetLayout fix removed above: Mixin() copies each method BY VALUE
-- onto the object it's mixed into, so patching one instance's own field
-- cannot reach nameplates' or any other UIWidget container's separate copy -
-- there is no shared-mixin blast radius here, only this one specific object
-- already implicated by the live BugSack trace. On a throw, manually complete
-- the exact cleanup tail Blizzard's own function never reached, so a stale
-- widgetSetID can never survive a failed unregister - this covers BOTH the
-- GameTooltip_OnHide call path AND RegisterForWidgetSet's own internal
-- reentrant call, since both resolve `self:UnregisterForWidgetSet()` to this
-- same wrapped instance field automatically - no separate hook needed there.
local lastUnregisterWidgetSetErrorPrint = 0
local function WrapWidgetContainerUnregister(container)
	if not container or container._vtUnregisterWrapped then return end
	if type(container.UnregisterForWidgetSet) ~= "function" then return end
	container._vtUnregisterWrapped = true
	local origUnregister = container.UnregisterForWidgetSet
	container.UnregisterForWidgetSet = function(self, ...)
		if not IsEnabled("gameTooltipWidgetSetFix") then return origUnregister(self, ...) end
		local ok, err = pcall(origUnregister, self, ...)
		if ok then return end
		local now = GetTime() -- luacheck: ignore 113
		if now - lastUnregisterWidgetSetErrorPrint > 10 then
			lastUnregisterWidgetSetErrorPrint = now
			VT:DebugPrint("addonTweaks", "|cffff0000VT AddonTweaks:|r UnregisterForWidgetSet threw (recovered): " .. tostring(err))
		end
		self.widgetSetID = nil
		self.layoutFunc = nil
		self.initFunc = nil
		self.dirtyLayout = nil
		pcall(self.UnregisterEvent, self, "UPDATE_ALL_UI_WIDGETS")
		pcall(self.UnregisterEvent, self, "UPDATE_UI_WIDGET")
	end
end

----------------------------------------------------------------
-- GameTooltip_AddWidgetSet: same bug family, opposite end of the lifecycle.
--
-- CONFIRMED live via BugSack (2026-09-07): a widget's own Setup() (e.g.
-- Blizzard_UIWidgetTemplateTextWithState.lua:35, arithmetic on a secret
-- textHeight) can throw uncaught while REGISTERING a widget set, reached via
-- GameTooltip_AddWidgetSet -> RegisterForWidgetSet -> ProcessAllWidgets ->
-- ProcessWidget -> Setup (confirmed via Blizzard's own live source, fetched via
-- `gh api`, not guessed - GameTooltip_AddWidgetSet is a plain global at
-- GameTooltip.lua:588, the exact same "addon-extensible bare function, not a
-- secure method" category as GameTooltip_ClearWidgetSet above). On this session's
-- error the trigger was hovering an AreaPOI map pin (Blizzard_FrameXMLUtil/
-- AreaPoiUtil.lua -> AreaPOIDataProvider.lua), tainted by 'ElvUI_ValuTools' -
-- per the established "taint attributes to whoever's code was on the stack when
-- a LATER call inherited it, not necessarily who created the secret value"
-- pattern already documented above, this does not mean our own code triggered
-- it, just that some earlier secret-value touch by us left this execution
-- context tainted.
--
-- FIX: pcall-wrap it the same way, preserving the original's return value (a
-- plain number some callers use for tooltip height math) on success, and
-- falling back to nil (the same no-op return GameTooltip_AddWidgetSet's own
-- `if not widgetSetID then return end` early-out already uses) on failure.
local origGameTooltipAddWidgetSet = _G.GameTooltip_AddWidgetSet
local lastGTAddWidgetSetErrorPrint = 0
local function SafeGameTooltipAddWidgetSet(self, ...)
	if not IsEnabled("gameTooltipWidgetSetFix") then return origGameTooltipAddWidgetSet(self, ...) end
	local ok, ret = pcall(origGameTooltipAddWidgetSet, self, ...)
	-- self.widgetContainer is created unconditionally near the top of the
	-- original function, before RegisterForWidgetSet is ever called - so it
	-- exists here regardless of whether that call just succeeded or threw.
	if self and self.widgetContainer then WrapWidgetContainerUnregister(self.widgetContainer) end
	if ok then return ret end
	local now = GetTime() -- luacheck: ignore 113
	if now - lastGTAddWidgetSetErrorPrint > 10 then
		lastGTAddWidgetSetErrorPrint = now
		VT:DebugPrint("addonTweaks", "|cffff0000VT AddonTweaks:|r GameTooltip_AddWidgetSet threw (suppressed): " .. tostring(ret))
	end
	return nil
end
_G.GameTooltip_AddWidgetSet = SafeGameTooltipAddWidgetSet -- luacheck: ignore 122

----------------------------------------------------------------
-- UIWidgetContainerMixin:UpdateWidgetLayout — REMOVED (2026-09-07), same day it
-- shipped.
--
-- The bug it targeted was real (an uncaught throw inside UpdateWidgetLayout
-- leaves self.dirtyLayout permanently true, retrying every frame forever -
-- confirmed against Blizzard's own live source), and the wrap itself was a
-- plain Lua function replacement on a non-secure mixin, not a protected
-- method. But UIWidgetContainerMixin is not GameTooltip-specific - nameplates
-- build their own WidgetContainer from the exact same mixin (visible directly
-- in nameplate frame dumps as `WidgetContainer=Frame`), so this wrap's real
-- blast radius included nameplates, which was not weighed properly before
-- shipping it alongside the (correctly scoped) GameTooltip_ClearWidgetSet/
-- GameTooltip_AddWidgetSet fixes below. The user was already fighting a
-- separate, confirmed nameplate taint bug (BlizzardTweaks' target/focus
-- nameplate texture touching a Blizzard-forbidden nameplate - see that
-- module's own fix) at the same time, and correctly pushed back that nothing
-- nameplate-adjacent should have shipped without being sure. Removed rather
-- than left in "unproven but plausible" - the GameTooltip-scoped wraps below
-- are narrow enough (bare global functions, GameTooltip only, no shared-mixin
-- reach) to keep with actual confidence.
--
-- Do not re-add a shared-mixin-wide fix for this class of bug without a way to
-- verify it's safe for EVERY UIWidgetContainerMixin consumer (nameplates, the
-- world map, the top-center encounter text, the objective tracker), not just
-- the one that happened to be reported first.

----------------------------------------------------------------
-- Details!: suppress a stray, permanently-unconditional debug print.
--
-- Details/classes/class_instance.lua's SERVER_COMBAT_STARTED handler
-- unconditionally prints "Details! (debug) auto swapping." on every combat
-- start (pulls, M+ starts, any instance-transition combat) - confirmed via
-- source read: despite the "(debug)" label, it is NOT gated by any user-facing
-- debug setting at all, so there is genuinely no in-Details option to turn it
-- off. hooksecurefunc can't suppress a call (only run something AFTER it), so
-- the only way to stop this is to filter print() itself for this one exact
-- message, the same "patch another addon from the outside" pattern already
-- used for Immersion/WaypointUI/WindTools above.
--
-- Overriding _G.print (a plain global Lua convenience function, not a Blizzard
-- secure/protected widget method - a fundamentally different, safe category
-- from "NEVER override a secure C method on GameTooltip" elsewhere in this
-- file) is a well-established, safe technique. Captures whatever print was
-- BEFORE this runs and always chains to it for every other message, so this
-- coexists correctly with any other addon that also wraps print.
----------------------------------------------------------------
-- BUG (fixed, CONFIRMED via BugSack): _G.print is not Details!-exclusive - it's
-- the raw Lua print(), called by ANY addon for ANY reason, and can be handed a
-- SECRET value as msg. Confirmed live: BigWigs' own BossPrototype:SelectGossipID
-- (LittleWigs/Midnight/DenOfNalorakk/Trash.lua - the auto-gossip-selection feature
-- for dungeon trash mechanics, i.e. exactly the "BigWigs auto-accepts some dialogs"
-- feature the user reported as broken) calls self:Print(...) -> BigWigs Core's
-- Print() -> print(), and in that instanced context the message is secret.
-- `msg == DETAILS_DEBUG_MSG` then throws "attempt to compare ... a secret string
-- value" - the exact class of mistake this addon's own CLAUDE.md warns about
-- repeatedly (never compare a secret value directly). The throw was UNCAUGHT
-- inside SelectGossipID, aborting it mid-execution - so the auto-gossip-select
-- never completed. This was never a load-order/timing issue at all; it was this
-- print wrapper breaking a completely unrelated addon's core function every time
-- it tried to print anything secret.
local DETAILS_DEBUG_MSG = "Details! (debug) auto swapping."
local origPrint = _G.print
local function FilteredPrint(msg, ...)
	-- pcall as a second layer of defense: this runs on every print() call from
	-- every addon in the game, so any throw here - even one not anticipated by
	-- the issecretvalue guard - must never propagate into the caller.
	local ok, suppress = pcall(function()
		return IsEnabled("detailsDebugPrintFix") and not issecretvalue(msg) and msg == DETAILS_DEBUG_MSG -- luacheck: ignore 113
	end)
	if ok and suppress then return end
	return origPrint(msg, ...)
end

local function SetupDetailsDebugPrintFix()
	if _G.print ~= FilteredPrint then _G.print = FilteredPrint end -- luacheck: ignore 122
end
-- Installed at FILE LOAD TIME, not deferred to init() - combat (and therefore
-- the print this suppresses) can start before VT:Initialize() ever runs.
SetupDetailsDebugPrintFix()

----------------------------------------------------------------
-- Immersion: rescue stuck gossip dialogs.
-- An intro/outro animation collision can leave ImmersionFrame shown but at
-- alpha 0, so the dialog never appears. Re-fire GOSSIP_SHOW if it hasn't shown
-- within 0.4s. Don't ForceClose first -- that ends the gossip session.
----------------------------------------------------------------
local gossipActive = false
local savedGossipKit = nil

local function ImmersionRescue()
	if not IsEnabled("immersionFix") then return end
	if not gossipActive then return end
	local frame = _G["ImmersionFrame"]
	if not frame then return end
	-- IsVisible() stays true at alpha 0, so check alpha too.
	if frame:IsVisible() and frame:GetAlpha() > 0.1 then return end
	pcall(frame.OnEvent, frame, "GOSSIP_SHOW", savedGossipKit)
end

-- BUG (fixed): SetupImmersionFix used a ONE-TIME `if not IsAddOnLoaded("Immersion")
-- then return end` check at init() - the exact same shape of bug already found and
-- fixed twice elsewhere this session (LootRollHistory's ToggleLootHistoryFrame wrap,
-- the M+ End Banner). If Immersion hadn't finished loading YET at that exact moment,
-- this whole gossip-rescue feature silently never installed for the rest of the
-- session, no retry, no error. User reported dungeon interact-object dialogs with
-- multiple options ("when I have an option to choose") getting stuck - exactly the
-- symptom this fix exists for - "since our fixes", right after two new files
-- (BonusRollConfirm.lua, ReleaseGuard.lua) were added to the .toc, which shifts
-- addon load-order timing and could easily have tipped an existing race the wrong
-- way. Made idempotent and retried from multiple points instead of a single check.
local immersionSetupDone = false
local function SetupImmersionFix()
	if immersionSetupDone then return end
	if not C_AddOns.IsAddOnLoaded("Immersion") then return end
	immersionSetupDone = true
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("GOSSIP_SHOW")
	ef:RegisterEvent("GOSSIP_CLOSED")
	ef:SetScript("OnEvent", function(_, event, kit)
		if event == "GOSSIP_SHOW" then
			gossipActive = true
			savedGossipKit = kit
			C_Timer.After(0.4, ImmersionRescue)
		else
			gossipActive = false
			savedGossipKit = nil
		end
	end)
end

----------------------------------------------------------------
-- WaypointUI: stop map pins from hiding a tooltip they don't own.
-- Its HideTooltip calls GameTooltip:Hide() unconditionally, so leaving a pin
-- closes a tooltip another frame (quest pin, NPC, etc.) just opened. Wrap
-- HideTooltip so it only fires while the pin still owns GameTooltip.
----------------------------------------------------------------
local WUI_MAIN_FRAMES = {
	"WUIMapPinFrame",
	"WUIMinimapPinFrame",
	"WUIPathStepWaypointFrame",
	"WUIPathStepWaypointMinimapFrame",
}

local function PatchWUIFrame(frame)
	if not frame or frame.vtTooltipPatched then return end
	if not frame.HideTooltip then return end
	frame.vtTooltipPatched = true
	local origHide = frame.HideTooltip
	frame.HideTooltip = function(self)
		if not IsEnabled("waypointUITooltipFix") then
			origHide(self)
			return
		end
		local ok, owner = pcall(GameTooltip.GetOwner, GameTooltip)
		if ok and owner == self then origHide(self) end
	end
end

local function ScanContainerForWUIFrames(container)
	if not container then return end
	for _, child in ipairs({ container:GetChildren() }) do
		-- WUI pin frames have HideTooltip + ShowTooltip + priorityHitbox
		if child.HideTooltip and child.ShowTooltip and child.priorityHitbox then PatchWUIFrame(child) end
	end
end

local function PatchAllWUITooltips()
	if not IsEnabled("waypointUITooltipFix") then return end
	for _, name in ipairs(WUI_MAIN_FRAMES) do
		PatchWUIFrame(_G[name])
	end
	-- Stored map-pin frames live inside WorldMapFrame's scroll container
	if WorldMapFrame and WorldMapFrame.ScrollContainer then ScanContainerForWUIFrames(WorldMapFrame.ScrollContainer) end
	-- Minimap pins are parented under Minimap
	ScanContainerForWUIFrames(Minimap)
end

-- BUG (fixed): tooltip-stealing pins created after the first ~5s of login were
-- never patched.
--
-- PatchAllWUITooltips used to run only twice, both near login (+3s off
-- PLAYER_ENTERING_WORLD, +5s fallback), then never again for the rest of the
-- session. Symptom reported: "tooltip not showing" (and, separately, an
-- ElvUI-side quest-selection bug the user already identified as unrelated -
-- confirmed the same two-bugs-on-one-patch-day pattern recurred at the start of
-- a previous patch too) that "works after reload, breaks at some random point."
--
-- ROOT CAUSE (confirmed via WaypointUI's current source, Code/MapPinFrame/
-- MapPinFrame.lua): pin frames come from a growing FramePool
-- (MapPinFrame.WorldPinPool / MinimapPinPool, both Pool.New(...)), with each
-- newly-built frame given a dynamically incremented name
-- ("WUIMapPinFrame"..numPins.."World") - never the literal "WUIMapPinFrame" our
-- WUI_MAIN_FRAMES list checks for by exact global name (that lookup was always a
-- no-op; real coverage only ever came from the ScanContainerForWUIFrames walk of
-- WorldMapFrame.ScrollContainer / Minimap's children AT SCAN TIME). Any pin the
-- pool creates fresh - which happens whenever more simultaneous pins are shown
-- than at any earlier point this session, e.g. a busier zone or a new map - is
-- never a child of those containers during the one-time login scan, so it keeps
-- WaypointUI's own unconditional `GameTooltip:Hide()` (still present, unchanged,
-- in WaypointUI's current MapPinFrameMixin:HideTooltip) unpatched, and it steals
-- tooltips from other frames the moment it's created. Matches "at some random
-- point" exactly - it's not random, it's "whenever pin-pool growth first
-- outgrows what existed at login."
--
-- MapPinFrame.WorldPinPool/MinimapPinPool are not reachable from outside
-- (MapPinFrame itself is `local MapPinFrame = env.modules:New(...)`, scoped to
-- WaypointUI's own internal module system, not a global) - hooking Acquire()
-- directly isn't an option. FIX: keep the login-time scans, but also re-run
-- PatchAllWUITooltips() on a cheap periodic ticker for the rest of the session -
-- PatchWUIFrame already short-circuits instantly on frame.vtTooltipPatched, so
-- repeating the container walk is nearly free and catches any newly-pooled pin
-- within one tick.
-- BUG (fixed): same one-shot IsAddOnLoaded gate as SetupImmersionFix above - if
-- WaypointUI hadn't finished loading YET at this exact init() moment, the whole
-- function (including the retry ticker set up below) never installed at all, no
-- error, no second chance. Made idempotent and retried alongside the addon-loaded
-- check itself, not just the pin-patching that follows it.
local waypointUISetupDone = false
local function SetupWaypointUIFix()
	if waypointUISetupDone then return end
	if not C_AddOns.IsAddOnLoaded("WaypointUI") then return end
	waypointUISetupDone = true
	-- WaypointUI creates pin frames in a Preload.AddonReady callback.
	-- Delay past PLAYER_ENTERING_WORLD so that callback has fired.
	local wuiEv = CreateFrame("Frame")
	wuiEv:RegisterEvent("PLAYER_ENTERING_WORLD")
	wuiEv:SetScript("OnEvent", function() C_Timer.After(3, PatchAllWUITooltips) end)
	C_Timer.After(5, PatchAllWUITooltips) -- fallback for first login
	C_Timer.NewTicker(3, PatchAllWUITooltips) -- ongoing: catches pins the pool creates later
end

----------------------------------------------------------------
-- TrueStatValues: two 12.x tooltip fixes.
--   1. A leading color escape (10 bytes) pushes the stat-label match past the
--      hard-coded position<=11 guard, so no stats show. Strip escapes, drop guard.
--   2. tooltip:GetItem() can return a secret link (and tooltip:GetFrameLevel()
--      can return a secret number that TSV_ShowProgressBar does arithmetic on).
--      Both throw. Wrap OnTooltip in pcall so the whole stat/progress-bar path
--      fails soft: the True/Lost Rating lines are added before any throw, only
--      the visual progress bar is skipped when the frame level is secret.
--
-- NB: we deliberately do NOT override GameTooltip.GetFrameLevel to launder the
-- secret frame level. Replacing a secure C method with a Lua closure makes every
-- caller — including Blizzard's own secure widget-layout code (GameTooltip_Clear-
-- WidgetSet -> UpdateWidgetLayout -> LayoutFrame) — receive a ValuTools-tainted
-- number, which then throws "compare a secret number value (tainted by
-- ElvUI_ValuTools)" whenever a tooltip with a widget set is hidden (e.g. HandyNotes
-- map pins). The OnTooltip pcall below already prevents TSV's own throw, so the
-- override was pure taint for no benefit.
----------------------------------------------------------------
local function ApplyTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	if not C_AddOns.IsAddOnLoaded("TrueStatValues") then return end

	-- Both fixes patch the tsv AceAddon object methods.
	local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
	local tsv = AceAddon and AceAddon:GetAddon("TrueStatValues", true)
	if not tsv then return end

	-- Bug 1: strip color escapes before searching so the label still matches,
	-- and remove the fragile s<=11 position guard.
	if tsv.HandleLabel and not tsv._vtHandleLabelFixed then
		tsv._vtHandleLabelFixed = true
		tsv.HandleLabel = function(self, label, tooltip, statId, text)
			if not label then return end
			label = label:gsub("%-", "%%-")
			-- Strip |cXXXXXXXX color and |r escapes so a leading color tag
			-- doesn't push the match position past 11.
			local stripped = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			if stripped:find(label) then self:AddTrueStatValuesTooltip(tooltip, statId) end
		end
	end

	-- Bug 2: wrap OnTooltip in pcall to suppress secret-link errors in the item
	-- tooltip path AND the secret frame-level arithmetic in the progress-bar path,
	-- without affecting the stat tooltip path's already-added output lines.
	if tsv.OnTooltip and not tsv._vtOnTooltipFixed then
		tsv._vtOnTooltipFixed = true
		local orig = tsv.OnTooltip
		tsv.OnTooltip = function(self, ev, tooltip, ...) pcall(orig, self, ev, tooltip, ...) end
	end
end

local function SetupTrueStatValuesFix()
	if not IsEnabled("trueStatValuesFix") then return end
	-- Both fixes need TSV's AceAddon object, which usually exists only after
	-- PLAYER_ENTERING_WORLD; try once now in case TSV is already loaded at init time.
	ApplyTrueStatValuesFix()

	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:SetScript("OnEvent", function()
		ef:UnregisterEvent("PLAYER_ENTERING_WORLD")
		ApplyTrueStatValuesFix()
	end)
end

----------------------------------------------------------------
-- WindTools (ElvUI_WindTools): two 12.x fixes, patched from the outside so we
-- never edit WindTools' own files (which get overwritten on update).
--   1. Keystone tooltip: KeystoneInfo:UnitData() -> LibOpenRaid -> GetUnitName()
--      on an inspected party/raid unit. In 12.x the unit's realm is a secret
--      string, and Blizzard's GetUnitName does `server ~= ""` on it and throws.
--      Wrap UnitData in pcall: on throw it returns nil, so the keystone line is
--      just skipped for that unit instead of spamming errors.
--   2. MoveFrames: Frame_StartMoving() calls moveTarget:StartMoving() on the
--      PROTECTED PlayerSpellsFrame -> ADDON_ACTION_BLOCKED. That block is a
--      security event, not a catchable Lua error, so it must be PREVENTED, not
--      pcall'd. WindTools only skips protected frames while in combat and checks
--      the wrong frame (the drag surface, not the move target); we skip whenever
--      the move target itself is protected, closing the out-of-combat gap.
--
-- Reachability: WindTools publishes _G.WindTools = { W, ... } (W is its AceAddon),
-- so W:GetModule(name, true) gives us KeystoneInfo / MoveFrames. Method swaps take
-- effect because WindTools calls these by name (SecureHookScript / direct method
-- calls resolve self[method] at call time).
----------------------------------------------------------------
local function GetWindToolsAddon()
	local wt = _G.WindTools
	local W = wt and wt[1]
	if W and type(W.GetModule) == "function" then return W end
	return nil
end

-- Shared by Fix 4 (Loss of Control) and Fix 8 (TopCenterWidget) below - hooks
-- SetFont on the FontString ITSELF rather than fighting over hook
-- REGISTRATION ORDER against whichever other addon(s) also hook the object's
-- owning frame's own display-refresh method. See Fix 4's own comment for the
-- full "works sometimes, inconsistent other times" story this solves.
-- Idempotent per FontString (guarded by text._vtFontHooked) - installs at most
-- one persistent hook per object, ever, regardless of how many times this is
-- called on the same text.
local function ForceFont(text, size)
	if not text or not text.SetFont then return end
	if text.IsForbidden and text:IsForbidden() then return end
	if not text._vtFontHooked then
		text._vtFontHooked = true
		hooksecurefunc(text, "SetFont", function(self, font, sz, flags)
			if not IsEnabled("windToolsFix") then return end
			if self.IsForbidden and self:IsForbidden() then return end
			local path, wantSz, ourFlags = VT:GetFont(size)
			if font == path and sz == wantSz and flags == ourFlags then return end -- guard against our own call recursing
			self:SetFont(path, wantSz, ourFlags)
		end)
	end
	VT:ApplyFontStyle(text, size)
end

local function ApplyWindToolsFix()
	if not IsEnabled("windToolsFix") then return true end
	if not C_AddOns.IsAddOnLoaded("ElvUI_WindTools") then return true end -- nothing to patch
	local W = GetWindToolsAddon()
	if not W then return false end

	local done = true

	-- Fix 1: guard KeystoneInfo:UnitData against the secret-server GetUnitName throw.
	local KI = W:GetModule("KeystoneInfo", true)
	if KI then
		if not KI._vtUnitDataGuarded and type(KI.UnitData) == "function" then
			KI._vtUnitDataGuarded = true
			local origUnitData = KI.UnitData
			KI.UnitData = function(self, unit)
				if not IsEnabled("windToolsFix") then return origUnitData(self, unit) end
				local ok, data = pcall(origUnitData, self, unit)
				if ok then return data end
				return nil
			end
		end
	else
		done = false
	end

	-- Fix 2: stop MoveFrames from StartMoving a protected move target.
	local MF = W:GetModule("MoveFrames", true)
	if MF then
		if not MF._vtStartMovingGuarded and type(MF.Frame_StartMoving) == "function" then
			MF._vtStartMovingGuarded = true
			local origStart = MF.Frame_StartMoving
			MF.Frame_StartMoving = function(self, this, button)
				if IsEnabled("windToolsFix") then
					-- GetMoveTarget is WindTools' own public getter (moveTargets[this]).
					local mt = type(self.GetMoveTarget) == "function" and self:GetMoveTarget(this)
					if mt then
						local okp, prot = pcall(mt.IsProtected, mt)
						if okp and prot then return end -- protected: StartMoving would be blocked
					end
				end
				return origStart(self, this, button)
			end
		end
	else
		done = false
	end

	-- Fix 3: ChatText:INITIAL_CLUBS_LOADED iterates C_Club.GetClubMembers(), which
	-- returns a secret table in 12.x, so ipairs() throws "table expected, got secret".
	-- Wrap in pcall so the guild class-colour cache just stays empty instead of
	-- erroring on login.  origClubs throws before it can UnregisterEvent itself, so
	-- on failure we unregister to stop it re-firing (and re-erroring) each broadcast.
	local CT = W:GetModule("ChatText", true)
	if CT then
		if not CT._vtClubsGuarded and type(CT.INITIAL_CLUBS_LOADED) == "function" then
			CT._vtClubsGuarded = true
			local origClubs = CT.INITIAL_CLUBS_LOADED
			CT.INITIAL_CLUBS_LOADED = function(self, ...)
				if not IsEnabled("windToolsFix") then return origClubs(self, ...) end
				local ok = pcall(origClubs, self, ...)
				if not ok then pcall(self.UnregisterEvent, self, "INITIAL_CLUBS_LOADED") end
			end
		end
	else
		done = false
	end

	-- Fix 4: Loss of Control icon shows a pixelated/oversized font instead of a
	-- clean one. Root cause: ElvUI's OWN Blizzard skin (Game/Mainline/Skins/
	-- LossControl.lua) AND WindTools' own skin (Modules/Skins/Blizzard/
	-- LossOfControl.lua) both independently hooksecurefunc LossOfControlFrame:
	-- SetUpDisplay and each apply their OWN font (ElvUI: FontTemplate(nil, 20,
	-- 'OUTLINE'); WindTools: F.SetFontWithDB using its own font DB entry) -
	-- table-method hooksecurefunc runs every registered hook in registration
	-- order, so whichever addon hooked LAST wins the visible font for that call,
	-- and it need not be the "clean" one the user sees everywhere else in the UI.
	--
	-- FIRST ATTEMPT (CONFIRMED STILL BROKEN/INCONSISTENT in-game): hook in AFTER
	-- both via our OWN hooksecurefunc(LOC, "SetUpDisplay", ...) and force
	-- VT:ApplyFontStyle on top there. This assumed our hook would always be
	-- registered LAST (installed with retries up to several seconds after login),
	-- but WindTools' own SetUpDisplay hook install can race ours - if WindTools
	-- finishes initializing AFTER our final retry, its hook lands after ours in
	-- the registration order and wins on every SUBSEQUENT SetUpDisplay call,
	-- explaining "works sometimes, inconsistent other times" rather than a clean
	-- always-broken or always-working result.
	--
	-- FIX: don't fight over hook REGISTRATION ORDER at all - hook SetFont on the
	-- FontStrings themselves instead, the same technique already used for
	-- DetachedDebuffs' duration-text font (that module's own comment: "Blizzard's
	-- own AuraButton widget re-applies its own font... Hook SetFont on the text
	-- itself so any future call... re-snaps to our chosen size"). Whoever calls
	-- SetFont last no longer matters, because our hook intercepts every call
	-- (ours included, guarded against recursion) and corrects it in place.
	-- Uses the shared ForceFont(text, size) helper defined above this function.
	local LOC = LossOfControlFrame
	if LOC and LOC.SetUpDisplay then
		if not LOC._vtFontFixed then
			LOC._vtFontFixed = true
			hooksecurefunc(LOC, "SetUpDisplay", function(frame)
				if not IsEnabled("windToolsFix") then return end
				if not frame then return end
				ForceFont(frame.AbilityName, 20)
				if frame.TimeLeft then
					ForceFont(frame.TimeLeft.NumberText, 20)
					ForceFont(frame.TimeLeft.SecondsText, 20)
				end
			end)
		end
	else
		done = false
	end

	-- Fix 5 (TopCenterWidget font consistency) was REMOVED 2026-08-29. It hooked
	-- container:ProcessWidget on UIWidgetTopCenterContainerFrame and iterated
	-- EVERY active widget in that container (container.widgetFrames), touching
	-- widget.Text on any that had one. It was never confirmed live/working (this
	-- file's own history marked it "UNCONFIRMED LIVE" from the day it was added)
	-- and a NEW live error then appeared in the exact same functional area:
	--   Blizzard_GameTooltip/Mainline/GameTooltip.lua:779: calling 'Hide' on bad
	--   self (Attempt to access forbidden object from code tainted by an AddOn)
	--   ... in function 'EmbeddedItemTooltip_Hide'
	--   ... Blizzard_UIWidgetTemplateSpellDisplay.lua / Blizzard_UIWidgetTemplateBase.lua OnLeave
	-- SpellDisplay-type widgets share UIWidgetBaseTemplateMixin with
	-- TextWithState (confirmed via Blizzard's own source - both call
	-- UIWidgetBaseTemplateMixin:Setup, which wires up a shared tooltip system),
	-- so a container hosting BOTH types at once (plausible for a rich encounter
	-- widget, e.g. mechanic text plus an associated spell icon) means code
	-- touching one widget type's objects runs in the same tainted execution as
	-- the shared tooltip infrastructure other widgets in that container rely on.
	-- The exact taint-propagation mechanism wasn't pinned down further (no live
	-- client access to trace it), but per this file's own established rule for
	-- unproven fixes correlating with new errors ("turn it off FIRST before
	-- investigating further, don't assume it's automatically safe" - the same
	-- standing rule that got the now-removed Aura Restriction Fix disabled,
	-- and eventually deleted, for an identical class of correlation) - a minor font-
	-- consistency cosmetic fix is not worth risking breaking Blizzard's own
	-- tooltip/gossip system over. Removed rather than narrowed, since any
	-- narrowing attempt would be an equally unverified guess.
	--
	-- Fix 7 (2026-08-31, a different mechanism - clear WindTools' own stale
	-- __windSkin flag instead of forcing a font ourselves) was shipped, then
	-- REVERTED the same day after the user reported "no more tooltips" (no
	-- error this time, just silent failure) - see its own history where
	-- SetupWindToolsFix is defined, below.

	-- Fix 8 (2026-09-04): re-attempted with real evidence this time, not just
	-- caution. Read Blizzard's actual source for the crash that got Fix 5
	-- pulled - UIWidgetTemplateTooltipFrameMixin:OnLeave
	-- (Blizzard_UIWidgetTemplateBase.lua) calling EmbeddedItemTooltip:Hide() -
	-- and confirmed it is a mixin shared by nearly every UIWidget type via
	-- mouse hover, with ZERO code overlap with anything a font fix touches
	-- (widget.Text/.Label FontStrings). Separately confirmed (2026-09-04, two
	-- live BugSack captures - one from Blizzard_Journeys.lua's own Renown panel
	-- calling EmbeddedItemTooltip:SetOwner, one the same OnLeave/Hide chain
	-- again) that this exact crash still recurs even with ZERO ValuTools code
	-- anywhere near UIWidgetTopCenterContainerFrame - both Fix 5 and Fix 7 have
	-- been fully removed/reverted for days. Conclusive: EmbeddedItemTooltip
	-- going forbidden is an independent, pre-existing Blizzard-side problem
	-- this addon has never caused and a font fix cannot possibly fix or break
	-- further - the "guilt by proximity" that got Fix 5 pulled doesn't hold up
	-- against real source, even though pulling it was the reasonable call with
	-- what was known at the time.
	--
	-- Uses the shared ForceFont(text, size) helper (defined above this
	-- function, also used by Fix 4 - already shipped, already stable in
	-- production for Loss of Control) - hooks SetFont on widget.Text itself,
	-- guarded by OUR OWN text._vtFontHooked field, NEVER WindTools' own
	-- __windSkin (the field both Fix 5 and Fix 7 revolved around touching).
	-- Structurally different from Fix 5 in the one way that actually matters:
	-- Fix 5 re-applied a font UNCONDITIONALLY on every ProcessWidget call for
	-- every widget in the container, every time - this only ever installs ONE
	-- hook per FontString object, ever, then lets the hook itself correct any
	-- future SetFont call regardless of who makes it. Never touches
	-- .Bar/.Label/.Spell, __windSkin, or any WindTools function - only
	-- observes ProcessWidget to discover widgets, the same way WindTools' own
	-- hook does, without interacting with it at all.
	local topCenter = _G.UIWidgetTopCenterContainerFrame
	if topCenter and topCenter.widgetFrames then
		local function ReapplyTopCenterFonts(container)
			for _, widget in pairs(container.widgetFrames) do
				if widget.Text then ForceFont(widget.Text, 16) end
			end
		end
		ReapplyTopCenterFonts(topCenter)
		if not topCenter._vtFontProcessHooked then
			topCenter._vtFontProcessHooked = true -- luacheck: ignore 122
			hooksecurefunc(topCenter, "ProcessWidget", function(container)
				if not IsEnabled("windToolsFix") then return end
				ReapplyTopCenterFonts(container)
			end)
		end
	else
		done = false
	end

	-- Fix 6: KeystoneInfo re-fires WINDTOOLS_PLAYER_KEYSTONE_CHANGED (and therefore
	-- Announcement:Keystone, which can send a REAL party/raid chat message via
	-- ChatThrottleLib:SendChatMessage - not just a local print) far more often than
	-- an actual keystone change. Confirmed via source read: KI:CheckPlayerKeystone
	-- (Core/KeystoneInfo.lua) runs on EVERY ITEM_PUSH/ITEM_CHANGED event - i.e. every
	-- single item looted, not just keystones - and compares a fresh bag scan against
	-- its own last-known mapID/level. Whatever the exact internal cause (not fully
	-- isolated - the bag scan racing a loot animation is the leading guess, not
	-- confirmed), the comparison intermittently flags a false "changed" and
	-- Announcement:Keystone re-sends "My new keystone is..." to whatever channel is
	-- configured (PARTY by default in WindTools' own profile defaults) - spamming
	-- the user's own group on every loot drop, not just cluttering local chat.
	--
	-- FIX v1 (dedupe by repeated link) was CONFIRMED STILL INSUFFICIENT
	-- (2026-09-01): "I still get this [message]... after looting boss in raid,
	-- it should not only trigger when I loot the key or my key change." The
	-- dedupe only suppressed CONSECUTIVE repeats of the SAME false positive -
	-- lastAnnouncedLink starts nil every login/reload, so the very FIRST
	-- bag-scan glitch each session (e.g. the first raid-boss loot after zoning
	-- in) always passed straight through untouched.
	--
	-- FIX v2: stop trusting WindTools' own bag-scan comparison
	-- (KI:CheckPlayerKeystone, Core/KeystoneInfo.lua - re-scans bags on EVERY
	-- ITEM_PUSH/ITEM_CHANGED, i.e. every single loot, and compares against its
	-- own cached mapID/level) entirely. Gate the announcement on Blizzard's OWN
	-- authoritative getter instead - C_MythicPlus.GetOwnedKeystoneChallengeMapID()
	-- / GetOwnedKeystoneLevel() - the SAME API WindTools' own GetPlayerKeystone()
	-- already prefers when available (confirmed via its source: it only falls
	-- back to parsing the item link's own encoded map/level when this API
	-- returns 0). Tracked independently in our own closure, primed once at
	-- install time (not left nil) so the FIRST call this session is already
	-- compared against real ground truth rather than treated as an automatic
	-- pass-through.
	--
	-- Confirmed safe to gate EVERY call, not just dedupe: A:Keystone
	-- (Modules/Announcement/Keystone.lua) is ONLY ever invoked from
	-- A:WINDTOOLS_PLAYER_KEYSTONE_CHANGED (Modules/Announcement/Events.lua) - no
	-- other call site exists. The "!keys" chat-command reply is a SEPARATE
	-- function, A:KeystoneLink, untouched here - so there's no legitimate manual
	-- "just remind the group what key I have" use of THIS specific function to
	-- accidentally suppress.
	local function GetRealOwnedKeystone()
		local mapID = C_MythicPlus and C_MythicPlus.GetOwnedKeystoneChallengeMapID and C_MythicPlus.GetOwnedKeystoneChallengeMapID()
		local level = C_MythicPlus and C_MythicPlus.GetOwnedKeystoneLevel and C_MythicPlus.GetOwnedKeystoneLevel()
		if mapID and mapID > 0 and level and level > 0 then return mapID, level end
		return nil, nil
	end

	local AN = W:GetModule("Announcement", true)
	if AN then
		if not AN._vtKeystoneDeduped and type(AN.Keystone) == "function" then
			AN._vtKeystoneDeduped = true
			local origKeystone = AN.Keystone
			local lastRealMapID, lastRealLevel = GetRealOwnedKeystone()
			AN.Keystone = function(self, mapID, level, link)
				if IsEnabled("windToolsFix") then
					local realMapID, realLevel = GetRealOwnedKeystone()
					if realMapID == lastRealMapID and realLevel == lastRealLevel then
						return -- Blizzard's own getter disagrees with WindTools' bag-scan: false positive
					end
					lastRealMapID, lastRealLevel = realMapID, realLevel
				end
				return origKeystone(self, mapID, level, link)
			end
		end
	else
		done = false
	end

	return done
end

-- Fix 7 (TopCenterWidget stale-__windSkin-flag reset) was SHIPPED THEN REVERTED
-- the same day (2026-09-01). It hooksecurefunc'd UIWidgetTopCenterContainerFrame's
-- ProcessWidget and cleared WindTools' own widget.__windSkin field on pool reuse -
-- deliberately designed to be narrower than the ORIGINAL TopCenterWidget font fix
-- (which hooked SetFont directly and was pulled for correlating with a GameTooltip/
-- EmbeddedItemTooltip_Hide taint error). Reverted anyway: shortly after it shipped,
-- the user reported "no more tooltips" - no BugSack error at all, tooltips just
-- silently stopped appearing. No error means this ISN'T confirmed as the same
-- taint-cascade class (that threw); it could easily be unrelated. But this fix
-- touches the EXACT functional area (UIWidgetTopCenterContainerFrame's pooled,
-- tooltip-integrated widget objects) already once confirmed to correlate with a
-- tooltip regression, and it shipped immediately before this new report - per this
-- file's own established rule ("turn off unproven fixes correlating with new
-- errors FIRST, don't assume it's automatically safe"), reverted as the prime
-- suspect rather than investigated further while still active. Do NOT re-add
-- without independently confirming tooltips are unaffected first - a silent,
-- error-free "just stops working" failure mode is harder to catch than the
-- original's loud BugSack throw, which makes this more dangerous to leave in
-- while unconfirmed, not less.
--
-- Fix 8 (2026-09-04, shipped): re-attempted again after the user re-reported the
-- font symptom recurring (an expected consequence of Fix 7's revert, not new
-- breakage - confirmed at the time via grep that nothing had touched this area
-- since), backed this time by two live BugSack captures showing the crash that
-- got Fix 5 pulled (EmbeddedItemTooltip going forbidden, via
-- UIWidgetTemplateTooltipFrameMixin:OnLeave) recurring on its own, from
-- completely unrelated Blizzard systems (the Renown/Journeys panel), with ZERO
-- ValuTools code anywhere near UIWidgetTopCenterContainerFrame at the time. That
-- rules out any font fix as a cause of that specific crash - see Fix 8's own
-- comment where it's defined in ApplyWindToolsFix, above. Never touches
-- __windSkin or WindTools' own functions, unlike Fix 7.
local function SetupWindToolsFix()
	if not IsEnabled("windToolsFix") then return end
	-- WindTools' modules may not exist at our init; try now, then retry after
	-- PLAYER_ENTERING_WORLD (and once more shortly after) until both land.
	if ApplyWindToolsFix() then return end
	local ef = CreateFrame("Frame")
	ef:RegisterEvent("PLAYER_ENTERING_WORLD")
	ef:SetScript("OnEvent", function(f)
		if ApplyWindToolsFix() then f:UnregisterEvent("PLAYER_ENTERING_WORLD") end
	end)
	C_Timer.After(3, ApplyWindToolsFix)
end

----------------------------------------------------------------
-- Player Debuffs Allow/Block List — REMOVED (2026-08-15). Do NOT re-add without new
-- evidence. ElvUI's own native filtering doesn't apply a configured Allowlist/
-- Blocklist on Retail (user-confirmed: entries present with enable=true, correct
-- list selected, toggle on, filter still not applied) - traced the entire
-- addon-side chain and every link checked out (ElvUI_Options' AddOrRemoveSpellID
-- stores numeric keys correctly; E:Auras_GetFilter reads them correctly), so the
-- remaining candidate was Blizzard's native AuraContainer filtering itself
-- (container:SetAuraGroupCandidateFilters, opaque C widget method) not honoring it.
--
-- Attempted workaround: hooksecurefunc(E, "Auras_UpdateButton", ...) matching icon
-- TEXTURE against C_Spell.GetSpellTexture(spellID) for each enabled list entry,
-- same technique the original Stagger filter used - Retail AuraContainer buttons
-- expose no spellID/name field to match on directly (confirmed absent, same as the
-- Stagger filter's own investigation).
--
-- CONFIRMED DEAD END: button.texture:GetTexture() came back secret (issecretvalue
-- true) for every sampled button, live-tested by the user with all three Stagger
-- spell IDs blacklisted - Stagger is entirely SELF-applied (a Monk resource, zero
-- enemy involvement), ruling out "enemy-sourced data" as the explanation, and this
-- addon's OWN prior documentation on the original Stagger filter already noted
-- "button.texture:GetTexture() itself CAN be secret even for the player's own
-- debuff icon" - meaning texture-based matching was already known-unreliable when
-- that feature was first built, just not stress-tested closely enough to notice it
-- silently doing nothing most of the time. No per-button identification method
-- survives: no spellID/name field, geometry is secret, GetPoint() throws forbidden-
-- object errors, and now texture is secret too. Same class of hard 12.x limitation
-- as the removed SoundAlerts "Low HP alert" (see that module's section).
--
-- Also confirmed a SEPARATE regression while investigating: the right-click "add aura
-- to filter list" handler (UF:Aura_OnClick, wired up in Elements/Auras.lua's
-- Construct_AuraIcon) is only ever attached to the OLD non-Retail oUF-style aura
-- buttons. E:Auras_CreateButton (Containers.lua, the Retail path) has no
-- RegisterForClicks/OnClick at all - right-clicking an aura to filter it does
-- nothing on Retail. NOT "worth fixing someday" - confirmed unfixable, from either
-- side (ElvUI's or ours): traced E:Auras_GenerateButton (Containers.lua:491-503),
-- the actual callback Blizzard's native container calls to populate a button, and
-- it never receives the aura's spellId/auraInstanceID/name at all - only filter-
-- group config (key/data/filter). There is nothing to read off a clicked button
-- regardless of who wires up the click handler. See CLAUDE.md's own "ElvUI's
-- Allowlist/Blocklist" section for the full trace.
----------------------------------------------------------------

----------------------------------------------------------------
-- Player Debuffs: force a single aura group (no priority-group split).
--
-- ORIGINAL DESIGN (2026-08, targeted an ElvUI mechanism that no longer exists):
-- this used to force-disable ~20 legacy DB flags (isAuraPlayer, isAuraDispellable,
-- etc.) that used to drive ElvUI's own `frame.noFilter` auto-collapse formula in
-- Elements/Auras.lua. RE-VERIFIED against the actual, currently-installed ElvUI
-- source (2026-09-14, not memory - ElvUI ships near-daily and this exact area was
-- already restructured once before, see the "ElvUI v15.25" AddonTweaks entry
-- below): `frame.noFilter` and every one of those ~20 flag names are GONE from
-- ElvUI entirely (confirmed via grep across the whole addon - zero matches). This
-- fix has been a silent, complete no-op for months: `settings[key]` was always
-- nil for every legacy key, so `changed` never became true and the fix never even
-- reached RebuildPlayerDebuffs(). The user re-reported the debuff gap as "less
-- inconsistent than before but still" happening - "less" is consistent with an
-- unrelated ElvUI-side cleanup (groupSpacing lost its old E:Scale wrapping in the
-- same v15.25 pass, see below), "still" is consistent with this fix doing nothing
-- at all since the DB keys it targets were removed.
--
-- CURRENT MECHANISM (confirmed via ElvUI's real, installed source -
-- Elements/Auras.lua's UF:GroupFilters, Containers.lua's E:Auras_UpdateLayout,
-- and Defaults/Profile.lua's own P.unitframe.units.player.debuffs.filterLists):
-- ElvUI replaced the old flag-driven single-group formula with a fixed
-- `filterLists.group1` .. `.group5` scheme (E.filterMax groups). player Debuffs
-- ships with ALL FIVE enabled by default, each a distinct priority bucket
-- (`group2` requires isBossOrRoleAura, `group3` adds isPriorityAura,
-- `group4` adds DISPELLABLE, `group5` is the catch-all remainder, each excluding
-- what the earlier groups already claimed via `!` filter tokens and `candidates`
-- exclusions) so that no debuff is shown twice. UF:GroupFilters builds ONE real
-- aura group PER enabled filterLists entry, and the boundary between any two
-- groups uses container.groupSpacing - same inconsistent-gap symptom as the old
-- 2-group design, just from up to 5 groups instead of 2.
--
-- FIX: merge every currently-ENABLED group into group1, then disable every
-- other group - collapsing however many real groups ElvUI would have built
-- down to exactly one, so there is no boundary left to have an inconsistent
-- gap. Reads the LIVE filterLists (not a hardcoded copy of the stock
-- defaults), so a customized profile (extra/fewer/reordered enabled groups)
-- merges correctly too.
--
-- CRITICAL, checked against Blizzard's own real source before writing this
-- (Blizzard_FrameXMLUtil/AuraUtil.lua's IsValidFilterString/AuraFilters, not
-- guessed): a filter string is NOT a boolean expression with OR/parentheses -
-- `string.split("| ", filterString)` tokenizes on single "|" AND space
-- characters (so the "||" in "HARMFUL||RAID" is just two delimiters back to
-- back, producing one skipped empty token) into a FLAT list of named flags,
-- each optionally negated with a leading "!", and EVERY surviving token must
-- match (a pure AND of flags) - there is no way to OR two flags, let alone two
-- whole groups, inside one filter string, and joining "(group1)||(group2)"
-- would just produce invalid tokens like "(HARMFUL" that IsValidFilterString
-- rejects outright.
--
-- Since every existing group is a pure AND of flags, and the 5-group scheme's
-- own base split (RAID vs !RAID) is a complete partition of every debuff into
-- exactly one side, the actual UNION-preserving merge is: keep only the flag
-- tokens that are IDENTICAL across every active group's filter string (e.g.
-- "HARMFUL", present in all 5 stock groups) and drop every token that varies
-- between them (RAID/!RAID, DISPELLABLE/!DISPELLABLE) - dropping a
-- distinguishing AND-condition only WIDENS the match set, so this is
-- guaranteed to show at least as much as the original 5 groups combined, by
-- construction, not by re-deriving Blizzard's own partition logic ourselves.
--
-- Deliberately DROPS each group's own `candidates` restrictions on the merged
-- group1 instead of trying to combine them: candidateFilters implement mutual
-- EXCLUSION between groups (e.g. group2's isFromPlayerOrPlayerPet=excluded exists
-- only so group2 doesn't show what group1/group3 already cover) - a single merged
-- group can only express one AND-combination of candidate rules, not an OR of
-- five different AND-combinations, so keeping any one group's restrictions would
-- silently HIDE debuffs the widened filter string now also matches. Dropping them
-- is the safe direction: the merged group shows the UNION of everything every
-- active group showed (a strict superset), never less - for a Mythic+ player, an
-- extra debuff icon showing is a far smaller cost than a real one going missing.
-- useBlocklist/useAllowlist and their target list are left exactly as group1
-- already had them - every stock default group already agrees on
-- `useBlocklist = true` against the same list, so group1's own value already
-- represents what every group was using.
--
-- Originals are saved to the PROFILE (a deep copy of each group's live config
-- before the first merge), not a Lua upvalue - same lesson as HealerLayout's
-- saved/applied pattern elsewhere in this addon: a /reload while the fix is
-- active would otherwise re-capture our own merged group1 as "the original" and
-- the other groups could never be restored.
--
-- Known limitation (disclosed, not hidden): NOT self-enforcing against a LATER
-- change to filterLists from ElvUI's own Filters options UI (enabling a group
-- again, editing group1's filter string directly, "Reset Filter") - if that
-- happens, the merge silently goes stale until this fix's toggle/init logic runs
-- again. Also not proactively defended against a FUTURE ElvUI rewrite of this
-- area a second time - if the gap symptom ever reappears, verify filterLists
-- against ElvUI's actual current source again before assuming this merge is
-- still wired to anything real, exactly as this entry's own history should have
-- been checked months sooner than it was.
--
-- REVERTED-THEN-REPLACED HISTORY (2026-08-15, kept for context - describes the
-- OLD 2-group design this section no longer targets): an earlier version hooked
-- AFTER GroupFilters ran and forcibly collapsed container.filters back to one
-- entry directly on the Blizzard-native AuraContainer. That shipped, then the
-- user hit a confirmed taint cascade shortly after ("128x GetAuraDuration()...
-- tainted by 'ElvUI_ValuTools'") alongside an unrelated-looking WQ popup
-- regression in the same session, and was reverted on the strength of the timing
-- match. The cascade was LATER confirmed to have a completely unrelated true
-- source (a dropped pcall guard in CooldownManagerCenter) - the timing match was
-- coincidental, not causal, and no credible taint mechanism was ever found for a
-- plain container.filters write (ElvUI's own GroupFilters does the identical
-- wipe+reassign natively, for every Retail user, every Configure_Auras call).
-- The CURRENT fix still avoids touching container.filters directly regardless -
-- it drives ElvUI's own settings (filterLists) and lets UF:GroupFilters build
-- the Blizzard-native table itself, same non-taint-risk posture as before, now
-- just aimed at a mechanism that actually exists.
----------------------------------------------------------------
local function GetPlayerDebuffSettings()
	local uf = E.db.unitframe
	local units = uf and uf.units
	local player = units and units.player
	return player and player.debuffs
end

local function RebuildPlayerDebuffs()
	local player = _G["ElvUF_Player"]
	if player and UF.Configure_Auras then UF:Configure_Auras(player, "Debuffs") end
end

-- Splits a filter string into its flag tokens exactly like Blizzard's own
-- AuraUtil.IsValidFilterString does (string.split("| ", filterString)) - runs
-- of "|" and/or space are all delimiters, empty components are skipped. A
-- Lua pattern is used instead of string.split purely for convenience; the
-- resulting token set is identical.
local function TokenizeFilter(filterString)
	local tokens = {}
	if filterString then
		for token in filterString:gmatch("[^|%s]+") do
			tokens[token] = true
		end
	end
	return tokens
end

local function ApplySingleDebuffGroupFix()
	if not IsEnabled("playerDebuffGroupingFix") then return end
	local settings = GetPlayerDebuffSettings()
	local lists = settings and settings.filterLists
	if not lists then return end

	local db = GetDB()
	if not db.playerDebuffGroupingSaved then
		local saved = {}
		for index = 1, E.filterMax do
			local key = "group" .. index
			local group = lists[key]
			if group then saved[key] = E:CopyTable({}, group) end
		end
		db.playerDebuffGroupingSaved = saved
	end

	local activeKeys, commonTokens = {}, nil
	for index = 1, E.filterMax do
		local key = "group" .. index
		local group = lists[key]
		if group and group.enable and group.filter and group.filter ~= "" then
			activeKeys[#activeKeys + 1] = key

			local tokens = TokenizeFilter(group.filter)
			if not commonTokens then
				commonTokens = tokens
			else
				for token in pairs(commonTokens) do
					if not tokens[token] then commonTokens[token] = nil end
				end
			end
		end
	end
	if #activeKeys <= 1 then return end -- already a single group, nothing to merge

	local mergedTokens = {}
	for token in pairs(commonTokens) do
		mergedTokens[#mergedTokens + 1] = token
	end
	if #mergedTokens == 0 then return end -- no flag common to every active group - unsafe to guess, leave groups alone
	table.sort(mergedTokens) -- deterministic order only; the underlying flags are a pure AND, order is irrelevant to Blizzard's parser

	local merged = lists[activeKeys[1]]
	merged.filter = table.concat(mergedTokens, "|")
	-- Emptied, not nil'd: ElvUI's own Filters options UI (Core.lua's
	-- GetOptionsTable_AuraGroup candidateGet/candidateSet) indexes
	-- group.candidates[key] directly with no nil guard - a nil field here would
	-- throw the moment the user opens this group's Filters panel. An empty
	-- table reads as "no candidate restrictions" (see header comment: dropping
	-- is the safe direction) while staying safe for that UI to index.
	if merged.candidates then
		wipe(merged.candidates)
	else
		merged.candidates = {}
	end

	for i = 2, #activeKeys do
		lists[activeKeys[i]].enable = false
	end

	RebuildPlayerDebuffs()
end

local function RevertSingleDebuffGroupFix()
	local settings = GetPlayerDebuffSettings()
	local lists = settings and settings.filterLists
	local db = GetDB()
	if not (lists and db and db.playerDebuffGroupingSaved) then return end

	for key, savedGroup in pairs(db.playerDebuffGroupingSaved) do
		lists[key] = E:CopyTable({}, savedGroup)
	end
	db.playerDebuffGroupingSaved = nil
	RebuildPlayerDebuffs()
end

----------------------------------------------------------------
-- REMOVED (2026-09-08): Aura Restriction Fix, entirely, per explicit user
-- request ("if the option on the screen is a problem remove it").
--
-- This forced ElvUI's own Auras_UpdateButtons/Auras_UpdateIndicators through
-- from outside ElvUI's own E:IsRestrictedAuras() safety gate, to restore
-- party/raid debuff visibility during Mythic+/raid encounters (ElvUI skips
-- those updates entirely for the whole encounter). It shipped OFF by default
-- from 2026-09-03 onward after a live BugSack correlation (a UIWidget StatusBar
-- throwing while tainted BY ElvUI_ValuTools specifically, the one piece of code
-- deliberately reading restricted aura data from outside ElvUI's own gate) -
-- never proven to be the actual mechanism, but never cleared either, and it sat
-- disabled and unresolved for days. Rather than keep carrying a known-suspect,
-- off-by-default feature indefinitely, it's been deleted outright. If party/
-- raid debuff visibility during M+/raid encounters is wanted again later, it
-- needs a fresh investigation with live data (the CVar
-- `/console addonChallengeModeRestrictionsForced 1` still exists for
-- risk-free testing outside a real key), not a resurrection of this exact code.
----------------------------------------------------------------

----------------------------------------------------------------
-- Aura row (line) spacing: ElvUI's own inconsistency, not a version-specific
-- regression - confirmed by reading Containers.lua's E:Auras_UpdateLayout directly:
--
--   function E:Auras_GetSpacing(container)
--       return container.elementSpacing or container.spacing or 1
--   end
--   function E:Auras_UpdateLayout(container)
--       ...
--       layout.lineSpacing = container.lineSpacing              -- NO fallback
--       layout.elementSpacing = E:Auras_GetSpacing(container)   -- falls back to
--   end                                                          -- container.spacing
--
-- ElvUI's own options UI only ever sets container.spacing (the single combined
-- "Spacing" slider under Buffs/Debuffs) - it never sets container.lineSpacing
-- directly (that's a ValuTools-only mechanism, see DetachedDebuffs.lua's Icon
-- Spacing feature). elementSpacing has a fallback to that combined value;
-- lineSpacing does not. For any layout where the row-to-row gap is the only gap
-- that matters (e.g. "1 icon per row" - N rows stacked into a single column,
-- reported for player Buffs), the configured Spacing value never reaches the
-- axis that actually renders, and the visible gap is 0 regardless of what
-- Spacing is set to.
--
-- FIX: hook the shared layout function itself (applies to EVERY aura container -
-- Buffs, Debuffs, any unit, any nameplate - not just player Buffs) and complete
-- the fallback ElvUI's own code already does for elementSpacing:
local function FixAuraLineSpacing(_, container)
	if not IsEnabled("auraLineSpacingFix") then return end
	local layout = container.layout
	if layout and layout.lineSpacing == nil then layout.lineSpacing = layout.elementSpacing end
end

local function SetupAuraLineSpacingFix()
	if not E.Auras_UpdateLayout then return end
	hooksecurefunc(E, "Auras_UpdateLayout", FixAuraLineSpacing)
end

-- One-time rebuild so the fix applies immediately to the player's own Buffs/
-- Debuffs without needing a profile change or /reload to trigger ElvUI's next
-- natural Configure_Auras call. Scoped to the player frame (what was actually
-- reported) rather than every frame in the game - the hook above already covers
-- every OTHER frame automatically the next time ElvUI rebuilds it for any reason.
local function RebuildPlayerAuraLayouts()
	if not IsEnabled("auraLineSpacingFix") then return end
	local player = _G["ElvUF_Player"] -- luacheck: ignore 113
	if not (player and UF and UF.Configure_Auras) then return end
	pcall(UF.Configure_Auras, UF, player, "Buffs")
	pcall(UF.Configure_Auras, UF, player, "Debuffs")
end

----------------------------------------------------------------
-- Power Prediction custom color: alpha silently discarded (ElvUI bug)
--
-- Confirmed via ElvUI's own source (Game/Shared/Modules/UnitFrames/
-- UnitFrames.lua, UF:SetStatusBarColor): the VISIBLE fill texture's alpha
-- (mainA) is computed purely from `bar.isTransparent`/`UF.multiplier` -
-- the custom color's own `.a` field is only ever written into `backA`,
-- which feeds the BACKGROUND texture (`bar.bg`), never the actual bar fill
-- you look at. So ElvUI's own "Custom Color" toggle for Power Prediction
-- (Unitframes > <unit> > Power Prediction) lets you pick an alpha in the
-- color swatch, but that alpha is never applied to what you actually see -
-- the overlay renders fully opaque (`bar.isTransparent` is false for a
-- normal, non-Transparent-style power bar) regardless of what's chosen.
-- User-reported 2026-09-10: "set it to white with a lot of opacity
-- [transparency] but get full white opaque."
--
-- FIX: hooksecurefunc on each Power Prediction bar's OWN status bar texture
-- SetVertexColor, discovered per-instance via E.oUF.objects (oUF's own
-- standard registry of every unit frame it has spawned - confirmed
-- reliable earlier this session for a different feature). Deliberately NOT
-- hooking the shared UF.PostUpdatePowerColor table method - that's a plain
-- field copy taken once at element-construction time
-- (`power.PostUpdateColor = UF.PostUpdatePowerColor`), so hooking the
-- table method would be a permanent no-op for every bar that already
-- exists by the time this addon's init() runs - the exact mistake already
-- made and fixed once this session for a different feature (see
-- ClassResources' removed Power Auto-Hide history in CLAUDE.md).
--
-- The "already hooked" guard is keyed by the TEXTURE OBJECT itself, set
-- BEFORE calling hooksecurefunc - NOT by reading back the texture's own
-- SetVertexColor field afterward, which is the other mistake from that same
-- Power Auto-Hide history (hooksecurefunc replaces a plain field with its
-- own wrapper as a side effect, so a guard keyed on the field's own value
-- can never match again). SetVertexColor is a shared, metatable-backed
-- native method here (not a plain per-instance field the way PostUpdate
-- was), so keying by object matches the same, already-proven-safe pattern
-- GlobalStyle.lua uses for its own per-instance backdrop/bg color hooks.
--
-- Corrects ONLY the alpha component, and ONLY while Power Prediction's own
-- Custom Color toggle is actually enabled - R/G/B (already correct) and
-- ElvUI's own default, non-custom-color alpha behavior are left completely
-- untouched.
--
-- Scope note: unlike the removed Power Auto-Hide feature (which called
-- Hide()/Show() - a structural visibility change later linked to an
-- unexplained UI shift, see CLAUDE.md), this only ever corrects an alpha
-- value via SetVertexColor on a texture ElvUI's own code is already
-- coloring - the same category of operation GlobalStyle.lua's own UF
-- backdrop-color correction already does continuously without incident.
-- Still worth watching for after shipping, given the recent history in this
-- exact area of the codebase.
local vtHookedPredictionTex = {}
local vtApplyingPredictionAlpha = {}

-- BUG (fixed, CONFIRMED live via BugSack, 1516x): "attempt to compare local
-- 'a' (a secret number value...)" - GetVertexColor()'s own return values
-- (r/g/b/a) reflect whatever ElvUI/oUF's own power-color update JUST fed this
-- texture, which can be SECRET while execution is tainted by a combat/
-- encounter restriction (confirmed live: the locals dump showed r/g/b/a all
-- secret at the moment of the throw). The original code compared `a == c.a`
-- directly to skip a redundant re-set - the exact "never compare a secret
-- value directly" mistake this file's own top-level Secret Value Taint
-- section warns about, just not applied to this new fix when it was written.
--
-- FIX: guard the comparison with issecretvalue() (same pattern as this file's
-- Details! print() wrapper and every other secret-value guard in this addon);
-- when the current alpha can't be safely compared, just re-set it
-- unconditionally instead of trying to skip a redundant write - feeding
-- secret r/g/b values INTO SetVertexColor (a Blizzard C function) is safe,
-- only comparing them in Lua is not. Also wrapped the WHOLE body in one pcall
-- (matching this file's "Common Patterns" guidance for any hooksecurefunc
-- callback running inside a Blizzard update chain - this one is called from
-- deep inside oUF's UpdateAllElements/SecureStateDriver chain per the live
-- stack trace) with a rate-limited error print, instead of the previous
-- individual pcalls around GetVertexColor/SetVertexColor alone, which left
-- the `a == c.a` comparison itself completely unguarded.
local lastPredictionAlphaErrorPrint = 0
local function CorrectPredictionAlpha(tex)
	if not IsEnabled("powerPredictionAlphaFix") then return end
	if vtApplyingPredictionAlpha[tex] then return end

	local ok, err = pcall(function()
		local predictionDB = UF and UF.db and UF.db.colors and UF.db.colors.powerPrediction
		local c = predictionDB and predictionDB.enable and predictionDB.color
		if not c or c.a == nil then return end

		local r, g, b, a = tex:GetVertexColor()
		if not issecretvalue(a) and a == c.a then return end -- already correct - safe to skip

		vtApplyingPredictionAlpha[tex] = true
		tex:SetVertexColor(r, g, b, c.a)
		vtApplyingPredictionAlpha[tex] = false
	end)
	if not ok then
		vtApplyingPredictionAlpha[tex] = false -- guard against a throw leaving this stuck true
		local now = GetTime() -- luacheck: ignore 113
		if now - lastPredictionAlphaErrorPrint > 10 then
			lastPredictionAlphaErrorPrint = now
			VT:DebugPrint("addonTweaks", "|cffff0000VT AddonTweaks (power prediction alpha):|r " .. tostring(err))
		end
	end
end

local function HookPredictionBar(frame)
	if not frame or (frame.IsForbidden and frame:IsForbidden()) then return end
	if frame.isNameplate or frame.isForced then return end
	local predictionBar = frame.PowerPrediction and frame.PowerPrediction.mainBar
	if not predictionBar or not predictionBar.GetStatusBarTexture then return end

	local tex = predictionBar:GetStatusBarTexture()
	if not tex or type(tex.SetVertexColor) ~= "function" then return end
	if vtHookedPredictionTex[tex] then return end
	vtHookedPredictionTex[tex] = true

	hooksecurefunc(tex, "SetVertexColor", CorrectPredictionAlpha)
	CorrectPredictionAlpha(tex) -- apply immediately in case it's already colored
end

-- Deliberately no periodic ticker here (unlike some other discovery scans in
-- this addon) - a fresh Power Prediction bar only ever needs discovering once
-- (at login, or when a new group member's frame is built), and the correction
-- itself is fully reactive once hooked. Given this exact area of the codebase
-- just had an unexplained bug traced to an ongoing ticker, kept this as narrow
-- as the fix actually requires: a one-time staggered login scan, plus a
-- roster-change rescan for new party/raid frames.
local function ScanPredictionBars()
	local ElvUF = E.oUF
	if not ElvUF or not ElvUF.objects then return end
	for _, frame in ipairs(ElvUF.objects) do
		HookPredictionBar(frame)
	end
end

local function SetupPowerPredictionAlphaFix()
	local scanFrame = CreateFrame("Frame")
	scanFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
	scanFrame:RegisterEvent("GROUP_ROSTER_UPDATE")
	scanFrame:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_ENTERING_WORLD" then
			for _, delay in ipairs({ 1, 3, 8 }) do
				C_Timer.After(delay, ScanPredictionBars)
			end
		else
			ScanPredictionBars()
		end
	end)
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "addonTweaks",
	debugLabel = "Addon Tweaks",
	init = function()
		SetupImmersionFix()
		SetupWaypointUIFix()
		SetupTrueStatValuesFix()
		SetupWindToolsFix()
		ApplySingleDebuffGroupFix()
		SetupAuraLineSpacingFix()
		RebuildPlayerAuraLayouts()
		SetupPowerPredictionAlphaFix()

		-- Retry the two addon-loaded-gated setups above (both now idempotent) in
		-- case Immersion/WaypointUI hadn't finished loading at this exact moment -
		-- matches the retry pattern already established for LootRollHistory's
		-- ToggleLootHistoryFrame wrap this same session, for the same reason.
		local retryEv = CreateFrame("Frame")
		retryEv:RegisterEvent("ADDON_LOADED")
		retryEv:SetScript("OnEvent", function()
			pcall(SetupImmersionFix)
			pcall(SetupWaypointUIFix)
		end)
		for _, delay in ipairs({ 1, 3, 5, 10, 15 }) do
			C_Timer.After(delay, function()
				pcall(SetupImmersionFix)
				pcall(SetupWaypointUIFix)
			end)
		end
	end,

	-- Re-assert at PLAYER_ENTERING_WORLD + 1s too (E.db.unitframe should already be
	-- populated at init time via AceDB's CopyDefaults, but this costs nothing and
	-- guards against any load-order edge case for this specific ElvUI settings path).
	update = function()
		ApplySingleDebuffGroupFix()
		RebuildPlayerAuraLayouts()
	end,

	options = function(args)
		if not (args.tweaks and args.tweaks.args) then return end
		args.tweaks.args.addonTweaks = {
			order = 1,
			type = "group",
			name = "Addons",
			args = {
				header = { order = 0, type = "header", name = "Addon Tweaks" },
				desc = {
					order = 1,
					type = "description",
					name = "Fixes for specific third-party addons. Each fix is a no-op if the target addon is not loaded.\n",
				},

				-- ── Immersion ──────────────────────────────────────────
				immersionHeader = { order = 10, type = "header", name = "Immersion" },
				immersionDesc = {
					order = 11,
					type = "description",
					name = "Fixes occasional stuck gossip dialogs where NPC dialogue options don't appear "
						.. "and a /reload is needed to recover. If ImmersionFrame hasn't opened within "
						.. "0.4 seconds of GOSSIP_SHOW, the handler is re-invoked to unstick the "
						.. "animation state.\n",
				},
				immersionFix = {
					order = 12,
					type = "toggle",
					name = "Fix Stuck Gossip Dialog",
					get = function() return E.db.ValuTools.addonTweaks.immersionFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.immersionFix = v end,
				},

				-- ── WaypointUI ─────────────────────────────────────────
				waypointUIHeader = { order = 20, type = "header", name = "WaypointUI" },
				waypointUIDesc = {
					order = 21,
					type = "description",
					name = "Fixes WaypointUI map pins closing GameTooltip when they don't own it. "
						.. "Without this fix, leaving a WaypointUI pin hides any tooltip another "
						.. "frame (quest pin, NPC, etc.) had just opened.\n",
				},
				waypointUITooltipFix = {
					order = 22,
					type = "toggle",
					name = "Fix Tooltip Blocking",
					get = function() return E.db.ValuTools.addonTweaks.waypointUITooltipFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.waypointUITooltipFix = v
						if v then PatchAllWUITooltips() end
					end,
				},

				-- ── TrueStatValues ─────────────────────────────────────
				trueStatValuesHeader = { order = 30, type = "header", name = "TrueStatValues" },
				trueStatValuesDesc = {
					order = 31,
					type = "description",
					name = "Fixes WoW 12.x compatibility bugs in TrueStatValues:\n"
						.. "  \u{2022} Color-code prefixes break the stat-label position check — TSV silently shows nothing.\n"
						.. "  \u{2022} Secret item links / frame levels throw — the tooltip callback is pcall-wrapped so the\n"
						.. "     True/Lost Rating lines still show (progress bar skipped only when the frame level is secret).\n",
				},
				trueStatValuesFix = {
					order = 32,
					type = "toggle",
					name = "Fix TrueStatValues Tooltips",
					get = function() return E.db.ValuTools.addonTweaks.trueStatValuesFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.trueStatValuesFix = v
						if v then ApplyTrueStatValuesFix() end
					end,
				},

				-- ── WindTools ──────────────────────────────────────────
				windToolsHeader = { order = 40, type = "header", name = "WindTools" },
				windToolsDesc = {
					order = 41,
					type = "description",
					name = "Fixes WoW 12.x compatibility bugs in ElvUI_WindTools:\n"
						.. "  \u{2022} Keystone tooltip throws on inspected units whose realm is a secret string "
						.. "(GetUnitName) — the keystone line is skipped for that unit instead of erroring.\n"
						.. "  \u{2022} Dragging the protected PlayerSpellsFrame triggers ADDON_ACTION_BLOCKED — "
						.. "WindTools no longer tries to move protected frames.\n"
						.. "  \u{2022} Chat guild class-colours throw on login (C_Club member IDs are a secret table) — "
						.. "the cache is skipped instead of erroring.\n"
						.. "  \u{2022} Loss of Control icon shows a pixelated font — ElvUI's and WindTools' own skins "
						.. "both fight over it; ValuTools' own font is now forced on top.\n"
						.. "  \u{2022} Keystone announcement can spuriously re-fire on every loot (not just a real "
						.. "keystone change) and re-send a real PARTY/RAID chat message — deduped so a repeat of "
						.. "the same keystone never re-announces.\n",
				},
				windToolsFix = {
					order = 42,
					type = "toggle",
					name = "Fix WindTools",
					get = function() return E.db.ValuTools.addonTweaks.windToolsFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.windToolsFix = v
						if v then ApplyWindToolsFix() end
					end,
				},

				-- ── Player Debuffs Grouping ─────────────────────────────
				playerDebuffGroupingHeader = { order = 50, type = "header", name = "Player Debuffs Grouping" },
				playerDebuffGroupingDesc = {
					order = 51,
					type = "description",
					name = "ElvUI's player Debuffs ship with up to 5 separate priority groups active at once "
						.. "(Unitframes > Player > Debuffs > Filters). The boundary between any two groups uses "
						.. "an inconsistent gap that doesn't respond to any spacing setting. This merges every "
						.. "currently-enabled group into one - all of them still show, just without the "
						.. "boundary. If you later re-enable/edit a group yourself in ElvUI's own Filters UI, the "
						.. "split can return until you toggle this off and back on.\n",
				},
				playerDebuffGroupingFix = {
					order = 52,
					type = "toggle",
					name = "Fix Debuffs Grouping",
					get = function() return E.db.ValuTools.addonTweaks.playerDebuffGroupingFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.playerDebuffGroupingFix = v
						if v then
							ApplySingleDebuffGroupFix()
						else
							RevertSingleDebuffGroupFix()
						end
					end,
				},

				-- ── Aura Line Spacing Fix ────────────────────────────────
				auraLineSpacingHeader = { order = 70, type = "header", name = "Aura Row Spacing" },
				auraLineSpacingDesc = {
					order = 71,
					type = "description",
					name = "ElvUI's own Spacing setting under Buffs/Debuffs only reaches the gap BETWEEN icons "
						.. "on the same row - the gap between wrapped rows has no fallback to it at all, so a "
						.. "layout like '1 icon per row' (a single column) shows 0 gap no matter what Spacing is "
						.. "set to. This completes ElvUI's own fallback so Spacing applies to both. Applies to "
						.. "every Buffs/Debuffs display, not just the player frame.\n",
				},
				auraLineSpacingFix = {
					order = 72,
					type = "toggle",
					name = "Fix Row Spacing",
					get = function() return E.db.ValuTools.addonTweaks.auraLineSpacingFix end,
					set = function(_, v)
						E.db.ValuTools.addonTweaks.auraLineSpacingFix = v
						if v then RebuildPlayerAuraLayouts() end
					end,
				},

				-- ── Details! Debug Print ─────────────────────────────────
				detailsDebugPrintHeader = { order = 80, type = "header", name = "Details! Debug Print" },
				detailsDebugPrintDesc = {
					order = 81,
					type = "description",
					name = 'Details! prints "Details! (debug) auto swapping." on every combat start '
						.. "(pulls, M+ starts, instance-transition combat) - unconditionally, with no debug "
						.. "setting in Details itself to turn it off. Filters just that one message out of chat.\n",
				},
				detailsDebugPrintFix = {
					order = 82,
					type = "toggle",
					name = "Suppress Details! Debug Print",
					get = function() return E.db.ValuTools.addonTweaks.detailsDebugPrintFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.detailsDebugPrintFix = v end,
				},

				-- ── GameTooltip / UIWidget Layout Guard ──────────────────
				gameTooltipWidgetSetHeader = { order = 90, type = "header", name = "GameTooltip / UIWidget Layout Guard" },
				gameTooltipWidgetSetDesc = {
					order = 91,
					type = "description",
					name = "A Blizzard-side bug (LayoutFrame.lua, WoW 12.x) can throw when a tooltip's widget "
						.. "data (map pin timers, story-variant text, etc.) is secret at the moment it shows or "
						.. "hides. Left unguarded, hiding can abort the rest of GameTooltip's own cleanup with no "
						.. "further error, and showing/laying out can get stuck retrying every single rendered "
						.. "frame forever. Any addon that shows a tooltip or UIWidget with secret data can "
						.. "trigger it (confirmed via Immersion's and WindTools' own tooltips, plus map pin "
						.. "hovers); this catches all three failure points regardless of source.\n",
				},
				gameTooltipWidgetSetFix = {
					order = 92,
					type = "toggle",
					name = "Guard GameTooltip/UIWidget Layout",
					get = function() return E.db.ValuTools.addonTweaks.gameTooltipWidgetSetFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.gameTooltipWidgetSetFix = v end,
				},

				-- ── Power Prediction ────────────────────────────────────
				powerPredictionHeader = { order = 100, type = "header", name = "Power Prediction" },
				powerPredictionDesc = {
					order = 101,
					type = "description",
					name = "ElvUI's own 'Custom Color' option for Power Prediction "
						.. "(Unitframes > <unit> > Power Prediction) never actually applies the alpha you pick - "
						.. "the overlay always renders fully opaque regardless of the color swatch's transparency. "
						.. "This corrects the alpha to match your chosen custom color whenever it's enabled.\n",
				},
				powerPredictionAlphaFix = {
					order = 102,
					type = "toggle",
					name = "Fix Power Prediction Custom Color Alpha",
					get = function() return E.db.ValuTools.addonTweaks.powerPredictionAlphaFix end,
					set = function(_, v) E.db.ValuTools.addonTweaks.powerPredictionAlphaFix = v end,
				},
			},
		}
	end,
})
