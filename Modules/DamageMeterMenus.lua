local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local Segments = VT.DamageMeterSegments
local DM = VT.DamageMeter
local Window = DM.Window

-- The menus of a window: Reset Data and segments, the view picker over the bars, and the addon list.

local ST = Enum.DamageMeterSessionType
local Meter = C_DamageMeter
local issecretvalue = issecretvalue

local function SegmentName(entry)
	local name = entry.name
	if not name or issecretvalue(name) or name == "" then name = ("Combat %d"):format(entry.id) end
	if entry.duration then return ("%s [%s]"):format(name, SecondsToClock(entry.duration)) end
	return name
end

local function AddSegments(win, root)
	local function AddKind(name, kind)
		root:CreateRadio(
			name,
			function() return not win.sessionID and win:Config().sessionType == kind end,
			function() win:SetSession(kind) end
		)
	end
	AddKind(_G.DAMAGE_METER_CURRENT_SESSION or "Current", ST.Current)
	AddKind(_G.DAMAGE_METER_OVERALL_SESSION or "Overall", ST.Overall)
	local list = Meter and Segments.List(DM.DB().maxSegments) or {}
	if #list > 0 then root:CreateDivider() end
	-- Blizzard has no per-fight delete and no "fights kept" setting: this only caps the list.
	for _, entry in ipairs(list) do
		root:CreateRadio(
			SegmentName(entry),
			function() return win.sessionID ~= nil and Segments.SameFight(entry.id, win.sessionID) end,
			function() win:SetSession(nil, entry.id) end
		)
	end
end

-- Right-click on the header, or Ctrl + right-click on the bars: Reset Data (confirmation popup, Shift
-- skips it) and the segments.
function Window:HeaderMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateButton("Reset Data", function()
			if IsShiftKeyDown() then
				DM.ResetData()
			else
				DM.AskReset()
			end
		end)
		AddSegments(self, root:CreateButton("Segments"))
	end)
end

-- The bars open both menus, so everything stays reachable with the header and footer hidden.
function Window:BarsRightClick(owner)
	if IsControlKeyDown() then
		self:HeaderMenu(owner)
	else
		self:TogglePicker()
	end
end

---------------------------------------------------------------------------
-- View picker
---------------------------------------------------------------------------
-- Right-click on the bars replaces them with every meter type in two columns (Damage on the left,
-- Healing and Actions on the right); a left-click picks one, a right-click closes it. Rows are sized
-- to fit the bars area.
local PICKER_COLUMNS = { { 1 }, { 2, 3 } } -- DM.CATEGORIES indexes per column

local function PickerColumn(categories)
	local rows = {}
	for _, index in ipairs(categories) do
		local category = DM.CATEGORIES[index]
		rows[#rows + 1] = { title = category.name }
		for _, meterType in ipairs(category.types) do
			rows[#rows + 1] = { type = meterType }
		end
	end
	return rows
end

local function PickerButton(win)
	local picker = win.picker
	local b = CreateFrame("Button", nil, picker)
	b:RegisterForClicks("AnyUp")
	b.hl = b:CreateTexture(nil, "BACKGROUND")
	b.hl:SetAllPoints()
	b.hl:SetColorTexture(1, 1, 1, 0.08)
	b.hl:Hide()
	b.sel = b:CreateTexture(nil, "BACKGROUND")
	b.sel:SetAllPoints()
	b.sel:Hide()
	b.text = b:CreateFontString(nil, "OVERLAY")
	b.text:SetPoint("LEFT", 4, 0)
	b.text:SetPoint("RIGHT", -4, 0)
	b.text:SetJustifyH("LEFT")
	b.text:SetWordWrap(false)
	b:SetScript("OnEnter", function(self)
		if self.meterType then self.hl:Show() end
	end)
	b:SetScript("OnLeave", function(self) self.hl:Hide() end)
	b:SetScript("OnClick", function(self, button)
		picker:Hide()
		if button == "LeftButton" and self.meterType then win:SetMeterType(self.meterType) end
	end)
	picker.buttons[#picker.buttons + 1] = b
	return b
end

local function FillPickerButton(b, row, current)
	b.meterType = row.type
	if row.title then
		b.text:SetText(row.title)
		b.text:SetTextColor(1, 0.82, 0)
		b.sel:Hide()
		return
	end
	local on = row.type == current
	local shade = on and 1 or 0.85
	local accent = E:ClassColor(E.myclass) or { r = 1, g = 0.82, b = 0 }
	b.text:SetText(DM.TYPE_NAMES[row.type] or "")
	b.text:SetTextColor(shade, shade, shade)
	b.sel:SetColorTexture(accent.r, accent.g, accent.b, 0.35)
	b.sel:SetShown(on)
end

function Window:LayoutPicker()
	local cfg, picker = self:Config(), self.picker
	picker.w, picker.h, picker.cur =
		self.content:GetWidth(), self.content:GetHeight(), cfg.meterType
	local columns = { PickerColumn(PICKER_COLUMNS[1]), PickerColumn(PICKER_COLUMNS[2]) }
	local rowH = math.floor(picker.h / math.max(#columns[1], #columns[2]))
	rowH = math.max(8, math.min(cfg.fontSize + 6, rowH))
	local colW = math.floor(picker.w / #columns)
	local n = 0
	for c, column in ipairs(columns) do
		for r, row in ipairs(column) do
			n = n + 1
			local b = picker.buttons[n] or PickerButton(self)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", picker, "TOPLEFT", (c - 1) * colW, -(r - 1) * rowH)
			b:SetSize(colW, rowH)
			self:Font(b.text, math.min(cfg.fontSize, rowH - 2))
			FillPickerButton(b, row, cfg.meterType)
		end
	end
end

-- While it is open: follows a change of view or size, and does nothing otherwise.
function Window:RefreshPicker()
	local picker, content = self.picker, self.content
	if not (picker and picker:IsShown()) then return end
	local sameSize = picker.w == content:GetWidth() and picker.h == content:GetHeight()
	if not sameSize or picker.cur ~= self:Config().meterType then self:LayoutPicker() end
end

local function BuildPicker(content)
	local picker = CreateFrame("Frame", nil, content)
	picker:SetAllPoints(content)
	picker:SetFrameLevel(content:GetFrameLevel() + 20)
	picker:EnableMouse(true)
	picker.bg = picker:CreateTexture(nil, "BACKGROUND")
	picker.bg:SetAllPoints()
	picker.bg:SetColorTexture(0.05, 0.05, 0.05, 0.92)
	picker:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then self:Hide() end
	end)
	picker.buttons = {}
	picker:Hide()
	return picker
end

function Window:TogglePicker()
	self.picker = self.picker or BuildPicker(self.content)
	if self.picker:IsShown() then
		self.picker:Hide()
	else
		self:LayoutPicker()
		self.picker:Show()
	end
end

---------------------------------------------------------------------------
-- Addon list
---------------------------------------------------------------------------
-- Blizzard's addon compartment (the minimap button listing addons) as our own menu, built from its
-- registeredAddons list the same way Blizzard's AddonCompartmentMixin does. Blizzard's button is never
-- moved or touched (ElvUI's minimap places it); the entries' callbacks are addon code either way.
local function StripLinks(text)
	return C_StringUtil and C_StringUtil.StripHyperlinks and C_StringUtil.StripHyperlinks(text)
		or text
end

local function AddAddon(root, data)
	local button = root:CreateButton(data.text, data.func)
	local icon = data.icon
	if icon then
		button:AddInitializer(function(btn)
			local tex = btn:AttachTexture()
			tex:SetSize(16, 16)
			tex:SetPoint("RIGHT")
			if C_Texture.GetAtlasInfo(icon) then
				tex:SetAtlas(icon)
			else
				tex:SetTexture(icon)
			end
		end)
	end
	if data.funcOnEnter then button:SetOnEnter(data.funcOnEnter) end
	if data.funcOnLeave then button:SetOnLeave(data.funcOnLeave) end
end

function DM.CompartmentMenu(owner)
	local source = _G.AddonCompartmentFrame and _G.AddonCompartmentFrame.registeredAddons
	if not source then return end
	local list = {}
	for i, data in ipairs(source) do
		list[i] = data
	end
	table.sort(
		list,
		function(a, b) return strcmputf8i(StripLinks(a.text), StripLinks(b.text)) < 0 end
	)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(_G.ADDONS or "AddOns")
		for _, data in ipairs(list) do
			AddAddon(root, data)
		end
	end)
end
