local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

P.ValuTools.hideWQPopup = {
	enable = false,
}

local function IsEnabled()
	return E.db.ValuTools and E.db.ValuTools.hideWQPopup and E.db.ValuTools.hideWQPopup.enable
end

----------------------------------------------------------------
-- Known banner / popup frame names to scan
----------------------------------------------------------------
local BANNER_FRAMES = {
	"ObjectiveTrackerBonusBannerFrame",
	"BonusObjectiveBannerFrame",
	"QuestBonusObjectiveFrame",
	"BonusObjectiveTrackerProgressBar",
	-- 12.x / TWW speculative names
	"BonusObjectiveTrackerBannerFrame",
	"ObjectiveTrackerBonusAreaBannerFrame",
	"WQBannerFrame",
	"ContentToastFrame",
}

----------------------------------------------------------------
-- Helpers
----------------------------------------------------------------
local function ClearSuperTrack()
	if not C_SuperTrack then return end
	pcall(C_SuperTrack.ClearSuperTrackedQuest)
	if C_SuperTrack.ClearSuperTracking then
		pcall(C_SuperTrack.ClearSuperTracking)
	end
	if C_SuperTrack.ClearSuperTrackedContent then
		pcall(C_SuperTrack.ClearSuperTrackedContent)
	end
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

----------------------------------------------------------------
-- Fast ticker — runs every 0.1 s for up to 10 s after a trigger.
-- Zone scans and hook-based approaches miss some cases in 12.x;
-- the ticker is the nuclear option that catches everything.
----------------------------------------------------------------
local activeTicker = nil

local function StopTicker()
	if activeTicker then
		activeTicker:Cancel()
		activeTicker = nil
	end
end

-- Hide a frame that looks like a banner (has PlayBanner or StopBanner).
local function HideIfBanner(frame)
	if not frame or not frame:IsShown() then return end
	if frame.StopBanner then frame:StopBanner() end
	if frame.PlayBanner or frame.StopBanner then
		frame:Hide()
	end
end

-- Scan children (and grandchildren) of a frame for banner-style frames.
-- TWW nests the bonus-objective banner inside ObjectiveTrackerFrame modules.
local function ScanParentForBanners(parentName)
	local parent = _G[parentName]
	if not parent then return end
	for _, child in ipairs({ parent:GetChildren() }) do
		HideIfBanner(child)
		-- One level deeper — TWW objective tracker wraps banners in module frames
		for _, grandchild in ipairs({ child:GetChildren() }) do
			HideIfBanner(grandchild)
		end
	end
end

local function StartTicker()
	StopTicker()
	if not IsEnabled() then return end
	-- Run for 30 seconds: enough to cover delayed banner appearances in 12.x.
	local deadline = GetTime() + 30
	activeTicker = C_Timer.NewTicker(0.1, function()
		if not IsEnabled() or GetTime() > deadline then
			StopTicker()
			return
		end
		-- 1) Hide named banner frames
		for _, name in ipairs(BANNER_FRAMES) do
			local f = _G[name]
			if f and f:IsShown() then
				if f.StopBanner then f:StopBanner() end
				f:Hide()
			end
		end
		-- 2) Scan ObjectiveTrackerFrame children for any banner-style children
		ScanParentForBanners("ObjectiveTrackerFrame")
		-- 3) Clear WQ super-track
		local qid = GetTrackedQuestID()
		if IsWorldQuest(qid) then ClearSuperTrack() end
	end)
end

VT:RegisterSubModule({
	init = function()
		-- 1) Remove world-quest watch immediately after the game adds it
		if C_QuestLog and C_QuestLog.AddWorldQuestWatch then
			hooksecurefunc(C_QuestLog, "AddWorldQuestWatch", function(questID)
				if IsEnabled() then
					C_Timer.After(0, function()
						pcall(C_QuestLog.RemoveWorldQuestWatch, questID)
					end)
				end
			end)
		end

		-- 2) Hook legacy SetSuperTrackedQuestID (pre-12.x)
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
			hooksecurefunc(C_SuperTrack, "SetSuperTrackedQuestID", function(questID)
				if IsEnabled() and IsWorldQuest(questID) then
					StartTicker()
				end
			end)
		end

		-- 3) Hook 12.x SetSuperTrackedContent
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedContent then
			hooksecurefunc(C_SuperTrack, "SetSuperTrackedContent", function(_, id)
				if IsEnabled() and IsWorldQuest(id) then
					StartTicker()
				end
			end)
		end

		-- 4) Hook QuestUtil.TrackWorldQuest if present
		if QuestUtil and QuestUtil.TrackWorldQuest then
			hooksecurefunc(QuestUtil, "TrackWorldQuest", function(questID)
				if IsEnabled() then
					StartTicker()
					C_Timer.After(0, function()
						pcall(C_QuestLog.RemoveWorldQuestWatch, questID)
					end)
				end
			end)
		end

		-- 5) Hook banner frames directly (first-pass, catches fast banner)
		local function SuppressBanner(banner)
			if not banner then return end
			if banner.PlayBanner then
				hooksecurefunc(banner, "PlayBanner", function(self)
					if IsEnabled() then
						if self.StopBanner then self:StopBanner() end
						self:Hide()
						StartTicker()
					end
				end)
			end
			if banner.Show then
				hooksecurefunc(banner, "Show", function(self)
					if IsEnabled() then self:Hide(); StartTicker() end
				end)
			end
			pcall(banner.HookScript, banner, "OnShow", function(self)
				if IsEnabled() then self:Hide(); StartTicker() end
			end)
		end

		SuppressBanner(_G["ObjectiveTrackerBonusBannerFrame"])
		SuppressBanner(_G["BonusObjectiveTrackerProgressBar"])
		SuppressBanner(_G["BonusObjectiveBannerFrame"])
		SuppressBanner(_G["QuestBonusObjectiveFrame"])

		-- 6) Upstream prevention via watch-list events.
		-- QUEST_WATCH_LIST_CHANGED fires before the banner is played — removing the
		-- WQ here prevents ObjectiveTracker from ever triggering the banner animation.
		local function PurgeWQWatches()
			if not IsEnabled() then return end
			-- C_QuestLog.GetNumQuestWatches was removed in 12.x.
			-- Individual watches are handled by the AddWorldQuestWatch / TrackWorldQuest hooks.
			-- Here we just clear any active super-track so the popup has no target to display.
			ClearSuperTrack()
		end

		-- 7) Event-based triggers — fire ticker on zone change or super-track change
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ZONE_CHANGED")
		ef:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		pcall(ef.RegisterEvent, ef, "QUEST_WATCH_LIST_CHANGED")
		pcall(ef.RegisterEvent, ef, "TRACKED_QUEST_LIST_CHANGED") -- 12.x rename
		pcall(ef.RegisterEvent, ef, "SUPER_TRACKED_QUEST_CHANGED")
		pcall(ef.RegisterEvent, ef, "SUPER_TRACKING_CHANGED")

		ef:SetScript("OnEvent", function(_, event, questID)
			if not IsEnabled() then return end
			if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
				PurgeWQWatches()
				StartTicker()
			elseif event == "QUEST_WATCH_LIST_CHANGED" or event == "TRACKED_QUEST_LIST_CHANGED" then
				-- Fire next frame so Blizzard finishes adding before we remove
				C_Timer.After(0, PurgeWQWatches)
				StartTicker()
			else
				local qid = questID or GetTrackedQuestID()
				if IsWorldQuest(qid) then
					PurgeWQWatches()
					StartTicker()
				end
			end
		end)

		-- 9) Hook 12.x C_ContentTracking.SetTrackedContent if available.
		-- In The War Within / 12.x, clicking a WQ on the map routes through this API.
		if C_ContentTracking and C_ContentTracking.SetTrackedContent then
			hooksecurefunc(C_ContentTracking, "SetTrackedContent", function(_, id)
				if IsEnabled() and IsWorldQuest(id) then
					PurgeWQWatches()
					StartTicker()
				end
			end)
		end

		-- 10) Late-bind: re-hook frames that may be created after load, and do an
		-- initial cleanup in case WQ watches were added before the module ran.
		local lateFrame = CreateFrame("Frame")
		lateFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		lateFrame:SetScript("OnEvent", function()
			SuppressBanner(_G["ObjectiveTrackerBonusBannerFrame"])
			SuppressBanner(_G["BonusObjectiveBannerFrame"])
			SuppressBanner(_G["QuestBonusObjectiveFrame"])
			-- Purge any WQ watches that slipped through during login
			if IsEnabled() then
				C_Timer.After(2, PurgeWQWatches)
			end
		end)
	end,

	options = function(args)
		args.hideWQPopup = {
			order = 6,
			type = "group",
			name = "Hide WQ Popups",
			args = {
				header = { order = 0, type = "header", name = "Hide World Quest Popups" },
				desc = {
					order = 1, type = "description",
					name = "Suppress the auto-tracking popup and super-track that appears when entering a world quest area.\n"
					    .. "Uses an aggressive 10-second scan (every 0.1s) after any zone change or WQ tracking event.\n",
				},
				enable = {
					order = 2, type = "toggle",
					name = "Enable",
					desc = "Prevent world quests from being auto-tracked when you enter their area.",
					get = function() return E.db.ValuTools.hideWQPopup.enable end,
					set = function(_, v)
						E.db.ValuTools.hideWQPopup.enable = v
						if not v then StopTicker() end
					end,
				},
			},
		}
	end,
})
