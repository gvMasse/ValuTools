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
	print("GetBonusBarIndex:", GetBonusBarIndex and GetBonusBarIndex())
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
	-- Check OverrideActionBar children
	local oab = _G["OverrideActionBar"]
	print("OverrideActionBar exists:", oab ~= nil)
	if oab then
		local children = { oab:GetChildren() }
		print("OverrideActionBar child count:", #children)
		for i, child in ipairs(children) do
			local slot = child.GetAttribute and child:GetAttribute("action")
			local tex = child.icon and child.icon:GetTexture()
			print("  child" .. i .. " slot:", slot, "tex:", tex)
			if i >= 8 then print("  ... (truncated)"); break end
		end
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
