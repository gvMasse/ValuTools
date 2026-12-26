local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local S = E:GetModule("Skins")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.blizzardTweaks = {
	bossBanner = false,
	mPlusBanner = true,
	wqPopup = false,
	eventToast = false,
	talentCastBar = false,
	flatAchievementBars = true,
	infoPanelAbove = false,
	nameplateNTEnable = false,
	nameplateNTAlpha = 0.6,
	focusTexEnable = false,
	focusTexture = "", -- LSM statusbar key; empty = default to the texture named "Focus"
	targetTexEnable = false,
	targetTexture = "", -- LSM statusbar key; empty = default to the texture named "Target"
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.blizzardTweaks end
local function IsBossBannerEnabled()
	local db = GetDB()
	return db and db.bossBanner
end
local function IsWQPopupEnabled()
	local db = GetDB()
	return db and db.wqPopup
end
local function IsEventToastEnabled()
	local db = GetDB()
	return db and db.eventToast
end

----------------------------------------------------------------
-- Boss Banner
-- Hides the animated banner shown after a boss kill.
----------------------------------------------------------------
local BOSS_BANNER_FRAMES = {
	"BossBanner",
	"EncounterBannerFrame",
	"BossDefeatedBannerFrame",
}

-- "BossBanner" confirmed (2026-09-06) via Blizzard's real source
-- (Blizzard_FrameXML/BossBannerToast.lua, fetched via `gh api`, not guessed): it's a
-- purely cosmetic celebration toast that registers exactly two events (BOSS_KILL,
-- ENCOUNTER_LOOT_RECEIVED) in its own OnLoad, and nothing else in the game depends on
-- it ever receiving them - no loot mechanics live in this file, it only decides what
-- to animate/display (the actual loot is already handled elsewhere in Blizzard's own
-- systems regardless of whether this toast ever shows). If it never hears BOSS_KILL,
-- it never calls TopBannerManager_Show for itself, so it never queues an appearance
-- at all - nothing left to fight, unlike HookScript("OnShow") -> Hide() below, which
-- lets the whole animation/queue machinery start before reacting. Strictly safer for
-- THIS ONE frame specifically. Verified against Blizzard's own source.
--
-- RegisterEvent/UnregisterAllEvents toggle both ways so turning the option off live
-- restores native behavior - OnLoad's other setup (self.pendingLoot, self.baseHeight)
-- already ran once and persists on the frame regardless of event registration state,
-- so re-registering the two events alone is a complete, correct restore.
--
-- "EncounterBannerFrame" and "BossDefeatedBannerFrame" do NOT exist in the current
-- client at all (grepped Blizzard's real source mirror - zero hits for either name) -
-- kept as harmless legacy entries (HookBossBannerFrame already no-ops on a nil frame)
-- rather than removed, but NOT given the same treatment since their safety profile
-- was never verified and they may not even be real frame names.
local function SetBossBannerEventsRegistered(registered)
	local frame = _G.BossBanner
	if not frame then return end
	if registered then
		frame:RegisterEvent("BOSS_KILL")
		frame:RegisterEvent("ENCOUNTER_LOOT_RECEIVED")
	else
		frame:UnregisterAllEvents()
	end
end

local function HookBossBannerFrame(frameName)
	local frame = _G[frameName]
	if not frame then return end
	if frameName == "BossBanner" then
		SetBossBannerEventsRegistered(not IsBossBannerEnabled())
		return
	end
	frame:HookScript("OnShow", function(self)
		if IsBossBannerEnabled() then self:Hide() end
	end)
end

----------------------------------------------------------------
-- M+ End-of-Run Banner
-- Hides the Blizzard celebration frame shown after completing a Mythic+ key.
-- Frame is loaded by Blizzard_ChallengesUI on CHALLENGE_MODE_COMPLETED.
-- If the banner still appears, use /fstack to click it and find the frame name.
----------------------------------------------------------------
-- BUG (fixed 2026-09-08): CONFIRMED via Blizzard's real live source
-- (Blizzard_ChallengesUI/Mainline/Blizzard_ChallengesUI.xml, fetched via
-- `gh api`, not guessed) that neither of the two frame names below has ever
-- existed in the current client - a `gh api search/code` for
-- "ChallengeModeDungeonCompleteFrame" across the whole wow-ui-source mirror
-- returns zero hits. Since `_G[name]` was always nil for both, this entire
-- feature has been a silent no-op since it shipped - the user reported "end
-- of M+ panel still showing," which is simply what "never actually hooked
-- anything" looks like. The real frame, confirmed directly from the XML
-- (`<Frame name="ChallengeModeCompleteBanner" parent="UIParent" hidden="true"
-- alpha="1" mixin="ChallengeModeCompleteBannerMixin">`), is shown via
-- TopBannerManager_Show(self, info) -> self:PlayBanner(info) -> self:Show()
-- (ChallengeModeCompleteBannerMixin:OnEvent/:PlayBanner) - the SAME
-- TopBannerManager queue system already documented elsewhere in this file
-- (the WQ Popup section's own ObjectiveTrackerTopBannerFrame bug) as unsafe
-- to Hide()/StopBanner() from outside its own lifecycle. This module's
-- existing SetAlpha(0)-in-an-OnShow-hook technique (below) is already the
-- correct, proven-safe approach for that risk - only the frame NAME was
-- wrong, so no other changes were needed here.
local function IsMPlusBannerEnabled()
	local db = GetDB()
	return db and db.mPlusBanner
end

-- REWRITTEN (2026-09-11): the SetAlpha(0)-in-an-OnShow-hook technique (kept
-- below in history for context) reliably fired the INSTANT Show() ran, but
-- user-reported "doesn't show, then flashes before disappearing" pointed at
-- something re-asserting visibility right after. Confirmed via Blizzard's
-- real source (Blizzard_ChallengesUI/Mainline/Blizzard_ChallengesUI.lua,
-- fetched via `gh api`, not guessed): ChallengeModeCompleteBannerMixin:
-- PlayBanner() calls `self:Show(); self.AnimIn:Play();` back to back - AnimIn
-- is a native AnimationGroup that starts playing immediately after Show()
-- and animates alpha through its own reveal sequence, overwriting our
-- one-time SetAlpha(0) call the instant it starts. This is the EXACT same
-- "native AnimationGroup wins the write race against a one-time Lua
-- SetAlpha(0)" failure mode already confirmed elsewhere in this file (the WQ
-- Popup banner's own SlideAnim bug) - matches the reported symptom exactly:
-- our hook briefly wins (doesn't show), AnimIn overrides it (flashes), then
-- Blizzard's own self.AnimOutTimer -> PerformAnimOut naturally dismisses it
-- ~8s later (before disappearing).
--
-- FIX: same technique already proven for Boss Banner above - prevent the
-- SHOW from ever being triggered at all, by unregistering the ONE event
-- ChallengeModeCompleteBannerMixin:OnLoad() registers on itself
-- (CHALLENGE_MODE_COMPLETED), instead of reacting to Show() after the fact.
-- If it never hears the event, it never calls TopBannerManager_Show /
-- PlayBanner / Show() / AnimIn:Play() at all - nothing left to fight, and no
-- risk of desyncing its own container/animation bookkeeping the way a raw
-- Hide() would (the same class of risk already documented for the WQ Popup's
-- ObjectiveTrackerTopBannerFrame - reaching into a Blizzard frame's
-- Show/Hide/animation lifecycle from outside desyncs its own bookkeeping
-- regardless of taint).
--
-- ChallengeModeCompleteBanner belongs to the lazily-loaded Blizzard_ChallengesUI
-- addon (unlike BossBanner, always-loaded base FrameXML) - it may not exist
-- yet at this addon's own init() time, so setup is retried the same way this
-- file's own InstallNameplateTokenGuard above handles its own lazy dependency,
-- plus an ADDON_LOADED catch for the moment Blizzard_ChallengesUI actually
-- loads (the single most reliable trigger, since completing a key requires
-- having already opened the M+ keystone UI that pulls this addon in).
local function SetMPlusBannerEventsRegistered(registered)
	local frame = _G.ChallengeModeCompleteBanner
	if not frame then return false end
	if registered then
		frame:RegisterEvent("CHALLENGE_MODE_COMPLETED")
	else
		frame:UnregisterEvent("CHALLENGE_MODE_COMPLETED")
	end
	return true
end

local function ApplyMPlusBannerEventState()
	return SetMPlusBannerEventsRegistered(not IsMPlusBannerEnabled())
end

-- BUG (fixed, same day as the rewrite above): "showing completely again, not
-- flashing" - the event-unregister fix above only ever protects the 2nd+
-- completion in a session. CONFIRMED via Blizzard's real live source
-- (Blizzard_Game/Mainline/EventImplementation.lua and
-- Blizzard_ChallengesUI/Blizzard_ChallengesUI_Bootstrap.lua, fetched via
-- `gh api`, not guessed): the VERY FIRST CHALLENGE_MODE_COMPLETED of a
-- session is handled by a SEPARATE, always-loaded dispatcher
-- (GameEvent.HandleChallengeModeCompleted), which:
--   function GameEvent.HandleChallengeModeCompleted(dispatcher, event, ...)
--       ChallengeModeCompleteBanner_OnChallengeModeCompleted(event, ...);
--       dispatcher:UnregisterEvent("CHALLENGE_MODE_COMPLETED");
--   end
--   function ChallengeModeCompleteBanner_OnChallengeModeCompleted(event, ...)
--       if ChallengeMode_LoadUI() then
--           ChallengeModeCompleteBanner:OnEvent(event, ...);
--       end
--   end
-- ChallengeMode_LoadUI() lazy-loads Blizzard_ChallengesUI (which is what
-- creates the frame and runs its OnLoad -> RegisterEvent in the first
-- place), then :OnEvent(...) is called as a PLAIN METHOD CALL - completely
-- bypassing whether the frame is registered for the event at all. Our
-- earlier UnregisterEvent call, even if it happens to run first (it does -
-- ADDON_LOADED fires synchronously inside LoadAddOnWithErrorHandling, before
-- ChallengeMode_LoadUI() returns to the caller above), is irrelevant to this
-- specific invocation, since it isn't reached through event dispatch at all.
-- The dispatcher then self-unregisters, so this bootstrap path fires exactly
-- ONCE per session - every later completion genuinely does go through the
-- frame's own (by then correctly unregistered) event registration, which is
-- why the existing fix looked like it worked in some earlier testing and not
-- others: right for the 2nd+ completion, guaranteed wrong for the 1st.
--
-- FIX: wrap the bootstrap global itself - a plain, addon-extensible
-- function (same safe category as the SetItemRef/ToggleLootHistoryFrame
-- wraps in LootRollHistory.lua - not a secure/protected method), not
-- ChallengeModeCompleteBanner:OnEvent itself (which only exists once the
-- lazy addon has already loaded, too late to intercept THIS call). When the
-- banner is disabled, still call ChallengeMode_LoadUI() (so
-- Blizzard_ChallengesUI still loads normally - nothing else that depends on
-- it silently breaks, and our own event-unregister above still gets its
-- chance to run for every later completion) but never let this occurrence
-- reach :OnEvent(), so the banner never shows even the first time.
local challengeBannerBootstrapWrapped = false
local function WrapChallengeBannerBootstrap()
	if challengeBannerBootstrapWrapped then return true end
	local orig = _G.ChallengeModeCompleteBanner_OnChallengeModeCompleted
	if not orig then return false end
	challengeBannerBootstrapWrapped = true
	_G.ChallengeModeCompleteBanner_OnChallengeModeCompleted = function(event, ...) -- luacheck: ignore 111 113 122
		if IsMPlusBannerEnabled() then
			if _G.ChallengeMode_LoadUI then pcall(_G.ChallengeMode_LoadUI) end
			return
		end
		return orig(event, ...)
	end
	return true
end

----------------------------------------------------------------
-- World Quest Popup
-- Suppresses auto-tracking banners and super-track when entering a WQ area.
----------------------------------------------------------------
local function ClearSuperTrack()
	if not C_SuperTrack then return end
	if InCombatLockdown() then return end
	pcall(C_SuperTrack.ClearSuperTrackedQuest)
	if C_SuperTrack.ClearSuperTracking then pcall(C_SuperTrack.ClearSuperTracking) end
	if C_SuperTrack.ClearSuperTrackedContent then pcall(C_SuperTrack.ClearSuperTrackedContent) end
end

local function GetTrackedQuestID()
	if not C_SuperTrack then return nil end
	if C_SuperTrack.GetSuperTrackedQuestID then
		local qid = C_SuperTrack.GetSuperTrackedQuestID()
		if qid and qid ~= 0 then return qid end
	end
	if C_SuperTrack.GetSuperTrackedContent then
		local ok, _, trackID = pcall(C_SuperTrack.GetSuperTrackedContent)
		if ok and type(trackID) == "number" and trackID ~= 0 then return trackID end
	end
	return nil
end

local function IsWorldQuest(questID)
	if not questID or questID == 0 then return false end
	local ok, isWQ = pcall(C_QuestLog.IsWorldQuest, questID)
	if ok and isWQ then return true end
	if QuestUtils_IsQuestWorldQuest then
		local ok2, wq2 = pcall(QuestUtils_IsQuestWorldQuest, questID)
		if ok2 and wq2 then return true end
	end
	return false
end

local wqActiveTicker = nil
-- Set by the OnShow hook (search "vtWQHooked") right before it calls SetAlpha(0), so
-- WQStartTicker's ticker can keep re-asserting alpha=0 on the SAME frame instance.
-- CONFIRMED in-game via a live tracer (2026-08-16): alphaAfterSet=0 immediately after
-- our SetAlpha(0) call, but alpha is back to 1 just 0.5s later - something (a native
-- Blizzard AnimationGroup, not ElvUI's own PlateFade system used for the nameplate-fade
-- fix elsewhere in this file, which doesn't apply to this frame) re-shows it shortly
-- after. A one-time SetAlpha(0) is not enough; repeated re-assertion is required.
local wqBannerFrame = nil

-- Continuous per-frame alpha reassertion, separate from the 0.5s/4-call
-- ClearSuperTrack ticker below. The popup's static "arrival" frame is confirmed
-- hidden by the 0.5s reassertion above, but the user then reported the banner's
-- OWN fly-toward-the-tracker animation leg (a few hundred ms to ~2s) still visible
-- - a 0.5s interval is too coarse to suppress a native AnimationGroup that likely
-- re-drives alpha every rendered frame while it plays, not just once. Runs on OUR
-- OWN frame's OnUpdate, never Blizzard's banner frame directly (setting OnUpdate on
-- a Blizzard-owned frame risks clobbering whatever script drives its own animation)
-- and is intentionally independent of the ClearSuperTrack ticker - that one MUST
-- stay throttled to 0.5s/4 calls (see the ADDON_ACTION_BLOCKED bug documented on
-- WQStartTicker below); calling ClearSuperTrack every frame would reintroduce that
-- exact taint bug. SetAlpha is the same already-established-safe call used
-- elsewhere in this fix - never touches Show/Hide lifecycle or container bookkeeping.
local wqAlphaDriver = CreateFrame("Frame")
wqAlphaDriver:Hide()
local wqAlphaDeadline = 0

local function WQStopAlphaDriver()
	wqAlphaDriver:SetScript("OnUpdate", nil)
	wqAlphaDriver:Hide()
end

local function WQStartAlphaDriver()
	-- STATUS (see CLAUDE.md's WQ Popup section for the full history of what was
	-- tried and reverted): SetAlpha(0) reassertion is as far as this can safely go.
	-- It reliably suppresses the popup itself and holds through most of the
	-- transition, but can still lose the per-frame write race against the native
	-- SlideAnim animation for a brief window once it starts playing (a residual
	-- flicker, accepted as an open issue). The two escalations tried beyond this -
	-- Stop()'ing the animation directly, and hooking SetAlpha itself - either broke
	-- the actual add-to-tracker step or never intercepted the animation's writes at
	-- all. Do not touch SlideAnim, or this frame's animation/lifecycle in general,
	-- again without a way to confirm the tracker still works afterward.
	--
	-- Deliberately does NOT touch the separate ClearSuperTrack ticker's own
	-- 2s/4-call deadline (see that ticker's comment) - this driver only ever calls
	-- the already-safe SetAlpha, carrying none of the ADDON_ACTION_BLOCKED
	-- pin-taint risk that capped the ticker's call count.
	wqAlphaDeadline = GetTime() + 5
	wqAlphaDriver:SetScript("OnUpdate", function()
		if not wqBannerFrame or not IsWQPopupEnabled() or GetTime() > wqAlphaDeadline then
			WQStopAlphaDriver()
			return
		end
		pcall(wqBannerFrame.SetAlpha, wqBannerFrame, 0)
	end)
	wqAlphaDriver:Show()
end

local function WQStopTicker()
	if wqActiveTicker then
		wqActiveTicker:Cancel()
		wqActiveTicker = nil
	end
	WQStopAlphaDriver()
end

-- CONFIRMED in-game: this ticker was the source of two separate bugs.
--   1. [ADDON_ACTION_BLOCKED] Button:SetPassThroughButtons() when opening the world
--      map later - the un-deferred, un-throttled ClearSuperTrack() call below ran up
--      to 50x per triggering event (every 0.1s for 5s). C_SuperTrack.Clear* appears to
--      reach synchronously into WorldQuestDataProvider's pin-refresh machinery, and
--      that pin FramePool reuses (not recreates) its Button objects - taint attaches
--      to those objects, not just the immediate call stack, so a much LATER, fully
--      Blizzard-native action (opening the map) can trip ADDON_ACTION_BLOCKED on a
--      pin Button our earlier call touched, with our addon still named as the cause.
--   2. Blizzard_BonusObjectiveTracker.lua container==nil errors (669x) - the
--      banner:StopBanner()/banner:Hide() calls below were REDUNDANT: the OnShow hook
--      further down (search "vtWQHooked") already does the same thing synchronously,
--      reliably, and in a confirmed non-secure context the instant the banner shows.
--      Calling Hide()/StopBanner() AGAIN up to 50x over the next 5 seconds raced
--      Blizzard's own concurrent container/module bookkeeping for that same singleton
--      frame and desynced it.
-- Fix: drop the banner Hide()/StopBanner() entirely (OnShow already covers it), and
-- cut the ClearSuperTrack repeat rate drastically (0.1s/5s/50 calls -> 0.5s/2s/4
-- calls) - kept as a short retry, not removed outright, since GetTrackedQuestID() can
-- lag a beat behind a zone change and a single deferred PurgeWQWatches() call isn't
-- always enough (see the "late-bind" OnShow hook comment below for why events alone
-- are unreliable here). This reduces exposure to whatever taints the pin pool by
-- ~12x; it is a mitigation, not a proven full fix - confirm in-game.
local function WQStartTicker()
	WQStopTicker()
	if not IsWQPopupEnabled() then return end
	WQStartAlphaDriver()
	local deadline = GetTime() + 2
	wqActiveTicker = C_Timer.NewTicker(0.5, function()
		if not IsWQPopupEnabled() or GetTime() > deadline then
			WQStopTicker()
			return
		end
		local qid = GetTrackedQuestID()
		if IsWorldQuest(qid) then ClearSuperTrack() end
		-- Re-assert alpha=0, not just once in OnShow - see the wqBannerFrame comment
		-- above for why. SetAlpha is the same already-established-safe operation used
		-- there (never touches Show/Hide lifecycle or container bookkeeping, unlike
		-- the Hide()/StopBanner() calls this ticker used to make and was fixed to stop
		-- making - this is NOT a regression back to that bug, it's the same safe call
		-- repeated instead of a different, unsafe one).
		if wqBannerFrame then pcall(wqBannerFrame.SetAlpha, wqBannerFrame, 0) end
	end)
end

-- NOTE: SuppressWQBanner (hooksecurefunc on "Show"/"PlayBanner"/HookScript "OnShow") was
-- removed because these frames are shown inside MapCanvas secureexecuterange when quest
-- tracking changes.  Any addon hook that fires inside secureexecuterange taints the
-- execution context, causing cascading errors: GameTooltip frameWidth becomes a secret
-- number, LayoutFrame comparisons fail (600+ errors), and MoneyFrame arithmetic throws.
-- The event+ticker approach below catches banners within ≤100 ms — imperceptible to users.

local function PurgeWQWatches()
	if not IsWQPopupEnabled() then return end
	-- Only clear when a world quest is actually being tracked.
	-- Without this check every SUPER_TRACKING_CHANGED (including the user
	-- clicking a regular quest pin) would immediately untrack it, making
	-- the quest-detail panel on the world map completely non-functional.
	local qid = GetTrackedQuestID()
	if not (qid and IsWorldQuest(qid)) then return end
	ClearSuperTrack()
end

----------------------------------------------------------------
-- Event Toast
-- Suppresses level-up, XP milestone, and event notification toasts.
----------------------------------------------------------------
local TOAST_FRAMES = {
	"EventToastManagerFrame",
	"EventToastFrame",
	"EventToastContainerFrame",
}

local toastHooked = {}

local function SuppressToastFrame(frame)
	if not frame or toastHooked[frame] then return end
	toastHooked[frame] = true
	pcall(frame.HookScript, frame, "OnShow", function(self)
		if IsEventToastEnabled() then self:Hide() end
	end)
	pcall(frame.HookScript, frame, "OnChildAdded", function(_, child)
		if IsEventToastEnabled() and child and child.Hide then child:Hide() end
	end)
end

local function ApplyEventToast()
	if not IsEventToastEnabled() then return end
	for _, name in ipairs(TOAST_FRAMES) do
		local f = _G[name]
		if f then
			SuppressToastFrame(f)
			if f:IsShown() then f:Hide() end
		end
	end
	local mgr = _G["EventToastManagerFrame"]
	if mgr then
		for _, child in next, { mgr:GetChildren() } do
			if child:IsShown() then child:Hide() end
		end
	end
end

----------------------------------------------------------------
-- Spec / Talent Change Bar
-- The extra cast bar Blizzard's talent window shows over itself (your own cast bar shows it too).
----------------------------------------------------------------
-- A hidden parent, not Hide(): the talent window reads the bar's IsShown() to decide on its loading
-- spinner. Blizzard sets the parent again at every start and end, so nothing needs restoring.
local function HookTalentCastBar()
	local bar = _G.OverlayPlayerCastingBarFrame
	if not (bar and bar.StartReplacingPlayerBarAt) then return end
	hooksecurefunc(bar, "StartReplacingPlayerBarAt", function(self, _, info)
		local db = GetDB()
		if not (db and db.talentCastBar) then return end
		-- vehicles and professions use the same bar
		if info and info.overrideBarType == CastingBarType.ApplyingTalents then
			self:SetParent(E.HiddenFrame)
		end
	end)
end

----------------------------------------------------------------
-- Achievement Bars
-- ElvUI gives them its texture but paints a vertical gradient over it, which hides a flat one.
----------------------------------------------------------------
local ACHIEVEMENT_CATEGORY_BARS = 12
local FLAT_GREEN = CreateColor(0.01, 0.39, 0.1, 1) -- ElvUI's color for the criteria bars
local GRADIENT_BOTTOM = CreateColor(0, 0.4, 0, 1)
local GRADIENT_TOP = CreateColor(0, 0.6, 0, 1)
local achievementsSkinned = false

local function ColorAchievementBar(bar)
	local texture = bar:GetStatusBarTexture()
	if GetDB().flatAchievementBars then
		texture:SetGradient("VERTICAL", FLAT_GREEN, FLAT_GREEN)
	else
		texture:SetGradient("VERTICAL", GRADIENT_BOTTOM, GRADIENT_TOP)
	end
end

local function UpdateAchievementBars()
	if not achievementsSkinned then return end
	for i = 1, ACHIEVEMENT_CATEGORY_BARS do
		ColorAchievementBar(_G["AchievementFrameSummaryCategoriesCategory" .. i])
	end
	ColorAchievementBar(_G.AchievementFrameSummaryCategoriesStatusBar)
	local summary = _G.AchievementFrameComparison.Summary
	ColorAchievementBar(summary.Player.StatusBar)
	ColorAchievementBar(summary.Friend.StatusBar)
end

local function SkinAchievementBars()
	achievementsSkinned = true
	UpdateAchievementBars()
	-- ElvUI leaves this one with Blizzard's look
	S:HandleStatusBar(_G.AchievementFrame.HeaderDetails.Filters.SearchBox.SearchProgressBar)
end

-- Runs right after ElvUI's own skin of the window, and only when that skin is enabled.
local ACHIEVEMENT_UI, SKIN_NAME = "Blizzard_AchievementUI", "ValuTools_AchievementBars"
S:AddCallbackForAddon(ACHIEVEMENT_UI, SKIN_NAME, SkinAchievementBars, nil, nil, nil, "achievement")

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "blizzardTweaks",
	debugLabel = "Blizzard Tweaks",
	init = function()
		-- ── ElvUI NP:NamePlateCallBack unit-token guard ──────────────
		-- In 12.x C_NamePlate.GetNamePlateForUnit throws (instead of returning nil)
		-- for boss<n>/party<n>/raid<n>/partypet<n> tokens.  ElvUI registers
		-- UNIT_FACTION broadly (NP:RegisterEvent('UNIT_FACTION','NamePlateCallBack'))
		-- and calls that API before its own `if not plate` nil-guard can catch it.
		--
		-- ElvUI registers by METHOD NAME, and CallbackHandler resolves self[method]
		-- at fire time, so swapping NP.NamePlateCallBack takes effect even though we
		-- wrap it after ElvUI's RegisterEvent — BUT only once the (newer Game/Shared)
		-- NamePlates module actually exists.  A single C_Timer.After(0) can fire
		-- before that module is registered, silently no-opping the guard (this was
		-- the cause of the party<n> GetNamePlateForUnit errors).  So install
		-- idempotently and retry until it lands.
		local function InstallNameplateTokenGuard()
			local ok, NP = pcall(E.GetModule, E, "NamePlates", true) -- luacheck: ignore 113
			if not ok or not NP then return false end
			if NP._vtTokenGuarded then return true end
			if type(NP.NamePlateCallBack) ~= "function" then return false end
			local orig = NP.NamePlateCallBack
			NP._vtTokenGuarded = true
			NP.NamePlateCallBack = function(self, event, unit, ...)
				-- Only real "nameplateN" units are valid for GetNamePlateForUnit;
				-- party/raid/boss/target/etc. tokens throw in 12.x.  unit can also be
				-- nil on some refreshes, or (defensively) a secret string we must not
				-- pattern-match — skip all of those before ElvUI touches the API.
				if unit ~= nil and (issecretvalue(unit) or not unit:find("^nameplate")) then
					return
				end
				return orig(self, event, unit, ...)
			end
			return true
		end

		if not InstallNameplateTokenGuard() then
			-- Module not ready yet: retry a couple of frames later, and once more on
			-- PLAYER_ENTERING_WORLD, by when the NamePlates module is guaranteed to exist.
			C_Timer.After(0, InstallNameplateTokenGuard) -- luacheck: ignore 113
			C_Timer.After(2, InstallNameplateTokenGuard) -- luacheck: ignore 113
			local npGuardFrame = CreateFrame("Frame")
			npGuardFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			npGuardFrame:SetScript("OnEvent", function(gf)
				if InstallNameplateTokenGuard() then gf:UnregisterEvent("PLAYER_ENTERING_WORLD") end
			end)
		end

		-- ── Boss Banner ──────────────────────────────────────────────
		for _, name in ipairs(BOSS_BANNER_FRAMES) do
			pcall(HookBossBannerFrame, name)
		end

		HookTalentCastBar()

		-- ── WQ Popup ─────────────────────────────────────────────────
		-- NOTE: Do NOT use hooksecurefunc on C_QuestLog.AddWorldQuestWatch,
		-- C_SuperTrack.SetSuperTrackedQuestID/SetSuperTrackedContent,
		-- QuestUtil.TrackWorldQuest, or C_ContentTracking.SetTrackedContent.
		-- These functions are called inside MapCanvas's secureexecuterange.
		-- Any addon hook that runs inside secureexecuterange taints the
		-- execution context, causing all subsequent protected function calls
		-- (e.g. Button:SetPassThroughButtons) to fail with ADDON_ACTION_BLOCKED,
		-- and C function return values to become tainted (MoneyFrame arithmetic,
		-- UIWidget textHeight, LayoutFrame comparison errors).
		-- The event-based approach below handles all the same triggers safely,
		-- since event handlers fire in a separate processing pass.
		local wqEventFrame = CreateFrame("Frame")
		wqEventFrame:RegisterEvent("ZONE_CHANGED")
		wqEventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		wqEventFrame:RegisterEvent("ZONE_CHANGED_INDOORS")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "QUEST_WATCH_LIST_CHANGED")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "TRACKED_QUEST_LIST_CHANGED")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "SUPER_TRACKED_QUEST_CHANGED")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "SUPER_TRACKING_CHANGED")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "CONTENT_TRACKING_UPDATE")
		-- BUG (fixed): AREA_POIS_UPDATED/QUEST_POI_UPDATE were registered as extra
		-- triggers since this feature's very first version, but they fire on ANY
		-- area-POI/quest-POI data refresh - which happens constantly while the big
		-- world map is actually open and being used (panning, zooming, other pins
		-- updating), not just when Blizzard auto-tracks a WQ. Confirmed via source
		-- (Blizzard_QuestSuperTracking.lua): the real "something got auto-tracked"
		-- signal is SUPER_TRACKING_CHANGED, already registered above - these two
		-- never carried unique signal, only extra volume. Every extra firing
		-- restarts WQStartTicker, which calls the taint-risky ClearSuperTrack() up
		-- to 4 more times (see that function's own comment) - reported 2026-09-03:
		-- "can't click on WQ, can't click on quests on the side, some WQ icons
		-- stuck on the top left of screen when I close [the map]", i.e. the
		-- pin-pool taint this ticker's own comments already flagged as a risk,
		-- triggered by ordinary map browsing. Removed both registrations entirely
		-- - the remaining triggers already cover every case that actually signals
		-- a real tracking change, at zone-transition-scale frequency instead of a
		-- while-the-map-is-open one.
		wqEventFrame:SetScript("OnEvent", function(_, event, questID)
			if not IsWQPopupEnabled() then return end
			-- Always defer ClearSuperTrack via C_Timer.After(0) so it runs in a fresh
			-- execution frame. Calling C_SuperTrack.ClearSuperTracked* synchronously
			-- inside an event handler can propagate taint into the CallbackRegistry chain
			-- that feeds RefreshAllData/AddWorldQuest (secureexecuterange), causing
			-- ADDON_ACTION_BLOCKED on SetPassThroughButtons and cascading LayoutFrame errors.
			if
				event == "ZONE_CHANGED"
				or event == "ZONE_CHANGED_NEW_AREA"
				or event == "ZONE_CHANGED_INDOORS"
			then
				C_Timer.After(0, PurgeWQWatches)
				WQStartTicker()
			elseif event == "QUEST_WATCH_LIST_CHANGED" or event == "TRACKED_QUEST_LIST_CHANGED" then
				C_Timer.After(0, PurgeWQWatches)
				WQStartTicker()
			elseif event == "SUPER_TRACKING_CHANGED" or event == "CONTENT_TRACKING_UPDATE" then
				C_Timer.After(0, PurgeWQWatches)
				WQStartTicker()
			else
				local qid = questID or GetTrackedQuestID()
				if IsWorldQuest(qid) then
					C_Timer.After(0, PurgeWQWatches)
					WQStartTicker()
				end
			end
		end)

		-- ── Event Toast ──────────────────────────────────────────────
		local toastEventFrame = CreateFrame("Frame")
		toastEventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		toastEventFrame:SetScript("OnEvent", function()
			local ok, err = pcall(ApplyEventToast)
			if not ok then
				VT:DebugPrint(
					"blizzardTweaks",
					"|cffff0000ValuTools BlizzardTweaks:|r " .. tostring(err)
				)
			end
		end)
		C_Timer.After(2, function() pcall(ApplyEventToast) end)

		-- ── FCT ──────────────────────────────────────────────────────
		-- ── InfoPanel Above ──────────────────────────────────────────
		do
			local UF = E:GetModule("UnitFrames")
			hooksecurefunc(UF, "Configure_InfoPanel", function(self, frame)
				if not frame.USE_INFO_PANEL then return end

				-- Install per-frame hooks once to keep our layout stable against ElvUI resets.
				if frame.mover and not frame.vtMoverSizeHooked then
					frame.vtMoverSizeHooked = true
					hooksecurefunc(frame.mover, "SetSize", function(mover, _, _)
						-- Re-extend if ElvUI resets the mover to natural height.
						-- Use frame:GetHeight() as the authoritative natural mover height
						-- so we never accumulate rounding errors from repeated add/subtract.
						if not frame.vtIPAdjusted then return end
						local db3 = GetDB()
						if not (db3 and db3.infoPanelAbove) then return end
						local h3 = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height)
							or 20
						local extraH3 = h3 + UF.SPACING * 3
						local targetH = frame:GetHeight() + extraH3
						if mover:GetHeight() >= targetH - 1 then return end
						mover:SetHeight(targetH)
						frame:ClearAllPoints()
						frame:SetPoint("TOPLEFT", mover, "TOPLEFT", 0, -extraH3)
					end)
				end
				if not frame.vtFramePointHooked then
					frame.vtFramePointHooked = true
					local hookRunning = false
					hooksecurefunc(frame, "SetPoint", function(_, _, relTo, _, _, y)
						if hookRunning then return end
						if not frame.vtIPAdjusted then return end
						local db4 = GetDB()
						if not (db4 and db4.infoPanelAbove) then return end
						if relTo == frame.mover and (y == nil or y == 0) then
							local h4 = (
								frame.db
								and frame.db.infoPanel
								and frame.db.infoPanel.height
							) or 20
							local extraH4 = h4 + UF.SPACING * 3
							hookRunning = true
							frame:ClearAllPoints()
							frame:SetPoint("TOPLEFT", frame.mover, "TOPLEFT", 0, -extraH4)
							hookRunning = false
						end
					end)
				end

				local db = GetDB()
				if db and db.infoPanelAbove then
					local TRIPLE_SPACING = UF.SPACING * 3
					local refBar = (frame.Health and frame.Health.backdrop) or frame
					local h = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height) or 20
					frame.InfoPanel:ClearAllPoints()
					if frame.ORIENTATION == "RIGHT" and frame.unitframeType ~= "arena" then
						frame.InfoPanel:SetPoint(
							"BOTTOMRIGHT",
							refBar,
							"TOPRIGHT",
							-UF.BORDER,
							TRIPLE_SPACING
						)
						frame.InfoPanel:SetPoint(
							"TOPLEFT",
							refBar,
							"TOPLEFT",
							UF.BORDER,
							TRIPLE_SPACING + h
						)
					else
						frame.InfoPanel:SetPoint(
							"BOTTOMLEFT",
							refBar,
							"TOPLEFT",
							UF.BORDER,
							TRIPLE_SPACING
						)
						frame.InfoPanel:SetPoint(
							"TOPRIGHT",
							refBar,
							"TOPRIGHT",
							-UF.BORDER,
							TRIPLE_SPACING + h
						)
					end
					frame.InfoPanel:SetFrameLevel(frame:GetFrameLevel() + 15)
				end

				-- ALL mover logic is deferred so it runs after ElvUI's full layout pass.
				-- frame:GetHeight() is always the natural frame (and mover) height; no
				-- need to track a "previous extra" value.
				if frame.mover then
					C_Timer.After(0, function()
						if not frame.mover then return end
						local db2 = GetDB()
						local h2 = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height)
							or 20
						local extraH = h2 + UF.SPACING * 3
						if db2 and db2.infoPanelAbove then
							frame.vtIPAdjusted = true
							frame:ClearAllPoints()
							frame:SetPoint("TOPLEFT", frame.mover, "TOPLEFT", 0, -extraH)
							frame.mover:SetHeight(frame:GetHeight() + extraH)
						elseif frame.vtIPAdjusted then
							frame.vtIPAdjusted = nil
							frame:ClearAllPoints()
							frame:SetPoint("TOPLEFT", frame.mover, "TOPLEFT", 0, 0)
							frame.mover:SetHeight(frame:GetHeight())
						end
					end)
				end
			end)
		end

		-- ── Nameplate non-target alpha ────────────────────────────────
		-- Non-targeted nameplates are dimmed.  Exception: any non-targeted NPC
		-- that is currently casting (UnitCastingInfo / UnitChannelInfo ~= nil)
		-- is shown at full opacity and dims again when the cast finishes.
		--
		-- ElvUI 16 removed NP:PlateFade (the ~1s fade-in on NAME_PLATE_UNIT_ADDED
		-- that used to overwrite our alpha), so a plain SetAlpha after the add sticks.
		-- Frame-reference equality avoids all tainted-value comparisons.
		-- Cast ~= nil checks use the safe "existence only" form.
		do
			local function GetTargetUF()
				if not UnitExists("target") then return nil end
				local ok, tp = pcall(C_NamePlate.GetNamePlateForUnit, "target") -- luacheck: ignore 113
				return ok and tp and tp.unitFrame or nil
			end

			local function IsUnitCasting(unit)
				if not unit then return false end
				local ok1, name1 = pcall(UnitCastingInfo, unit)
				if ok1 and name1 ~= nil then return true end
				local ok2, name2 = pcall(UnitChannelInfo, unit)
				if ok2 and name2 ~= nil then return true end
				return false
			end

			local function GetDesiredAlphaForUF(uf)
				local db = GetDB()
				if not (db and db.nameplateNTEnable) then return 1 end
				if not UnitExists("target") then return 1 end
				local targetUF = GetTargetUF()
				if not targetUF or uf == targetUF then return 1 end
				-- Exception: non-targeted NPC that is currently casting -> full alpha
				if IsUnitCasting(uf.unit) then return 1 end
				return db.nameplateNTAlpha or 0.6
			end

			-- Set alpha on the oUF frame and patch any active FadeObject
			-- so ElvUI's fade animation also converges to our value.
			local function ApplyAlphaToUF(uf, alpha)
				if not uf then return end
				pcall(uf.SetAlpha, uf, alpha)
				local fo = uf.FadeObject
				if fo and fo.endAlpha and fo.endAlpha ~= alpha then
					fo.endAlpha = alpha
					fo.diffAlpha = alpha - (fo.startAlpha or 0)
				end
			end

			local function UpdateAllNameplates()
				for i = 1, 40 do
					local unit = "nameplate" .. i
					if UnitExists(unit) then
						local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
						if ok and plate and plate.unitFrame then
							ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame))
						end
					end
				end
			end

			local function ResetAllNameplates()
				for i = 1, 40 do
					local unit = "nameplate" .. i
					if UnitExists(unit) then
						local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
						if ok and plate and plate.unitFrame then
							ApplyAlphaToUF(plate.unitFrame, 1)
						end
					end
				end
			end

			VT._NPUpdateAlpha = UpdateAllNameplates
			VT._NPResetAlpha = ResetAllNameplates

			local npEventFrame = CreateFrame("Frame")
			npEventFrame:RegisterEvent("PLAYER_TARGET_CHANGED")
			npEventFrame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
			npEventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			npEventFrame:SetScript("OnEvent", function(_, event, unit)
				local db = GetDB()
				if not (db and db.nameplateNTEnable) then return end
				if event == "NAME_PLATE_UNIT_ADDED" then
					C_Timer.After(0, function()
						if not UnitExists(unit) then return end -- luacheck: ignore 113
						local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
						if ok and plate and plate.unitFrame then
							ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame))
						end
					end)
				else
					C_Timer.After(0, UpdateAllNameplates)
				end
			end)

			-- Cast start/stop events for nameplate units so dimming updates
			-- immediately when an NPC begins or finishes casting.
			do
				local castFrame = CreateFrame("Frame")
				local CAST_EVENTS = {
					"UNIT_SPELLCAST_START",
					"UNIT_SPELLCAST_STOP",
					"UNIT_SPELLCAST_FAILED",
					"UNIT_SPELLCAST_INTERRUPTED",
					"UNIT_SPELLCAST_CHANNEL_START",
					"UNIT_SPELLCAST_CHANNEL_STOP",
				}
				for _, ev in ipairs(CAST_EVENTS) do
					for i = 1, 40 do
						castFrame:RegisterUnitEvent(ev, "nameplate" .. i)
					end
				end
				castFrame:SetScript("OnEvent", function(_, _, unit)
					local db = GetDB()
					if not (db and db.nameplateNTEnable) then return end
					if not UnitExists(unit) then return end -- luacheck: ignore 113
					local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
					if ok and plate and plate.unitFrame then
						ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame))
					end
				end)
			end
		end

		-- ── Target/Focus Nameplate Custom Texture ─────────────────────
		-- Give the target and/or focus unit's nameplate health bar a chosen LSM
		-- statusbar texture so it stands out. Cosmetic only — a status-bar
		-- texture never reads the (secret) health value, so no taint.
		--
		-- REWRITTEN (2026-09-06) to add target support (previously focus-only).
		-- NP:Update_StatusBars is the only ElvUI call that re-sets every plate's
		-- health texture after construction, so it is hooked (our write lands
		-- strictly after it). ElvUI 16 removed NP:PostUpdateAllElements and its
		-- oUF nameplate driver captures NP.NAME_PLATE_UNIT_ADDED/REMOVED by value
		-- (SetAddedCallback), so hooksecurefunc on those is a no-op/error - the
		-- per-plate refresh is driven by our own NAME_PLATE_UNIT_* listener below.
		do
			local LSM = E.Libs and E.Libs.LSM
			local styledPlates = {} -- unitFrame -> texture path we last applied, for diffing

			-- ElvUI's normal nameplate statusbar texture (restored on unstyle).
			local function GetElvNPTexture()
				local ok, NP = pcall(E.GetModule, E, "NamePlates", true)
				if ok and NP and NP.db and NP.db.statusbar and LSM then
					local p = LSM:Fetch("statusbar", NP.db.statusbar)
					if p then return p end
				end
				return E.media.normTex
			end

			-- LSM keys for these defaults are registered with color codes, so
			-- match on the plain (stripped) name to find the default key.
			local function ResolveDefaultTexKey(name)
				if not LSM then return "" end
				for key in pairs(LSM:HashTable("statusbar")) do
					local plain = key:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
					if plain == name then return key end
				end
				return ""
			end
			VT._ResolveDefaultFocusTexKey = function() return ResolveDefaultTexKey("Focus") end
			VT._ResolveDefaultTargetTexKey = function() return ResolveDefaultTexKey("Target") end

			-- Target listed first so it wins over focus when both point at the
			-- same plate (you're focused on your own current target).
			local UNITS = {
				{
					unit = "target",
					enableKey = "targetTexEnable",
					textureKey = "targetTexture",
					defaultName = "Target",
				},
				{
					unit = "focus",
					enableKey = "focusTexEnable",
					textureKey = "focusTexture",
					defaultName = "Focus",
				},
			}

			local function GetTexturePathFor(entry)
				if not LSM then return nil end
				local db = GetDB()
				local key = db and db[entry.textureKey]
				if not key or key == "" then key = ResolveDefaultTexKey(entry.defaultName) end
				if not key or key == "" then return nil end
				return LSM:Fetch("statusbar", key)
			end

			local function SetUFTexture(uf, path)
				if not (uf and uf.Health and path) then return end
				if uf.IsForbidden and uf:IsForbidden() then return end
				if uf.Health.IsForbidden and uf.Health:IsForbidden() then return end
				pcall(uf.Health.SetStatusBarTexture, uf.Health, path)
			end

			-- BUG (fixed 2026-09-07): CONFIRMED via live BugSack - repeated
			-- CompactUnitFrame errors ("forbidden object", "cannot be indexed with
			-- secret keys", bad UnitShouldDisplayName args) all traced back to the
			-- SAME nameplate object every time (namePlateFrame=ForbiddenNamePlate1).
			-- "Forbidden" nameplates are a REAL Blizzard mechanic (certain units in
			-- M+/raid content get a genuinely addon-inaccessible nameplate, by
			-- design) - this function never checked for that before handing the
			-- unitFrame to SetUFTexture, which then called a method on it. Even
			-- inside pcall, an addon touching a forbidden object's method taints the
			-- execution (this file's own top-level "FORBIDDEN objects are a
			-- stricter, separate protection from secret VALUES" section already
			-- documents this) - and since target/focus texture re-applies on EVERY
			-- nameplate refresh, this fired constantly for as long as that unit
			-- stayed targeted/focused, matching the reported growing error counts
			-- exactly. Root cause was a missing IsForbidden() guard, not a taint
			-- mechanism needing a broader fix.
			local function GetUFForUnit(unit)
				if not UnitExists(unit) then return nil end
				local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
				if not (ok and plate and plate.unitFrame and plate.unitFrame.Health) then
					return nil
				end
				local uf = plate.unitFrame
				if uf.IsForbidden and uf:IsForbidden() then return nil end
				if uf.Health.IsForbidden and uf.Health:IsForbidden() then return nil end
				return uf
			end

			local function ApplyAllTextures()
				local db = GetDB()

				local desired = {} -- unitFrame -> texture path this pass wants
				for _, entry in ipairs(UNITS) do
					if db and db[entry.enableKey] then
						local uf = GetUFForUnit(entry.unit)
						if uf and not desired[uf] then desired[uf] = GetTexturePathFor(entry) end
					end
				end

				-- Restore plates that are no longer special.
				for uf in pairs(styledPlates) do
					if not desired[uf] then
						SetUFTexture(uf, GetElvNPTexture())
						styledPlates[uf] = nil
					end
				end

				-- Apply new or changed textures.
				for uf, path in pairs(desired) do
					if styledPlates[uf] ~= path then
						SetUFTexture(uf, path)
						styledPlates[uf] = path
					end
				end
			end
			VT._ApplyNameplateTextures = ApplyAllTextures

			local function InstallNameplateTextureHooks()
				local ok, NP = pcall(E.GetModule, E, "NamePlates", true)
				if not ok or not NP then return false end
				if NP._vtTextureHooked then return true end
				NP._vtTextureHooked = true -- luacheck: ignore 122

				hooksecurefunc(NP, "Update_StatusBars", function()
					wipe(styledPlates)
					ApplyAllTextures()
				end)
				return true
			end

			-- ElvUI only sets a plate's health texture at construction and in
			-- Update_StatusBars, never on add/remove/selection, so our own listeners
			-- can't race it. Add/remove is deferred one frame so GetNamePlateForUnit
			-- and the "target"/"focus" tokens have settled; the reconcile in
			-- ApplyAllTextures restores any pooled plate that stopped being special.
			local applyQueued = false
			local function QueueApplyAllTextures()
				if applyQueued then return end
				applyQueued = true
				C_Timer.After(0, function()
					applyQueued = false
					ApplyAllTextures()
				end)
			end

			local ev = CreateFrame("Frame")
			ev:RegisterEvent("PLAYER_TARGET_CHANGED")
			ev:RegisterEvent("PLAYER_FOCUS_CHANGED")
			ev:RegisterEvent("PLAYER_ENTERING_WORLD")
			ev:RegisterEvent("NAME_PLATE_UNIT_ADDED")
			ev:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
			ev:SetScript("OnEvent", function(_, event)
				if event == "NAME_PLATE_UNIT_ADDED" or event == "NAME_PLATE_UNIT_REMOVED" then
					QueueApplyAllTextures()
					return
				end
				-- NamePlates module may not exist yet at our init(); retry the hook
				-- install on PLAYER_ENTERING_WORLD too, matching this addon's
				-- established pattern for "global not there yet" races.
				if event == "PLAYER_ENTERING_WORLD" then InstallNameplateTextureHooks() end
				ApplyAllTextures()
			end)
			InstallNameplateTextureHooks()
		end

		-- ── M+ End-of-Run Banner ────────────────────────────────────
		-- Must be set up BEFORE a key ever completes - unlike the old reactive
		-- SetAlpha(0) approach, unregistering the trigger event only works if
		-- it happens before CHALLENGE_MODE_COMPLETED actually fires. Retry
		-- until ChallengeModeCompleteBanner (part of the lazily-loaded
		-- Blizzard_ChallengesUI) actually exists.
		--
		-- WrapChallengeBannerBootstrap() targets a DIFFERENT, eagerly-loaded
		-- global (Blizzard_ChallengesUI_Bootstrap.lua's own bootstrap stub) -
		-- it should already exist well before ApplyMPlusBannerEventState()'s
		-- own target does, but both are retried from the same guard for
		-- simplicity; neither retry point costs anything once the other has
		-- already succeeded (each checks its own idempotent guard first).
		local mplusBannerReady = ApplyMPlusBannerEventState()
		local mplusBootstrapReady = WrapChallengeBannerBootstrap()
		if not (mplusBannerReady and mplusBootstrapReady) then
			local function RetryMPlusBannerSetup()
				ApplyMPlusBannerEventState()
				WrapChallengeBannerBootstrap()
			end
			C_Timer.After(0, RetryMPlusBannerSetup) -- luacheck: ignore 113
			C_Timer.After(2, RetryMPlusBannerSetup) -- luacheck: ignore 113
			local mplusGuardFrame = CreateFrame("Frame")
			mplusGuardFrame:RegisterEvent("ADDON_LOADED")
			mplusGuardFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			mplusGuardFrame:SetScript("OnEvent", function(gf, event, addonName)
				if event == "ADDON_LOADED" and addonName ~= "Blizzard_ChallengesUI" then return end
				if ApplyMPlusBannerEventState() and WrapChallengeBannerBootstrap() then
					gf:UnregisterEvent("ADDON_LOADED")
					gf:UnregisterEvent("PLAYER_ENTERING_WORLD")
				end
			end)
		end

		-- ── Late-bind: run an initial purge after world enters ───────
		-- Also hook ObjectiveTrackerTopBannerFrame:OnShow directly — this fires in a
		-- non-secure context (objective tracker animation callback), so no taint risk.
		-- Hooking OnShow is more reliable than any zone/tracking event since entering
		-- a WQ area in-place does not always fire zone or super-track events in 12.x.
		--
		-- CONFIRMED STILL BROKEN in-game even after removing the ticker's redundant
		-- copy of this call (see git history): this hook's OWN StopBanner()/Hide()
		-- call is itself enough to cause the same
		-- Blizzard_BonusObjectiveTracker.lua "container==nil" error (~670x), not just
		-- the ticker's repetition of it. ObjectiveTrackerTopBannerFrame is managed as
		-- a "module" inside Blizzard's generic objective-tracker container framework
		-- (moduleToContainerMap/containers/poolCollection, visible in the error's
		-- locals) - Hide()/StopBanner() called from OUTSIDE that framework's own
		-- control flow desyncs its bookkeeping, exactly like this project's own
		-- UIWidgetBelowMinimapFrame lesson (hiding it directly tainted Blizzard's
		-- UIWidget layout system, 600+ LayoutFrame.lua errors - see this file's
		-- comment near UIWidgetBelowMinimapFrame). "Fires in a non-secure context" is
		-- about taint safety, not about container-bookkeeping safety - a different
		-- hazard, and the one that matters here.
		--
		-- Fix: never call Hide()/StopBanner() on this frame at all. SetAlpha(0)
		-- suppresses it visually without ever entering Blizzard's Show/Hide lifecycle,
		-- so the container framework's own bookkeeping is never touched.
		local lateFrame = CreateFrame("Frame")
		lateFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		lateFrame:SetScript("OnEvent", function()
			if IsWQPopupEnabled() then C_Timer.After(2, PurgeWQWatches) end
			C_Timer.After(1, function()
				local banner = _G["ObjectiveTrackerTopBannerFrame"]
				if banner and not banner.vtWQHooked then
					banner.vtWQHooked = true -- luacheck: ignore 122
					-- ATTEMPT 4 (REMOVED, CONFIRMED INEFFECTIVE, 2026-08-17): hooked SetAlpha
					-- itself, on the theory that hooksecurefunc runs synchronously right after
					-- the ORIGINAL call regardless of caller, so it would catch the native
					-- animation's own writes without ever touching Play/Stop/lifecycle. Retest
					-- showed the identical alpha curve (0.97 -> 0.76 -> 0.38 at t=1.8-2.0) as
					-- every run WITHOUT the hook - conclusive evidence hooksecurefunc never
					-- intercepted the animation's writes at all. Blizzard's native animation
					-- engine almost certainly sets alpha through a C-side path that doesn't
					-- route through the addon-visible SetAlpha Lua method, so there was
					-- nothing there to hook. Confirmed NOT a regression this time (user: quest
					-- still showed in the tracker correctly, just the animation stayed
					-- visible) - removed as dead code rather than left as inert cruft.
					--
					-- Both non-invasive approaches (racing alpha via OnUpdate, hooking SetAlpha
					-- directly) are now exhausted. The one approach that DID work visually
					-- (Stop()'ing SlideAnim, Attempt 3) broke the add-to-tracker step. No
					-- further attempt should touch this frame's animation, position, or
					-- lifecycle without a way to verify the tracker still works afterward -
					-- see the WQStartAlphaDriver comment for the full history. Current state:
					-- SetAlpha(0) reassertion only, popup itself suppressed, a brief ~0.2-0.4s
					-- flicker during the transition accepted as an open, low-priority issue.
					banner:HookScript("OnShow", function(self)
						-- pcall-wrapped per this file's own established rule: any hook body
						-- running inside a Blizzard update/container-framework chain should
						-- be, since an uncaught error here doesn't just fail quietly - it can
						-- taint the rest of that execution tick for unrelated Blizzard code
						-- (confirmed elsewhere in this codebase - see CooldownManagerSkin's
						-- External Defensives bug, which this hook was flagged as missing the
						-- guard for while investigating a collateral-damage regression here).
						local ok, err = pcall(function()
							if not IsWQPopupEnabled() then return end
							self:SetAlpha(0)
							-- CONFIRMED in-game via live tracer (2026-08-16): a one-time SetAlpha(0)
							-- here is not enough - something re-shows the banner (alpha back to 1)
							-- within 0.5s. wqBannerFrame + WQStartTicker's re-assertion (see that
							-- ticker's own comment) is what actually keeps it suppressed.
							wqBannerFrame = self
							-- BUG (fixed): used to be `if not wqActiveTicker then WQStartTicker() end`
							-- - if an earlier event (SUPER_TRACKING_CHANGED etc.) already started a
							-- ticker/alpha-driver before the banner actually became visible, that
							-- guard skipped restarting them here, leaving the reassertion deadline
							-- anchored to the EARLIER event instead of to the moment the banner (and
							-- whatever animation plays on it) actually starts. WQStartTicker() already
							-- calls WQStopTicker() internally, so calling it unconditionally on every
							-- OnShow is safe and just resets both windows to when the animation
							-- actually begins.
							WQStartTicker()
						end)
						if not ok then
							VT:DebugPrint(
								"blizzardTweaks",
								"|cffff0000VT BlizzardTweaks (WQ popup):|r " .. tostring(err)
							)
						end
					end)
				end
			end)
		end)
	end,

	options = function(args)
		if not (args.tweaks and args.tweaks.args) then return end
		args.tweaks.args.blizzardTweaks = {
			order = 2,
			type = "group",
			name = "Blizzard",
			args = {
				header = { order = 0, type = "header", name = "Blizzard UI Tweaks" },
				desc = {
					order = 1,
					type = "description",
					name = "Hide or suppress various built-in Blizzard UI elements.\n",
				},

				-- ── Boss Banner ──────────────────────────────────────
				bossBannerHeader = { order = 10, type = "header", name = "Boss Banner" },
				bossBannerDesc = {
					order = 11,
					type = "description",
					name = "Hide the animated banner shown after a boss is defeated.\n",
				},
				bossBanner = {
					order = 12,
					type = "toggle",
					name = "Hide Boss Banner",
					get = function() return E.db.ValuTools.blizzardTweaks.bossBanner end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.bossBanner = v
						SetBossBannerEventsRegistered(not v)
					end,
				},
				mPlusBanner = {
					order = 13,
					type = "toggle",
					name = "Hide M+ End Banner",
					desc = "Hide the Blizzard portrait/score splash shown at the end of a Mythic+ run.",
					get = function() return E.db.ValuTools.blizzardTweaks.mPlusBanner end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.mPlusBanner = v
						SetMPlusBannerEventsRegistered(not v)
					end,
				},

				-- ── WQ Popup ─────────────────────────────────────────
				wqHeader = { order = 20, type = "header", name = "World Quest Popup" },
				wqDesc = {
					order = 21,
					type = "description",
					name = "Suppress the auto-tracking popup and super-track that appears when entering a world quest area.\n",
				},
				wqPopup = {
					order = 22,
					type = "toggle",
					name = "Hide WQ Popup",
					desc = "Prevent world quests from being auto-tracked when you enter their area.",
					get = function() return E.db.ValuTools.blizzardTweaks.wqPopup end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.wqPopup = v
						if not v then WQStopTicker() end
					end,
				},

				-- ── Event Toast ──────────────────────────────────────
				toastHeader = { order = 30, type = "header", name = "Event Toasts" },
				toastDesc = {
					order = 31,
					type = "description",
					name = "Suppress event toast notifications (level-up, XP milestones, quest completion banners, etc.).\n",
				},
				eventToast = {
					order = 32,
					type = "toggle",
					name = "Hide Event Toasts",
					get = function() return E.db.ValuTools.blizzardTweaks.eventToast end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.eventToast = v
						if v then pcall(ApplyEventToast) end
					end,
				},

				-- ── Spec / Talent Change Bar ─────────────────────────
				talentCastBarHeader = VT:OptHeader("Spec / Talent Change Bar", 35),
				talentCastBar = VT:OptToggle(
					"Hide Spec Change Bar",
					"Hide the extra cast bar Blizzard shows over the talent window while you change "
						.. "specialization or apply talents. Your own cast bar still shows it.",
					36,
					function() return E.db.ValuTools.blizzardTweaks.talentCastBar end,
					function(_, v) E.db.ValuTools.blizzardTweaks.talentCastBar = v end
				),

				-- ── Achievement Bars ─────────────────────────────────
				achievementBarsHeader = VT:OptHeader("Achievement Window", 45),
				flatAchievementBars = VT:OptToggle(
					"Flat Achievement Bars",
					"Remove the gradient ElvUI paints over the achievement window's bars, so they "
						.. "show your ElvUI texture. Needs ElvUI's Achievements skin.",
					46,
					function() return E.db.ValuTools.blizzardTweaks.flatAchievementBars end,
					function(_, v)
						E.db.ValuTools.blizzardTweaks.flatAchievementBars = v
						UpdateAchievementBars()
					end
				),

				-- ── InfoPanel Above ──────────────────────────────────────
				infoPanelHeader = { order = 50, type = "header", name = "Unit Frame Info Panel" },
				infoPanelDesc = {
					order = 51,
					type = "description",
					name = "Reanchor the Info Panel above the health bar instead of below it. "
						.. "Applies to all unit frames that have Info Panel enabled. Requires /reload to take effect.\n",
				},
				infoPanelAbove = {
					order = 52,
					type = "toggle",
					name = "Info Panel Above Frame",
					desc = "Move the Info Panel to sit above the health bar instead of below.",
					get = function() return E.db.ValuTools.blizzardTweaks.infoPanelAbove end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.infoPanelAbove = v
						local UF = E:GetModule("UnitFrames")
						C_Timer.After(0, function() pcall(UF.Update_AllFrames, UF) end)
					end,
				},

				-- ── Nameplate Non-Target Alpha ───────────────────────────
				-- ── Target/Focus Nameplate Texture (rendered after Enemy Nameplates via order) ──
				targetTexHeader = { order = 70, type = "header", name = "Target Nameplate" },
				targetTexDesc = {
					order = 71,
					type = "description",
					name = "Give your current target's nameplate health bar a custom texture so it stands out.\n",
				},
				targetTexEnable = {
					order = 72,
					type = "toggle",
					name = "Custom Target Texture",
					desc = "Apply a chosen status bar texture to the target unit's nameplate health bar.",
					get = function() return E.db.ValuTools.blizzardTweaks.targetTexEnable end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.targetTexEnable = v
						pcall(VT._ApplyNameplateTextures)
					end,
				},
				targetTexture = {
					order = 73,
					type = "select",
					name = "Target Texture",
					desc = 'Status bar texture for the target nameplate. Defaults to the texture named "Target".',
					dialogControl = "LSM30_Statusbar",
					disabled = function() return not E.db.ValuTools.blizzardTweaks.targetTexEnable end,
					values = function()
						local LSM = E.Libs and E.Libs.LSM
						return LSM and LSM:HashTable("statusbar") or {}
					end,
					get = function()
						local v = E.db.ValuTools.blizzardTweaks.targetTexture
						if v and v ~= "" then return v end
						return (VT._ResolveDefaultTargetTexKey and VT._ResolveDefaultTargetTexKey())
							or ""
					end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.targetTexture = v
						pcall(VT._ApplyNameplateTextures)
					end,
				},
				focusTexHeader = { order = 74, type = "header", name = "Focus Nameplate" },
				focusTexDesc = {
					order = 75,
					type = "description",
					name = "Give the focus target's nameplate health bar a custom texture so it stands out.\n",
				},
				focusTexEnable = {
					order = 76,
					type = "toggle",
					name = "Custom Focus Texture",
					desc = "Apply a chosen status bar texture to the focus unit's nameplate health bar.",
					get = function() return E.db.ValuTools.blizzardTweaks.focusTexEnable end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.focusTexEnable = v
						pcall(VT._ApplyNameplateTextures)
					end,
				},
				focusTexture = {
					order = 77,
					type = "select",
					name = "Focus Texture",
					desc = 'Status bar texture for the focus nameplate. Defaults to the texture named "Focus".',
					dialogControl = "LSM30_Statusbar",
					disabled = function() return not E.db.ValuTools.blizzardTweaks.focusTexEnable end,
					values = function()
						local LSM = E.Libs and E.Libs.LSM
						return LSM and LSM:HashTable("statusbar") or {}
					end,
					get = function()
						local v = E.db.ValuTools.blizzardTweaks.focusTexture
						if v and v ~= "" then return v end
						return (VT._ResolveDefaultFocusTexKey and VT._ResolveDefaultFocusTexKey())
							or ""
					end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.focusTexture = v
						pcall(VT._ApplyNameplateTextures)
					end,
				},
				npHeader = { order = 60, type = "header", name = "Enemy Nameplates" },
				npDesc = {
					order = 61,
					type = "description",
					name = "Reduce opacity of non-targeted nameplates when you have a target selected.\n",
				},
				nameplateNTEnable = {
					order = 62,
					type = "toggle",
					name = "Non-Target Transparency",
					desc = "Dim non-targeted enemy nameplates.",
					get = function() return E.db.ValuTools.blizzardTweaks.nameplateNTEnable end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.nameplateNTEnable = v
						if v then
							pcall(VT._NPUpdateAlpha)
						else
							pcall(VT._NPResetAlpha)
						end
					end,
				},
				nameplateNTAlpha = {
					order = 63,
					type = "range",
					name = "Non-Target Alpha",
					desc = "Opacity for non-targeted enemy nameplates (0 = invisible, 1 = full).",
					min = 0.1,
					max = 0.95,
					step = 0.05,
					get = function() return E.db.ValuTools.blizzardTweaks.nameplateNTAlpha or 0.6 end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.nameplateNTAlpha = v
						pcall(VT._NPUpdateAlpha)
					end,
				},
			},
		}
	end,
})
