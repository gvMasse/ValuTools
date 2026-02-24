local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local GetBindingKey = GetBindingKey
local pairs, ipairs = pairs, ipairs

-- Patch 12.0 moved most action-bar globals into C_ActionBar and renamed
-- GetActionCount → GetActionDisplayCount.  Prefer the new namespace, fall
-- back to legacy globals so the module works on older clients too.
local _CAB = C_ActionBar or {}
local HasVehicleActionBar  = _CAB.HasVehicleActionBar  or _G.HasVehicleActionBar
local HasOverrideActionBar = _CAB.HasOverrideActionBar or _G.HasOverrideActionBar
local HasAction            = _CAB.HasAction            or _G.HasAction
-- Prefer the legacy globals for these: they work for bonus bar slots (121-132)
-- which the C_ActionBar versions may not handle correctly in 12.x.
local GetActionTexture     = _G.GetActionTexture     or _CAB.GetActionTexture
local GetActionCooldown    = _G.GetActionCooldown    or _CAB.GetActionCooldown
local GetActionCharges     = _G.GetActionCharges     or _CAB.GetActionCharges
local IsUsableAction       = _G.IsUsableAction       or _CAB.IsUsableAction
-- GetActionCount was renamed GetActionDisplayCount in 12.0
local GetActionDisplayCount = _G.GetActionDisplayCount or _CAB.GetActionDisplayCount or _CAB.GetActionCount or _G.GetActionCount
local GetVehicleBarIndex   = _CAB.GetVehicleBarIndex   or _G.GetVehicleBarIndex
local GetOverrideBarIndex  = _CAB.GetOverrideBarIndex  or _G.GetOverrideBarIndex
local GetBonusBarIndex     = _CAB.GetBonusBarIndex     or _G.GetBonusBarIndex

-- Reliable font path for text labels (always has a value)
local ADDON_FONT = (GameFontHighlight and GameFontHighlight:GetFont())
               or "Fonts\\FRIZQT__.TTF"

-- Find the countdown FontString inside a CooldownFrameTemplate frame
local function GetCooldownText(cd)
	-- Modern WoW exposes a .text or .CooldownFrameText child
	if cd.text and cd.text.GetObjectType and cd.text:GetObjectType() == "FontString" then
		return cd.text
	end
	-- Iterate regions (FontStrings are regions)
	for i = 1, cd:GetNumRegions() do
		local r = select(i, cd:GetRegions())
		if r and r.GetObjectType and r:GetObjectType() == "FontString" then
			return r
		end
	end
	return nil
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.vehicleBar = {
	enable        = false,
	buttonSize    = 36,
	buttonSpacing = 4,
	showKeybind     = true,
	showCount       = true,
	-- Keybind text position
	keybindAnchor   = "TOPRIGHT",
	keybindOffsetX  = -1,
	keybindOffsetY  = -2,
	keybindFontSize = 10,
	-- Count text position
	countAnchor     = "BOTTOMRIGHT",
	countOffsetX    = -1,
	countOffsetY    = 2,
	countFontSize   = 12,
	-- Cooldown countdown font size
	cooldownFontSize = 14,
	-- Bar hide toggles
	hideBar1  = false,  -- bar 1 pages to skyriding abilities; hide it to avoid duplication
	hideBar2  = true,
	hideBar3  = true,
	hideBar4  = true,
	hideBar5  = true,
	hideBar6  = true,
	hideBar7  = false,
	hideBar8  = false,
	hideBar9  = false,
	hideBar10 = false,
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local isInVehicle = false
local savedVisibility = {}
local container      -- bar frame
local buttons = {}   -- [1..6] vehicle action buttons
local NUM_BUTTONS = 6

local barKeys = {
	"hideBar1",
	"hideBar2", "hideBar3", "hideBar4", "hideBar5", "hideBar6",
	"hideBar7", "hideBar8", "hideBar9", "hideBar10",
}
local barNames = {
	"ElvUI_Bar1",
	"ElvUI_Bar2", "ElvUI_Bar3", "ElvUI_Bar4", "ElvUI_Bar5", "ElvUI_Bar6",
	"ElvUI_Bar7", "ElvUI_Bar8", "ElvUI_Bar9", "ElvUI_Bar10",
}

local function GetDB()
	return E.db.ValuTools and E.db.ValuTools.vehicleBar
end

----------------------------------------------------------------
-- Text layout refresh — re-anchors and re-sizes keybind/count labels
----------------------------------------------------------------
local function RefreshButtonTextLayout()
	local db = GetDB()
	if not db then return end
	local kbA   = db.keybindAnchor    or "TOPRIGHT"
	local kbX   = db.keybindOffsetX   or -1
	local kbY   = db.keybindOffsetY   or -2
	local kbSz  = db.keybindFontSize  or 10
	local ctA   = db.countAnchor      or "BOTTOMRIGHT"
	local ctX   = db.countOffsetX     or -1
	local ctY   = db.countOffsetY     or 2
	local ctSz  = db.countFontSize    or 12
	local cdSz  = db.cooldownFontSize or 14

	for _, btn in ipairs(buttons) do
		if btn.keybind then
			btn.keybind:ClearAllPoints()
			btn.keybind:SetPoint(kbA, btn, kbA, kbX, kbY)
			btn.keybind:SetFont(ADDON_FONT, kbSz, "OUTLINE")
			btn.keybind:SetTextColor(1, 1, 1)
		end
		if btn.count then
			btn.count:ClearAllPoints()
			btn.count:SetPoint(ctA, btn, ctA, ctX, ctY)
			btn.count:SetFont(ADDON_FONT, ctSz, "OUTLINE")
			btn.count:SetTextColor(1, 1, 1)
		end
		-- Cooldown countdown font: try SetFont on the Cooldown widget, then find its FontString
		if btn.cooldown and ADDON_FONT then
			if btn.cooldown.SetFont then
				btn.cooldown:SetFont(ADDON_FONT, cdSz, "OUTLINE")
			elseif btn.cooldownText then
				btn.cooldownText:SetFont(ADDON_FONT, cdSz, "OUTLINE")
			end
		end
	end
end

local function IsVehicleState()
	-- Guard nil: if 12.x removed these from C_ActionBar, treat as false
	local v = HasVehicleActionBar  and HasVehicleActionBar()
	local o = HasOverrideActionBar and HasOverrideActionBar()
	local b = GetBonusBarIndex     and (GetBonusBarIndex() or 0) or 0
	return (v or o or b > 0) and true or false
end

----------------------------------------------------------------
-- Custom vehicle button creation
----------------------------------------------------------------
local function CreateVehicleButton(parent, index)
	local btn = CreateFrame("Button", "VT_VehicleBtn" .. index, parent,
		"SecureActionButtonTemplate, BackdropTemplate")
	VT:ApplySegmentStyle(btn)
	btn:RegisterForClicks("AnyUp", "AnyDown")

	-- Icon (positioned inside the 1px border)
	local icon = btn:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT",     btn, "TOPLEFT",     1, -1)
	icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1,  1)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	btn.icon = icon

	-- Cooldown (matches icon area)
	local cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
	cd:SetAllPoints(icon)
	cd:SetDrawEdge(false)
	cd:SetHideCountdownNumbers(false)
	btn.cooldown = cd
	-- Cache the internal countdown FontString for font-size control
	btn.cooldownText = GetCooldownText(cd)

	-- Keybind text (default anchor; RefreshButtonTextLayout will override)
	local kb = btn:CreateFontString(nil, "OVERLAY")
	kb:SetFontObject(NumberFontNormal)
	kb:SetTextColor(1, 1, 1)
	kb:SetPoint("TOPRIGHT", -1, -2)
	btn.keybind = kb

	-- Count / charges text (default anchor; RefreshButtonTextLayout will override)
	local ct = btn:CreateFontString(nil, "OVERLAY")
	ct:SetFontObject(NumberFontNormal)
	ct:SetTextColor(1, 1, 1)
	ct:SetPoint("BOTTOMRIGHT", -1, 2)
	btn.count = ct

	-- Highlight on mouse-over
	local highlight = btn:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(icon)
	highlight:SetColorTexture(1, 1, 1, 0.15)

	return btn
end

----------------------------------------------------------------
-- Button visual refresh
----------------------------------------------------------------
local elapsed = 0
local function UpdateButtons(_, dt)
	elapsed = elapsed + dt
	if elapsed < 0.1 then return end
	elapsed = 0

	for i = 1, NUM_BUTTONS do
		local btn = buttons[i]
		if btn then
			local slot = btn:GetAttribute("action")
			local tex = slot and GetActionTexture and GetActionTexture(slot)
			if tex then
				btn.icon:SetTexture(tex)
				if GetActionCooldown then
					local start, duration, enable = GetActionCooldown(slot)
					if start and duration and enable then
						btn.cooldown:SetCooldown(start, duration)
					end
				end
				if IsUsableAction then
					local isUsable, notEnough = IsUsableAction(slot)
					if isUsable then
						btn.icon:SetVertexColor(1, 1, 1)
					elseif notEnough then
						btn.icon:SetVertexColor(0.3, 0.3, 1)
					else
						btn.icon:SetVertexColor(0.4, 0.4, 0.4)
					end
				else
					btn.icon:SetVertexColor(1, 1, 1)
				end
				btn:SetAlpha(1)

				-- Keybind
				local db = GetDB()
				if db and db.showKeybind ~= false then
					btn.keybind:SetText(btn._keybindText or "")
				else
					btn.keybind:SetText("")
				end

				-- Count / charges
				if db and db.showCount ~= false then
					local count   = GetActionDisplayCount and GetActionDisplayCount(slot) or 0
					local charges = GetActionCharges and select(1, GetActionCharges(slot)) or nil
					if count and count > 0 then
						btn.count:SetText(count)
					elseif charges and charges > 1 then
						btn.count:SetText(charges)
					else
						btn.count:SetText("")
					end
				else
					btn.count:SetText("")
				end
			else
				-- Empty slot: no icon/text but keep alpha so GlobalStyle backdrop shows
				btn.icon:SetTexture(nil)
				btn.cooldown:Clear()
				btn:SetAlpha(1)
				btn.keybind:SetText("")
				btn.count:SetText("")
			end
		end
	end
end

----------------------------------------------------------------
-- Collect the current vehicle/override action slots from Blizzard's bar.
-- Priority: named override bar buttons → named vehicle bar buttons →
--           OverrideActionBar children → bar-index math (last resort).
----------------------------------------------------------------
local function GetBarSlots()
	local slots = {}

	-- 1) OverrideActionBarButton1..N (skyriding / override bar, 12.x primary)
	-- Guard slot > 0: buttons exist on non-vehicle frames with action=0 which is invalid.
	for j = 1, NUM_BUTTONS do
		local btn = _G["OverrideActionBarButton" .. j]
		if btn and btn.GetAttribute then
			local slot = btn:GetAttribute("action")
			if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
		end
	end
	if #slots >= NUM_BUTTONS - 1 then return slots end

	-- 2) VehicleMenuBarActionButton1..N (old vehicle bar)
	slots = {}
	for j = 1, NUM_BUTTONS do
		local btn = _G["VehicleMenuBarActionButton" .. j]
		if btn and btn.GetAttribute then
			local slot = btn:GetAttribute("action")
			if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
		end
	end
	if #slots >= NUM_BUTTONS - 1 then return slots end

	-- 3) Scan OverrideActionBar children (catches renamed children in 12.x)
	slots = {}
	local oab = _G["OverrideActionBar"]
	if oab then
		if oab.actionButtons then
			for _, btn in ipairs(oab.actionButtons) do
				if btn and btn.GetAttribute then
					local slot = btn:GetAttribute("action")
					if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
				end
			end
		end
		if #slots == 0 then
			for _, child in ipairs({ oab:GetChildren() }) do
				if child and child.GetAttribute then
					local slot = child:GetAttribute("action")
					if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
				end
			end
			table.sort(slots)
		end
	end
	if #slots >= NUM_BUTTONS - 1 then return slots end

	-- 4) Bar-index math fallback.
	-- Scan positions 1-11 of the bonus bar for non-empty slots (skyriding leaves some
	-- positions empty, e.g. slot 125 is empty while slot 126 has an ability).
	-- Dismount/exit is always at position 12 regardless of which slots are populated.
	slots = {}
	local barIndex
	if HasVehicleActionBar  and HasVehicleActionBar()  and GetVehicleBarIndex  then barIndex = GetVehicleBarIndex()  end
	if not barIndex and HasOverrideActionBar and HasOverrideActionBar() and GetOverrideBarIndex then barIndex = GetOverrideBarIndex() end
	if not barIndex and GetBonusBarIndex then barIndex = GetBonusBarIndex() end
	if barIndex and barIndex > 0 then
		local base = (barIndex - 1) * 12
		for j = 1, 11 do
			if #slots >= NUM_BUTTONS - 1 then break end
			local s = base + j
			if GetActionTexture and GetActionTexture(s) then
				slots[#slots + 1] = s
			end
		end
		slots[NUM_BUTTONS] = base + 12  -- exit/dismount is always position 12
	end

	return slots
end

----------------------------------------------------------------
-- Map buttons to vehicle/override bar action slots
----------------------------------------------------------------
local function AssignActions()
	if InCombatLockdown() then return end

	local slots = GetBarSlots()
	for i = 1, NUM_BUTTONS - 1 do
		local slot = slots[i]
		if slot then
			buttons[i]:SetAttribute("type", "action")
			buttons[i]:SetAttribute("action", slot)
		end
	end
	-- Button 6 → last slot in the list (exit vehicle / dismount)
	local exitSlot = slots[NUM_BUTTONS] or slots[#slots]
	if exitSlot then
		buttons[NUM_BUTTONS]:SetAttribute("type", "action")
		buttons[NUM_BUTTONS]:SetAttribute("action", exitSlot)
	end

	-- Read and abbreviate keybind text for all buttons
	for i = 1, NUM_BUTTONS do
		local key = GetBindingKey("ACTIONBUTTON" .. i)
		if key then
			key = key:gsub("ALT%-", "A-"):gsub("CTRL%-", "C-"):gsub("SHIFT%-", "S-")
		end
		buttons[i]._keybindText = key or ""
	end
end

----------------------------------------------------------------
-- Layout
----------------------------------------------------------------
local function LayoutBar()
	if not container then return end
	local db = GetDB()
	if not db then return end

	local size = db.buttonSize
	local spacing = db.buttonSpacing

	for i = 1, NUM_BUTTONS do
		local btn = buttons[i]
		if btn then
			btn:SetSize(size, size)
			btn:ClearAllPoints()
			if i == 1 then
				btn:SetPoint("LEFT", container, "LEFT")
			else
				btn:SetPoint("LEFT", buttons[i - 1], "RIGHT", spacing, 0)
			end
		end
	end

	local totalW = size * NUM_BUTTONS + spacing * (NUM_BUTTONS - 1)
	container:SetSize(totalW, size)
end

----------------------------------------------------------------
-- Show / hide custom bar
----------------------------------------------------------------
local function ShowBar()
	if not container then return end
	AssignActions()
	LayoutBar()
	RefreshButtonTextLayout()
	container:Show()
	container:SetScript("OnUpdate", UpdateButtons)
end

local function HideBar()
	if not container then return end
	container:SetScript("OnUpdate", nil)
	container:Hide()
end

----------------------------------------------------------------
-- ElvUI bar hide/restore
----------------------------------------------------------------
local function HideBars()
	if InCombatLockdown() then return end
	local db = GetDB()
	if not db then return end

	for i, key in ipairs(barKeys) do
		if db[key] then
			local bar = _G[barNames[i]]
			if bar then
				savedVisibility[barNames[i]] = bar:IsShown()
				bar:Hide()
			end
		end
	end
end

local function RestoreBars()
	if InCombatLockdown() then return end

	for name, wasShown in pairs(savedVisibility) do
		local bar = _G[name]
		if bar and wasShown then
			bar:Show()
		end
	end
	savedVisibility = {}
end

local function CheckState()
	local db = GetDB()
	if not db or not db.enable then
		if isInVehicle then
			RestoreBars()
			HideBar()
			isInVehicle = false
		end
		return
	end

	local inVehicle = IsVehicleState()

	if inVehicle and not isInVehicle then
		isInVehicle = true
		HideBars()
		ShowBar()
	elseif not inVehicle and isInVehicle then
		isInVehicle = false
		RestoreBars()
		HideBar()
	end
end

local function SafeCheck()
	if InCombatLockdown() then
		C_Timer.After(1, SafeCheck)
	else
		CheckState()
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Create container frame + mover
		container = CreateFrame("Frame", "VT_VehicleBarFrame", E.UIParent)
		container:SetSize(240, 36)
		container:SetPoint("BOTTOM", E.UIParent, "BOTTOM", 0, 80)
		container:Hide()

		E:CreateMover(container, "VTVehicleBarMover", "ValuTools: Vehicle Bar",
			nil, nil, nil, "ALL,GENERAL")

		-- Create the 6 action buttons
		for i = 1, NUM_BUTTONS do
			buttons[i] = CreateVehicleButton(container, i)
		end

		-- Apply text layout with DB settings now that buttons exist
		RefreshButtonTextLayout()

		-- Events
		local f = CreateFrame("Frame")
		f:RegisterEvent("UNIT_ENTERED_VEHICLE")
		f:RegisterEvent("UNIT_EXITED_VEHICLE")
		f:RegisterEvent("UPDATE_OVERRIDE_ACTIONBAR")
		f:RegisterEvent("UPDATE_VEHICLE_ACTIONBAR")
		f:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
		f:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
		f:RegisterEvent("PLAYER_REGEN_ENABLED")
		f:RegisterEvent("PLAYER_ENTERING_WORLD") -- catch already-mounted state on login/reload
		f:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_REGEN_ENABLED" then
				SafeCheck()
			elseif event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(1, SafeCheck) -- delay so action bar APIs are fully ready
			elseif event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
				C_Timer.After(0.5, SafeCheck) -- slight delay for bar APIs to settle
			elseif not unit or unit == "player" then
				C_Timer.After(0.2, SafeCheck)
			end
		end)
	end,

	options = function(args)
		local function isDisabled() return not E.db.ValuTools.vehicleBar.enable end
		local ANCHORS = {
			TOPRIGHT    = "Top Right",
			TOPLEFT     = "Top Left",
			BOTTOMRIGHT = "Bottom Right",
			BOTTOMLEFT  = "Bottom Left",
			CENTER      = "Center",
		}

		args.vehicleBar = {
			order = 7, type = "group", name = "Vehicle Bar",
			args = {
				header = { order = 0, type = "header", name = "Vehicle / Skyriding Bar" },
				desc = {
					order = 1, type = "description",
					name = "Shows a custom 6-button bar during vehicle or skyriding.\n"
						.. "Buttons 1-5 map to vehicle abilities, button 6 exits.\n"
						.. "Position with /moveui. Selected bars are hidden while active.\n",
				},
				enable = {
					order = 2, type = "toggle", name = "Enable",
					get = function() return E.db.ValuTools.vehicleBar.enable end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.enable = v
						SafeCheck()
					end,
				},
				buttonSize = {
					order = 3, type = "range", name = "Button Size", min = 20, max = 64, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.buttonSize end,
					set = function(_, v) E.db.ValuTools.vehicleBar.buttonSize = v; LayoutBar() end,
				},
				buttonSpacing = {
					order = 4, type = "range", name = "Button Spacing", min = 0, max = 20, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.buttonSpacing end,
					set = function(_, v) E.db.ValuTools.vehicleBar.buttonSpacing = v; LayoutBar() end,
				},
				-- ── Keybind text ──────────────────────────────────────────
				textHeader = { order = 5, type = "header", name = "Button Text" },
				showKeybind = {
					order = 6, type = "toggle", name = "Show Keybind",
					desc  = "Display the keybind label on each button.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.showKeybind ~= false end,
					set = function(_, v) E.db.ValuTools.vehicleBar.showKeybind = v end,
				},
				showCount = {
					order = 7, type = "toggle", name = "Show Count / Charges",
					desc  = "Display the item count or charge count on each button.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.showCount ~= false end,
					set = function(_, v) E.db.ValuTools.vehicleBar.showCount = v end,
				},
				-- ── Keybind position ──────────────────────────────────────
				keybindPosHeader = { order = 8, type = "header", name = "Keybind Text Position" },
				keybindAnchor = {
					order = 9, type = "select", name = "Anchor",
					values = ANCHORS, disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.keybindAnchor or "TOPRIGHT" end,
					set = function(_, v) E.db.ValuTools.vehicleBar.keybindAnchor = v; RefreshButtonTextLayout() end,
				},
				keybindOffsetX = {
					order = 10, type = "range", name = "X Offset", min = -30, max = 30, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.keybindOffsetX or -1 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.keybindOffsetX = v; RefreshButtonTextLayout() end,
				},
				keybindOffsetY = {
					order = 11, type = "range", name = "Y Offset", min = -30, max = 30, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.keybindOffsetY or -2 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.keybindOffsetY = v; RefreshButtonTextLayout() end,
				},
				keybindFontSize = {
					order = 12, type = "range", name = "Font Size", min = 6, max = 20, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.keybindFontSize or 10 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.keybindFontSize = v; RefreshButtonTextLayout() end,
				},
				-- ── Count position ────────────────────────────────────────
				countPosHeader = { order = 13, type = "header", name = "Count / Charges Text Position" },
				countAnchor = {
					order = 14, type = "select", name = "Anchor",
					values = ANCHORS, disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countAnchor or "BOTTOMRIGHT" end,
					set = function(_, v) E.db.ValuTools.vehicleBar.countAnchor = v; RefreshButtonTextLayout() end,
				},
				countOffsetX = {
					order = 15, type = "range", name = "X Offset", min = -30, max = 30, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countOffsetX or -1 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.countOffsetX = v; RefreshButtonTextLayout() end,
				},
				countOffsetY = {
					order = 16, type = "range", name = "Y Offset", min = -30, max = 30, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countOffsetY or 2 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.countOffsetY = v; RefreshButtonTextLayout() end,
				},
				countFontSize = {
					order = 17, type = "range", name = "Font Size", min = 6, max = 20, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countFontSize or 12 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.countFontSize = v; RefreshButtonTextLayout() end,
				},
				-- ── Cooldown ──────────────────────────────────────────────
				cooldownHeader = { order = 18, type = "header", name = "Cooldown Countdown" },
				cooldownFontSize = {
					order = 19, type = "range", name = "Font Size", min = 6, max = 30, step = 0.1,
					desc = "Size of the countdown number shown during a cooldown.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.cooldownFontSize or 14 end,
					set = function(_, v) E.db.ValuTools.vehicleBar.cooldownFontSize = v; RefreshButtonTextLayout() end,
				},
				-- ── Hide bars ─────────────────────────────────────────────
				hideHeader = { order = 20, type = "header", name = "Hide Bars" },
			},
		}

		-- barNames[1] = "ElvUI_Bar1", barNames[2] = "ElvUI_Bar2", etc.
		local order = 21
		for i, key in ipairs(barKeys) do
			local k = key
			local barNum = tonumber(barNames[i]:match("(%d+)$"))
			args.vehicleBar.args[k] = {
				order = order, type = "toggle",
				name = "Hide Bar " .. barNum,
				desc = barNum == 1 and "Bar 1 pages to skyriding abilities while mounted — hide it to avoid showing duplicate buttons." or nil,
				disabled = isDisabled,
				get = function() return E.db.ValuTools.vehicleBar[k] end,
				set = function(_, v) E.db.ValuTools.vehicleBar[k] = v end,
			}
			order = order + 1
		end
	end,
})
