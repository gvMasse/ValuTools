local E, L, V, P, G = unpack(ElvUI)
local VT = E:NewModule("ValuTools", "AceEvent-3.0")
local EP = LibStub("LibElvUIPlugin-1.0")

local addonName = ...

-- Root defaults table (sub-modules add their own keys)
P.ValuTools = {}

----------------------------------------------------------------
-- Sub-module registry
----------------------------------------------------------------
VT.subModules = {}

function VT:RegisterSubModule(info)
	VT.subModules[#VT.subModules + 1] = info
end

----------------------------------------------------------------
-- Initialization
----------------------------------------------------------------
function VT:Initialize()
	-- Register plugin FIRST so the options tab always appears,
	-- even if a sub-module init errors.
	EP:RegisterPlugin(addonName, VT.InsertOptions, VT)

	-- Let each sub-module create its frames / movers (pcall-protected)
	for _, mod in ipairs(VT.subModules) do
		if mod.init then
			local ok, err = pcall(mod.init)
			if not ok then
				E:Print("|cffff0000ValuTools:|r sub-module init error: " .. tostring(err))
			end
		end
	end

	-- Delayed update after the player frame is fully ready
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		C_Timer.After(1, function()
			for _, mod in ipairs(VT.subModules) do
				if mod.update then
					local ok, err = pcall(mod.update)
					if not ok then
						E:Print("|cffff0000ValuTools:|r sub-module update error: " .. tostring(err))
					end
				end
			end
		end)
	end)
end

----------------------------------------------------------------
-- Debug slash commands
----------------------------------------------------------------
SLASH_VTVENDOR1 = "/vtvendor"
SlashCmdList["VTVENDOR"] = function()
	print("=== VT Vendor Debug ===")
	print("C_MerchantFrame exists:", C_MerchantFrame ~= nil)
	print("C_MerchantFrame.GetMerchantItemInfo exists:", C_MerchantFrame and C_MerchantFrame.GetMerchantItemInfo ~= nil)
	print("_G.GetMerchantItemInfo exists:", _G.GetMerchantItemInfo ~= nil)
	print("_G.GetMerchantItemLink exists:", _G.GetMerchantItemLink ~= nil)
	local numItems = 0
	if C_MerchantFrame and C_MerchantFrame.GetNumMerchantItems then
		numItems = C_MerchantFrame.GetNumMerchantItems() or 0
	elseif _G.GetMerchantNumItems then
		numItems = _G.GetMerchantNumItems() or 0
	end
	print("NumMerchantItems:", numItems)
	if numItems > 0 then
		if C_MerchantFrame and C_MerchantFrame.GetMerchantItemInfo then
			local ok, a, b, c, d, e, f, g = pcall(C_MerchantFrame.GetMerchantItemInfo, 1)
			print("pcall GetMerchantItemInfo(1) ok:", ok)
			print("  a:", type(a), tostring(a))
			print("  b:", type(b), tostring(b))
			print("  c:", type(c), tostring(c))
			if type(a) == "table" then
				for k, v in pairs(a) do print("  table key:", k, "=", tostring(v)) end
			end
		end
		if _G.GetMerchantItemInfo then
			local ok, a, b, c = pcall(_G.GetMerchantItemInfo, 1)
			print("pcall _G.GetMerchantItemInfo(1) ok:", ok, type(a), tostring(a))
		end
	end
end

SLASH_VTVEHICLE1 = "/vtvehicle"
SlashCmdList["VTVEHICLE"] = function()
	print("=== VT Vehicle Debug ===")
	print("HasVehicleActionBar:", HasVehicleActionBar and HasVehicleActionBar())
	print("HasOverrideActionBar:", HasOverrideActionBar and HasOverrideActionBar())
	local bonusBar = GetBonusBarIndex and GetBonusBarIndex() or 0
	print("GetBonusBarIndex:", bonusBar)
	print("UnitInVehicle('player'):", UnitInVehicle and UnitInVehicle("player"))
	for j = 1, 6 do
		local btn = _G["OverrideActionBarButton" .. j]
		local slot = btn and btn.GetAttribute and btn:GetAttribute("action")
		print("OverrideActionBarButton" .. j .. ":", btn ~= nil, "slot:", slot)
	end
	for j = 1, 6 do
		local btn = _G["VehicleMenuBarActionButton" .. j]
		local slot = btn and btn.GetAttribute and btn:GetAttribute("action")
		print("VehicleMenuBarActionButton" .. j .. ":", btn ~= nil, "slot:", slot)
	end
	-- ElvUI bar 1 buttons (show what slot they're currently bound to)
	print("--- ElvUI_Bar1Button slots ---")
	for j = 1, 6 do
		local btn = _G["ElvUI_Bar1Button" .. j]
		local slot = btn and btn.GetAttribute and btn:GetAttribute("action")
		local tex = slot and GetActionTexture and GetActionTexture(slot)
		print("  ElvUI_Bar1Button" .. j .. ":", btn ~= nil, "slot:", slot, "tex:", tex ~= nil)
	end
	print("--- ActionButton slots ---")
	for j = 1, 6 do
		local btn = _G["ActionButton" .. j]
		local slot = btn and btn.GetAttribute and btn:GetAttribute("action")
		local tex = slot and GetActionTexture and GetActionTexture(slot)
		print("  ActionButton" .. j .. ":", btn ~= nil, "slot:", slot, "tex:", tex ~= nil)
	end
	-- Bonus bar math check
	if bonusBar > 0 then
		print("--- Math fallback slots (barIndex*12+j) ---")
		for j = 1, 6 do
			local slot = bonusBar * 12 + j
			local tex = GetActionTexture and GetActionTexture(slot)
			print("  slot " .. slot .. " tex:", tex ~= nil)
		end
	end
end

SLASH_VTNAMEPLATES1 = "/vtnameplates"
SlashCmdList["VTNAMEPLATES"] = function()
	print("=== VT Nameplate Debug ===")
	local function gcv(k)
		if C_CVar and C_CVar.GetCVar then return C_CVar.GetCVar(k) end
		if GetCVar then return GetCVar(k) end
	end
	print("nameplateshowfriendlyPlayers:", gcv("nameplateshowfriendlyPlayers"))
	print("nameplateShowOnlyNameForFriendlyPlayerUnits:", gcv("nameplateShowOnlyNameForFriendlyPlayerUnits"))
	print("nameplateUseClassColorForFriendlyPlayerUnitNames:", gcv("nameplateUseClassColorForFriendlyPlayerUnitNames"))
	print("nameplateShowFriends:", gcv("nameplateShowFriends"))
	print("UnitNameFriendlyPlayerName:", gcv("UnitNameFriendlyPlayerName"))
	local inInst, instType = IsInInstance()
	print("IsInInstance:", inInst, instType)
	local NP = E and E:GetModule("NamePlates")
	print("ElvUI NamePlates module:", NP ~= nil)
	if NP then
		print("  NP.Update:", NP.Update ~= nil)
		print("  NP.Enable:", NP.Enable ~= nil)
	end
end

SLASH_VTWQ1 = "/vtwq"
SlashCmdList["VTWQ"] = function()
	print("=== VT Hide WQ Debug ===")
	print("C_QuestLog.AddWorldQuestWatch:", C_QuestLog and C_QuestLog.AddWorldQuestWatch ~= nil)
	print("C_QuestLog.GetNumQuestWatches:", C_QuestLog and C_QuestLog.GetNumQuestWatches ~= nil)
	print("C_QuestLog.GetQuestWatchInfo:", C_QuestLog and C_QuestLog.GetQuestWatchInfo ~= nil)
	print("C_SuperTrack.SetSuperTrackedQuestID:", C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID ~= nil)
	print("C_SuperTrack.SetSuperTrackedContent:", C_SuperTrack and C_SuperTrack.SetSuperTrackedContent ~= nil)
	print("C_ContentTracking.SetTrackedContent:", C_ContentTracking and C_ContentTracking.SetTrackedContent ~= nil)
	print("QuestUtil.TrackWorldQuest:", QuestUtil and QuestUtil.TrackWorldQuest ~= nil)
	-- Check banner frames
	local banners = {
		"ObjectiveTrackerBonusBannerFrame", "BonusObjectiveBannerFrame",
		"QuestBonusObjectiveFrame", "BonusObjectiveTrackerProgressBar",
		"ObjectiveTrackerFrame",
	}
	for _, name in ipairs(banners) do
		local f = _G[name]
		print(name .. ":", f ~= nil, f and f:IsShown() and "SHOWN" or "hidden")
	end
	if _G["ObjectiveTrackerFrame"] then
		local children = { _G["ObjectiveTrackerFrame"]:GetChildren() }
		print("ObjectiveTrackerFrame child count:", #children)
	end
end

----------------------------------------------------------------
-- Options (tabbed layout)
----------------------------------------------------------------
function VT:InsertOptions()
	E.Options.args.ValuTools = {
		order = 1000,
		type = "group",
		name = "|cffffd100ValuTools|r",
		childGroups = "tree",
		args = {},
	}

	-- Each sub-module adds its own tab
	for _, mod in ipairs(VT.subModules) do
		if mod.options then mod.options(E.Options.args.ValuTools.args) end
	end
end

----------------------------------------------------------------
-- Bootstrap
----------------------------------------------------------------
E:RegisterModule(VT:GetName(), function() VT:Initialize() end)
