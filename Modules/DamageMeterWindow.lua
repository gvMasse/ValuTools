local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local DT = E:GetModule("DataTexts")
local LSM = E.Libs.LSM
local Segments = VT.DamageMeterSegments
local DM = VT.DamageMeter

-- One damage meter window: what it shows, its frames and their layout. The bars' content, the menus
-- and the tooltips are in DamageMeterBars, DamageMeterMenus and DamageMeterTooltips.
--
-- Header and footer datatexts are real ElvUI datatext panels (DT:RegisterPanel + DT:UpdatePanelInfo):
-- their slot assignments live in E.db.datatexts.panels, so the same slots also show up under
-- ElvUI > DataTexts > Panels.

local Window = {}
Window.__index = Window
DM.Window = Window

local ST = Enum.DamageMeterSessionType
local Meter = C_DamageMeter

-- sessionID: a numbered segment; nil = the sessionType setting (Current / Overall)
-- shownID: the segment on screen: sessionID, or what stands in for an empty current one
-- shownFight: the fight on screen when it is several of the game's segments joined
for id = 1, DM.MAX_WINDOWS do
	local suffix = id == 1 and "" or id
	DM.windows[id] = setmetatable({
		id = id,
		offset = 0,
		bars = {},
		frameName = "VT_DamageMeterFrame" .. suffix,
		moverName = "VTDamageMeterMover" .. suffix,
		headerDT = "VT_DamageMeterHeader" .. suffix,
		footerDT = "VT_DamageMeterFooter" .. suffix,
	}, Window)
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function Window:Config()
	local cfg = DM.DB()
	return self.id == 1 and cfg or cfg.windows[self.id]
end

function Window:Exists() return self.id == 1 or self:Config().active end

function Window:IsActive() return DM.DB().enable and self:Exists() end

function Window:Label()
	local name = self:Config().name
	return name ~= "" and name or ("Window %d"):format(self.id)
end

local function MoverLabel(win)
	local name = win:Config().name
	if name ~= "" then return "ValuTools: Damage Meter (" .. name .. ")" end
	return "ValuTools: Damage Meter" .. (win.id == 1 and "" or " " .. win.id)
end

---------------------------------------------------------------------------
-- What it shows
---------------------------------------------------------------------------
function Window:FollowsCurrent()
	return not self.sessionID and self:Config().sessionType == ST.Current
end

-- Whether a meter update can change what this window shows.
function Window:IsAbout(meterType, id)
	if meterType ~= self:Config().meterType then return false end
	return not self.sessionID or Segments.SameFight(id, self.sessionID)
end

function Window:Reset()
	self.sessionID = nil
	self.offset = 0
end

function Window:SetMeterType(meterType)
	self:Config().meterType = meterType
	self.offset = 0
	self:Refresh()
end

function Window:SetSession(kind, id)
	self.sessionID = id
	if not id then self:Config().sessionType = kind end
	self.offset = 0
	self:Refresh()
end

-- The boss fight the chosen segment is a piece of, if any.
local function ChosenFight(win)
	if win.shownID then return Segments.FightOf(win.shownID) end
	return win:FollowsCurrent() and Segments.FightOf() or nil
end

local function GameSession(win, cfg)
	if win.shownID then
		local ok, session = pcall(Meter.GetCombatSessionFromID, win.shownID, cfg.meterType)
		if ok then return session end
		win.sessionID, win.shownID = nil, nil
	end
	local ok, session = pcall(Meter.GetCombatSessionFromType, cfg.sessionType, cfg.meterType)
	return ok and session or nil
end

function Window:FetchSession()
	self.shownFight = nil
	if DM.testMode then return DM.TestSession() end
	if not Meter then return nil end
	self.shownID = self.sessionID
	if self:FollowsCurrent() then self.shownID = Segments.StandIn() end
	local cfg, fight = self:Config(), ChosenFight(self)
	local whole = fight and Segments.Join(fight, cfg.meterType)
	if whole then
		self.shownFight = fight
		return whole
	end
	return GameSession(self, cfg)
end

local function ListedDuration(id)
	local ok, list = pcall(Meter.GetAvailableCombatSessions)
	for _, s in ipairs(ok and list or {}) do
		if s.sessionID == id then return s.durationSeconds end
	end
	return nil
end

local function GameDuration(win)
	if win.shownID then return ListedDuration(win.shownID) end
	local ok, seconds = pcall(Meter.GetSessionDurationSeconds, win:Config().sessionType)
	return ok and seconds or nil
end

-- Fight length in seconds, plain number or nil. Same sources as Blizzard's own meter: the session
-- list for a numbered fight, GetSessionDurationSeconds for Current / Overall.
function Window:SessionDuration()
	if DM.testMode then return 206 end
	if not Meter then return nil end
	if self.shownFight then return (Segments.Duration(self.shownFight)) end
	local seconds = DM.Plain(GameDuration(self))
	return seconds and seconds > 0 and seconds or nil
end

function Window:SessionLabel()
	if DM.testMode then return "Preview" end
	if self.sessionID then return ("#%d"):format(self.sessionID) end
	if self:Config().sessionType == ST.Overall then
		return _G.DAMAGE_METER_OVERALL_SESSION or "Overall"
	end
	return nil
end

local VISIBLE = {
	GROUP = function() return IsInGroup() end,
	INSTANCE = function()
		local inInstance, kind = IsInInstance()
		return inInstance and kind ~= "pvp" and kind ~= "arena" or false
	end,
	COMBAT = function() return UnitAffectingCombat("player") end,
}

local function ShouldShow(win)
	if not win:IsActive() then return false end
	local rule = VISIBLE[win:Config().visibility]
	return DM.testMode or not rule or rule()
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
function Window:Font(fs, size)
	local cfg = self:Config()
	fs:FontTemplate(cfg.font ~= "" and cfg.font or nil, size or cfg.fontSize, cfg.fontOutline)
	return fs
end

local function DataPanel(parent, name)
	local panel = CreateFrame("Frame", name, parent)
	panel:SetFrameLevel(parent:GetFrameLevel() + 2)
	panel.db = {
		numPoints = 1,
		textJustify = "CENTER",
		backdrop = false,
		border = false,
		vertical = false,
		fonts = { enable = true },
	}
	DT:RegisterPanel(panel, 1, "ANCHOR_TOP", 0, 4)
	return panel
end

-- The header or footer strip, with a 1px line in ElvUI's border color between it and the bars.
local function Strip(win, linePoint, stripPoint)
	local strip = CreateFrame("Frame", nil, win.frame)
	strip.bg = strip:CreateTexture(nil, "BACKGROUND")
	strip.bg:SetAllPoints()
	strip.bg:SetColorTexture(0, 0, 0, 0.25)
	strip.line = strip:CreateTexture(nil, "BORDER")
	local r, g, b = unpack(E.media.bordercolor)
	strip.line:SetColorTexture(r, g, b, 1)
	strip.line:SetPoint(linePoint .. "LEFT", strip, stripPoint .. "LEFT")
	strip.line:SetPoint(linePoint .. "RIGHT", strip, stripPoint .. "RIGHT")
	return strip
end

local function BuildHeader(win)
	local header = Strip(win, "TOP", "BOTTOM")
	header.title = CreateFrame("Button", nil, header)
	header.title:RegisterForClicks("AnyUp")
	header.title:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			win:HeaderMenu(self)
		else
			win:TogglePicker()
		end
	end)
	header:EnableMouse(true)
	header:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then win:HeaderMenu(self) end
	end)
	header.text = header.title:CreateFontString(nil, "OVERLAY")
	header.text:SetPoint("LEFT")
	header.text:SetWordWrap(false)
	header.dt = DataPanel(header, win.headerDT)
	return header
end

local function BuildFooter(win)
	local footer = Strip(win, "BOTTOM", "TOP")
	footer.dt = DataPanel(footer, win.footerDT)
	local addons = CreateFrame("Button", nil, footer)
	addons:RegisterForClicks("AnyUp")
	addons.tex = addons:CreateTexture(nil, "ARTWORK")
	addons.tex:SetAllPoints()
	addons.tex:SetTexture(DM.ICONS .. "DMAddons.tga")
	addons.tex:SetAlpha(0.75)
	addons:SetScript("OnClick", function(self) DM.CompartmentMenu(self) end)
	addons:SetScript("OnEnter", function(self)
		self.tex:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(_G.ADDONS or "AddOns", 1, 1, 1)
		GameTooltip:Show()
	end)
	addons:SetScript("OnLeave", function(self)
		self.tex:SetAlpha(0.75)
		GameTooltip:Hide()
	end)
	footer.addons = addons
	return footer
end

local function BuildFrame(win)
	local frame = CreateFrame("Frame", win.frameName, E.UIParent)
	frame:SetTemplate("Transparent")
	frame:SetFrameStrata("LOW")
	frame:SetClampedToScreen(true)
	frame:SetSize(win:Config().width, 200)
	frame:SetPoint("BOTTOMRIGHT", E.UIParent, "BOTTOMRIGHT", -400, 200)
	frame:EnableMouse(true)
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		win.offset = math.max(0, win.offset - delta)
		win:Refresh()
	end)
	frame:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then win:BarsRightClick(self) end
	end)
	return frame
end

function Window:Build()
	self.frame = BuildFrame(self)
	self.header = BuildHeader(self)
	self.content = CreateFrame("Frame", nil, self.frame)
	self.footer = BuildFooter(self)
	E:CreateMover(
		self.frame,
		self.moverName,
		MoverLabel(self),
		nil,
		nil,
		nil,
		"ALL,GENERAL,VALUTOOLS",
		function() return not self:IsActive() end
	)
end

-- The mover stays usable while the window is hidden by its Show rule (combat only etc.), so it can
-- still be placed out of combat; it is only switched off with the window.
function Window:ToggleMover(enabled)
	local name = self.moverName
	if enabled then
		if E.DisabledMovers[name] then E:EnableMover(name) end
		local mover = self.frame.mover
		mover.textString = MoverLabel(self)
		mover.text:SetText(mover.textString)
	elseif E.CreatedMovers[name] then
		E:DisableMover(name)
	end
end

-- ElvUI resizes a mover with its frame only out of combat and never retries what it skipped.
function Window:SyncMoverSize()
	if not (self.frame and self.frame.mover) then return end
	self.pendingMoverSize = InCombatLockdown()
	if not self.pendingMoverSize then self.frame.mover:SetSize(self.frame:GetSize()) end
end

-- Left of the other window, or right of it when there is no room.
function Window:PlaceBeside(other)
	local mover = other.frame and other.frame.mover
	local left = mover and mover:GetLeft()
	if not left then return end
	local step = mover:GetWidth() + 4
	local x = left >= step and left - step or left + step
	E.db.movers = E.db.movers or {}
	E.db.movers[self.moverName] = ("BOTTOMLEFT,UIParent,BOTTOMLEFT,%d,%d"):format(
		E:Round(x),
		E:Round(mover:GetBottom())
	)
end

---------------------------------------------------------------------------
-- Datatext panels
---------------------------------------------------------------------------
-- ElvUI only offers a "Delete" for a panel that isn't in its defaults, so ours are added there too.
local function EnsurePanel(name)
	local panels = E.db.datatexts.panels
	P.datatexts.panels[name] = P.datatexts.panels[name] or DM.PanelDefaults()
	panels[name] = panels[name] or DM.PanelDefaults()
	return panels[name]
end

-- part: "header" or "footer"
function Window:DataText(part, slot) return EnsurePanel(self[part .. "DT"])[slot] or "" end

function Window:SetDataText(part, slot, value) EnsurePanel(self[part .. "DT"])[slot] = value end

function Window:CopyDataTexts(source)
	for _, part in ipairs({ "header", "footer" }) do
		for slot = 1, DM.MAX_DT_SLOTS do
			self:SetDataText(part, slot, source:DataText(part, slot))
		end
	end
end

-- Adds or removes our panels in ElvUI's own datatext options, which list them once, on load.
function Window:ListDataTexts(add)
	if not DT.SetupPanelOptions then return end
	for _, name in ipairs({ self.headerDT, self.footerDT }) do
		if add then
			DT:SetupPanelOptions(name)
		else
			E.Options.args.datatexts.args.panels.args[name] = nil
		end
	end
end

-- Drops what a removed window leaves in ElvUI's profile: its position and its datatexts.
function Window:Forget()
	if E.db.movers then E.db.movers[self.moverName] = nil end
	self:ListDataTexts(false)
	E.db.datatexts.panels[self.headerDT] = nil
	E.db.datatexts.panels[self.footerDT] = nil
end

-- The datatext's own text color (its label). The value part is colored by ElvUI's global Value
-- Color (General > Media), which every datatext writes into its text itself.
local function ColorDataPanel(panel, color)
	for _, dt in ipairs(panel.dataPanels or {}) do
		if dt.text then dt.text:SetTextColor(color.r, color.g, color.b) end
	end
end

function Window:ColorDataTexts(panelName)
	if not self.frame then return end
	if panelName == self.headerDT then
		ColorDataPanel(self.header.dt, self:Config().header.dtColor)
	elseif panelName == self.footerDT then
		ColorDataPanel(self.footer.dt, self:Config().footer.dtColor)
	end
end

local function ReleaseDataPanel(panel, name)
	local saved = E.db.datatexts.panels[name]
	if saved then saved.enable = false end
	panel:Hide()
	for _, dt in ipairs(panel.dataPanels or {}) do
		DT:CleanPanel(dt)
	end
end

local function SetPanelFont(fonts, cfg, size)
	fonts.font = cfg.font ~= "" and cfg.font or E.db.general.font
	fonts.fontSize = size
	fonts.fontOutline = cfg.fontOutline
end

local function UpdateDataPanel(win, panel, name, part)
	if not part.enable or part.dtSlots == 0 then return ReleaseDataPanel(panel, name) end
	EnsurePanel(name).enable = true
	panel.db.numPoints = part.dtSlots
	panel.db.textJustify = part.dtJustify
	SetPanelFont(panel.db.fonts, win:Config(), part.dtFontSize)
	panel.numPoints = part.dtSlots
	panel:Show()
	-- DT.LoadedInfo.font is set by ElvUI's first LoadDataTexts; before that ElvUI will do it itself.
	if DT.LoadedInfo and DT.LoadedInfo.font then DT:UpdatePanelInfo(name, panel) end
	ColorDataPanel(panel, part.dtColor)
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
-- Pixel sizes, scaled once: everything below is sums of these.
local function Measure(cfg)
	local pixel = E:Scale(1)
	local m =
		{ pad = pixel, line = pixel, row = E:Scale(cfg.rowHeight), gap = E:Scale(cfg.rowSpacing) }
	-- A strip's own height, and with its 1px border line.
	local function StripHeight(part)
		if not part.enable then return 0, 0 end
		local height = E:Scale(part.height)
		return height, height + m.line
	end
	m.header, m.headerBlock = StripHeight(cfg.header)
	m.footer, m.footerBlock = StripHeight(cfg.footer)
	m.bars = cfg.rows * m.row + (cfg.rows - 1) * m.gap
	m.height = m.pad + m.headerBlock + m.bars + m.footerBlock + m.pad
	return m
end

local function LayoutHeader(win, cfg, m)
	local header, hcfg = win.header, cfg.header
	header.line:SetHeight(m.line)
	header:SetShown(hcfg.enable)
	header:ClearAllPoints()
	header:SetPoint("TOPLEFT", m.pad, -m.pad)
	header:SetPoint("TOPRIGHT", -m.pad, -m.pad)
	header:SetHeight(math.max(m.header, 1))
	win:Font(header.text, hcfg.fontSize)
	header.text:SetTextColor(hcfg.titleColor.r, hcfg.titleColor.g, hcfg.titleColor.b)
	header.title:ClearAllPoints()
	header.title:SetPoint("LEFT", E:Scale(cfg.textOffset), 0)
	header.title:SetHeight(math.max(m.header, 1))
	-- The title's text, visibility and the datatext anchors are set in UpdateTitle (the title
	-- collapses whenever it has nothing to show).
	header.titleAnchored = nil
	win:UpdateTitle()
end

-- The addon compartment button on one side, the datatexts fill the rest.
local function LayoutFooterContent(footer, side, height)
	local addons, dt = footer.addons, footer.dt
	local inset = E:Scale(3)
	addons:SetShown(side ~= "NONE")
	addons:ClearAllPoints()
	dt:ClearAllPoints()
	dt:SetPoint("TOPLEFT")
	dt:SetPoint("BOTTOMRIGHT")
	if side == "NONE" then return end
	local size = math.max(height - E:Scale(6), E:Scale(8))
	addons:SetSize(size, size)
	if side == "LEFT" then
		addons:SetPoint("LEFT", inset, 0)
		dt:SetPoint("TOPLEFT", inset + size + inset, 0)
	else
		addons:SetPoint("RIGHT", -inset, 0)
		dt:SetPoint("BOTTOMRIGHT", -(inset + size + inset), 0)
	end
end

local function LayoutFooter(win, cfg, m)
	local footer = win.footer
	footer.line:SetHeight(m.line)
	footer:SetShown(cfg.footer.enable)
	footer:ClearAllPoints()
	footer:SetPoint("BOTTOMLEFT", m.pad, m.pad)
	footer:SetPoint("BOTTOMRIGHT", -m.pad, m.pad)
	footer:SetHeight(math.max(m.footer, 1))
	LayoutFooterContent(footer, cfg.footer.compartment, m.footer)
end

local function LayoutBars(win, cfg, m)
	local content = win.content
	content:ClearAllPoints()
	content:SetPoint("TOPLEFT", m.pad, -(m.pad + m.headerBlock))
	content:SetPoint("TOPRIGHT", -m.pad, -(m.pad + m.headerBlock))
	content:SetHeight(m.bars)
	local texture = LSM:Fetch("statusbar", cfg.texture) or E.media.normTex
	for i = 1, cfg.rows do
		local bar = win.bars[i] or win:CreateBar(i)
		local y = -(i - 1) * (m.row + m.gap)
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
		bar:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, y)
		bar:SetHeight(m.row)
		win:LayoutBar(bar, texture, m)
	end
	for i = cfg.rows + 1, #win.bars do
		win.bars[i].entry = nil
		win.bars[i]:Hide()
	end
end

function Window:Layout()
	local cfg = self:Config()
	local m = Measure(cfg)
	self.frame:SetSize(E:Scale(cfg.width), m.height)
	self:SyncMoverSize()
	LayoutHeader(self, cfg, m)
	LayoutBars(self, cfg, m)
	LayoutFooter(self, cfg, m)
	UpdateDataPanel(self, self.header.dt, self.headerDT, cfg.header)
	UpdateDataPanel(self, self.footer.dt, self.footerDT, cfg.footer)
end

---------------------------------------------------------------------------
-- Updates
---------------------------------------------------------------------------
function Window:Refresh()
	if not self.frame then return end
	local shown = ShouldShow(self)
	self.frame:SetShown(shown)
	if not shown then return end
	self:Render()
	self:RefreshPicker()
end

function Window:Update()
	if self:IsActive() then
		if not self.frame then self:Build() end
		EnsurePanel(self.headerDT)
		EnsurePanel(self.footerDT)
		self:ToggleMover(true)
		self:Layout()
		self:Refresh()
	elseif self.frame then
		self.frame:Hide()
		self:ToggleMover(false)
		ReleaseDataPanel(self.header.dt, self.headerDT)
		ReleaseDataPanel(self.footer.dt, self.footerDT)
	end
end
