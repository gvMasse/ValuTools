local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.blizzardTweaks = {
	bossBanner = false,
	mPlusBanner = false,
	wqPopup = false,
	eventToast = false,
	infoPanelAbove = false,
	nameplateNTEnable = false,
	nameplateNTAlpha = 0.6,
	focusTexEnable = false,
	focusTexture = "", -- LSM statusbar key; empty = default to the texture named "Focus"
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

local function HookBossBannerFrame(frameName)
	local frame = _G[frameName]
	if not frame then return end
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
local MPLUS_BANNER_FRAMES = {
	"ChallengeModeDungeonCompleteFrame",
	"ChallengeModeBannerFrame",
}

local function IsMPlusBannerEnabled()
	local db = GetDB()
	return db and db.mPlusBanner
end

local function TryHideMPlusBanner()
	if not IsMPlusBannerEnabled() then return end
	for _, name in ipairs(MPLUS_BANNER_FRAMES) do
		local frame = _G[name]
		if frame then
			if not frame.vtMPlusBannerHooked then
				frame:HookScript("OnShow", function(self)
					if IsMPlusBannerEnabled() then self:Hide() end
				end)
				frame.vtMPlusBannerHooked = true -- luacheck: ignore 122
			end
			if frame:IsShown() then frame:Hide() end
		end
	end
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
	-- ATTEMPT (WRONG, extending the window to 5s): live tracer showed the same
	-- alpha break at the same t=1.8 regardless of a 2s or 5s deadline - the
	-- deadline was never the actual constraint.
	--
	-- ATTEMPT 2 (REVERTED, CONFIRMED WORSE): the tracer's slide= sampling showed
	-- self.SlideAnim flips to IsPlaying()=true at t=1.1, ~0.7s before alpha broke
	-- free at t=1.8, so this driver was changed to Stop() SlideAnim the moment it
	-- was caught playing. On retest that DID fully suppress the visible animation
	-- (alpha held at 0 for the entire 8s trace, slide never observed true) - but
	-- the user then reported the world quest never appeared in the tracker list at
	-- all. REVERTED: this is exactly the failure mode this file's own WQ Popup
	-- ticker section already warns about for this specific frame -
	-- ObjectiveTrackerTopBannerFrame is managed as a "module" inside Blizzard's
	-- generic objective-tracker container framework, and reaching into its
	-- lifecycle from OUTSIDE that framework's own control flow desyncs its
	-- bookkeeping regardless of taint (the established lesson was about
	-- Hide()/StopBanner(); stopping its own AnimationGroup mid-play is the same
	-- class of interference, most likely because the actual "add quest to
	-- tracker" step is wired to this animation's OnFinished callback, which
	-- Stop() does not reliably fire). A broken tracker is a strictly worse
	-- outcome than a visible cosmetic animation - back to SetAlpha(0) only.
	--
	-- STATUS: unresolved. SetAlpha(0) alone reliably suppresses the popup itself
	-- and holds through most of the transition, but per the first live tracer, can
	-- still lose the per-frame write race against the native animation for a
	-- brief window once it starts playing (previously observed breaking free
	-- around t=1.8, settling somewhere past t=2.0). That residual flicker is the
	-- accepted tradeoff for not breaking the actual quest-tracking functionality.
	-- Do not attempt to touch SlideAnim (or any animation on this frame) again
	-- without a way to confirm the add-to-tracker step still completes.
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

-- TEMPORARY LIVE TRACER (2026-08-16) - the per-frame alpha reassertion above did
-- NOT resolve the "banner flies to tracker" animation per user retest, which
-- weakens the "continuous native alpha drive" hypothesis and strengthens the
-- alternative a prior debugger-agent investigation flagged as lower-confidence: a
-- SEPARATE frame/effect Blizzard creates for the transition, untouched by anything
-- that only ever targets ObjectiveTrackerTopBannerFrame's own alpha. Modeled
-- directly on that investigation's own proposed tracer design. Remove once
-- root-caused.
local function SafeNum(ok, v)
	if not ok or v == nil then return "?" end
	if issecretvalue and issecretvalue(v) then return "<secret>" end
	return tostring(v)
end

local function WQTraceAnimation(self)
	print("|cff00ccffVT WQTrace:|r OnShow fired, starting trace")

	-- 1. Animation-object probe: which named AnimationGroup children exist and are playing.
	for _, key in ipairs({
		"AddAnim",
		"Anim",
		"Animation",
		"FlyAnim",
		"FlyInAnimation",
		"SlideAnim",
		"MoveAnim",
		"InAnimation",
		"OutAnimation",
		"GlowAnim",
	}) do
		local ag = self[key]
		if ag and ag.IsPlaying then
			local ok, playing = pcall(ag.IsPlaying, ag)
			print("|cff00ccffVT WQTrace:|r banner." .. key .. " exists, playing=" .. SafeNum(ok, playing))
		end
	end

	-- 2. Continuous alpha/position sampler - 0.1s steps for 8s.
	-- CONFIRMED via the first trace run: alpha held rock-solid at 0 through t=1.7,
	-- then jumped to ~0.98 and fell (0.98 -> 0.80 -> 0.44) starting exactly at
	-- t=1.8 - right as the (then-2s) suppression window expired. The alpha driver's
	-- own window was extended to 5s on the strength of that finding (see
	-- WQStartAlphaDriver); this sampler window is extended past that to 8s so the
	-- next run can confirm whether 5s now fully covers the animation, or whether it
	-- still has a tail past that.
	local slideAnim = self.SlideAnim
	local samples = 0
	local sampleTicker
	sampleTicker = C_Timer.NewTicker(0.1, function()
		samples = samples + 1
		if samples > 80 or not self:IsShown() then
			if sampleTicker then sampleTicker:Cancel() end
			return
		end
		local okA, alpha = pcall(self.GetAlpha, self)
		local okC, cx, cy = pcall(self.GetCenter, self)
		local cStr
		if okC and cx ~= nil and cy ~= nil and not (issecretvalue and (issecretvalue(cx) or issecretvalue(cy))) then
			cStr = string.format("%.0f,%.0f", cx, cy)
		else
			cStr = "?"
		end
		local slideStr = ""
		if slideAnim and slideAnim.IsPlaying then
			local okS, playing = pcall(slideAnim.IsPlaying, slideAnim)
			slideStr = " slide=" .. SafeNum(okS, playing)
		end
		print(string.format("|cff00ccffVT WQTrace:|r t=%.1f alpha=%s center=%s%s", samples * 0.1, SafeNum(okA, alpha), cStr, slideStr))
	end)

	-- 3. Separate-frame check: snapshot ObjectiveTrackerFrame's children now, diff ~3s later.
	local tracker = _G.ObjectiveTrackerFrame
	if tracker then
		local before = {}
		for _, child in ipairs({ tracker:GetChildren() }) do
			local okShown, shown = pcall(child.IsShown, child)
			before[child] = okShown and shown
		end
		C_Timer.After(3, function()
			for _, child in ipairs({ tracker:GetChildren() }) do
				if child ~= self and not before[child] then
					local okShown, shown = pcall(child.IsShown, child)
					if okShown and shown then
						local okName, name = pcall(child.GetName, child)
						print("|cff00ccffVT WQTrace:|r new child shown: " .. tostring((okName and name) or child))
					end
				end
			end
		end)
	end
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
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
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
				if unit ~= nil and (issecretvalue(unit) or not unit:find("^nameplate")) then return end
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
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "AREA_POIS_UPDATED")
		pcall(wqEventFrame.RegisterEvent, wqEventFrame, "QUEST_POI_UPDATE")
		wqEventFrame:SetScript("OnEvent", function(_, event, questID)
			if not IsWQPopupEnabled() then return end
			-- Always defer ClearSuperTrack via C_Timer.After(0) so it runs in a fresh
			-- execution frame. Calling C_SuperTrack.ClearSuperTracked* synchronously
			-- inside an event handler can propagate taint into the CallbackRegistry chain
			-- that feeds RefreshAllData/AddWorldQuest (secureexecuterange), causing
			-- ADDON_ACTION_BLOCKED on SetPassThroughButtons and cascading LayoutFrame errors.
			if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED_INDOORS" then
				C_Timer.After(0, PurgeWQWatches)
				WQStartTicker()
			elseif event == "QUEST_WATCH_LIST_CHANGED" or event == "TRACKED_QUEST_LIST_CHANGED" then
				C_Timer.After(0, PurgeWQWatches)
				WQStartTicker()
			elseif event == "SUPER_TRACKING_CHANGED" or event == "CONTENT_TRACKING_UPDATE" or event == "AREA_POIS_UPDATED" then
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
			if not ok then E:Print("|cffff0000ValuTools BlizzardTweaks:|r " .. tostring(err)) end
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
						local h3 = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height) or 20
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
							local h4 = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height) or 20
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
						frame.InfoPanel:SetPoint("BOTTOMRIGHT", refBar, "TOPRIGHT", -UF.BORDER, TRIPLE_SPACING)
						frame.InfoPanel:SetPoint("TOPLEFT", refBar, "TOPLEFT", UF.BORDER, TRIPLE_SPACING + h)
					else
						frame.InfoPanel:SetPoint("BOTTOMLEFT", refBar, "TOPLEFT", UF.BORDER, TRIPLE_SPACING)
						frame.InfoPanel:SetPoint("TOPRIGHT", refBar, "TOPRIGHT", -UF.BORDER, TRIPLE_SPACING + h)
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
						local h2 = (frame.db and frame.db.infoPanel and frame.db.infoPanel.height) or 20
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
		-- Root cause of previous failure: ElvUI UIFrameFade_OnUpdate continuously
		-- calls plate.unitFrame:SetAlpha(endAlpha) for ~1s on NAME_PLATE_UNIT_ADDED.
		-- Fix: hook NP:PlateFade and patch FadeObject.endAlpha before convergence.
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
						if ok and plate and plate.unitFrame then ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame)) end
					end
				end
			end

			local function ResetAllNameplates()
				for i = 1, 40 do
					local unit = "nameplate" .. i
					if UnitExists(unit) then
						local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit) -- luacheck: ignore 113
						if ok and plate and plate.unitFrame then ApplyAlphaToUF(plate.unitFrame, 1) end
					end
				end
			end

			VT._NPUpdateAlpha = UpdateAllNameplates
			VT._NPResetAlpha = ResetAllNameplates

			-- Hook ElvUI's PlateFade so the fade-in animation converges to our alpha.
			C_Timer.After(3, function()
				local ok, NP = pcall(E.GetModule, E, "NamePlates", true) -- luacheck: ignore 113
				if not ok or not (NP and NP.PlateFade) then return end
				hooksecurefunc(NP, "PlateFade", function(_, nameplate, _, _, endAlpha)
					local db = GetDB()
					if not (db and db.nameplateNTEnable) then return end
					if endAlpha ~= 1 then return end
					if not (nameplate and nameplate.FadeObject) then return end
					local targetUF = GetTargetUF()
					if not targetUF or nameplate ~= targetUF then
						-- Respect the casting exception even during fade-in
						if not IsUnitCasting(nameplate.unit) then
							local alpha = db.nameplateNTAlpha or 0.6
							nameplate.FadeObject.endAlpha = alpha
							nameplate.FadeObject.diffAlpha = alpha - (nameplate.FadeObject.startAlpha or 0)
						end
					end
				end)
			end)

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
						if ok and plate and plate.unitFrame then ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame)) end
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
					if ok and plate and plate.unitFrame then ApplyAlphaToUF(plate.unitFrame, GetDesiredAlphaForUF(plate.unitFrame)) end
				end)
			end
		end

		-- ── Focus Nameplate Custom Texture ───────────────────────────
		-- Give the focus unit's nameplate health bar a chosen LSM statusbar
		-- texture so it stands out. Cosmetic only — a status-bar texture never
		-- reads the (secret) health value, so no taint. Re-applied on focus/plate
		-- changes; the previously styled plate is restored so a recycled plate
		-- never keeps the texture on a later unit.
		do
			local LSM = E.Libs and E.Libs.LSM
			local styledUF -- the unitFrame we last applied the focus texture to

			-- ElvUI's normal nameplate statusbar texture (restored on unstyle).
			local function GetElvNPTexture()
				local ok, NP = pcall(E.GetModule, E, "NamePlates", true)
				if ok and NP and NP.db and NP.db.statusbar and LSM then
					local p = LSM:Fetch("statusbar", NP.db.statusbar)
					if p then return p end
				end
				return E.media.normTex
			end

			-- The "Focus" texture is registered with color codes in its LSM key,
			-- so match on the plain (stripped) name to find the default key.
			local function ResolveDefaultFocusTexKey()
				if not LSM then return "" end
				for key in pairs(LSM:HashTable("statusbar")) do
					local plain = key:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
					if plain == "Focus" then return key end
				end
				return ""
			end
			VT._ResolveDefaultFocusTexKey = ResolveDefaultFocusTexKey

			local function GetFocusTexturePath()
				if not LSM then return nil end
				local db = GetDB()
				local key = db and db.focusTexture
				if not key or key == "" then key = ResolveDefaultFocusTexKey() end
				if not key or key == "" then return nil end
				return LSM:Fetch("statusbar", key)
			end

			local function SetUFTexture(uf, path)
				if uf and uf.Health and path then pcall(uf.Health.SetStatusBarTexture, uf.Health, path) end
			end

			local function GetFocusUF()
				if not UnitExists("focus") then return nil end
				local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, "focus") -- luacheck: ignore 113
				if ok and plate and plate.unitFrame and plate.unitFrame.Health then return plate.unitFrame end
				return nil
			end

			local function ApplyFocusTexture()
				local db = GetDB()
				local newUF
				if db and db.focusTexEnable then newUF = GetFocusUF() end
				-- Restore the previously styled plate when it is no longer the focus.
				if styledUF and styledUF ~= newUF then
					SetUFTexture(styledUF, GetElvNPTexture())
					styledUF = nil
				end
				if newUF then
					SetUFTexture(newUF, GetFocusTexturePath())
					styledUF = newUF
				end
			end
			VT._ApplyFocusTexture = ApplyFocusTexture

			local focusEv = CreateFrame("Frame")
			focusEv:RegisterEvent("PLAYER_FOCUS_CHANGED")
			focusEv:RegisterEvent("NAME_PLATE_UNIT_ADDED")
			focusEv:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
			focusEv:RegisterEvent("PLAYER_ENTERING_WORLD")
			focusEv:SetScript("OnEvent", function()
				-- All cases funnel through ApplyFocusTexture: it finds the current
				-- focus plate, styles it, and restores any stale one. On UNIT_REMOVED
				-- it fires before the plate is recycled, so the restore is timely.
				ApplyFocusTexture()
			end)
		end

		-- ── M+ End-of-Run Banner ────────────────────────────────────
		-- Frame appears asynchronously after CHALLENGE_MODE_COMPLETED, so retry
		-- at 0.5 s and 1.0 s in case it shows slightly after the event fires.
		do
			local mplusEv = CreateFrame("Frame")
			mplusEv:RegisterEvent("CHALLENGE_MODE_COMPLETED")
			mplusEv:SetScript("OnEvent", function()
				TryHideMPlusBanner()
				C_Timer.After(0.5, TryHideMPlusBanner)
				C_Timer.After(1.0, TryHideMPlusBanner)
			end)
			-- Pre-hook in case the frame already exists (e.g. after /reload mid-run).
			TryHideMPlusBanner()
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
					-- ATTEMPT 4 for the fly-to-tracker animation (2026-08-17): hook SetAlpha
					-- itself instead of racing it on a timer. Attempt 1's per-frame OnUpdate
					-- reassertion loses the write race for a brief window once SlideAnim
					-- starts actively driving alpha (confirmed via live tracer - see the WQ
					-- Popup ticker bug section). Attempt 3 (Stop()'ing SlideAnim directly)
					-- fully fixed the visual but broke the add-to-tracker step entirely and
					-- was reverted - reaching into this frame's animation lifecycle desyncs
					-- its container-framework bookkeeping.
					--
					-- This is meaningfully different from Attempt 3: it NEVER touches
					-- Play/Stop/Pause or any animation lifecycle state. hooksecurefunc runs
					-- synchronously right after the ORIGINAL SetAlpha call returns, regardless
					-- of who called it (us or Blizzard's own animation code) - so instead of
					-- racing a separate OnUpdate against the animation's per-frame write, we
					-- correct the value in the same call chain the animation itself used. The
					-- animation keeps running and completing exactly as Blizzard intends
					-- (OnFinished and whatever it drives, like adding the quest to the
					-- tracker, still fire normally) - we only ever neutralize the OBSERVED
					-- alpha, the same "hook the setter, not the lifecycle" technique already
					-- established in this file for DetachedDebuffs'/CDM's SetFont/Show hooks.
					-- Guard against recursion: correcting to exactly 0 means the corrective
					-- call itself (a=0) never re-triggers the `a > 0` branch below.
					--
					-- UNCONFIRMED LIVE. Verify BOTH the flicker is gone AND the tracer still
					-- prints "new child shown: WorldQuestObjectiveTracker" afterward (that
					-- line IS the add-to-tracker completion signal - its absence is exactly
					-- what exposed Attempt 3's regression) before trusting this one either.
					hooksecurefunc(banner, "SetAlpha", function(self, a)
						if a and a > 0 and self == wqBannerFrame and IsWQPopupEnabled() and GetTime() <= wqAlphaDeadline then pcall(self.SetAlpha, self, 0) end
					end)
					banner:HookScript("OnShow", function(self)
						-- pcall-wrapped per this file's own established rule: any hook body
						-- running inside a Blizzard update/container-framework chain should
						-- be, since an uncaught error here doesn't just fail quietly - it can
						-- taint the rest of that execution tick for unrelated Blizzard code
						-- (confirmed elsewhere in this codebase - see CooldownManagerCenter's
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
							if IsWQPopupEnabled() then WQTraceAnimation(self) end
						end)
						if not ok then E:Print("|cffff0000VT BlizzardTweaks (WQ popup):|r " .. tostring(err)) end
					end)
				end
			end)
		end)
	end,

	options = function(args)
		args.blizzardTweaks = {
			order = 6,
			type = "group",
			name = "Blizzard UI Tweaks",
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
					set = function(_, v) E.db.ValuTools.blizzardTweaks.bossBanner = v end,
				},
				mPlusBanner = {
					order = 13,
					type = "toggle",
					name = "Hide M+ End Banner",
					desc = "Hide the Blizzard portrait/score splash shown at the end of a Mythic+ run.",
					get = function() return E.db.ValuTools.blizzardTweaks.mPlusBanner end,
					set = function(_, v) E.db.ValuTools.blizzardTweaks.mPlusBanner = v end,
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
				-- ── Focus Nameplate Texture (rendered after Enemy Nameplates via order) ──
				focusTexHeader = { order = 70, type = "header", name = "Focus Nameplate" },
				focusTexDesc = {
					order = 71,
					type = "description",
					name = "Give the focus target's nameplate health bar a custom texture so it stands out.\n",
				},
				focusTexEnable = {
					order = 72,
					type = "toggle",
					name = "Custom Focus Texture",
					desc = "Apply a chosen status bar texture to the focus unit's nameplate health bar.",
					get = function() return E.db.ValuTools.blizzardTweaks.focusTexEnable end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.focusTexEnable = v
						pcall(VT._ApplyFocusTexture)
					end,
				},
				focusTexture = {
					order = 73,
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
						return (VT._ResolveDefaultFocusTexKey and VT._ResolveDefaultFocusTexKey()) or ""
					end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.focusTexture = v
						pcall(VT._ApplyFocusTexture)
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
