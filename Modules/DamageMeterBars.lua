local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local DM = VT.DamageMeter
local Window, Num = DM.Window, DM.Num

-- The bars of a window and its title: creation, texts, colors and the redraw.

local MT = Enum.DamageMeterType
local Meter = C_DamageMeter
local issecretvalue = issecretvalue

-- One set of value formats per bracket style, so a redraw builds no strings for them.
local function Formats(open, close)
	return {
		both = "%s " .. open .. "%s, %.0f%%" .. close,
		single = "%s " .. open .. "%s" .. close,
		percent = "%s " .. open .. "%.0f%%" .. close,
	}
end
local FORMATS =
	{ PARENTHESES = Formats("(", ")"), SQUARE = Formats("[", "]"), NONE = Formats("", "") }

---------------------------------------------------------------------------
-- Test data
---------------------------------------------------------------------------
local TEST_SOURCES = {
	{ "Arthas", "DEATHKNIGHT" },
	{ "Gul'dan", "WARLOCK" },
	{ "Sylvanas", "HUNTER" },
	{ "Illidan", "DEMONHUNTER" },
	{ "Thrall", "SHAMAN" },
	{ "Uther", "PALADIN" },
	{ "Jaina", "MAGE" },
	{ "Valeera", "ROGUE" },
	{ "Anduin", "PRIEST" },
	{ "Varian", "WARRIOR" },
	{ "Chromie", "EVOKER" },
	{ "Chen", "MONK" },
	{ "Malfurion", "DRUID" },
}

function DM.TestSession()
	local sources, total = {}, 0
	local amount = 1.4e6
	for i, info in ipairs(TEST_SOURCES) do
		local mine = i == #TEST_SOURCES
		sources[i] = {
			name = mine and UnitName("player") or info[1],
			classFilename = mine and E.myclass or info[2],
			totalAmount = amount,
			amountPerSecond = amount / 120,
			isLocalPlayer = mine,
			deathRecapID = 0,
			deathTimeSeconds = 0,
		}
		total = total + amount
		amount = math.floor(amount * 0.86)
	end
	return { combatSources = sources, maxAmount = sources[1].totalAmount, totalAmount = total }
end

---------------------------------------------------------------------------
-- Building the bars
---------------------------------------------------------------------------
function Window:CreateBar(index)
	local win = self
	local bar = CreateFrame("Button", nil, win.content)
	bar:RegisterForClicks("AnyUp")
	bar:SetScript("OnClick", function(frame, button)
		if button == "RightButton" then
			win:BarsRightClick(frame)
		elseif button == "LeftButton" and win:Config().meterType == MT.Deaths then
			if not DM.testMode then DM.PrintDeathRecapLink(frame.entry) end
		end
	end)
	bar:SetScript("OnEnter", function(frame) win:BarTooltip(frame) end)
	bar:SetScript("OnLeave", GameTooltip_Hide)

	bar.icon = bar:CreateTexture(nil, "ARTWORK")
	bar.status = CreateFrame("StatusBar", nil, bar)
	bar.bg = bar.status:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar.name = bar.status:CreateFontString(nil, "OVERLAY")
	bar.name:SetWordWrap(false)
	bar.value = bar.status:CreateFontString(nil, "OVERLAY")
	bar.value:SetWordWrap(false)
	win.bars[index] = bar
	return bar
end

local function LayoutTexts(bar, valueLeft, off)
	local name, value = bar.name, bar.value
	name:ClearAllPoints()
	value:ClearAllPoints()
	if valueLeft then
		value:SetPoint("LEFT", off, 0)
		value:SetJustifyH("LEFT")
		name:SetPoint("RIGHT", -off, 0)
		name:SetPoint("LEFT", value, "RIGHT", off, 0)
		name:SetJustifyH("RIGHT")
	else
		name:SetPoint("LEFT", off, 0)
		name:SetPoint("RIGHT", value, "LEFT", -off, 0)
		name:SetJustifyH("LEFT")
		value:SetPoint("RIGHT", -off, 0)
		value:SetJustifyH("RIGHT")
	end
end

function Window:LayoutBar(bar, texture, m)
	local cfg = self:Config()
	bar.icon:SetShown(cfg.showIcon)
	bar.icon:ClearAllPoints()
	bar.icon:SetPoint("TOPLEFT")
	bar.icon:SetSize(m.row, m.row)
	bar.status:ClearAllPoints()
	if cfg.showIcon then
		bar.status:SetPoint("TOPLEFT", bar.icon, "TOPRIGHT", m.gap, 0)
	else
		bar.status:SetPoint("TOPLEFT")
	end
	bar.status:SetPoint("BOTTOMRIGHT")
	bar.status:SetStatusBarTexture(texture)
	bar.bg:SetTexture(texture)
	bar.colorKey = nil
	self:Font(bar.name)
	self:Font(bar.value)
	LayoutTexts(bar, cfg.layout == "VALUE_LEFT", E:Scale(cfg.textOffset))
end

---------------------------------------------------------------------------
-- One bar
---------------------------------------------------------------------------
local function BarColor(bar, cfg, class)
	if bar.colorKey == class then return end
	bar.colorKey = class
	local cc = class ~= "" and E:ClassColor(class, true)
	local r, g, b
	if cfg.barColor == "CLASS" and cc then
		r, g, b = cc.r, cc.g, cc.b
	else
		r, g, b = cfg.customR, cfg.customG, cfg.customB
	end
	bar.status:SetStatusBarColor(r, g, b, cfg.barAlpha)
	bar.bg:SetVertexColor(r, g, b, cfg.bgAlpha)
	if cfg.nameColor == "CLASS" and cc then
		bar.name:SetTextColor(cc.r, cc.g, cc.b)
	else
		bar.name:SetTextColor(1, 1, 1)
	end
	bar.value:SetTextColor(1, 1, 1)
end

local function BarIcon(bar, cfg, entry)
	if not cfg.showIcon then return end
	-- specIconID is always secret: only `~= nil` and SetTexture touch it. 0 reaches Lua as nil.
	local spec
	if cfg.iconStyle == "SPEC" then spec = entry.specIconID end
	if spec ~= nil then
		bar.icon:SetTexture(spec)
		bar.icon:SetTexCoord(unpack(E.TexCoords))
	elseif entry.classFilename and entry.classFilename ~= "" then
		bar.icon:SetAtlas("classicon-" .. entry.classFilename)
	else
		bar.icon:SetTexture(nil)
	end
end

local function DeathTime(entry)
	local t = DM.Plain(entry.deathTimeSeconds)
	return t and t > 0 and SecondsToClock(t) or ""
end

local function Percent(cfg, amount, total)
	if not cfg.showPercent or issecretvalue(amount) or issecretvalue(total) then return nil end
	return total > 0 and amount / total * 100 or nil
end

local function IsNone(value) return not issecretvalue(value) and (not value or value <= 0) end

-- The two values of a bar, in the order to print them; the second is nil when there is only one.
local function Values(cfg, entry)
	local meterType, mode = cfg.meterType, cfg.valueFormat
	local main, second = entry.totalAmount, entry.amountPerSecond
	if DM.PER_SECOND_PRIMARY[meterType] then
		main, second = second, main
	end
	if DM.NO_RATE[meterType] or IsNone(second) then return main end
	if mode == "AMOUNT" then return main end
	if mode == "RATE" then return second end
	if mode == "SWAPPED" then return second, main end
	return main, second
end

local function BarValue(bar, cfg, entry, sessionTotal)
	local fs = bar.value
	if cfg.meterType == MT.Deaths then return fs:SetText(DeathTime(entry)) end
	local fmts = FORMATS[cfg.brackets]
	local pct = Percent(cfg, entry.totalAmount, sessionTotal)
	local main, second = Values(cfg, entry)
	if second == nil then
		if not pct then return fs:SetText(Num(main)) end
		fs:SetFormattedText(fmts.percent, Num(main), pct)
	elseif pct then
		fs:SetFormattedText(fmts.both, Num(main), Num(second), pct)
	else
		fs:SetFormattedText(fmts.single, Num(main), Num(second))
	end
end

local function BarName(bar, cfg, entry, rank)
	local name = entry.name
	if name ~= nil then name = Ambiguate(name, "short") end -- Ambiguate accepts secret names
	if cfg.showRank then
		bar.name:SetFormattedText("%d. %s", rank, name or "")
	else
		bar.name:SetText(name or "")
	end
end

local function FillBar(bar, cfg, session, rank)
	local entry = bar.entry
	BarColor(bar, cfg, entry.classFilename or "")
	BarIcon(bar, cfg, entry)
	if cfg.meterType == MT.Deaths then
		bar.status:SetMinMaxValues(0, 1)
		bar.status:SetValue(1)
	else
		bar.status:SetMinMaxValues(0, session.maxAmount or 0)
		bar.status:SetValue(entry.totalAmount)
	end
	BarName(bar, cfg, entry, rank)
	BarValue(bar, cfg, entry, session.totalAmount or 0)
end

---------------------------------------------------------------------------
-- Title
---------------------------------------------------------------------------
local function ViewName(win, color)
	local name, label = DM.TYPE_NAMES[win:Config().meterType] or "", win:SessionLabel()
	return label and ("%s %s%s|r"):format(name, color, label) or name
end

local function TitleText(win, hcfg)
	local color = E:RGBToHex(hcfg.detailColor.r, hcfg.detailColor.g, hcfg.detailColor.b)
	local text = hcfg.showTitle and ViewName(win, color) or nil
	local seconds = hcfg.showTime and win:SessionDuration()
	if not seconds then return text end
	local clock = ("%s[%s]|r"):format(color, SecondsToClock(seconds))
	return text and clock .. " " .. text or clock
end

local function AnchorHeaderDataTexts(header, titleShown, textOffset)
	header.dt:ClearAllPoints()
	header.dt:SetPoint("TOP")
	header.dt:SetPoint("BOTTOM")
	if titleShown then
		header.dt:SetPoint("LEFT", header.title, "RIGHT", E:Scale(4), 0)
	else
		header.dt:SetPoint("LEFT", header, "LEFT", E:Scale(textOffset) - E:Scale(2), 0)
	end
	header.dt:SetPoint("RIGHT", header, "RIGHT", -E:Scale(4), 0)
end

function Window:ShowsTime()
	local hcfg = self:Config().header
	return self:IsActive() and hcfg.enable and hcfg.showTime
end

-- "[time] Title #id". The time is left out when there is none (no fight yet, or a secret value);
-- with the title hidden too, the title area collapses and the datatexts move to the left edge.
function Window:UpdateTitle()
	local header, cfg = self.header, self:Config()
	if not header then return end
	local text = TitleText(self, cfg.header)
	local shown = cfg.header.enable and text ~= nil
	header.text:SetText(text or "")
	header.title:SetShown(shown)
	if shown then header.title:SetWidth(math.max(header.text:GetStringWidth(), 10)) end
	if header.titleAnchored ~= shown then
		header.titleAnchored = shown
		AnchorHeaderDataTexts(header, shown, cfg.textOffset)
	end
end

---------------------------------------------------------------------------
-- Redraw
---------------------------------------------------------------------------
local function Reversed(entries)
	local reversed, n = {}, #entries
	for i = 1, n do
		reversed[i] = entries[n - i + 1]
	end
	return reversed
end

-- Views where your own row is not held in place.
local UNPINNED = MT and { [MT.Deaths] = true, [MT.EnemyDamageTaken] = true } or {}

local function FindSelf(entries)
	for i, entry in ipairs(entries) do
		if entry.isLocalPlayer then return i end
	end
	return nil
end

-- "Always show yourself": the first or last row shows you when you are scrolled or ranked out of view.
-- Returns that row and your rank.
local function PinnedRow(cfg, entries, offset)
	local rows = cfg.rows
	if not cfg.pinSelf or #entries <= rows or UNPINNED[cfg.meterType] then return nil end
	local mine = FindSelf(entries)
	if not mine then return nil end
	if mine <= offset then return 1, mine end
	if mine > offset + rows then return rows, mine end
	return nil
end

-- Why there is nothing to show, when Blizzard gives a reason.
local function NoDataReason()
	if DM.testMode or not Meter then return "" end
	local ok, available, reason = pcall(Meter.IsDamageMeterAvailable)
	return ok and not available and reason or ""
end

local function UpdateInfo(win, isEmpty)
	if not isEmpty then
		if win.info then win.info:Hide() end
		return
	end
	if not win.info then
		win.info = win:Font(win.content:CreateFontString(nil, "OVERLAY"))
		win.info:SetPoint("CENTER")
	end
	win.info:SetText(NoDataReason())
	win.info:Show()
end

local NOTHING = {}

-- Blizzard lists the first death last.
local function Entries(cfg, session)
	local entries = session.combatSources or NOTHING
	return cfg.meterType == MT.Deaths and Reversed(entries) or entries
end

function Window:Render()
	local cfg = self:Config()
	local session = self:FetchSession() or NOTHING
	self:UpdateTitle()
	local entries = Entries(cfg, session)
	self.offset = math.max(0, math.min(self.offset, #entries - cfg.rows))
	local pinRow, pinRank = PinnedRow(cfg, entries, self.offset)
	for i = 1, cfg.rows do
		local bar = self.bars[i]
		local rank = i == pinRow and pinRank or self.offset + i
		bar.entry = entries[rank]
		if bar.entry then FillBar(bar, cfg, session, rank) end
		bar:SetShown(bar.entry ~= nil)
	end
	UpdateInfo(self, #entries == 0)
end
