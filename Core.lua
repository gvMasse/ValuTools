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

function VT:RegisterSubModule(info) VT.subModules[#VT.subModules + 1] = info end

----------------------------------------------------------------
-- Initialization
----------------------------------------------------------------
function VT:Initialize()
	-- Register this addon's config mode filter so /moveui → ValuTools only shows VT movers.
	if E.ConfigModeLayouts and E.ConfigModeLocalizedStrings then
		tinsert(E.ConfigModeLayouts, "VALUTOOLS")
		E.ConfigModeLocalizedStrings["VALUTOOLS"] = "|cff52dccdValu|r|cffffd100Tools|r"
	end

	-- Register plugin FIRST so the options tab always appears,
	-- even if a sub-module init errors.
	EP:RegisterPlugin(addonName, VT.InsertOptions, VT)

	-- Let each sub-module create its frames / movers (pcall-protected)
	for _, mod in ipairs(VT.subModules) do
		if mod.init then
			local ok, err = pcall(mod.init)
			if not ok then E:Print("|cffff0000ValuTools:|r sub-module init error: " .. tostring(err)) end
		end
	end

	-- Delayed update after the player frame is fully ready
	self:RegisterEvent("PLAYER_ENTERING_WORLD", function()
		C_Timer.After(1, function()
			for _, mod in ipairs(VT.subModules) do
				if mod.update then
					local ok, err = pcall(mod.update)
					if not ok then E:Print("|cffff0000ValuTools:|r sub-module update error: " .. tostring(err)) end
				end
			end
		end)
	end)
end

----------------------------------------------------------------
-- Main slash command: /vt  →  open ValuTools config tab
----------------------------------------------------------------
SLASH_VT1 = "/vt" -- luacheck: ignore 111
SlashCmdList["VT"] = function()
	if InCombatLockdown() then return end
	E:ToggleOptions()
	E.Libs["AceConfigDialog"]:SelectGroup("ElvUI", "ValuTools")
end

----------------------------------------------------------------
-- Debug slash commands
----------------------------------------------------------------
SLASH_VTDEBUGUF1 = "/vtdebuguf" -- luacheck: ignore 111
SlashCmdList["VTDEBUGUF"] = function()
	if VT.DebugUFBackdrops then
		VT:DebugUFBackdrops()
	else
		print("VT:DebugUFBackdrops not ready")
	end
end

SLASH_VTVENDOR1 = "/vtvendor"
SlashCmdList["VTVENDOR"] = function()
	print("=== VT Vendor Debug ===")
	-- Frame existence
	print("MerchantFrame exists:", _G["MerchantFrame"] ~= nil)
	print("VT_VendorListFrame exists:", _G["VT_VendorListFrame"] ~= nil, "shown:", _G["VT_VendorListFrame"] and _G["VT_VendorListFrame"]:IsShown())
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
	-- Frame state
	local lf = _G["VT_VendorListFrame"]
	print("VT_VendorListFrame shown:", lf and lf:IsShown())
	local sf = _G["VT_VendorListScrollFrame"]
	print("VT_VendorListScrollFrame exists:", sf ~= nil)
	if sf then
		local children = { sf:GetChildren() }
		local nShown = 0
		for _, ch in ipairs(children) do
			if ch:IsShown() then nShown = nShown + 1 end
		end
		print("  scrollFrame children:", #children, "(rows=10 expected)  shown:", nShown)
		for i = 1, math.min(3, #children) do
			local ch = children[i]
			print("  row[" .. i .. "] shown=" .. tostring(ch:IsShown()) .. " itemIndex=" .. tostring(ch.itemIndex))
		end
	end
	-- Item count
	local numItems = 0
	if C_MerchantFrame and C_MerchantFrame.GetNumMerchantItems then
		numItems = C_MerchantFrame.GetNumMerchantItems() or 0
	elseif _G.GetMerchantNumItems then
		numItems = _G.GetMerchantNumItems() or 0
	end
	print("NumMerchantItems:", numItems)
	if numItems > 0 then
		-- C_MerchantFrame.GetItemInfo(1) — actual 12.x function name
		if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
			local ok, a, b, c, d, e, f, g, h = pcall(C_MerchantFrame.GetItemInfo, 1)
			print("C_MF.GetItemInfo(1) ok:", ok)
			if not ok then
				print("  error:", tostring(a))
			elseif type(a) == "table" then
				print("  returned TABLE:")
				for k, v in pairs(a) do
					print("    [" .. tostring(k) .. "] =", type(v), tostring(v))
				end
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
		else
			print("C_MF.GetItemInfo: nil")
		end
		-- C_MerchantFrame.GetMerchantItemInfo(1) — older fallback
		if C_MerchantFrame and C_MerchantFrame.GetMerchantItemInfo then
			local ok, a, b, c, d, e, f, g, h = pcall(C_MerchantFrame.GetMerchantItemInfo, 1) -- luacheck: ignore 211
			print("C_MF.GetMerchantItemInfo(1) ok:", ok)
			if not ok then
				print("  error:", tostring(a))
			elseif type(a) == "table" then
				print("  returned TABLE:")
				for k, v in pairs(a) do
					print("    [" .. tostring(k) .. "] =", type(v), tostring(v))
				end
			else
				print("  [1]=", type(a), tostring(a))
				print("  [7(isUsable)]=", type(g), tostring(g))
				print("  [8(extCost)]=", type(h), tostring(h))
			end
		end
		-- _G.GetMerchantItemInfo(1)
		if _G.GetMerchantItemInfo then
			local ok, a = pcall(_G.GetMerchantItemInfo, 1)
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
	-- Buy API availability (BuyMerchantItem removed in 12.0.0)
	print("--- Buy APIs ---")
	print("_G.BuyMerchantItem:", _G.BuyMerchantItem ~= nil)
	print("C_MF.BuyMerchantItem:", C_MerchantFrame and C_MerchantFrame.BuyMerchantItem ~= nil)
	print("C_MF.BuyItem:", C_MerchantFrame and C_MerchantFrame.BuyItem ~= nil)
	-- Cost API availability
	print("--- Cost APIs ---")
	print("_G.GetMerchantItemCostInfo:", _G.GetMerchantItemCostInfo ~= nil)
	print("_G.GetMerchantItemCostItem:", _G.GetMerchantItemCostItem ~= nil)
	if C_MerchantFrame then
		print("C_MF.GetMerchantItemCostInfo:", C_MerchantFrame.GetMerchantItemCostInfo ~= nil)
		print("C_MF.GetMerchantItemCostItem:", C_MerchantFrame.GetMerchantItemCostItem ~= nil)
		print("C_MF.GetItemCostInfo:", C_MerchantFrame.GetItemCostInfo ~= nil)
		print("C_MF.GetItemCostItem:", C_MerchantFrame.GetItemCostItem ~= nil)
	end
	-- Collected / known APIs
	print("--- Collected APIs ---")
	print("_G.PlayerHasToy:", _G.PlayerHasToy ~= nil)
	print("C_ToyBox:", C_ToyBox ~= nil)
	print("C_ToyBox.HasToy:", C_ToyBox and C_ToyBox.HasToy ~= nil)
	print("_G.GetItemSpell:", _G.GetItemSpell ~= nil)
	print("_G.IsSpellKnown:", _G.IsSpellKnown ~= nil)
	-- isUsable for first 5 items (spot-check across collectible types)
	if numItems > 0 then
		local fn = (C_MerchantFrame and (C_MerchantFrame.GetItemInfo or C_MerchantFrame.GetMerchantItemInfo)) or _G.GetMerchantItemInfo
		local linkFn = _G.GetMerchantItemLink or (C_MerchantFrame and C_MerchantFrame.GetMerchantItemLink)
		if fn then
			print("--- First 5 items: name / isUsable / extCost ---")
			for idx = 1, math.min(5, numItems) do
				local ok, a, b, c, d, e, f, g, h = pcall(fn, idx) -- luacheck: ignore 211
				if ok then
					local name, isUsable, extCost
					if type(a) == "table" then
						name = a.name or "?"
						isUsable = a.isUsable
						extCost = a.hasExtendedCost or a.extendedCost
					else
						name = a or "?"
						isUsable = g
						extCost = h
					end
					local link = linkFn and (pcall(linkFn, idx)) and linkFn(idx) or ""
					local itemID = link and tonumber(link:match("item:(%d+)")) or 0
					print(
						"  ["
							.. idx
							.. "] "
							.. tostring(name)
							.. " | isUsable="
							.. tostring(isUsable)
							.. " | extCost="
							.. tostring(extCost)
							.. " | itemID="
							.. itemID
					)
				end
			end
		end
	end
end

SLASH_VTVEHICLE1 = "/vtvehicle"
SlashCmdList["VTVEHICLE"] = function()
	print("=== VT Vehicle Debug (LAB + StateDriver) ===")
	-- Module state
	local db = E and E.db and E.db.ValuTools and E.db.ValuTools.vehicleBar
	print("module enabled:", db and db.enable)
	-- LAB availability
	print("E.Libs.LAB:", E and E.Libs and E.Libs.LAB ~= nil)
	-- VT bar frame
	local vf = _G["VT_VehicleBarFrame"]
	print("VT_VehicleBarFrame exists:", vf ~= nil, "shown:", vf and vf:IsShown())
	-- LAB buttons + children dump for btn1
	print("--- LAB button check (1-7) ---")
	for i = 1, 7 do
		local index = (i == 7) and 12 or i
		local btn = _G["VT_VehicleBarFrameButton" .. index]
		if btn then
			local tex = btn.icon and btn.icon:GetTexture()
			print("  btn" .. i .. " (slot " .. index .. "): icon=" .. (tex and "YES" or "nil"))
		else
			print("  btn" .. i .. ": NOT FOUND")
		end
	end
	-- Dump children of btn1 to see what frames exist (helps debug border issue)
	local btn1 = _G["VT_VehicleBarFrameButton1"]
	if btn1 then
		print("--- btn1 child Frames ---")
		for _, child in next, { btn1:GetChildren() } do
			local n = child:GetName() or "(unnamed)"
			print("  child:", n, "shown:", child:IsShown(), "alpha:", child:GetAlpha())
		end
		print("--- btn1 Regions (Textures/FontStrings) ---")
		for _, r in next, { btn1:GetRegions() } do
			local n = r:GetName() or "(unnamed)"
			local shown = r:IsShown()
			local t = r.GetTexture and r:GetTexture() or "(no GetTexture)"
			print("  region:", n, "shown:", shown, "tex:", tostring(t))
		end
		print("IconBorder field:", btn1.IconBorder ~= nil)
		print("NormalTexture field:", btn1.NormalTexture ~= nil)
		print("GetNormalTexture():", btn1:GetNormalTexture() ~= nil)
		-- Count FontString state (key for diagnosing stacks-not-showing)
		print("--- btn1 Count/HotKey state ---")
		local cnt = btn1.Count
		if cnt then
			print(
				"  Count type:",
				type(cnt),
				"shown:",
				cnt.IsShown and cnt:IsShown(),
				"alpha:",
				cnt.GetAlpha and cnt:GetAlpha(),
				"text:",
				cnt.GetText and ("[" .. tostring(cnt:GetText()) .. "]")
			)
			-- Text color: if alpha is 0 the text is invisible even when shown
			if cnt.GetTextColor then
				local r, g, b, a = cnt:GetTextColor()
				print("  Count textColor: r=" .. tostring(r) .. " g=" .. tostring(g) .. " b=" .. tostring(b) .. " a=" .. tostring(a))
			end
			-- Font info
			if cnt.GetFont then
				local fpath, fsize, fflags = cnt:GetFont()
				print("  Count font:", tostring(fpath), "size=" .. tostring(fsize), tostring(fflags))
			end
			-- Draw layer / sublevel
			if cnt.GetDrawLayer then
				local layer, sublevel = cnt:GetDrawLayer()
				print("  Count drawLayer:", tostring(layer), "sublevel=" .. tostring(sublevel))
			end
			-- Position relative to btn1
			if cnt.GetPoint then
				local point, _, relPoint, offX, offY = cnt:GetPoint(1)
				print("  Count anchor:", tostring(point), "rel=" .. tostring(relPoint), "x=" .. tostring(offX), "y=" .. tostring(offY))
			end
			-- Actual pixel dimensions of the text
			if cnt.GetStringWidth then print("  Count strWidth=" .. tostring(cnt:GetStringWidth()) .. " strHeight=" .. tostring(cnt:GetStringHeight())) end
		else
			print("  Count: nil")
		end
		local hk = btn1.HotKey
		if hk then print("  HotKey type:", type(hk), "shown:", hk.IsShown and hk:IsShown(), "text:", hk.GetText and ("[" .. tostring(hk:GetText()) .. "]")) end
		-- GetDisplayCount via LAB method (only works while in vehicle state)
		if btn1.GetDisplayCount then
			local ok, v = pcall(btn1.GetDisplayCount, btn1)
			print("  GetDisplayCount:", ok and tostring(v) or "error")
		end
	end
	-- GetActionDisplayCount for skyriding slots (run this while skyriding)
	local gadcFn = C_ActionBar and C_ActionBar.GetActionDisplayCount
	if gadcFn then
		print("--- GetActionDisplayCount skyriding slots 121-132 ---")
		for slot = 121, 132 do
			local ok, v = pcall(gadcFn, slot)
			if ok and v and v > 0 then print("  slot", slot, "=", v) end
		end
	end
	-- State detection helpers (for diagnosing state driver conditions)
	print("--- State detection ---")
	local oab = _G["OverrideActionBar"]
	print("OverrideActionBar shown:", oab and oab:IsShown())
	local vmb = _G["VehicleMenuBar"]
	print("VehicleMenuBar shown:", vmb and vmb:IsShown())
	print("UnitInVehicle:", UnitInVehicle and UnitInVehicle("player"))
	print("UnitHasVehicleUI:", UnitHasVehicleUI and UnitHasVehicleUI("player"))
	print("IsMounted:", IsMounted and IsMounted())
	-- C_ActionBar (12.x)
	local cab = C_ActionBar
	print("C_ActionBar exists:", cab ~= nil)
	if cab then
		print("  GetOverrideBarIndex:", cab.GetOverrideBarIndex and (pcall(cab.GetOverrideBarIndex)))
		print("  GetVehicleBarIndex:", cab.GetVehicleBarIndex and (pcall(cab.GetVehicleBarIndex)))
		print("  GetBonusBarOffset:", cab.GetBonusBarOffset and (pcall(cab.GetBonusBarOffset)))
	end
	-- Legacy globals
	print("GetBonusBarIndex (global):", GetBonusBarIndex and GetBonusBarIndex())
	print("GetOverrideBarIndex (global):", GetOverrideBarIndex and GetOverrideBarIndex())
	print("GetVehicleBarIndex (global):", GetVehicleBarIndex and GetVehicleBarIndex())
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
		"nameplateShowFriendlyNPCs",
		"nameplateShowFriendlyNPCNames",
		"nameplateShowFriendlyGuardians",
		"nameplateShowFriendlyMinions",
		"nameplateShowFriendlyOthers",
		"nameplateShowFriendlyTotems",
		"nameplateshowfriendsonly",
		"nameplateShowAll",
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

SLASH_VTCURSOR1 = "/vtcursor"
SlashCmdList["VTCURSOR"] = function()
	print("=== VT Cursor Debug ===")
	-- Global SetCursor
	print("_G.SetCursor:", _G.SetCursor ~= nil)
	-- C_Cursor namespace
	print("C_Cursor:", C_Cursor ~= nil)
	if C_Cursor then
		for k, v in pairs(C_Cursor) do
			print("  C_Cursor." .. tostring(k) .. " =", type(v))
		end
	end
	-- Frame:SetCursor test (12.x frame-level cursor API)
	local testFrame = CreateFrame("Frame")
	print("Frame:SetCursor method:", testFrame.SetCursor ~= nil)
	if testFrame.SetCursor then
		-- Try each candidate and see if it errors
		local candidates = { "buy", "BUY", "BUY_CURSOR", "CURSOR_BUY", "Interface/Cursor/BuyArrow.blp", "Interface/Cursor/Buy.blp" }
		print("  Testing Frame:SetCursor candidates (no error = probably valid):")
		for _, cursor in ipairs(candidates) do
			local ok, err = pcall(testFrame.SetCursor, testFrame, cursor)
			print("    [" .. cursor .. "] ok=" .. tostring(ok) .. (not ok and (" err=" .. tostring(err)) or ""))
		end
	end
	-- Global SetCursor candidates
	if _G.SetCursor then
		print("Testing _G.SetCursor candidates (named):")
		local candidates = {
			"buy",
			"BUY",
			"BUY_CURSOR",
			"Interface/Cursor/BuyArrow.blp",
			"Interface/Cursor/Buy.blp",
			-- Non-buyable / forbidden candidates to find a non-animated icon:
			"Repair",
			"Forbidden",
			"Forbid",
			"NoEntry",
			"Stop",
			"Attack",
			"Interact",
			"Point",
			"Cast",
			"Inspect",
			"Skin",
			"Loot",
			"Quest",
			"UnableToInteract",
		}
		for _, cursor in ipairs(candidates) do
			local ok, err = pcall(_G.SetCursor, cursor)
			print("  [" .. cursor .. "] ok=" .. tostring(ok) .. (not ok and (" err=" .. tostring(err)) or ""))
			pcall(_G.SetCursor, nil) -- reset between each so effects are visible
		end
		pcall(_G.SetCursor, nil)
	end
	-- C_Cursor candidates
	if C_Cursor then
		print("Testing C_Cursor.SetCursor candidates:")
		local candidates = { "buy", "BUY", "BUY_CURSOR" }
		if C_Cursor.SetCursor then
			for _, cursor in ipairs(candidates) do
				local ok, err = pcall(C_Cursor.SetCursor, cursor)
				print("  [" .. cursor .. "] ok=" .. tostring(ok) .. (not ok and (" err=" .. tostring(err)) or ""))
			end
		end
		if C_Cursor.SetCursorType then
			print("Testing C_Cursor.SetCursorType candidates:")
			for _, cursor in ipairs(candidates) do
				local ok, err = pcall(C_Cursor.SetCursorType, cursor)
				print("  [" .. cursor .. "] ok=" .. tostring(ok) .. (not ok and (" err=" .. tostring(err)) or ""))
			end
		end
	end
	-- ResetCursor availability
	print("ResetCursor:", _G.ResetCursor ~= nil)
	-- Enum.CursorType (12.x cursor enum)
	print("Enum.CursorType:", Enum and Enum.CursorType ~= nil)
	if Enum and Enum.CursorType then
		for k, v in pairs(Enum.CursorType) do
			print("  Enum.CursorType." .. tostring(k) .. " =", tostring(v))
		end
	end
	-- SetCursor with integers (file IDs) — try some guesses
	if _G.SetCursor then
		print("Testing SetCursor with integer file IDs:")
		for _, id in ipairs({ 130940, 130985, 132096, 524414 }) do
			local ok, err = pcall(_G.SetCursor, id)
			print("  [" .. id .. "] ok=" .. tostring(ok) .. (not ok and (" err=" .. tostring(err)) or ""))
		end
		pcall(_G.SetCursor, nil)
	end
	-- Check the vendor list row frame cursor
	local vf = _G["VT_VendorListFrame"]
	print("VT_VendorListFrame exists:", vf ~= nil)
	if vf then
		-- Try to get child frames to find a row
		local children = { vf:GetChildren() }
		print("VT_VendorListFrame child count:", #children)
		for i, child in ipairs(children) do
			local n = child:GetName() or "(unnamed)"
			print("  child[" .. i .. "]:", n, "SetCursor=" .. tostring(child.SetCursor ~= nil))
		end
	end
end

SLASH_VTCOOLDOWN1 = "/vtcooldown"
SlashCmdList["VTCOOLDOWN"] = function()
	print("=== VT Cooldown Manager Debug ===")
	local VIEWERS = {
		"EssentialCooldownViewer",
		"UtilityCooldownViewer",
		"BuffIconCooldownViewer",
		"BuffBarCooldownViewer",
		-- External Defensives candidates (only one will exist in-game)
		"ExternalCooldownViewer",
		"ExternalDefensivesCooldownViewer",
		"ExternalBarCooldownViewer",
		"DefensiveCooldownViewer",
	}
	for _, viewerName in ipairs(VIEWERS) do
		local viewer = _G[viewerName]
		if viewer then
			local ok, shown = pcall(function() return viewer:IsShown() end)
			print(viewerName .. ": exists  shown=" .. tostring(ok and shown))
			local ok2, children = pcall(function() return { viewer:GetChildren() } end)
			local childCount = (ok2 and children) and #children or 0
			print("  children:", childCount)
			if ok2 and children then
				for i, child in ipairs(children) do
					if i > 3 then
						print("  ... (first 3 shown)")
						break
					end
					local cw, ch = child:GetSize()
					print(
						"  ["
							.. i
							.. "] size="
							.. math.floor(cw)
							.. "x"
							.. math.floor(ch)
							.. " Icon="
							.. tostring(child.Icon ~= nil)
							.. " Cooldown="
							.. tostring(child.Cooldown ~= nil)
							.. " Bar="
							.. tostring(child.Bar ~= nil)
					)
				end
			end
		else
			print(viewerName .. ": nil")
		end
	end
	-- VT anchor frames
	local VT_ANCHORS = {
		"VT_CDM_Essential_Anchor",
		"VT_CDM_Utility_Anchor",
		"VT_CDM_BuffIcon_Anchor",
		"VT_CDM_BuffBar_Anchor",
	}
	print("-- VT anchors:")
	for _, name in ipairs(VT_ANCHORS) do
		local f = _G[name]
		if f then
			local ok, shown = pcall(function() return f:IsShown() end)
			local w, h = f:GetSize()
			print("  " .. name .. " shown=" .. tostring(ok and shown) .. " size=" .. math.floor(w) .. "x" .. math.floor(h))
		else
			print("  " .. name .. ": nil")
		end
	end
end

SLASH_VTTIMELINE1 = "/vttimeline"
SlashCmdList["VTTIMELINE"] = function()
	print("=== VT AbilityTimeline ===")
	local db = E.db.ValuTools and E.db.ValuTools.abilityTimeline
	print("enabled:", db and db.enable or false, "| API:", C_EncounterTimeline ~= nil)
	if C_EncounterTimeline then
		local _, fe = pcall(C_EncounterTimeline.IsFeatureEnabled)
		local _, fa = pcall(C_EncounterTimeline.IsFeatureAvailable)
		local _, cv = pcall((C_CVar and C_CVar.GetCVar or GetCVar), "encounterTimelineEnabled")
		print("FeatureEnabled:", fe, "| FeatureAvailable:", fa, "| CVar:", cv)
	end
	local f = _G["VT_AbilityTimelineTrack"]
	if not f then
		print("track frame missing")
		return
	end
	local shownCh = 0
	for _, c in next, { f:GetChildren() } do
		if c:IsShown() then shownCh = shownCh + 1 end
	end
	print("track shown:", f:IsShown(), "| active icons:", shownCh)
	if C_EncounterTimeline and C_EncounterTimeline.GetEventList then
		local ok, list = pcall(C_EncounterTimeline.GetEventList)
		print("GetEventList:", ok and list and #list or "nil/err")
		if ok and list then
			-- issecretvalue() probes whether fields from GetEventInfo are tainted.
			-- S=secret, P=plain. Run during an active boss encounter for real data.
			local isv = issecretvalue or function() return "?" end
			for i, item in ipairs(list) do
				if i > 3 then
					print("  ...")
					break
				end
				local itemType = type(item)
				local id = (itemType == "table") and item.id or item
				local ok2, info = pcall(C_EncounterTimeline.GetEventInfo, id)
				if ok2 and type(info) == "table" then
					-- Probe each field for secret status (S=secret, P=plain)
					local sid = isv(info.id) -- numeric event id
					local sspell = isv(info.spellID) -- spell id (for EJ lookup)
					local sname = isv(info.spellName or info.overrideName or info.name)
					local sicon = isv(info.iconFileDataID)
					local sdur = isv(info.duration)
					local ssrc = isv(info.source)
					-- GetEventTrack: does it exist? is trackID plain?
					local oktr, trackID
					if C_EncounterTimeline.GetEventTrack then
						oktr, trackID = pcall(C_EncounterTimeline.GetEventTrack, id)
					end
					local strk = oktr and isv(trackID) or "noAPI"
					-- GetTrackType: is the type enum plain?
					local oktt, ttype
					if oktr and trackID and C_EncounterTimeline.GetTrackType then
						oktt, ttype = pcall(C_EncounterTimeline.GetTrackType, trackID)
					end
					local sttype = oktt and isv(ttype) or (oktr and "noAPI" or "-")
					-- GetEventTimeRemaining
					local _, rem = pcall(C_EncounterTimeline.GetEventTimeRemaining, id)
					print(string.format(
						"  [%d] id=%s spellID=%s name=%s icon=%s dur=%s src=%s trk=%s ttype=%s rem=%s",
						i,
						tostring(sid), -- id field secret?
						tostring(sspell), -- spellID secret?
						tostring(sname), -- name secret?
						tostring(sicon), -- icon secret?
						tostring(sdur), -- duration secret?
						tostring(ssrc), -- source secret?
						tostring(strk), -- trackID secret?
						tostring(sttype), -- track type secret?
						tostring(rem) -- remaining (display only)
					))
				else
					print("  [" .. i .. "] GetEventInfo err/nil for id=" .. tostring(id))
				end
			end
		end
	end
	-- Support icon diagnostics
	local sdb = E.db.ValuTools and E.db.ValuTools.abilityTimeline
	print("showSupportIcons:", sdb and sdb.showSupportIcons)
	local icons = VT._debugTimelineIcons
	if icons then
		local count = 0
		for _ in pairs(icons) do
			count = count + 1
		end
		print("activeIcons count:", count)
		for evID, icf in pairs(icons) do -- luacheck: ignore 512 (intentional: first icon only)
			print(
				"  icon evID="
					.. tostring(evID)
					.. " _ejIconID="
					.. tostring(icf._ejIconID)
					.. " shown="
					.. tostring(icf:IsShown())
					.. " size="
					.. tostring(icf:GetWidth())
					.. "x"
					.. tostring(icf:GetHeight())
			)
			if icf.supportTextures then
				print("  supportTextures count=" .. tostring(#icf.supportTextures))
				for si, t in ipairs(icf.supportTextures) do
					local w, h = t:GetWidth(), t:GetHeight()
					local texSecret = (type(issecretvalue) == "function") and tostring(issecretvalue(t:GetTexture())) or "?"
					print(
						"    sup["
							.. si
							.. "] shown="
							.. tostring(t:IsShown())
							.. " size="
							.. tostring(w)
							.. "x"
							.. tostring(h)
							.. " pts="
							.. tostring(t:GetNumPoints())
							.. " texSecret="
							.. texSecret
					)
				end
			else
				print("  no supportTextures")
			end
			break -- first icon only
		end
	else
		print("VT._debugTimelineIcons not set")
	end
end

SLASH_VTWQ1 = "/vtwq"
SlashCmdList["VTWQ"] = function()
	print("=== VT Hide WQ Debug ===")
	-- API availability
	print("C_QuestLog.AddWorldQuestWatch:", C_QuestLog and C_QuestLog.AddWorldQuestWatch ~= nil)
	print("C_SuperTrack:", C_SuperTrack ~= nil)
	if C_SuperTrack then
		for k in pairs(C_SuperTrack) do
			print("  C_SuperTrack." .. k)
		end
	end
	print("C_ContentTracking:", C_ContentTracking ~= nil)
	if C_ContentTracking then
		for k in pairs(C_ContentTracking) do
			print("  C_ContentTracking." .. k)
		end
	end
	print("QuestUtil.TrackWorldQuest:", QuestUtil and QuestUtil.TrackWorldQuest ~= nil)
	-- Check known banner frames
	local banners = {
		"ObjectiveTrackerBonusBannerFrame",
		"BonusObjectiveBannerFrame",
		"QuestBonusObjectiveFrame",
		"BonusObjectiveTrackerProgressBar",
		"ContentToastFrame",
		"ContentToastManagerFrame",
		"UIWidgetBelowMinimapFrame",
		"ObjectiveTrackerFrame",
	}
	for _, name in ipairs(banners) do
		local f = _G[name]
		print(name .. ":", f ~= nil, f and f:IsShown() and "SHOWN" or "hidden")
	end
	-- Dump ALL visible top-level UIParent children — run this right after a WQ popup shows
	print("--- All VISIBLE top-level frames (run near a WQ popup) ---")
	local count = 0
	for _, child in ipairs({ UIParent:GetChildren() }) do
		if child:IsShown() then
			local n = child:GetName() or "(unnamed)"
			print("  SHOWN: " .. n)
			count = count + 1
		end
	end
	print("Total visible:", count)
end

SLASH_VTLOOT1 = "/vtloot" -- luacheck: ignore 111
SlashCmdList["VTLOOT"] = function()
	if VT.OpenLootHistory then VT.OpenLootHistory() end
end

SLASH_VTBUFF1 = "/vtbuff" -- luacheck: ignore 111
SlashCmdList["VTBUFF"] = function()
	print("=== VT BuffReminders Aura Scan (player) ===")
	-- Scan all buffs on player and print spellID + name
	local i = 1
	while true do
		local aura = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
		if not aura then break end
		print(string.format("  [%d] spellID=%s name=%s", i, tostring(aura.spellId), tostring(aura.name)))
		i = i + 1
	end
	if i == 1 then print("  (no player buffs found)") end
	-- Also show current BuffReminders DB state
	local db = E.db.ValuTools and E.db.ValuTools.buffReminders
	if db then print("  buffReminders.enabled=" .. tostring(db.enabled)) end
end

SLASH_VTDEBUFFS1 = "/vtdebuffs" -- luacheck: ignore 111
SlashCmdList["VTDEBUFFS"] = function()
	print("=== VT DetachedDebuffs Container Research ===")
	local player = _G["ElvUF_Player"]
	local debuffs = player and player.Debuffs
	if not debuffs then
		print("  ElvUF_Player.Debuffs: nil")
		return
	end

	local ok, objType = pcall(debuffs.GetObjectType, debuffs)
	print(
		string.format(
			"  container type=%s buttons=%s indicators=%s",
			tostring(ok and objType),
			tostring(debuffs.buttons and "table" or "nil"),
			tostring(debuffs.indicators and "table" or "nil")
		)
	)
	local filterGroupCount = 0
	for _ in pairs(debuffs.filters or {}) do
		filterGroupCount = filterGroupCount + 1
	end
	print(
		string.format(
			"  spacing: element=%s line=%s group=%s (fallback)spacing=%s filterGroups=%d",
			tostring(debuffs.elementSpacing),
			tostring(debuffs.lineSpacing),
			tostring(debuffs.groupSpacing),
			tostring(debuffs.spacing),
			filterGroupCount
		)
	)

	-- tostring() on a secret value can itself throw, so every field is normalized to a
	-- safe display string before it ever reaches string.format/print.
	local function SafeStr(callOk, v)
		if not callOk then return "err:" .. tostring(v) end
		if v == nil then return "nil" end
		if issecretvalue and issecretvalue(v) then return "<secret>" end
		local ok2, s = pcall(tostring, v)
		return ok2 and s or "<unprintable>"
	end

	local count = 0
	for button in next, debuffs.buttons or {} do
		count = count + 1
		if count > 5 then break end

		local shown = SafeStr(pcall(button.IsShown, button))
		local tex = button.texture and button.texture.GetTexture and SafeStr(pcall(button.texture.GetTexture, button.texture)) or "n/a"
		local timeText = button.textFrame and button.textFrame.time
		local timeTxt = timeText and timeText.GetText and SafeStr(pcall(timeText.GetText, timeText)) or "n/a"
		print(string.format("  [button %d] shown=%s texture=%s time=%s", count, shown, tex, timeTxt))
	end
	if count == 0 then print("  (no active debuff buttons)") end

	-- Actual measured pixel gaps, sorted into visual reading order (top-to-bottom,
	-- left-to-right), since debuffs.buttons is a hash table with no guaranteed
	-- iteration order. Geometry CAN be secret on this Retail AuraContainer (same
	-- class of bug as SyncAnchorSize's GetSize compare) - guard every read.
	local geo = {}
	for button in next, debuffs.buttons or {} do
		local geoOk, left, top, width, height = pcall(function() return button:GetLeft(), button:GetTop(), button:GetWidth(), button:GetHeight() end)
		if
			geoOk
			and left
			and top
			and width
			and height
			and not issecretvalue(left)
			and not issecretvalue(top)
			and not issecretvalue(width)
			and not issecretvalue(height)
		then
			geo[#geo + 1] = { left = left, top = top, right = left + width, bottom = top - height }
		end
	end
	table.sort(geo, function(a, b)
		if a.top ~= b.top then return a.top > b.top end
		return a.left < b.left
	end)
	print(string.format("  measured positions (%d with plain geometry, visual order):", #geo))
	for i, g in ipairs(geo) do
		local gapDesc = "row start"
		if i > 1 then
			local prev = geo[i - 1]
			if prev.top == g.top then
				gapDesc = string.format("hGap=%.2f", g.left - prev.right)
			else
				gapDesc = string.format("vGap=%.2f (new row)", prev.bottom - g.top)
			end
		end
		print(string.format("    [%d] left=%.1f top=%.1f right=%.1f bottom=%.1f %s", i, g.left, g.top, g.right, g.bottom, gapDesc))
	end

	-- Fallback when absolute geometry above is secret (e.g. the "0 with plain
	-- geometry" case): GetPoint() returns the anchor Blizzard's native layout
	-- assigned - point/relativePoint/offsets are layout CONFIGURATION rather than
	-- on-screen game state, so they may not carry the same secret restriction.
	-- Still guarded the same way in case that assumption is wrong.
	local count2 = 0
	for button in next, debuffs.buttons or {} do
		count2 = count2 + 1
		if count2 > 5 then break end

		local pOk, point, relTo, relPoint, xOfs, yOfs = pcall(button.GetPoint, button, 1)
		local relName = "?"
		if pOk and relTo then
			local nameOk, n = pcall(relTo.GetName, relTo)
			relName = (nameOk and n) or "(unnamed)"
		end
		print(
			string.format(
				"  [point %d] ok=%s point=%s relTo=%s relPoint=%s x=%s y=%s",
				count2,
				tostring(pOk),
				SafeStr(pOk, point),
				relName,
				SafeStr(pOk, relPoint),
				SafeStr(pOk, xOfs),
				SafeStr(pOk, yOfs)
			)
		)
	end
end

SLASH_VTCDM21 = "/vtcdm2" -- luacheck: ignore 111
SlashCmdList["VTCDM2"] = function()
	print("=== VT CDM2 Frame Research ===")
	-- Enumerate known CDM global candidates
	local candidates = {
		"BuffBarCooldownViewer",
		"CooldownManagerFrame",
		"CooldownViewerFrame",
		"ExternalCooldownViewer",
		"CooldownTrackedBarsViewer",
	}
	for _, name in ipairs(candidates) do
		local f = _G[name]
		if f then
			local ok, t = pcall(function() return f:GetObjectType() end)
			print(string.format("  %s: EXISTS type=%s", name, tostring(ok and t)))
			-- Print children
			local ok2, nc = pcall(function() return select("#", f:GetChildren()) end)
			if ok2 then
				print(string.format("    children=%d", nc))
				local idx = 1
				for child in select(1, f:EnumerateFramesByType("Frame")) do
					if idx > 10 then break end
					local cn = child:GetName() or "(unnamed)"
					print(string.format("    [%d] %s", idx, cn))
					idx = idx + 1
				end
			end
		else
			print("  " .. name .. ": nil")
		end
	end
	-- Also check children of the Cooldown Manager root frame
	local cmf = _G.CooldownManager
	if cmf then
		print("  CooldownManager: EXISTS")
		local ok, nc = pcall(function() return select("#", cmf:GetChildren()) end)
		if ok then
			print("    children=" .. nc)
			local function PrintChildren(f2, depth)
				if depth > 3 then return end
				for _, child in next, { f2:GetChildren() } do
					local n = child:GetName() or "(unnamed)"
					local ot = pcall(function() return child:GetObjectType() end) and child:GetObjectType() or "?"
					print(string.rep("  ", depth + 2) .. n .. " [" .. ot .. "]")
					if select("#", child:GetChildren()) > 0 then PrintChildren(child, depth + 1) end
				end
			end
			pcall(PrintChildren, cmf, 0)
		end
	else
		print("  _G.CooldownManager: nil")
	end
end

SLASH_VTPORTRAIT1 = "/vtportrait" -- luacheck: ignore 111
SlashCmdList["VTPORTRAIT"] = function()
	print("=== VT DetachedPortraits probe ===")
	local isv = issecretvalue or function() return "?" end
	local function fmt(label, ok, v)
		if not ok then return label .. "=ERR" end
		local secret = isv(v)
		if secret == true then return label .. "=<secret>" end
		return label .. "=" .. tostring(v)
	end

	for _, unit in ipairs({ "player", "target" }) do
		print("-- unit:", unit)
		local okE, exists = pcall(UnitExists, unit)
		print("  " .. fmt("UnitExists", okE, exists))
		if okE and exists then
			print("  " .. fmt("UnitName", pcall(UnitName, unit)))
			print("  " .. fmt("IsUnitModelReadyForUI", pcall(IsUnitModelReadyForUI, unit)))
			print("  " .. fmt("UnitIsConnected", pcall(UnitIsConnected, unit)))
			print("  " .. fmt("UnitIsVisible", pcall(UnitIsVisible, unit)))
			print("  " .. fmt("UnitIsPlayer", pcall(UnitIsPlayer, unit)))
		end

		local model = _G["VT_PortraitModel_" .. unit]
		if not model then
			print("  model frame: MISSING")
		else
			print("  " .. fmt("model:IsShown", pcall(model.IsShown, model)))
			print("  " .. fmt("model:IsVisible", pcall(model.IsVisible, model)))
			print("  " .. fmt("model:GetAlpha", pcall(model.GetAlpha, model)))
			print("  " .. fmt("GetModelFileID(before)", pcall(model.GetModelFileID, model)))
			-- Force a fresh load and report what the model resolves to.
			pcall(model.ClearModel, model)
			pcall(model.SetPortraitZoom, model, 1)
			pcall(model.SetPosition, model, 0, 0, 0)
			local okSet = pcall(model.SetUnit, model, unit)
			print("  SetUnit ok:", okSet)
			print("  " .. fmt("GetModelFileID(after)", pcall(model.GetModelFileID, model)))
		end
	end
	local _, itype = pcall(function() return select(2, IsInInstance()) end)
	print("instanceType:", itype)
end

----------------------------------------------------------------
-- Options (tabbed layout)
----------------------------------------------------------------
function VT:InsertOptions()
	E.Options.args.ValuTools = {
		order = 1000,
		type = "group",
		name = "|TInterface\\AddOns\\ElvUI_ValuTools\\Media\\logo:16:16|t |cff52dccdValu|r|cffffd100Tools|r",
		childGroups = "tree",
		args = {
			_logo = {
				order = 0,
				type = "execute",
				name = "",
				image = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\logo",
				imageWidth = 96,
				imageHeight = 96,
				func = function() end,
				width = "full",
			},
			_title = {
				order = 1,
				type = "header",
				name = "|cff52dccdValu|r|cffffd100Tools|r",
			},
		},
	}

	-- Each sub-module adds its own tab
	for _, mod in ipairs(VT.subModules) do
		if mod.options then
			local ok, err = pcall(mod.options, E.Options.args.ValuTools.args)
			if not ok then E:Print("|cffff0000ValuTools:|r options error: " .. tostring(err)) end
		end
	end
end

----------------------------------------------------------------
-- Bootstrap
----------------------------------------------------------------
E:RegisterModule(VT:GetName(), function() VT:Initialize() end)
