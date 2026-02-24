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
	-- Standard bar state functions
	print("HasVehicleActionBar:", HasVehicleActionBar and HasVehicleActionBar())
	print("HasOverrideActionBar:", HasOverrideActionBar and HasOverrideActionBar())
	print("HasExtraActionBar:", HasExtraActionBar and HasExtraActionBar())
	print("HasPossessBar:", HasPossessBar and HasPossessBar())
	print("GetBonusBarIndex:", GetBonusBarIndex and GetBonusBarIndex())
	print("GetPossessBarIndex:", GetPossessBarIndex and GetPossessBarIndex())
	print("GetExtraBarIndex:", GetExtraBarIndex and GetExtraBarIndex())
	print("GetNumExtraActionButtons:", GetNumExtraActionButtons and GetNumExtraActionButtons())
	print("UnitInVehicle('player'):", UnitInVehicle and UnitInVehicle("player"))
	print("IsMounted:", IsMounted and IsMounted())
	-- ExtraActionButton (used by some TWW/12.x special states)
	local eab = _G["ExtraActionButton1"]
	print("ExtraActionButton1 exists:", eab ~= nil, "shown:", eab and eab:IsShown())
	-- Skyriding / Dragonriding specific frames (12.x)
	local skyFrames = {
		"DragonridingBar", "SkyridingBar", "PlayerMountFrame",
		"DragonRidingBarFrame", "VehicleActionBar",
		"OverrideActionBar", "BonusActionBarFrame",
	}
	for _, name in ipairs(skyFrames) do
		local f = _G[name]
		if f then print(name .. ": exists shown=" .. tostring(f:IsShown())) end
	end
	-- OverrideActionBar children with textures (potential skyriding buttons)
	local oab = _G["OverrideActionBar"]
	if oab then
		local children = { oab:GetChildren() }
		print("OverrideActionBar children:", #children)
		for i, child in ipairs(children) do
			local slot = child.GetAttribute and child:GetAttribute("action")
			local tex = child.icon and child.icon:GetTexture()
			if slot or tex then
				print("  child" .. i .. " slot:", slot, "tex:", tex)
			end
		end
	end
	-- Scan action slots 120-145 for any with textures (covers bonus/override ranges)
	-- API availability check (helps diagnose why icons might not show)
	print("--- GetActionTexture API check ---")
	print("_G.GetActionTexture exists:", _G.GetActionTexture ~= nil)
	print("C_ActionBar.GetActionTexture exists:", C_ActionBar and C_ActionBar.GetActionTexture ~= nil)
	local bonusBar = GetBonusBarIndex and GetBonusBarIndex()
	if bonusBar and bonusBar > 0 then
		local firstSlot = (bonusBar - 1) * 12 + 1
		local gTex = _G.GetActionTexture and _G.GetActionTexture(firstSlot)
		local cTex = C_ActionBar and C_ActionBar.GetActionTexture and C_ActionBar.GetActionTexture(firstSlot)
		print("  global slot " .. firstSlot .. ":", gTex)
		print("  C_ActionBar slot " .. firstSlot .. ":", cTex)
	end
	print("--- Slot texture scan 120-145 ---")
	for s = 120, 145 do
		local tex = GetActionTexture and GetActionTexture(s)
		if tex then print("  slot " .. s .. " has texture:", tex) end
	end
	-- VT bar frame visibility
	local vf = _G["VT_VehicleBarFrame"]
	print("VT_VehicleBarFrame exists:", vf ~= nil, "shown:", vf and vf:IsShown())
	-- Show what slots VT buttons actually have assigned
	print("--- VT_VehicleBtn assigned slots ---")
	for i = 1, 6 do
		local btn = _G["VT_VehicleBtn" .. i]
		if btn then
			local slot = btn:GetAttribute("action")
			local tex = slot and slot > 0 and GetActionTexture and GetActionTexture(slot)
			print("  btn" .. i .. " slot:", tostring(slot), "tex:", tex and "YES" or "nil")
		else
			print("  btn" .. i .. ": frame not found")
		end
	end
	-- Check OverrideActionBarButton1-6 action attributes
	print("--- OverrideActionBarButton slots ---")
	for i = 1, 6 do
		local btn = _G["OverrideActionBarButton" .. i]
		if btn then
			local slot = btn.GetAttribute and btn:GetAttribute("action")
			print("  OverrideActionBarButton" .. i .. " slot:", tostring(slot))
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
	print("nameplateshowfriends:", gcv("nameplateshowfriends"))
	-- Scan for any existing friendly-NPC nameplate CVars in 12.x
	local npcCVarCandidates = {
		"nameplateShowFriendlyNPCs", "nameplateShowFriendlyNPCNames",
		"nameplateShowFriendlyGuardians", "nameplateShowFriendlyMinions",
		"nameplateShowFriendlyOthers", "nameplateShowFriendlyTotems",
		"nameplateshowfriendsonly", "nameplateShowAll",
	}
	for _, cv in ipairs(npcCVarCandidates) do
		local v = gcv(cv)
		if v ~= nil then print(cv .. ":", v) end
	end
	local inInst, instType = IsInInstance()
	print("IsInInstance:", inInst, instType)
	-- VT module db state
	local db = E and E.db and E.db.ValuTools and E.db.ValuTools.friendlyNameplates
	print("VT module enabled:", db and db.enable)
	print("VT showPlayers:", db and db.showPlayers)
	print("VT playerOnlyInInst:", db and db.playerOnlyInInst)
	print("VT nameOnlyPlayers:", db and db.nameOnlyPlayers)
	print("VT showNPCs:", db and db.showNPCs)
	print("VT npcContext:", db and db.npcContext)
	-- Blizzard mixin availability
	print("NamePlateUnitFrameMixin:", NamePlateUnitFrameMixin ~= nil)
	print("NamePlateUnitFrameMixin.OnUnitSet:", NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.OnUnitSet ~= nil)
	print("NamePlateUnitFrameMixin.UpdateNameClassColor:", NamePlateUnitFrameMixin and NamePlateUnitFrameMixin.UpdateNameClassColor ~= nil)
	print("TableUtil:", TableUtil ~= nil)
	print("TableUtil.TrySet:", TableUtil and TableUtil.TrySet ~= nil)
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
