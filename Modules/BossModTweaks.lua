local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.bossModTweaks = {
	keystoneEnable = false,
	bwMessagesEnable = false,
	hideBWPopups = false,
	hideDungeonLabels = false,
	mplusCountdown = true,
}

local function GetDB() return E.db.ValuTools and E.db.ValuTools.bossModTweaks end
local function IsKeystoneEnabled()
	local db = GetDB()
	return db and db.keystoneEnable
end
local function IsBWMessagesEnabled()
	local db = GetDB()
	return db and db.bwMessagesEnable
end
local function IsBWPopupsEnabled()
	local db = GetDB()
	return db and db.hideBWPopups
end

----------------------------------------------------------------
-- Shared hook helper
----------------------------------------------------------------
local function HookHide(frame, isEnabledFn)
	if not frame or frame.vtBMTHooked then return end
	frame.vtBMTHooked = true
	hooksecurefunc(frame, "Show", function(self)
		if isEnabledFn() then C_Timer.After(0, function() pcall(self.Hide, self) end) end
	end)
end

----------------------------------------------------------------
-- BigWigs "Who Has a Key?" frame
-- BigWigs/Tools/Keystones.lua creates this as a local (no global name).
-- Identified by SetFrameLevel(9400) + SetFixedFrameLevel(true), unique
-- among UIParent children.
----------------------------------------------------------------
local bwKeystoneFrame = nil

local function FindBWKeystoneFrame()
	if bwKeystoneFrame then return bwKeystoneFrame end
	for _, child in ipairs({ UIParent:GetChildren() }) do
		local ok, lvl = pcall(child.GetFrameLevel, child)
		if ok and type(lvl) == "number" and lvl == 9400 then
			local name = child:GetName()
			if not name or name == "" then
				bwKeystoneFrame = child
				return child
			end
		end
	end
	return nil
end

local function SetupKeystone()
	local frame = FindBWKeystoneFrame()
	if not frame then return end
	HookHide(frame, IsKeystoneEnabled)
	if IsKeystoneEnabled() and frame:IsShown() then pcall(frame.Hide, frame) end
end

----------------------------------------------------------------
-- BigWigs message frames (normal + emphasized)
-- BigWigs/Modules/Messages.lua creates both frames as locals with no
-- global name.  They are direct children of UIParent at
-- FULLSCREEN_DIALOG strata, levels 20 (normal) and 30 (emphasized).
-- We identify them by those characteristics after BigWigs has loaded.
----------------------------------------------------------------
local bwMsgFrames = {} -- set of frames we have hooked

local BW_MSG_LEVELS = { [20] = true, [30] = true }

local function ScanBWMessageFrames()
	for _, child in ipairs({ UIParent:GetChildren() }) do
		if not bwMsgFrames[child] then
			local ok1, strata = pcall(child.GetFrameStrata, child)
			if ok1 and not issecretvalue(strata) and strata == "FULLSCREEN_DIALOG" then
				local ok2, lvl = pcall(child.GetFrameLevel, child)
				if ok2 and BW_MSG_LEVELS[lvl] then
					local name = child:GetName()
					if not name or name == "" then
						bwMsgFrames[child] = true
						HookHide(child, IsBWMessagesEnabled)
						if IsBWMessagesEnabled() and child:IsShown() then
							pcall(child.Hide, child)
						end
					end
				end
			end
		end
	end
end

local function SetupBWMessages() ScanBWMessageFrames() end

----------------------------------------------------------------
-- BigWigs out-of-date / missing-addon popup suppression
-- BigWigs/Loader.lua Popup() creates a fresh anonymous frame per call.
-- Retail path: PortraitFrameTexturedBaseTemplate, DIALOG strata,
-- level 300, no global name, parent UIParent.
-- These three properties (strata + level + no name) are the reliable
-- fingerprint — GetTitle is avoided because the mixin may not expose
-- it in all WoW 12.x builds, and marking frames as seen before the
-- check would permanently skip them.
----------------------------------------------------------------
local bwPopupSeen = {}

local function IsBWPopupFrame(child)
	local okN, name = pcall(child.GetName, child)
	if okN and name and name ~= "" then return false end
	local ok1, strata = pcall(child.GetFrameStrata, child)
	if not ok1 or strata ~= "DIALOG" then return false end
	local ok2, level = pcall(child.GetFrameLevel, child)
	return ok2 and level == 300
end

local function ScanBWPopups()
	for _, child in ipairs({ UIParent:GetChildren() }) do
		if not bwPopupSeen[child] and IsBWPopupFrame(child) then
			bwPopupSeen[child] = true
			HookHide(child, IsBWPopupsEnabled)
			if IsBWPopupsEnabled() then pcall(child.Hide, child) end
		end
	end
end

local bwPopupChildCount = 0
local function ScanBWPopupsIfNew()
	local count = UIParent:GetNumChildren()
	if count == bwPopupChildCount then return end
	bwPopupChildCount = count
	ScanBWPopups()
end

local function SetupBWPopups()
	ScanBWPopups() -- rescan after BigWigs finishes loading its plugins
end

----------------------------------------------------------------
-- BigWigs weekly dungeon panel labels
-- BigWigs/Tools/Keystones.lua hooks ChallengesFrame:OnShow and injects a
-- FontString above each DungeonIcon square (anchored to icon TOPLEFT/TOPRIGHT).
-- We hook after BigWigs (C_Timer.After(0) on Blizzard_ChallengesUI load)
-- so our OnShow handler runs after BigWigs', then hide/show by anchor pattern.
----------------------------------------------------------------
local bwLabelSet = {} -- region → true  (dedup across multiple OnShow calls)
local bwLabelList = {} -- ordered list for visibility toggling

local function IsDungeonLabelsEnabled()
	local db = GetDB()
	return db and db.hideDungeonLabels
end

local function ApplyDungeonLabelVisibility()
	local hide = IsDungeonLabelsEnabled()
	for _, fs in ipairs(bwLabelList) do
		if hide then
			pcall(fs.Hide, fs)
		else
			pcall(fs.Show, fs)
		end
	end
end

local function ScanDungeonIcons()
	if not ChallengesFrame or not ChallengesFrame.DungeonIcons then return end
	for i = 1, #ChallengesFrame.DungeonIcons do
		local icon = ChallengesFrame.DungeonIcons[i]
		for _, region in ipairs({ icon:GetRegions() }) do
			if
				not bwLabelSet[region]
				and region.GetObjectType
				and region:GetObjectType() == "FontString"
			then
				local n = region.GetNumPoints and region:GetNumPoints() or 0
				for pi = 1, n do
					local _, relativeTo, relativePoint = region:GetPoint(pi)
					-- BigWigs anchors the dungeon-name FS to the icon's TOPLEFT / TOPRIGHT
					-- so its bottom edge sits just above the square.
					if
						relativeTo == icon
						and (relativePoint == "TOPLEFT" or relativePoint == "TOPRIGHT")
					then
						bwLabelSet[region] = true
						bwLabelList[#bwLabelList + 1] = region
						break
					end
				end
			end
		end
	end
end

local function SetupDungeonLabels()
	local function onShow()
		ScanDungeonIcons()
		ApplyDungeonLabelVisibility()
	end

	if ChallengesFrame then
		if not ChallengesFrame._vtBWLabelHooked then
			ChallengesFrame._vtBWLabelHooked = true
			ChallengesFrame:HookScript("OnShow", onShow)
		end
		if ChallengesFrame:IsShown() then onShow() end
	else
		-- Blizzard_ChallengesUI loads on demand; BigWigs also waits for it.
		-- C_Timer.After(0) ensures our HookScript is added AFTER BigWigs' so our
		-- OnShow handler runs after BigWigs has injected its FontStrings.
		local ef = CreateFrame("Frame")
		ef:RegisterEvent("ADDON_LOADED")
		ef:SetScript("OnEvent", function(self, _, addonName)
			if addonName == "Blizzard_ChallengesUI" then
				self:UnregisterEvent("ADDON_LOADED")
				C_Timer.After(0, function()
					if ChallengesFrame and not ChallengesFrame._vtBWLabelHooked then
						ChallengesFrame._vtBWLabelHooked = true
						ChallengesFrame:HookScript("OnShow", onShow)
					end
				end)
			end
		end)
	end
end

local function Setup()
	SetupKeystone()
	SetupBWMessages()
	SetupBWPopups()
	SetupDungeonLabels()
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Start the popup scanner immediately so it catches the BigWigs
		-- out-of-date popup that fires at ADDON_LOADED time (before PEW).
		ScanBWPopups()
		-- PERF (2026-09-10): this ticker used to run forever, for the entire
		-- session - UIParent's child count changes constantly from unrelated
		-- tooltips/loot windows/other addons, each change triggering a full
		-- GetChildren() scan, purely to catch a BigWigs popup that in
		-- practice only ever appears once, right after login (SetupBWPopups()
		-- below already does a dedicated one-shot rescan ~2s after
		-- PLAYER_ENTERING_WORLD specifically for "BigWigs finished loading
		-- its plugins late"). Bounded to a 90s post-login window instead -
		-- comfortably covers real login/loading-screen timing without
		-- scanning for the rest of every raid/M+ session.
		local bwPopupTicker = C_Timer.NewTicker(0.5, ScanBWPopupsIfNew)
		C_Timer.After(90, function()
			if bwPopupTicker then
				bwPopupTicker:Cancel()
				bwPopupTicker = nil
			end
		end)

		local ef = CreateFrame("Frame")
		ef:RegisterEvent("PLAYER_ENTERING_WORLD")
		ef:SetScript("OnEvent", function()
			-- Delay so BigWigs finishes loading its plugins
			C_Timer.After(2, Setup)
		end)
	end,

	options = function(args)
		if not (args.tweaks and args.tweaks.args) then return end
		args.tweaks.args.bossModTweaks = {
			order = 3,
			type = "group",
			name = "Boss Mods",
			args = {
				header = { order = 0, type = "header", name = "Boss Mod Tweaks" },
				desc = {
					order = 1,
					type = "description",
					name = "Tweaks for BigWigs and other boss mod frames.\n",
				},

				bwHeader = { order = 10, type = "header", name = "BigWigs" },
				keystoneEnable = {
					order = 11,
					type = "toggle",
					name = "Hide Keystone Frame",
					desc = "Hide the BigWigs 'Who Has a Mythic+ Key?' frame that appears when joining a group.",
					get = function() return E.db.ValuTools.bossModTweaks.keystoneEnable end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.keystoneEnable = v
						if v then SetupKeystone() end
					end,
				},
				bwMessagesEnable = {
					order = 12,
					type = "toggle",
					name = "Hide Messages",
					desc = "Hide BigWigs message frames (normal and emphasized). Sounds still play; only the on-screen text is suppressed.",
					get = function() return E.db.ValuTools.bossModTweaks.bwMessagesEnable end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.bwMessagesEnable = v
						if v then SetupBWMessages() end
					end,
				},
				hideBWPopups = {
					order = 13,
					type = "toggle",
					name = "Hide Out-of-Date Popups",
					desc = "Suppress the BigWigs centered popup that appears when a module or addon is out of date.",
					get = function() return E.db.ValuTools.bossModTweaks.hideBWPopups end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.hideBWPopups = v
						if v then ScanBWPopups() end
					end,
				},
				hideDungeonLabels = {
					order = 14,
					type = "toggle",
					name = "Hide Weekly Dungeon Labels",
					desc = "Hide the dungeon-name text BigWigs injects above each square in the Mythic+ weekly panel.",
					get = function() return E.db.ValuTools.bossModTweaks.hideDungeonLabels end,
					set = function(_, v)
						E.db.ValuTools.bossModTweaks.hideDungeonLabels = v
						ApplyDungeonLabelVisibility()
					end,
				},
			},
		}
	end,
})
