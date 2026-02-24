local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

local CreateFrame = CreateFrame
local InCombatLockdown = InCombatLockdown
local pairs, ipairs = pairs, ipairs

-- Patch 12.0 moved most action-bar globals into C_ActionBar.
-- Prefer legacy globals where proven to work for bonus bar slots.
local _CAB = C_ActionBar or {}
local HasVehicleActionBar  = _G.HasVehicleActionBar  or _CAB.HasVehicleActionBar
local HasOverrideActionBar = _G.HasOverrideActionBar or _CAB.HasOverrideActionBar
local GetActionTexture     = _G.GetActionTexture     or _CAB.GetActionTexture
local GetActionCooldown    = _G.GetActionCooldown    or _CAB.GetActionCooldown
local GetActionDisplayCount = _G.GetActionDisplayCount or _CAB.GetActionDisplayCount
                           or _CAB.GetActionCount or _G.GetActionCount
local GetVehicleBarIndex   = _CAB.GetVehicleBarIndex  or _G.GetVehicleBarIndex
local GetOverrideBarIndex  = _CAB.GetOverrideBarIndex or _G.GetOverrideBarIndex
local GetBonusBarIndex     = _CAB.GetBonusBarIndex    or _G.GetBonusBarIndex

local ADDON_FONT = (GameFontHighlight and GameFontHighlight:GetFont())
               or "Fonts\\FRIZQT__.TTF"

-- Find the countdown FontString inside a CooldownFrameTemplate frame.
local function GetCooldownText(cd)
	if cd.text and cd.text.GetObjectType and cd.text:GetObjectType() == "FontString" then
		return cd.text
	end
	for i = 1, cd:GetNumRegions() do
		local r = select(i, cd:GetRegions())
		if r and r.GetObjectType and r:GetObjectType() == "FontString" then
			return r
		end
	end
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.vehicleBar = {
	enable        = false,
	buttonSize    = 36,
	buttonSpacing = 4,
	showCount       = true,
	cooldownFontSize = 14,
	countFontSize   = 12,
	-- Bar hide toggles
	hideBar1  = false,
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
local isInVehicle    = false
local savedVisibility = {}
local container          -- bar frame
local buttons    = {}    -- [1..6] display frames
local NUM_BUTTONS = 6
local currentSlots = {}  -- [1..6] action slot indices currently being displayed
local updateTicker = nil -- C_Timer ticker while bar is visible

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

local function IsVehicleState()
	-- 1. Frame visibility: doesn't require any API, always works in 12.x.
	--    OverrideActionBar is shown during skyriding and most vehicle states.
	local oab = _G["OverrideActionBar"]
	if oab and oab:IsShown() then return true end
	local vmb = _G["VehicleMenuBar"]
	if vmb and vmb:IsShown() then return true end

	-- 2. Unit queries: read-only, not affected by 12.x secure restrictions.
	if UnitInVehicle    and UnitInVehicle("player")    then return true end
	if UnitHasVehicleUI and UnitHasVehicleUI("player") then return true end

	-- 3. Legacy globals (removed in 12.x, still try in case of back-compat shims).
	if HasVehicleActionBar  and HasVehicleActionBar()  then return true end
	if HasOverrideActionBar and HasOverrideActionBar() then return true end

	-- 4. C_ActionBar namespace (12.x, may be nil/restricted for non-secure addons).
	local cab = C_ActionBar
	if cab then
		if cab.HasVehicleActionBar  and cab.HasVehicleActionBar()  then return true end
		if cab.HasOverrideActionBar and cab.HasOverrideActionBar() then return true end
		if cab.GetBonusBarOffset then
			local off = cab.GetBonusBarOffset()
			if off and off > 0 then return true end
		end
	end

	-- 5. Bonus bar index (removed in 12.x, kept for compatibility).
	local b = GetBonusBarIndex and (GetBonusBarIndex() or 0) or 0
	if b > 0 then return true end

	return false
end

----------------------------------------------------------------
-- Collect the current vehicle / override bar action slots.
-- Priority: named override buttons → named vehicle buttons →
--           OverrideActionBar children → bonus bar math.
----------------------------------------------------------------
local function GetBarSlots()
	local slots = {}

	-- 1) OverrideActionBarButton1..N (skyriding / override, 12.x primary)
	for j = 1, NUM_BUTTONS do
		local btn = _G["OverrideActionBarButton" .. j]
		if btn and btn.GetAttribute then
			local slot = btn:GetAttribute("action")
			if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
		end
	end
	if #slots >= NUM_BUTTONS - 1 then return slots end

	-- 2) VehicleMenuBarActionButton1..N (classic vehicle bar)
	slots = {}
	for j = 1, NUM_BUTTONS do
		local btn = _G["VehicleMenuBarActionButton" .. j]
		if btn and btn.GetAttribute then
			local slot = btn:GetAttribute("action")
			if type(slot) == "number" and slot > 0 then slots[#slots + 1] = slot end
		end
	end
	if #slots >= NUM_BUTTONS - 1 then return slots end

	-- 3) OverrideActionBar children (catches renamed children in 12.x)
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

	-- 4) Bonus bar index math (last resort; scan positions 1-11 for non-empty slots)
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
		slots[NUM_BUTTONS] = base + 12  -- exit / dismount is always position 12
	end

	return slots
end

----------------------------------------------------------------
-- Display update — reads current icon / cooldown / count for each slot
----------------------------------------------------------------
local function UpdateButton(btn, slot)
	if not btn then return end
	if not slot or slot == 0 then
		if btn.icon    then btn.icon:SetTexture(nil)  end
		if btn.count   then btn.count:SetText("")     end
		if btn.cooldown then btn.cooldown:SetCooldown(0, 0) end
		return
	end

	-- Icon
	local tex = GetActionTexture and GetActionTexture(slot)
	if btn.icon then btn.icon:SetTexture(tex) end

	-- Cooldown swipe + countdown
	if GetActionCooldown and btn.cooldown then
		local start, duration, enable = GetActionCooldown(slot)
		if start and start > 0 and duration and duration > 0 then
			if CooldownFrame_Set then
				CooldownFrame_Set(btn.cooldown, start, duration, enable or 1)
			else
				btn.cooldown:SetCooldown(start, duration)
			end
		else
			btn.cooldown:SetCooldown(0, 0)
		end
	end

	-- Stack / charge count
	if btn.count then
		local db = GetDB()
		if db and db.showCount ~= false then
			local n = GetActionDisplayCount and GetActionDisplayCount(slot) or 0
			if n and n > 0 then
				btn.count:SetText(tostring(n))
			else
				btn.count:SetText("")
			end
		else
			btn.count:SetText("")
		end
	end
end

local function UpdateDisplay()
	for i = 1, NUM_BUTTONS do
		if buttons[i] then
			UpdateButton(buttons[i], currentSlots[i])
		end
	end
end

local function StartUpdater()
	if updateTicker then return end
	updateTicker = C_Timer.NewTicker(0.1, UpdateDisplay)
end

local function StopUpdater()
	if updateTicker then
		updateTicker:Cancel()
		updateTicker = nil
	end
end

----------------------------------------------------------------
-- Font refresh for cooldown text and count labels
----------------------------------------------------------------
local function RefreshFonts()
	local db = GetDB()
	if not db then return end
	local cdSz = db.cooldownFontSize or 14
	local ctSz = db.countFontSize    or 12
	for _, btn in ipairs(buttons) do
		if btn.count then
			btn.count:SetFont(ADDON_FONT, ctSz, "OUTLINE")
		end
		if btn.cooldown then
			local cdText = GetCooldownText(btn.cooldown)
			if cdText then cdText:SetFont(ADDON_FONT, cdSz, "OUTLINE") end
		end
	end
end

----------------------------------------------------------------
-- Layout — size and position buttons inside container
----------------------------------------------------------------
local function LayoutBar()
	if not container then return end
	local db = GetDB()
	if not db then return end

	local size    = db.buttonSize    or 36
	local spacing = db.buttonSpacing or 4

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
-- Show / hide the custom bar
----------------------------------------------------------------
local function ShowBar()
	if not container then return end
	currentSlots = GetBarSlots()
	LayoutBar()
	RefreshFonts()
	UpdateDisplay()
	container:Show()
	StartUpdater()
end

local function HideBar()
	if not container then return end
	StopUpdater()
	container:Hide()
end

----------------------------------------------------------------
-- ElvUI bar hide / restore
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
-- Pure display button creation
-- A plain Frame (no Button template) — no input capture, no secure
-- framework. Just mirrors the visual state of the action slot.
----------------------------------------------------------------
local function CreateDisplayButton(parent, index)
	local name = "VT_VehicleBtn" .. index
	local btn  = CreateFrame("Frame", name, parent)

	-- Background fill (vtBg path — plain texture, no child frame interference)
	local bg = btn:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetTexture(E.media.blankTex)
	btn.vtBg = bg
	VT:ApplySegmentStyle(btn)

	-- Icon (ARTWORK — above background, below cooldown swipe)
	local icon = btn:CreateTexture(nil, "ARTWORK")
	icon:SetPoint("TOPLEFT",     btn, "TOPLEFT",     2, -2)
	icon:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2,  2)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	btn.icon = icon

	-- Cooldown swipe + countdown text.
	-- pcall-wrapped: CreateFrame("Cooldown",...,"CooldownFrameTemplate") may
	-- fail in 12.x if the template was renamed or restricted for non-secure code.
	local db = GetDB() or P.ValuTools.vehicleBar
	local cdOk, cdResult = pcall(CreateFrame, "Cooldown", name.."Cooldown", btn, "CooldownFrameTemplate")
	if cdOk and cdResult then
		local cd = cdResult
		cd:SetPoint("TOPLEFT",     btn, "TOPLEFT",     2, -2)
		cd:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2,  2)
		if cd.SetDrawSwipe            then cd:SetDrawSwipe(true)              end
		if cd.SetSwipeColor           then cd:SetSwipeColor(0, 0, 0, 0.8)    end
		if cd.SetDrawEdge             then cd:SetDrawEdge(false)              end
		if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(false)  end
		btn.cooldown = cd
		local cdText = GetCooldownText(cd)
		if cdText then cdText:SetFont(ADDON_FONT, db.cooldownFontSize or 14, "OUTLINE") end
	else
		btn.cooldown = nil  -- cooldown swipe unavailable; icon + count still works
	end

	-- Stack / charge count label
	local count = btn:CreateFontString(nil, "OVERLAY")
	count:SetFont(ADDON_FONT, db.countFontSize or 12, "OUTLINE")
	count:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 2)
	count:SetTextColor(1, 1, 1)
	count:SetText("")
	btn.count = count

	return btn
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	init = function()
		-- Container (mover anchor)
		container = CreateFrame("Frame", "VT_VehicleBarFrame", E.UIParent)
		container:SetSize(240, 36)
		container:SetPoint("BOTTOM", E.UIParent, "BOTTOM", 0, 80)
		container:Hide()

		E:CreateMover(container, "VTVehicleBarMover", "ValuTools: Vehicle Bar",
			nil, nil, nil, "ALL,GENERAL")

		-- Create the 6 pure display buttons (pcall per-button so one failure
		-- doesn't abort the rest of init and leave events unregistered)
		for i = 1, NUM_BUTTONS do
			local ok, result = pcall(CreateDisplayButton, container, i)
			if ok then
				buttons[i] = result
			else
				E:Print("|cffff0000ValuTools:|r VehicleBar btn " .. i .. " error: " .. tostring(result))
			end
		end
		LayoutBar()

		-- Events
		local f = CreateFrame("Frame")
		f:RegisterEvent("UNIT_ENTERED_VEHICLE")
		f:RegisterEvent("UNIT_EXITED_VEHICLE")
		f:RegisterEvent("UPDATE_OVERRIDE_ACTIONBAR")
		f:RegisterEvent("UPDATE_VEHICLE_ACTIONBAR")
		f:RegisterEvent("UPDATE_BONUS_ACTIONBAR")
		f:RegisterEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
		f:RegisterEvent("PLAYER_REGEN_ENABLED")
		f:RegisterEvent("PLAYER_ENTERING_WORLD")
		f:SetScript("OnEvent", function(_, event, unit)
			if event == "PLAYER_REGEN_ENABLED" then
				SafeCheck()
			elseif event == "PLAYER_ENTERING_WORLD" then
				C_Timer.After(1, SafeCheck)
			elseif event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
				C_Timer.After(0.5, SafeCheck)
			elseif not unit or unit == "player" then
				C_Timer.After(0.2, SafeCheck)
			end
		end)
	end,

	options = function(args)
		local function isDisabled() return not E.db.ValuTools.vehicleBar.enable end

		args.vehicleBar = {
			order = 7, type = "group", name = "Vehicle Bar",
			args = {
				header = { order = 0, type = "header", name = "Vehicle / Skyriding Bar" },
				desc = {
					order = 1, type = "description",
					name = "Shows a 6-slot display bar when entering a vehicle or skyriding.\n"
						.. "Buttons 1-5 show vehicle/skyriding abilities; button 6 shows exit/dismount.\n"
						.. "This bar is display-only — key bindings remain on ActionBar 1 (kept hidden).\n"
						.. "Position with /moveui.\n",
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
					set = function(_, v)
						E.db.ValuTools.vehicleBar.buttonSize = v
						LayoutBar()
					end,
				},
				buttonSpacing = {
					order = 4, type = "range", name = "Button Spacing", min = 0, max = 20, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.buttonSpacing end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.buttonSpacing = v
						LayoutBar()
					end,
				},
				showCount = {
					order = 5, type = "toggle", name = "Show Count / Charges",
					desc = "Display the item count or charge count on each button.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.showCount ~= false end,
					set = function(_, v) E.db.ValuTools.vehicleBar.showCount = v end,
				},

				-- ── Font Sizes ─────────────────────────────────────────────
				fontHeader = { order = 10, type = "header", name = "Font Sizes" },
				cooldownFontSize = {
					order = 11, type = "range", name = "Cooldown Countdown Size", min = 6, max = 30, step = 0.1,
					desc = "Size of the countdown number shown during a cooldown.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.cooldownFontSize or 14 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.cooldownFontSize = v
						RefreshFonts()
					end,
				},
				countFontSize = {
					order = 12, type = "range", name = "Count / Charges Size", min = 6, max = 20, step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countFontSize or 12 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.countFontSize = v
						RefreshFonts()
					end,
				},

				-- ── Hide bars ──────────────────────────────────────────────
				hideHeader = { order = 20, type = "header", name = "Hide Bars While Active" },
			},
		}

		local order = 21
		for i, key in ipairs(barKeys) do
			local k = key
			local barNum = tonumber(barNames[i]:match("(%d+)$"))
			args.vehicleBar.args[k] = {
				order = order, type = "toggle",
				name = "Hide Bar " .. barNum,
				desc = barNum == 1 and "Bar 1 pages to skyriding abilities while mounted — hide to avoid duplicate buttons." or nil,
				disabled = isDisabled,
				get = function() return E.db.ValuTools.vehicleBar[k] end,
				set = function(_, v) E.db.ValuTools.vehicleBar[k] = v end,
			}
			order = order + 1
		end
	end,
})
