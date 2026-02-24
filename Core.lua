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
	-- Frame existence
	print("MerchantFrame exists:", _G["MerchantFrame"] ~= nil)
	print("VT_VendorListFrame exists:", _G["VT_VendorListFrame"] ~= nil,
		"shown:", _G["VT_VendorListFrame"] and _G["VT_VendorListFrame"]:IsShown())
	-- API existence
	-- Dump every function inside C_MerchantFrame so we see the actual 12.x API names
	print("C_MerchantFrame:", C_MerchantFrame ~= nil)
	if C_MerchantFrame then
		for k, v in pairs(C_MerchantFrame) do
			print("  ." .. tostring(k) .. " =", type(v))
		end
	end
	-- Spot-check specific globals (name varies by patch)
	print("_G.GetMerchantNumItems:", _G.GetMerchantNumItems ~= nil)
	print("_G.GetNumMerchantItems:", _G.GetNumMerchantItems ~= nil)
	print("_G.GetMerchantItemInfo:", _G.GetMerchantItemInfo ~= nil)
	print("_G.GetMerchantItemLink:", _G.GetMerchantItemLink ~= nil)
	-- Item count
	local numItems = 0
	if C_MerchantFrame and C_MerchantFrame.GetNumMerchantItems then
		numItems = C_MerchantFrame.GetNumMerchantItems() or 0
	elseif _G.GetMerchantNumItems then
		numItems = _G.GetMerchantNumItems() or 0
	end
	print("NumMerchantItems:", numItems)
	if numItems > 0 then
		-- Full dump of C_MerchantFrame.GetMerchantItemInfo(1)
		if C_MerchantFrame and C_MerchantFrame.GetMerchantItemInfo then
			local ok, a, b, c, d, e, f, g, h = pcall(C_MerchantFrame.GetMerchantItemInfo, 1)
			print("C_MF.GetMerchantItemInfo(1) ok:", ok)
			if not ok then
				print("  error:", tostring(a))
			elseif type(a) == "table" then
				print("  returned TABLE:")
				for k, v in pairs(a) do print("    [" .. tostring(k) .. "] =", type(v), tostring(v)) end
			else
				print("  [1]=", type(a), tostring(a))
				print("  [2]=", type(b), tostring(b))
				print("  [3]=", type(c), tostring(c))
				print("  [4]=", type(d), tostring(d))
				print("  [5]=", type(e), tostring(e))
				print("  [6]=", type(f), tostring(f))
				print("  [7]=", type(g), tostring(g))
				print("  [8]=", type(h), tostring(h))
			end
		end
		-- _G.GetMerchantItemInfo(1)
		if _G.GetMerchantItemInfo then
			local ok, a, b, c = pcall(_G.GetMerchantItemInfo, 1)
			print("_G.GetMerchantItemInfo(1) ok:", ok, "[1]=", type(a), tostring(a))
		else
			print("_G.GetMerchantItemInfo: nil")
		end
		-- GetMerchantItemLink(1)
		local linkFn = _G.GetMerchantItemLink or (C_MerchantFrame and C_MerchantFrame.GetMerchantItemLink)
		if linkFn then
			local ok, link = pcall(linkFn, 1)
			print("GetMerchantItemLink(1) ok:", ok, "link:", tostring(link))
			if ok and link then
				local itemID = tonumber(link:match("item:(%d+)"))
				print("  itemID:", itemID)
				local infoFn = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
				if infoFn and itemID then
					local ok2, iname, _, _, _, _, _, _, _, _, tex = pcall(infoFn, itemID)
					print("  GetItemInfo ok:", ok2, "name:", tostring(iname), "tex:", tostring(tex))
				end
			end
		else
			print("GetMerchantItemLink: no function found")
		end
	end
end

SLASH_VTVEHICLE1 = "/vtvehicle"
SlashCmdList["VTVEHICLE"] = function()
	print("=== VT Vehicle Debug ===")
	-- Module state
	local db = E and E.db and E.db.ValuTools and E.db.ValuTools.vehicleBar
	print("module enabled:", db and db.enable)
	-- Frame visibility (most reliable detection in 12.x)
	local oab = _G["OverrideActionBar"]
	print("OverrideActionBar exists:", oab ~= nil, "shown:", oab and oab:IsShown())
	local vmb = _G["VehicleMenuBar"]
	print("VehicleMenuBar exists:", vmb ~= nil, "shown:", vmb and vmb:IsShown())
	-- Unit queries
	print("UnitInVehicle('player'):", UnitInVehicle and UnitInVehicle("player"))
	print("UnitHasVehicleUI('player'):", UnitHasVehicleUI and UnitHasVehicleUI("player"))
	print("IsMounted:", IsMounted and IsMounted())
	-- Legacy globals (removed in 12.x)
	print("HasVehicleActionBar (global):", HasVehicleActionBar and HasVehicleActionBar())
	print("HasOverrideActionBar (global):", HasOverrideActionBar and HasOverrideActionBar())
	print("GetBonusBarIndex (global):", GetBonusBarIndex and GetBonusBarIndex())
	-- C_ActionBar namespace (12.x)
	local cab = C_ActionBar
	print("C_ActionBar exists:", cab ~= nil)
	if cab then
		print("  .HasVehicleActionBar:", cab.HasVehicleActionBar and cab.HasVehicleActionBar())
		print("  .HasOverrideActionBar:", cab.HasOverrideActionBar and cab.HasOverrideActionBar())
		print("  .GetBonusBarOffset:", cab.GetBonusBarOffset and cab.GetBonusBarOffset())
	end
	-- VT bar frame
	local vf = _G["VT_VehicleBarFrame"]
	print("VT_VehicleBarFrame exists:", vf ~= nil, "shown:", vf and vf:IsShown())
	-- What slots VT display buttons are currently showing
	print("--- VT display button slots + textures ---")
	for i = 1, 6 do
		local btn = _G["VT_VehicleBtn" .. i]
		if btn then
			local tex = btn.icon and btn.icon:GetTexture()
			print("  btn" .. i .. " icon:", tex and "YES" or "nil")
		else
			print("  btn" .. i .. ": frame not found")
		end
	end
	-- Bonus bar slot scan (what's actually populated in the active bar)
	local bonusBar = GetBonusBarIndex and GetBonusBarIndex()
	if bonusBar and bonusBar > 0 then
		local base = (bonusBar - 1) * 12
		print("--- Bonus bar " .. bonusBar .. " slot scan (base " .. base .. ") ---")
		for j = 1, 12 do
			local s = base + j
			local tex = GetActionTexture and GetActionTexture(s)
			if tex then print("  slot " .. s .. " (pos " .. j .. "): tex YES") end
		end
	end
	-- OverrideActionBarButton slots
	print("--- OverrideActionBarButton slots ---")
	for i = 1, 6 do
		local btn = _G["OverrideActionBarButton" .. i]
		if btn then
			local slot = btn.GetAttribute and btn:GetAttribute("action")
			local tex  = slot and slot > 0 and GetActionTexture and GetActionTexture(slot)
			print("  OAB" .. i .. " slot:", tostring(slot), "tex:", tex and "YES" or "nil")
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
