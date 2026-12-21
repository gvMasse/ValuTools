local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local VT_FONT = (E.Libs and E.Libs.LSM and E.Libs.LSM:Fetch("font", "Expressway"))
	or E.media.normFont

local CreateFrame = CreateFrame
local RegisterStateDriver, UnregisterStateDriver = RegisterStateDriver, UnregisterStateDriver
local pairs, ipairs, wipe = pairs, ipairs, wipe

-- Bar index from C_ActionBar (the old Get*BarIndex globals only exist while
-- Blizzard_DeprecatedActionBar is loaded). Returns the numeric index (> 0) or the
-- provided default.
local function _barIdx(name, default)
	local fn = C_ActionBar[name]
	if fn then
		local ok, v = pcall(fn)
		if ok and type(v) == "number" and v > 0 then return v end
	end
	return default
end

----------------------------------------------------------------
-- Defaults
----------------------------------------------------------------
P.ValuTools.vehicleBar = {
	enable = false,
	buttonSize = 36,
	buttonSpacing = 4,
	showHotkey = true,
	hotkeySize = 11,
	showMacroLabel = false,
	countSize = 11,
	cooldownSize = 11,
	countOffsetX = 0,
	countOffsetY = 0,
	countAnchor = "BOTTOMRIGHT",
	hotkeyOffsetX = 0,
	hotkeyOffsetY = 0,
	hotkeyAnchor = "TOPRIGHT",
	-- Bar hide toggles
	hideBar1 = false,
	hideBar2 = true,
	hideBar3 = true,
	hideBar4 = true,
	hideBar5 = true,
	hideBar6 = true,
	hideBar7 = false,
	hideBar8 = false,
	hideBar9 = false,
	hideBar10 = false,
}

----------------------------------------------------------------
-- Locals
----------------------------------------------------------------
local NUM_BUTTONS = 7 -- 6 abilities + 1 exit/dismount (slot 12)

local barKeys = {
	"hideBar1",
	"hideBar2",
	"hideBar3",
	"hideBar4",
	"hideBar5",
	"hideBar6",
	"hideBar7",
	"hideBar8",
	"hideBar9",
	"hideBar10",
}
local barNames = {
	"ElvUI_Bar1",
	"ElvUI_Bar2",
	"ElvUI_Bar3",
	"ElvUI_Bar4",
	"ElvUI_Bar5",
	"ElvUI_Bar6",
	"ElvUI_Bar7",
	"ElvUI_Bar8",
	"ElvUI_Bar9",
	"ElvUI_Bar10",
}

local container
local savedVisibility = {}
local barsHidden = false

local function GetDB() return E.db.ValuTools and E.db.ValuTools.vehicleBar end

----------------------------------------------------------------
-- ElvUI bar hide / restore
----------------------------------------------------------------
-- CONFIRMED in-game: entering a vehicle almost always happens mid-combat (scripted
-- dungeon/raid mechanics), and the old InCombatLockdown() guard here silently no-op'd
-- with no retry - unlike RestoreBars below, which already deferred to
-- PLAYER_REGEN_ENABLED. Net effect: bars never got hidden for an entire combat vehicle
-- segment, with no error since the guard is a plain early-return, not a blocked call.
-- Fix: use SetAlpha instead of Hide()/Show(). SetAlpha is not a restricted action, so
-- this works immediately regardless of combat state and the InCombatLockdown() guard
-- (and RestoreBars' deferred-retry frame) are no longer needed at all.
local function HideBars()
	if barsHidden then return end
	local db = GetDB()
	if not db then return end
	barsHidden = true
	for i, key in ipairs(barKeys) do
		if db[key] then
			local bar = _G[barNames[i]]
			if bar then
				savedVisibility[barNames[i]] = bar:GetAlpha()
				bar:SetAlpha(0)
			end
		end
	end
end

local function RestoreBars()
	if not barsHidden then return end
	barsHidden = false
	for name, alpha in pairs(savedVisibility) do
		local bar = _G[name]
		if bar then bar:SetAlpha(alpha) end
	end
	wipe(savedVisibility)
end

----------------------------------------------------------------
-- Button config — applies LAB overlay visibility + hotkey font
----------------------------------------------------------------
local function RefreshButtonConfig()
	if not container then return end
	local db = GetDB() or P.ValuTools.vehicleBar
	local hideMacro = db.showMacroLabel ~= true
	local hideHotkey = db.showHotkey == false
	local hkSize = db.hotkeySize or 11
	local hkFont = VT_FONT or "Fonts\\ARIALN.TTF"

	for _, btn in ipairs(container.buttons) do
		if btn.UpdateConfig then
			-- border=true → LAB clears NormalTexture instead of calling
			-- SetNormalAtlas("UI-HUD-ActionBar-IconFrame-AddRow") on every UpdateIcon.
			-- borderIfEmpty=true does the same for empty action slots.
			btn:UpdateConfig({
				hideElements = {
					macro = hideMacro,
					hotkey = hideHotkey,
					border = true,
					borderIfEmpty = true,
				},
				showGrid = true,
			})
		end
		-- LAB exposes the hotkey fontstring as btn.HotKey (capital H+K)
		local hkFS = btn.HotKey
		if hkFS then
			if hkFS.SetFont then
				hkFS:SetFont(hkFont, hkSize, "OUTLINE")
				local hkAnchor = db.hotkeyAnchor or "TOPRIGHT"
				hkFS:ClearAllPoints()
				hkFS:SetPoint(hkAnchor, btn, hkAnchor, db.hotkeyOffsetX or 0, db.hotkeyOffsetY or 0)
			end
			-- Re-apply visibility based on user setting (LAB's UpdateHotkeys also
			-- controls this, but an explicit sync here prevents stale hide state).
			if db.showHotkey ~= false then
				if hkFS.Show then hkFS:Show() end
			end
		end
		-- LAB exposes the stack count as btn.Count (capital C)
		local cntFS = btn.Count
		if cntFS then
			if cntFS.SetFont then
				cntFS:SetFont(hkFont, db.countSize or 11, "OUTLINE")
				local cAnchor = db.countAnchor or "BOTTOMRIGHT"
				cntFS:ClearAllPoints()
				cntFS:SetPoint(cAnchor, btn, cAnchor, db.countOffsetX or 0, db.countOffsetY or 0)
			end
			-- Force opaque white — LAB or ElvUI skinning can set the text color
			-- alpha to 0, making the fontstring invisible even when shown:true.
			if cntFS.SetTextColor then cntFS:SetTextColor(1, 1, 1, 1) end
			if cntFS.SetAlpha then cntFS:SetAlpha(1) end
			-- Ensure Count is visible — LAB's UpdateCount sets text but never
			-- calls Show(), so if anything upstream hid it the text never appears.
			if cntFS.Show then cntFS:Show() end
			-- Hook UpdateCount so LAB can't re-hide Count after RefreshButtonConfig.
			-- LAB calls Count:Hide() when GetDisplayCount() returns 0; we re-show
			-- it only when there's actual non-empty text so we don't show "0".
			if not btn._vtCountHooked and btn.UpdateCount then
				btn._vtCountHooked = true
				hooksecurefunc(btn, "UpdateCount", function(self)
					local cnt = self.Count
					if not cnt then return end
					local text = cnt.GetText and cnt:GetText() or ""
					if text ~= "" and text ~= "0" then
						if cnt.SetTextColor then cnt:SetTextColor(1, 1, 1, 1) end
						if cnt.SetAlpha then cnt:SetAlpha(1) end
						if cnt.Show then cnt:Show() end
					end
				end)
			end
		end
		-- Enable and resize cooldown countdown text
		if btn.cooldown then
			btn.cooldown:SetHideCountdownNumbers(false)
			for _, region in next, { btn.cooldown:GetRegions() } do
				if region.IsObjectType and region:IsObjectType("FontString") then
					region:SetFont(hkFont, db.cooldownSize or 11, "OUTLINE")
					break
				end
			end
		end
	end
end

----------------------------------------------------------------
-- Layout
----------------------------------------------------------------
local function LayoutButtons()
	if not container then return end
	local db = GetDB()
	if not db then return end
	local size = db.buttonSize or 36
	local spacing = db.buttonSpacing or 4

	for i, btn in ipairs(container.buttons) do
		btn:SetSize(size, size)
		btn:ClearAllPoints()
		if i == 1 then
			btn:SetPoint("LEFT", container, "LEFT")
		else
			btn:SetPoint("LEFT", container.buttons[i - 1], "RIGHT", spacing, 0)
		end
		-- Square icon, trim 8% border
		if btn.icon then btn.icon:SetTexCoord(unpack(E.TexCoords)) end
	end

	local w = size * NUM_BUTTONS + spacing * (NUM_BUTTONS - 1)
	container:SetSize(w, size)
end

local function UpdateVisibilityDriver()
	if not container then return end
	local db = GetDB()
	if db and db.enable then
		local vis =
			"[petbattle] hide; [vehicleui][overridebar][shapeshift][possessbar][bonusbar:5] show; hide"
		RegisterStateDriver(container, "visibility", vis)
		E:EnableMover(container.mover:GetName())
	else
		UnregisterStateDriver(container, "visibility")
		container:Hide()
		E:DisableMover(container.mover:GetName())
	end
end

----------------------------------------------------------------
-- Register
----------------------------------------------------------------
VT:RegisterSubModule({
	debugKey = "vehicleBar",
	debugLabel = "Vehicle Bar",
	init = function()
		if not E.Libs.LAB then
			E:Print("|cffff0000ValuTools:|r VehicleBar: LAB not found — module disabled.")
			return
		end

		-- Get bar page indices with fallbacks (these return 0 before the player logs in;
		-- fall back to known WoW retail values so the page condition is still valid).
		local overrideIdx = _barIdx("GetOverrideBarIndex", 14)
		local vehicleIdx = _barIdx("GetVehicleBarIndex", 13)
		local tempIdx = _barIdx("GetTempShapeshiftBarIndex", 13)
		-- Every page the game can switch to needs a state on each button, or the button has no action
		-- there and draws empty. These indices moved past 18 in 12.x (the override bar is page 33).
		local maxPage = math.max(40, overrideIdx, vehicleIdx, tempIdx)

		-- SecureHandlerStateTemplate is required for RegisterStateDriver.
		container =
			CreateFrame("Frame", "VT_VehicleBarFrame", E.UIParent, "SecureHandlerStateTemplate")
		container:SetPoint("BOTTOM", E.UIParent, "BOTTOM", 0, 80)
		container:SetSize(260, 36)
		container.buttons = {}

		-- Which action page to show, first matching rule wins (registered after the buttons below, so
		-- every button has its states before the driver first fires). Bonus bar 5 is skyriding.
		local pageRules = {
			{ "[overridebar]", overrideIdx },
			{ "[vehicleui][possessbar]", vehicleIdx },
			{ "[bonusbar:5]", 11 },
			{ "[shapeshift]", tempIdx },
		}
		local pageParts = {}
		for _, rule in ipairs(pageRules) do
			pageParts[#pageParts + 1] = rule[1] .. " " .. rule[2]
		end
		local page = table.concat(pageParts, "; ") .. ";" -- trailing ";": empty default, as before

		-- The macro condition above can only say "possess" / "11" for some states; in that case the
		-- secure handler asks the game which special bar is really up (12 = the plain main bar).
		container:SetAttribute(
			"_onstate-page",
			[[
			local page = newstate
			if page == "possess" or page == "11" then
				page = (HasVehicleActionBar() and GetVehicleBarIndex())
					or (HasOverrideActionBar() and GetOverrideBarIndex())
					or (HasTempShapeshiftActionBar() and GetTempShapeshiftBarIndex())
					or (HasBonusActionBar() and GetBonusBarIndex())
					or 12
			end
			self:SetAttribute("state", page)
			control:ChildUpdate("state", page)
		]]
		)

		-- LAB buttons: slots 1-6 for the abilities, 12 for the exit / dismount button. A button shows
		-- action slot (page - 1) * 12 + slot on page N, and its own slot on page 0 (the default).
		for i = 1, NUM_BUTTONS do
			local index = (i == NUM_BUTTONS) and 12 or i
			local btn = E.Libs.LAB:CreateButton(index, "VT_VehicleButton" .. index, container)
			container.buttons[i] = btn

			btn:SetState(0, "action", index)
			for pageNum = 1, maxPage do
				btn:SetState(pageNum, "action", index + (pageNum - 1) * 12)
			end

			-- Selective strip: clear WoW default button art, preserve btn.icon
			for _, region in next, { btn:GetRegions() } do
				if
					region ~= btn.icon
					and region.IsObjectType
					and region:IsObjectType("Texture")
				then
					region:SetTexture(nil)
					region:Hide()
				end
			end
			-- Hide child Frames that are pure decoration (IconBorder, IconMask, etc.).
			-- IMPORTANT: In WoW 12.x, Count/HotKey/Name FontStrings live inside
			-- ActionButtonTextOverlayContainerMixin — a direct child Frame of btn.
			-- That container must NOT be stripped, or the FontStrings become invisible
			-- (their own IsShown() stays true but their parent is hidden).
			-- We identify the container by checking which child Frame is the parent
			-- of btn.Count / btn.HotKey / btn.Name.
			local keepChildren = {}
			keepChildren[btn.cooldown] = true
			-- Preserve sub-cooldown frames (charge, LOC) so they still render
			if btn.chargeCooldown then keepChildren[btn.chargeCooldown] = true end
			if btn.lossOfControlCooldown then keepChildren[btn.lossOfControlCooldown] = true end
			-- Preserve the text overlay container that parents Count/HotKey/Name.
			local textElements = { btn.Count, btn.HotKey, btn.Name }
			for _, child in next, { btn:GetChildren() } do
				for _, te in ipairs(textElements) do
					if te and te.GetParent and te:GetParent() == child then
						keepChildren[child] = true
						break
					end
				end
			end
			-- Also keep if Count/HotKey/Name happen to be direct child Frames.
			local function keepIfFrame(v)
				if v and v.GetChildren then keepChildren[v] = true end
			end
			keepIfFrame(btn.HotKey)
			keepIfFrame(btn.Count)
			keepIfFrame(btn.Name)
			for _, child in next, { btn:GetChildren() } do
				if not keepChildren[child] then
					child:SetAlpha(0)
					child:Hide()
					child:HookScript("OnShow", function(self)
						self:Hide()
						self:SetAlpha(0)
					end)
				end
			end
			-- Clear NormalAtlas (retail) — SetTexture(nil) alone doesn't clear atlas-set textures
			if btn.SetNormalAtlas then pcall(btn.SetNormalAtlas, btn, "") end
			-- Also clear via GetNormalTexture in case NormalAtlas isn't exposed
			local nt = btn:GetNormalTexture()
			if nt then
				nt:SetTexture(nil)
				nt:SetAtlas(nil)
				nt:Hide()
			end
			-- CONFIRMED in-game (via a from-birth SetBackdropColor/SetBackdrop tracer
			-- with stack traces): init itself was never the bug - StyleButton() never
			-- touches the backdrop, and ApplySegmentStyle correctly lands on 0,0,0,0.5
			-- every time. What actually reverts it is ElvUI's OWN
			-- E:UpdateFrameTemplate() (Core.lua), a generic per-frame refresh that
			-- walks E.frames - ElvUI's global registry of every frame that has ever had
			-- SetTemplate/CreateBackdrop called on it - and resets each one back to its
			-- stored self.template, firing shortly after login (via ElvUI's own
			-- coroutine-batched update system). btn:CreateBackdrop() is ElvUI's OWN
			-- Toolkit function, so our buttons got swept into that registry
			-- automatically. None of this addon's OTHER ApplySegmentStyle callers
			-- (AbilityTimeline, BuffReminders, ClassResources, CooldownManagerCenter)
			-- hit this: they set backdrop properties directly on plain CreateFrame()
			-- frames and never call ElvUI's own SetTemplate, so they're never in
			-- E.frames to begin with - this is a VehicleBar-specific interaction, not
			-- a GlobalStyle-wide bug.
			--
			-- FIX: ElvUI provides an official per-frame opt-out for exactly this -
			-- self.ignoreFrameTemplates skips the frame entirely in
			-- E:UpdateFrameTemplate(). Set it once the backdrop is created (order
			-- relative to StyleButton/ApplySegmentStyle no longer matters, since the
			-- frame is now permanently excluded from ElvUI's refresh instead of merely
			-- winning a temporary race against it).
			if btn.CreateBackdrop then
				btn:CreateBackdrop()
				if btn.backdrop then btn.backdrop.ignoreFrameTemplates = true end
			end
			btn:StyleButton()
			if btn.backdrop then VT:ApplySegmentStyle(btn.backdrop) end
			if btn.icon then
				btn.icon:ClearAllPoints()
				btn.icon:SetAllPoints()
				btn.icon:SetTexCoord(unpack(E.TexCoords))
			end
		end

		-- Register page state driver now that all button states are configured.
		-- Registering early (before SetState calls) can leave buttons stuck on
		-- the wrong page if the driver fires before the buttons are created.
		RegisterStateDriver(container, "page", page)

		LayoutButtons()
		RefreshButtonConfig()

		-- Show/hide hooks fire when the state driver toggles the bar.
		container:HookScript("OnShow", HideBars)
		container:HookScript("OnHide", RestoreBars)

		-- Mover
		E:CreateMover(
			container,
			"VTVehicleBarMover",
			"ValuTools: Vehicle Bar",
			nil,
			nil,
			nil,
			"ALL,GENERAL,VALUTOOLS"
		)

		-- Apply initial visibility driver
		UpdateVisibilityDriver()

		-- Probe (Debug Mode, "Vehicle Bar"): each time the game's bar state changes, print which
		-- macro conditions match, the page we chose, and which of our slots hold an action.
		local function ApiCall(name, ...)
			local fn = C_ActionBar[name] or _G[name]
			if not fn then return "n/a" end
			local ok, v = pcall(fn, ...)
			if not ok then return "err" end
			return tostring(v)
		end
		local function Probe(reason)
			local ok, err = pcall(function()
				local conds = {}
				for _, c in ipairs({
					"vehicleui",
					"overridebar",
					"possessbar",
					"shapeshift",
					"bonusbar:5",
					"petbattle",
				}) do
					if SecureCmdOptionParse("[" .. c .. "] 1") == "1" then conds[#conds + 1] = c end
				end
				VT:DebugPrint(
					"vehicleBar",
					("%s: conditions {%s} page=%s shown=%s | vehicle=%s override=%s temp=%s bonus=%s offset=%s"):format(
						reason,
						table.concat(conds, ","),
						tostring(container:GetAttribute("state")),
						tostring(container:IsShown()),
						ApiCall("HasVehicleActionBar"),
						ApiCall("HasOverrideActionBar"),
						ApiCall("HasTempShapeshiftActionBar"),
						ApiCall("HasBonusActionBar"),
						tostring(GetBonusBarOffset and GetBonusBarOffset())
					)
				)
				local slots = {}
				for _, btn in ipairs(container.buttons) do
					local action = btn._state_action
					local tex = type(action) == "number" and ApiCall("GetActionTexture", action)
						or "-"
					slots[#slots + 1] = ("%s:%s"):format(tostring(action), tex)
				end
				VT:DebugPrint("vehicleBar", "  slots " .. table.concat(slots, " "))
				-- Which pages hold actions in slots 1-6 right now (finds the page the game really uses).
				local filled = {}
				for pageNum = 1, maxPage do
					for slot = 1, 6 do
						if ApiCall("HasAction", slot + (pageNum - 1) * 12) == "true" then
							filled[#filled + 1] = tostring(pageNum)
							break
						end
					end
				end
				VT:DebugPrint("vehicleBar", "  pages with actions: " .. table.concat(filled, ","))
			end)
			if not ok then VT:DebugPrint("vehicleBar", "probe error: " .. tostring(err)) end
		end
		local probeQueued = false
		local function QueueProbe(reason)
			if probeQueued then return end
			probeQueued = true
			C_Timer.After(0.5, function()
				probeQueued = false
				Probe(reason)
			end)
		end
		local probeFrame = CreateFrame("Frame")
		for _, ev in ipairs({
			"UPDATE_BONUS_ACTIONBAR",
			"UPDATE_OVERRIDE_ACTIONBAR",
			"UPDATE_VEHICLE_ACTIONBAR",
			"UPDATE_POSSESS_BAR",
			"UPDATE_SHAPESHIFT_FORM",
			"ACTIONBAR_PAGE_CHANGED",
		}) do
			pcall(probeFrame.RegisterEvent, probeFrame, ev)
		end
		probeFrame:SetScript("OnEvent", function(_, ev) QueueProbe(ev) end)
		container:HookScript("OnAttributeChanged", function(_, name)
			if name == "state" then QueueProbe("page changed") end
		end)
	end,

	options = function(args)
		local function isDisabled() return not E.db.ValuTools.vehicleBar.enable end

		args.vehicleBar = {
			order = 160,
			type = "group",
			name = VT:TabIcon(
				"Vehicle Bar",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Car.tga"
			),
			args = {
				header = { order = 0, type = "header", name = "Vehicle / Skyriding Bar" },
				desc = {
					order = 1,
					type = "description",
					name = "Shows a 7-slot action bar when entering a vehicle, override bar, "
						.. "or while skyriding. Buttons are fully interactive (LAB-backed).\n"
						.. "Position with /moveui.\n",
				},
				enable = {
					order = 2,
					type = "toggle",
					name = "Enable",
					get = function() return E.db.ValuTools.vehicleBar.enable end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.enable = v
						UpdateVisibilityDriver()
					end,
				},
				buttonSize = {
					order = 3,
					type = "range",
					name = "Button Size",
					min = 20,
					max = 64,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.buttonSize end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.buttonSize = v
						LayoutButtons()
					end,
				},
				buttonSpacing = {
					order = 4,
					type = "range",
					name = "Button Spacing",
					min = 0,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.buttonSpacing end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.buttonSpacing = v
						LayoutButtons()
					end,
				},

				-- ── Hide bars ───────────────────────────────────────────────
				-- Text overlays
				textHeader = { order = 10, type = "header", name = "Text Overlays" },
				showHotkey = {
					order = 11,
					type = "toggle",
					name = "Show Hotkey",
					desc = "Show the keybind label on each button.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.showHotkey ~= false end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.showHotkey = v
						RefreshButtonConfig()
					end,
				},
				hotkeySize = {
					order = 12,
					type = "range",
					name = "Hotkey Font Size",
					min = 6,
					max = 20,
					step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.hotkeySize or 11 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.hotkeySize = v
						RefreshButtonConfig()
					end,
				},
				countSize = {
					order = 13,
					type = "range",
					name = "Stack Count Font Size",
					desc = "Size of the stack count text on each button.",
					min = 6,
					max = 20,
					step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.countSize = v
						RefreshButtonConfig()
					end,
				},
				showMacroLabel = {
					order = 14,
					type = "toggle",
					name = "Show Macro Label",
					desc = "Show the ability/macro name beneath each button.",
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.showMacroLabel == true end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.showMacroLabel = v
						RefreshButtonConfig()
					end,
				},
				cooldownSize = {
					order = 15,
					type = "range",
					name = "Cooldown Font Size",
					desc = "Size of the cooldown countdown text on each button.",
					min = 6,
					max = 20,
					step = 1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.cooldownSize or 11 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.cooldownSize = v
						RefreshButtonConfig()
					end,
				},
				countOffsetX = {
					order = 16,
					type = "range",
					name = "Stack X Offset",
					desc = "Horizontal offset of the stack count text (positive = moves left).",
					min = -20,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countOffsetX or 0 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.countOffsetX = v
						RefreshButtonConfig()
					end,
				},
				countOffsetY = {
					order = 17,
					type = "range",
					name = "Stack Y Offset",
					desc = "Vertical offset of the stack count text (positive = moves up).",
					min = -20,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.countOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.countOffsetY = v
						RefreshButtonConfig()
					end,
				},
				hotkeyAnchor = {
					order = 18,
					type = "select",
					name = "Hotkey Anchor",
					desc = "Corner/edge of the button to anchor the hotkey text.",
					disabled = isDisabled,
					values = {
						TOPLEFT = "Top Left",
						TOP = "Top",
						TOPRIGHT = "Top Right",
						LEFT = "Left",
						CENTER = "Center",
						RIGHT = "Right",
						BOTTOMLEFT = "Bot Left",
						BOTTOM = "Bottom",
						BOTTOMRIGHT = "Bot Right",
					},
					get = function() return E.db.ValuTools.vehicleBar.hotkeyAnchor or "TOPRIGHT" end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.hotkeyAnchor = v
						RefreshButtonConfig()
					end,
				},
				hotkeyOffsetX = {
					order = 19,
					type = "range",
					name = "Hotkey X Offset",
					desc = "Horizontal offset of the hotkey text.",
					min = -20,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.hotkeyOffsetX or 0 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.hotkeyOffsetX = v
						RefreshButtonConfig()
					end,
				},
				hotkeyOffsetY = {
					order = 20,
					type = "range",
					name = "Hotkey Y Offset",
					desc = "Vertical offset of the hotkey text.",
					min = -20,
					max = 20,
					step = 0.1,
					disabled = isDisabled,
					get = function() return E.db.ValuTools.vehicleBar.hotkeyOffsetY or 0 end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.hotkeyOffsetY = v
						RefreshButtonConfig()
					end,
				},
				countAnchor = {
					order = 21,
					type = "select",
					name = "Stack Count Anchor",
					desc = "Corner/edge of the button to anchor the stack count text.",
					disabled = isDisabled,
					values = {
						TOPLEFT = "Top Left",
						TOP = "Top",
						TOPRIGHT = "Top Right",
						LEFT = "Left",
						CENTER = "Center",
						RIGHT = "Right",
						BOTTOMLEFT = "Bot Left",
						BOTTOM = "Bottom",
						BOTTOMRIGHT = "Bot Right",
					},
					get = function() return E.db.ValuTools.vehicleBar.countAnchor or "BOTTOMRIGHT" end,
					set = function(_, v)
						E.db.ValuTools.vehicleBar.countAnchor = v
						RefreshButtonConfig()
					end,
				},
				-- Hide bars
				hideHeader = { order = 30, type = "header", name = "Hide Bars While Active" },
			},
		}

		local order = 31
		for i, key in ipairs(barKeys) do
			local k = key
			local barNum = tonumber(barNames[i]:match("(%d+)$"))
			args.vehicleBar.args[k] = {
				order = order,
				type = "toggle",
				name = "Hide Bar " .. barNum,
				disabled = isDisabled,
				get = function() return E.db.ValuTools.vehicleBar[k] end,
				set = function(_, v) E.db.ValuTools.vehicleBar[k] = v end,
			}
			order = order + 1
		end
	end,
})
