local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.blizzardTweaks = {
	bossBanner = false,
	wqPopup = false,
	eventToast = false,
	blockFCT = false,
	infoPanelAbove = false,
	nameplateNTEnable = false,
	nameplateNTAlpha = 0.6,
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
-- World Quest Popup
-- Suppresses auto-tracking banners and super-track when entering a WQ area.
----------------------------------------------------------------
local WQ_NAMED_FRAMES = {
	-- Midnight 12.x confirmed name (found via fstack)
	"ObjectiveTrackerTopBannerFrame",
	-- Pre-12.x names (kept as fallback)
	"ObjectiveTrackerBonusBannerFrame",
	"BonusObjectiveBannerFrame",
	"QuestBonusObjectiveFrame",
	"BonusObjectiveTrackerProgressBar",
	"BonusObjectiveTrackerBannerFrame",
	"ObjectiveTrackerBonusAreaBannerFrame",
	"WQBannerFrame",
	-- 12.x / Midnight content toast system
	"ContentToastFrame",
	"ContentToastManagerFrame",
	-- NOTE: UIWidgetBelowMinimapFrame intentionally excluded — hiding it taints
	-- Blizzard's UIWidget layout system causing 600+ LayoutFrame.lua errors.
}

local WQ_FRAME_PATTERNS = {
	"WQ",
	"WorldQuest",
	"BonusObj",
	"BonusBanner",
	"ContentToast",
	"QuestBanner",
	"ObjectiveTracker.*Banner",
}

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

local function HideIfBanner(frame)
	if not frame or not frame:IsShown() then return end
	if frame.StopBanner then frame:StopBanner() end
	if frame.PlayBanner or frame.StopBanner then frame:Hide() end
end

local function ScanParentForBanners(parentName)
	local parent = _G[parentName]
	if not parent then return end
	for _, child in ipairs({ parent:GetChildren() }) do
		HideIfBanner(child)
		for _, grandchild in ipairs({ child:GetChildren() }) do
			HideIfBanner(grandchild)
		end
	end
end

local function BroadScanForWQFrames()
	for _, child in ipairs({ UIParent:GetChildren() }) do
		pcall(function()
			if child:IsShown() then
				local name = child:GetName() or ""
				for _, pat in ipairs(WQ_FRAME_PATTERNS) do
					if name:find(pat) then
						if child.StopBanner then child:StopBanner() end
						child:Hide()
						break
					end
				end
			end
		end)
	end
end

local wqActiveTicker = nil

local function WQStopTicker()
	if wqActiveTicker then
		wqActiveTicker:Cancel()
		wqActiveTicker = nil
	end
end

local function WQStartTicker()
	WQStopTicker()
	if not IsWQPopupEnabled() then return end
	local deadline = GetTime() + 30
	wqActiveTicker = C_Timer.NewTicker(0.1, function()
		if not IsWQPopupEnabled() or GetTime() > deadline then
			WQStopTicker()
			return
		end
		for _, name in ipairs(WQ_NAMED_FRAMES) do
			local f = _G[name]
			if f and f:IsShown() then
				if f.StopBanner then f:StopBanner() end
				f:Hide()
			end
		end
		ScanParentForBanners("ObjectiveTrackerFrame")
		BroadScanForWQFrames()
		local qid = GetTrackedQuestID()
		if IsWorldQuest(qid) then ClearSuperTrack() end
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
-- Floating Combat Text (FCT)
-- Multi-layer suppression:
--   1. CVar SHOW_COMBAT_TEXT (plus alternate names used in some 12.x builds)
--   2. alpha=0 on CombatText root and scroll frames
--   3. Replace CombatText_OnEvent (the main dispatch function — most reliable)
--   4. Replace CombatText_AddMessage as belt-and-suspenders
----------------------------------------------------------------
local _vtOrigAddMsg = nil
local _vtOrigCTOnEvent = nil

-- WoW 12.x V2 FCT CVars — each controls a separate category.
-- Old CVars (SHOW_COMBAT_TEXT etc.) and CombatText_OnEvent are legacy and
-- do NOT affect the V2 system; setting these to "0" is still attempted for
-- older build compat, but the V2 list is what actually works in 12.x.
local FCT_V2_CVARS = {
	"floatingCombatTextCombatDamage_v2",
	"floatingCombatTextCombatHealing_v2",
	"floatingCombatTextCombatLogPeriodicSpells_v2",
	"floatingCombatTextPetMeleeDamage_v2",
	"floatingCombatTextPetSpellDamage_v2",
}

local function ApplyFCT(enable)
	local val = enable and "0" or "1"
	local setCVar = (C_CVar and C_CVar.SetCVar) or _G.SetCVar -- luacheck: ignore 113
	if setCVar then
		-- Legacy CVars (pre-12.x builds)
		for _, cv in ipairs({ "SHOW_COMBAT_TEXT", "floatingCombatText", "enableCombatText" }) do
			pcall(setCVar, cv, val)
		end
		-- WoW 12.x V2 CVars — primary suppression path
		for _, cv in ipairs(FCT_V2_CVARS) do
			pcall(setCVar, cv, val)
		end
	end
	-- Frame alpha (belt-and-suspenders for old FCT system)
	local alpha = enable and 0 or 1
	local ct = _G.CombatText -- luacheck: ignore 113
	if ct then pcall(ct.SetAlpha, ct, alpha) end
	for _, n in ipairs({ "CombatText_SCROLL1", "CombatText_SCROLL2", "CombatText_SCROLL3" }) do
		local f = _G[n] -- luacheck: ignore 113
		if f then pcall(f.SetAlpha, f, alpha) end
	end
	-- Replace CombatText_OnEvent (legacy system dispatcher)
	if enable then
		if _G.CombatText_OnEvent and not _vtOrigCTOnEvent then -- luacheck: ignore 113
			_vtOrigCTOnEvent = _G.CombatText_OnEvent -- luacheck: ignore 113
			_G.CombatText_OnEvent = function() end -- luacheck: ignore 122 113
		end
		if _G.CombatText_AddMessage and not _vtOrigAddMsg then -- luacheck: ignore 113
			_vtOrigAddMsg = _G.CombatText_AddMessage -- luacheck: ignore 113
			_G.CombatText_AddMessage = function() end -- luacheck: ignore 122 113
		end
	else
		if _vtOrigCTOnEvent then
			_G.CombatText_OnEvent = _vtOrigCTOnEvent -- luacheck: ignore 122 113
			_vtOrigCTOnEvent = nil
		end
		if _vtOrigAddMsg then
			_G.CombatText_AddMessage = _vtOrigAddMsg -- luacheck: ignore 122 113
			_vtOrigAddMsg = nil
		end
	end
end

local function IsBlockFCTEnabled()
	local db = GetDB()
	return db and db.blockFCT
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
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
		local fctFrame = CreateFrame("Frame")
		fctFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		fctFrame:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
		-- Re-apply when Blizzard_CombatText loads (it may redefine CombatText_AddMessage)
		fctFrame:RegisterEvent("ADDON_LOADED")
		fctFrame:SetScript("OnEvent", function(_, event, arg1)
			if event == "ADDON_LOADED" and arg1 ~= "Blizzard_CombatText" then return end
			if event == "ADDON_LOADED" then
				-- Blizzard_CombatText reloaded — clear saved refs so ApplyFCT re-hooks.
				_vtOrigAddMsg = nil
				_vtOrigCTOnEvent = nil
			end
			local ok, err = pcall(ApplyFCT, IsBlockFCTEnabled())
			if not ok then E:Print("|cffff0000ValuTools BlizzardTweaks:|r " .. tostring(err)) end
		end)
		C_Timer.After(3, function() pcall(ApplyFCT, IsBlockFCTEnabled()) end)

		-- ── InfoPanel Above ──────────────────────────────────────────
		do
			local UF = E:GetModule("UnitFrames")
			hooksecurefunc(UF, "Configure_InfoPanel", function(self, frame)
				if not frame.USE_INFO_PANEL then return end
				local db = GetDB()
				if not (db and db.infoPanelAbove) then return end
				local TRIPLE_SPACING = UF.SPACING * 3
				-- Always anchor above the health bar (topmost bar) so the panel floats
				-- above the entire unit frame regardless of whether a power bar is present.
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
				-- Raise frame level so panel sits above health bar backdrop when moved above.
				-- ElvUI creates InfoPanel at level 8; health bar backdrop is at level 10.
				frame.InfoPanel:SetFrameLevel(frame:GetFrameLevel() + 15)
				-- Extend the mover upward so it covers the InfoPanel in /moveui mode.
				-- Unit frames are anchored at BOTTOM, so increasing height extends upward.
				-- frame:GetHeight() = db.height + h (ElvUI includes infoPanel.height in UNIT_HEIGHT).
				-- We add h + TRIPLE_SPACING so the mover top reaches the InfoPanel top.
				if frame.mover then frame.mover:SetHeight(frame:GetHeight() + h + TRIPLE_SPACING) end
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
				-- Exception: non-targeted NPC that is currently casting → full alpha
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
				local ok, NP = pcall(E.GetModule, E, "Nameplates") -- luacheck: ignore 113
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

		-- ── Late-bind: run an initial purge after world enters ───────
		local lateFrame = CreateFrame("Frame")
		lateFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
		lateFrame:SetScript("OnEvent", function()
			if IsWQPopupEnabled() then C_Timer.After(2, PurgeWQWatches) end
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

				-- Floating Combat Text
				fctHeader = { order = 40, type = "header", name = "Floating Combat Text" },
				fctDesc = {
					order = 41,
					type = "description",
					name = "Suppress all floating combat text (damage/heal numbers). "
						.. "Useful for classes like Brewmaster Monk to reduce stagger tick spam.\n",
				},
				blockFCT = {
					order = 42,
					type = "toggle",
					name = "Block Floating Combat Text",
					desc = "Hide all floating combat numbers via CVar and frame alpha.",
					get = function() return E.db.ValuTools.blizzardTweaks.blockFCT end,
					set = function(_, v)
						E.db.ValuTools.blizzardTweaks.blockFCT = v
						pcall(ApplyFCT, v)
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
