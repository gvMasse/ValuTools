local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local DT = E:GetModule("DataTexts")
local LSM = E.Libs.LSM
local Segments = VT.DamageMeterSegments

-- Damage Meter: a meter window over Blizzard's own C_DamageMeter data (the same data the
-- built-in meter shows). Nothing is parsed from the combat log; Blizzard aggregates it.
--
-- Secret values: in combat every amount (totalAmount, amountPerSecond, maxAmount) and often the name
-- are secret. They only ever go to C sinks: StatusBar:SetValue, AbbreviateNumbers, Ambiguate,
-- FontString:SetText/SetFormattedText. Lua compares or divides them only after issecretvalue says they
-- are plain (out of combat), so percentages and the hover breakdown are out-of-combat only.
-- classFilename / isLocalPlayer / deathRecapID are NeverSecret (Blizzard's API docs).
--
-- Header and footer datatexts are real ElvUI datatext panels (DT:RegisterPanel + DT:UpdatePanelInfo):
-- their slot assignments live in E.db.datatexts.panels[VT_DamageMeterHeader/Footer], so the same slots
-- also show up under ElvUI > DataTexts > Panels.

local ICONS = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\"
local HEADER_DT, FOOTER_DT = "VT_DamageMeterHeader", "VT_DamageMeterFooter"
local MAX_DT_SLOTS = 3
local MOVER = "VTDamageMeterMover"

P.ValuTools.damageMeter = {
	enable = false,
	hideBlizzard = true, -- turn Blizzard's own meter window off (its data keeps flowing)
	visibility = "ALWAYS", -- ALWAYS | GROUP | INSTANCE | COMBAT
	autoReset = "ASK", -- NONE | ASK | AUTO, on entering a new dungeon / raid / delve
	meterType = 0, -- Enum.DamageMeterType.DamageDone
	sessionType = 1, -- Enum.DamageMeterSessionType.Current
	updateInterval = 0.3,
	maxSegments = 12, -- past fights listed in the segments menu (Blizzard decides how many it keeps)

	width = 260,
	rows = 8,
	rowHeight = 18,
	rowSpacing = 1,
	texture = "ElvUI Norm",
	barColor = "CLASS", -- CLASS | CUSTOM
	customR = 0.3,
	customG = 0.55,
	customB = 0.9,
	barAlpha = 0.85,
	bgAlpha = 0.2,
	showIcon = true,
	iconStyle = "SPEC", -- SPEC | CLASS
	pinSelf = true,

	font = "",
	fontSize = 12,
	fontOutline = "OUTLINE",
	layout = "NAME_LEFT", -- NAME_LEFT | VALUE_LEFT
	nameColor = "CLASS", -- CLASS | WHITE
	showRank = false,
	textOffset = 4,
	valueFormat = "BOTH", -- BOTH | SWAPPED | AMOUNT | RATE
	brackets = "PARENTHESES", -- PARENTHESES | SQUARE | NONE
	showPercent = false,

	header = {
		enable = true,
		height = 20,
		fontSize = 12,
		dtSlots = 0,
		showTitle = true,
		showTime = true,
		titleColor = { r = 1, g = 1, b = 1 },
		detailColor = { r = 0.6, g = 0.6, b = 0.6 }, -- the [time] and the segment (#3 / Overall)
		dtJustify = "LEFT",
		dtFontSize = 11,
		dtColor = { r = 1, g = 1, b = 1 },
	},
	footer = {
		enable = false,
		height = 20,
		dtSlots = 3,
		dtJustify = "CENTER",
		dtFontSize = 11,
		dtColor = { r = 1, g = 1, b = 1 },
		compartment = "NONE", -- NONE | LEFT | RIGHT: Blizzard's addon compartment menu as a footer button
	},
}

-- The slot assignments of our two datatext panels live in ElvUI's own profile, like every other panel.
P.datatexts.panels[HEADER_DT] = { enable = false, "", "", "" }
P.datatexts.panels[FOOTER_DT] = { enable = false, "", "", "" }

local MT = Enum.DamageMeterType
local ST = Enum.DamageMeterSessionType
local Meter = C_DamageMeter
local issecretvalue = issecretvalue
local AbbreviateNumbers = AbbreviateNumbers

local function DB() return E.db.ValuTools.damageMeter end

---------------------------------------------------------------------------
-- Meter types
---------------------------------------------------------------------------
local TYPE_NAMES, CATEGORIES = {}, {}
local PER_SECOND_PRIMARY, NO_RATE = {}, {}
if MT then
	TYPE_NAMES = {
		[MT.DamageDone] = _G.DAMAGE_METER_TYPE_DAMAGE_DONE or "Damage Done",
		[MT.Dps] = _G.DAMAGE_METER_TYPE_DPS or "DPS",
		[MT.HealingDone] = _G.DAMAGE_METER_TYPE_HEALING_DONE or "Healing Done",
		[MT.Hps] = _G.DAMAGE_METER_TYPE_HPS or "HPS",
		[MT.Absorbs] = _G.DAMAGE_METER_TYPE_ABSORBS or "Absorbs",
		[MT.Interrupts] = _G.DAMAGE_METER_TYPE_INTERRUPTS or "Interrupts",
		[MT.Dispels] = _G.DAMAGE_METER_TYPE_DISPELS or "Dispels",
		[MT.DamageTaken] = _G.DAMAGE_METER_TYPE_DAMAGE_TAKEN or "Damage Taken",
		[MT.AvoidableDamageTaken] = _G.DAMAGE_METER_TYPE_AVOIDABLE_DAMAGE_TAKEN
			or "Avoidable Damage Taken",
		[MT.Deaths] = _G.DAMAGE_METER_TYPE_DEATHS or "Deaths",
		[MT.EnemyDamageTaken] = _G.DAMAGE_METER_TYPE_ENEMY_DAMAGE_TAKEN or "Enemy Damage Taken",
	}
	CATEGORIES = {
		{
			name = _G.DAMAGE_METER_CATEGORY_DAMAGE or "Damage",
			types = {
				MT.DamageDone,
				MT.Dps,
				MT.DamageTaken,
				MT.AvoidableDamageTaken,
				MT.EnemyDamageTaken,
			},
		},
		{
			name = _G.DAMAGE_METER_CATEGORY_HEALING or "Healing",
			types = { MT.HealingDone, MT.Hps, MT.Absorbs },
		},
		{
			name = _G.DAMAGE_METER_CATEGORY_ACTIONS or "Actions",
			types = { MT.Interrupts, MT.Dispels, MT.Deaths },
		},
	}
	PER_SECOND_PRIMARY = { [MT.Dps] = true, [MT.Hps] = true }
	NO_RATE = { [MT.Interrupts] = true, [MT.Dispels] = true, [MT.Deaths] = true }
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local frame, header, footer, content
local UpdateTitle -- defined with the render code, also used by Layout
local bars = {}
local sessionID -- a numbered segment; nil = db.sessionType (Current / Overall)
local shownID -- the segment on screen: sessionID, or what stands in for an empty current one
local shownFight -- the fight on screen when it is several of the game's segments joined
local offset = 0
local testMode = false
local refreshQueued = false
local pendingMoverSize = false
local Refresh -- defined below
local CompartmentMenu -- defined below

---------------------------------------------------------------------------
-- Number formatting
---------------------------------------------------------------------------
-- ElvUI's short abbreviation (its number prefix + decimal settings), plus a rule for values below 1000:
-- without it AbbreviateNumbers prints long decimals for small per-second numbers.
local abbrevSource, abbrevOpts
local function AbbrevOptions()
	local short = E.Abbreviate and E.Abbreviate.short
	local config = short and short.config
	if not config then return nil end
	if config ~= abbrevSource then
		abbrevSource = config
		abbrevOpts = { config = config }
		local data = CreateAbbreviateConfig
			and config.GetAbbreviateNumberData
			and config:GetAbbreviateNumberData()
		if data then
			data[#data + 1] = {
				breakpoint = 1e-9,
				abbreviation = "",
				significandDivisor = 1,
				fractionDivisor = 1,
				abbreviationIsGlobal = false,
			}
			abbrevOpts = { config = CreateAbbreviateConfig(data) }
		end
	end
	return abbrevOpts
end

local function Num(value) return AbbreviateNumbers(value, AbbrevOptions()) end

local BRACKETS = { PARENTHESES = { "(", ")" }, SQUARE = { "[", "]" }, NONE = { "", "" } }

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

local function TestSession()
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
-- Session access
---------------------------------------------------------------------------
local function MeterType() return DB().meterType end

-- The boss fight the chosen segment is a piece of, if any.
local function ChosenFight()
	if shownID then return Segments.FightOf(shownID) end
	return DB().sessionType == ST.Current and Segments.FightOf() or nil
end

local function FetchSession()
	shownFight = nil
	if testMode then return TestSession() end
	if not Meter then return nil end
	shownID = sessionID or DB().sessionType == ST.Current and Segments.StandIn() or nil
	local fight = ChosenFight()
	local whole = fight and Segments.Join(fight, MeterType())
	if whole then
		shownFight = fight
		return whole
	end
	local ok, session
	if shownID then
		ok, session = pcall(Meter.GetCombatSessionFromID, shownID, MeterType())
		if not ok then
			sessionID, shownID = nil, nil
		end
	end
	if not shownID then
		ok, session = pcall(Meter.GetCombatSessionFromType, DB().sessionType, MeterType())
	end
	return ok and session or nil
end

-- Fight length in seconds, plain number or nil. Same sources as Blizzard's own meter: the session
-- list for a numbered fight, GetSessionDurationSeconds for Current / Overall.
local function SessionDuration()
	if testMode then return 206 end
	if not Meter then return nil end
	if shownFight then return (Segments.Duration(shownFight)) end
	local dur
	if shownID then
		local ok, list = pcall(Meter.GetAvailableCombatSessions)
		if ok and list then
			for _, s in ipairs(list) do
				if s.sessionID == shownID then
					dur = s.durationSeconds
					break
				end
			end
		end
	else
		local ok, d = pcall(Meter.GetSessionDurationSeconds, DB().sessionType)
		if ok then dur = d end
	end
	if dur == nil or issecretvalue(dur) or dur <= 0 then return nil end
	return dur
end

local function SessionLabel()
	if testMode then return "Preview" end
	if sessionID then return ("#%d"):format(sessionID) end
	if DB().sessionType == ST.Overall then return _G.DAMAGE_METER_OVERALL_SESSION or "Overall" end
	return nil
end

---------------------------------------------------------------------------
-- Visibility / Blizzard meter
---------------------------------------------------------------------------
local function ShouldShow()
	local cfg = DB()
	if not cfg.enable then return false end
	if testMode then return true end
	local mode = cfg.visibility
	if mode == "GROUP" then return IsInGroup() end
	if mode == "INSTANCE" then
		local inInstance, kind = IsInInstance()
		return inInstance and kind ~= "pvp" and kind ~= "arena" or false
	end
	if mode == "COMBAT" then return UnitAffectingCombat("player") end
	return true
end

-- Blizzard's own window: hidden by its CVar (the data API does not depend on it; GroupKicks reads the
-- same data with it off). We only restore what we turned off ourselves.
local function ApplyBlizzardMeter()
	if InCombatLockdown() or not C_CVar then return end
	local cfg = DB()
	if cfg.enable and cfg.hideBlizzard then
		if C_CVar.GetCVarBool("damageMeterEnabled") then
			C_CVar.SetCVar("damageMeterEnabled", "0")
			cfg.blizzardWasOn = true
		end
		-- Blizzard's own "reset on new instance" would wipe data behind our Auto Reset option
		if C_CVar.GetCVarBool("damageMeterResetOnNewInstance") then
			C_CVar.SetCVar("damageMeterResetOnNewInstance", "0")
			cfg.blizzardResetWasOn = true
		end
	else
		if cfg.blizzardWasOn then
			C_CVar.SetCVar("damageMeterEnabled", "1")
			cfg.blizzardWasOn = nil
		end
		if cfg.blizzardResetWasOn then
			C_CVar.SetCVar("damageMeterResetOnNewInstance", "1")
			cfg.blizzardResetWasOn = nil
		end
	end
end

local function ResetData()
	if Meter and Meter.ResetAllCombatSessions then
		Meter.ResetAllCombatSessions()
		E:Print("Damage Meter: data reset.")
	end
end

E.PopupDialogs.VT_DAMAGEMETER_RESET = {
	text = "ValuTools Damage Meter\n\nReset all data?",
	button1 = _G.YES,
	button2 = _G.NO,
	OnAccept = ResetData,
	whileDead = 1,
	hideOnEscape = 1,
}

-- GetInstanceInfo is only read on zone events (see BuffReminders' client crash history).
local lastInstanceID
local function CheckAutoReset(isLogin, isReload)
	local _, kind, _, _, _, _, _, instanceID = GetInstanceInfo()
	local tracked = kind == "party" or kind == "raid" or kind == "scenario"
	local last = lastInstanceID
	lastInstanceID = tracked and instanceID or nil
	if isLogin or isReload or not tracked or instanceID == last then return end
	local mode = DB().autoReset
	if mode == "AUTO" then
		ResetData()
	elseif mode == "ASK" then
		E:StaticPopup_Show("VT_DAMAGEMETER_RESET")
	end
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------
local TogglePicker -- defined with the frames (needs Font); right-click on the bars opens it

local function SetMeterType(meterType)
	DB().meterType = meterType
	offset = 0
	Refresh()
end

local function SetSession(kind, id)
	if id then
		sessionID = id
	else
		sessionID = nil
		DB().sessionType = kind
	end
	offset = 0
	Refresh()
end

local function AddSegments(root)
	root:CreateRadio(
		_G.DAMAGE_METER_CURRENT_SESSION or "Current",
		function() return not sessionID and DB().sessionType == ST.Current end,
		function() SetSession(ST.Current) end
	)
	root:CreateRadio(
		_G.DAMAGE_METER_OVERALL_SESSION or "Overall",
		function() return not sessionID and DB().sessionType == ST.Overall end,
		function() SetSession(ST.Overall) end
	)
	local list = Meter and Segments.List(DB().maxSegments) or {}
	if #list > 0 then root:CreateDivider() end
	-- Blizzard has no per-fight delete and no "fights kept" setting: this only caps the list.
	for _, entry in ipairs(list) do
		local id, name = entry.id, entry.name
		if not name or issecretvalue(name) or name == "" then name = ("Combat %d"):format(id) end
		if entry.duration then name = ("%s [%s]"):format(name, SecondsToClock(entry.duration)) end
		root:CreateRadio(
			name,
			function() return sessionID ~= nil and Segments.SameFight(id, sessionID) end,
			function() SetSession(nil, id) end
		)
	end
end

-- Right-click on the header: Reset Data (confirmation popup, Shift skips it) and the segments.
local function HeaderMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateButton("Reset Data", function()
			if IsShiftKeyDown() then
				ResetData()
			else
				E:StaticPopup_Show("VT_DAMAGEMETER_RESET")
			end
		end)
		AddSegments(root:CreateButton("Segments"))
	end)
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------
local function Font(fs, size)
	local cfg = DB()
	fs:FontTemplate(cfg.font ~= "" and cfg.font or nil, size or cfg.fontSize, cfg.fontOutline)
	return fs
end

-- Meter type picker: right-click on the bars replaces them with every meter type in two
-- columns (Damage on the left, Healing and Actions on the right); a left-click picks one, a right-click or a
-- second right-click on the bars closes it. Rows are sized to fit the bars area.
local picker
local PICKER_COLUMNS = { { 1 }, { 2, 3 } } -- CATEGORIES indexes per column

local function BuildPickerRows()
	local rows = {}
	for c, cats in ipairs(PICKER_COLUMNS) do
		rows[c] = {}
		for _, ci in ipairs(cats) do
			local cat = CATEGORIES[ci]
			if cat then
				rows[c][#rows[c] + 1] = { title = cat.name }
				for _, t in ipairs(cat.types) do
					rows[c][#rows[c] + 1] = { type = t }
				end
			end
		end
	end
	return rows
end

local function PickerButton()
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
		if button == "LeftButton" and self.meterType then SetMeterType(self.meterType) end
	end)
	return b
end

local function LayoutPicker(force)
	local cfg = DB()
	local cw, ch = content:GetWidth(), content:GetHeight()
	if not force and picker.w == cw and picker.h == ch and picker.cur == MeterType() then return end
	picker.w, picker.h, picker.cur = cw, ch, MeterType()
	local rows = BuildPickerRows()
	local maxRows = 0
	for _, col in ipairs(rows) do
		maxRows = math.max(maxRows, #col)
	end
	local w, h = content:GetWidth(), content:GetHeight()
	local rowH = math.max(8, math.min(cfg.fontSize + 6, math.floor(h / math.max(1, maxRows))))
	local colW = math.floor(w / #rows)
	local fontSize = math.min(cfg.fontSize, rowH - 2)
	local accent = E:ClassColor(E.myclass) or { r = 1, g = 0.82, b = 0 }
	local current = MeterType()
	local n = 0
	for c, col in ipairs(rows) do
		for r, row in ipairs(col) do
			n = n + 1
			local b = picker.buttons[n] or PickerButton()
			picker.buttons[n] = b
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", picker, "TOPLEFT", (c - 1) * colW, -(r - 1) * rowH)
			b:SetSize(colW, rowH)
			Font(b.text, fontSize)
			b.meterType = row.type
			if row.title then
				b.text:SetText(row.title)
				b.text:SetTextColor(1, 0.82, 0)
				b.sel:Hide()
			else
				b.text:SetText(TYPE_NAMES[row.type] or "")
				local on = row.type == current
				b.text:SetTextColor(on and 1 or 0.85, on and 1 or 0.85, on and 1 or 0.85)
				b.sel:SetColorTexture(accent.r, accent.g, accent.b, 0.35)
				b.sel:SetShown(on)
			end
			b:Show()
		end
	end
	for i = n + 1, #picker.buttons do
		picker.buttons[i]:Hide()
	end
end

TogglePicker = function()
	if not content then return end
	if not picker then
		picker = CreateFrame("Frame", nil, content)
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
	end
	if picker:IsShown() then
		picker:Hide()
	else
		LayoutPicker(true)
		picker:Show()
	end
end

-- ElvUI resizes a mover with its frame only out of combat and never retries what it skipped.
local function SyncMoverSize()
	if not (frame and frame.mover) then return end
	if InCombatLockdown() then
		pendingMoverSize = true
		return
	end
	pendingMoverSize = false
	frame.mover:SetSize(frame:GetSize())
end

-- Plain, non-empty string or nil (fields here are cstrings that can be secret).
local function PlainText(s)
	if s == nil or issecretvalue(s) or s == "" then return nil end
	return s
end

-- Label + icon for one breakdown line, named the way Blizzard's own meter does
-- (DamageMeterSpellEntryMixin:GetNameText): "Spell (Pet)" for a pet's spell, "Spell (Unit)"
-- when another unit is the subject, and the unit alone when there is no spell. Enemy Damage
-- Taken lines are per attacker and often carry no spell at all - reading only the spell name
-- turned every one of them into "Unknown".
local function SpellLineLabel(s)
	local spellID = s.spellID
	local spellName, icon
	if spellID and spellID ~= 0 then
		spellName = PlainText(C_Spell.GetSpellName(spellID))
		icon = C_Spell.GetSpellTexture(spellID)
	end
	local creature = PlainText(s.creatureName)
	if creature and spellName then return ("%s (%s)"):format(spellName, creature), icon end

	local details = s.combatSpellDetails
	local unit = details and PlainText(details.unitName)
	if unit then
		unit = Ambiguate(unit, "short")
		local class = details.unitClassFilename
		local color = class and class ~= "" and RAID_CLASS_COLORS[class]
		if color then unit = color:WrapTextInColorCode(unit) end
		if spellName then return ("%s (%s)"):format(spellName, unit), icon end
		if not icon and class and class ~= "" then
			local atlas = GetClassAtlas and GetClassAtlas(class)
			if atlas then return CreateAtlasMarkup(atlas, 14, 14) .. " " .. unit, nil end
		end
		return unit, icon
	end

	return spellName or creature or _G.UNKNOWN, icon
end

-- Death rows: the last hits from Blizzard's death recap (C_DeathRecap, events newest first, the
-- killing blow at index 1), the way Blizzard's recap window reads them. Out of combat only, and
-- every number is checked with issecretvalue before Lua touches it.
local DEATH_RECAP_LINES = 8
local function Plain(v)
	if v == nil or issecretvalue(v) then return nil end
	return v
end

local function DeathTooltip(bar, entry)
	local recapID = entry.deathRecapID
	if not recapID or recapID == 0 or not C_DeathRecap then return end
	local ok, events = pcall(C_DeathRecap.GetRecapEvents, recapID)
	if not ok or type(events) ~= "table" or #events == 0 then return end
	local okMax, maxHealth = pcall(C_DeathRecap.GetRecapMaxHealth, recapID)
	maxHealth = okMax and Plain(maxHealth) or nil
	local deathTime = 0
	for _, ev in ipairs(events) do
		local ts = Plain(ev.timestamp)
		if ts and ts > deathTime then deathTime = ts end
	end

	local who = Plain(entry.name)
	GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
	GameTooltip:AddLine(
		(who and Ambiguate(who, "short") or "") .. " - " .. (_G.DEATH_RECAP_TITLE or "Death Recap"),
		1,
		1,
		1
	)
	for i = 1, math.min(#events, DEATH_RECAP_LINES) do
		local ev = events[i]
		local spellID = Plain(ev.spellId)
		local name = Plain(ev.spellName)
		local event = Plain(ev.event)
		if event == "SWING_DAMAGE" then
			name = _G.ACTION_SWING or "Melee"
		elseif event == "ENVIRONMENTAL_DAMAGE" then
			local env = Plain(ev.environmentalType)
			name = env and _G["ACTION_ENVIRONMENTAL_DAMAGE_" .. env:upper()] or env
		end
		name = name or (spellID and C_Spell.GetSpellName(spellID)) or _G.UNKNOWN
		local icon = spellID and spellID ~= 0 and C_Spell.GetSpellTexture(spellID)
		local caster = not Plain(ev.hideCaster) and Plain(ev.sourceName)
		local left = icon and ("|T%s:14:14:0:0:64:64:5:59:5:59|t %s"):format(icon, name) or name
		if caster and caster ~= "" then
			left = ("%s |cff999999(%s)|r"):format(left, Ambiguate(caster, "short"))
		end
		if i == 1 then left = "|cffff5555x|r " .. left end

		local amount, overkill = Plain(ev.amount), Plain(ev.overkill)
		local right = amount and ("-" .. Num(amount)) or ""
		if overkill and overkill > 0 then
			right = ("%s |cffff5555(%s overkill)|r"):format(right, Num(overkill))
		end
		local hp, ts = Plain(ev.currentHP), Plain(ev.timestamp)
		if hp and maxHealth and maxHealth > 0 then
			right = ("%s |cffffd100%d%%|r"):format(right, math.floor(hp / maxHealth * 100))
		end
		if ts and deathTime > ts then
			right = ("%s |cff999999-%.1fs|r"):format(right, deathTime - ts)
		end
		GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
	end
	GameTooltip:AddLine(" ")
	GameTooltip:AddLine("Left-click: Death Recap link in chat", 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

-- Opening DeathRecapFrame from addon code would leave its data tainted (its own entry tooltips
-- then throw on secret numbers, the LootRollHistory lesson). Printing Blizzard's own recap link
-- lets the click go through Blizzard's link handler instead.
local function PrintDeathRecapLink(entry)
	local recapID = entry and entry.deathRecapID
	if not recapID or recapID == 0 or not C_DeathRecap then return end
	local okHas, has = pcall(C_DeathRecap.HasRecapEvents, recapID)
	if not okHas or not Plain(has) then
		E:Print("Damage Meter: no death recap for this death anymore.")
		return
	end
	local ok, link = pcall(C_DeathRecap.GetRecapLink, recapID)
	link = ok and Plain(link)
	if link and link ~= "" then
		local who = Plain(entry.name)
		E:Print(("%s%s"):format(who and (Ambiguate(who, "short") .. ": ") or "", link))
	end
end

local function FetchSource(guid, creature)
	if shownFight then return Segments.JoinSource(shownFight, MeterType(), guid, creature) end
	local ok, source
	if shownID then
		ok, source = pcall(Meter.GetCombatSessionSourceFromID, shownID, MeterType(), guid, creature)
	else
		ok, source = pcall(
			Meter.GetCombatSessionSourceFromType,
			DB().sessionType,
			MeterType(),
			guid,
			creature
		)
	end
	return ok and source or nil
end

local function BarTooltip(bar)
	local entry = bar.entry
	if not entry or testMode or InCombatLockdown() or not Meter then return end
	if MeterType() == MT.Deaths then return DeathTooltip(bar, entry) end
	local guid, creature = entry.sourceGUID, entry.sourceCreatureID
	if issecretvalue(guid) or issecretvalue(creature) then return end
	local source = FetchSource(guid, creature)
	local spells = source and source.combatSpells
	if not spells or #spells == 0 then return end
	local total = source.totalAmount
	if issecretvalue(total) then return end
	local who = entry.name
	if issecretvalue(who) then return end
	GameTooltip:SetOwner(bar, "ANCHOR_LEFT")
	GameTooltip:AddLine(who and Ambiguate(who, "short") or "", 1, 1, 1)
	for i = 1, math.min(#spells, 12) do
		local s = spells[i]
		local amount = s.totalAmount
		if issecretvalue(amount) or issecretvalue(s.spellID) then break end
		local name, icon = SpellLineLabel(s)
		local pct = total > 0 and amount / total * 100 or 0
		GameTooltip:AddDoubleLine(
			icon and ("|T%s:14:14:0:0:64:64:5:59:5:59|t %s"):format(icon, name) or name,
			("%s (%.1f%%)"):format(Num(amount), pct),
			1,
			1,
			1,
			1,
			1,
			1
		)
	end
	GameTooltip:Show()
end

local function CreateBar(index)
	local bar = CreateFrame("Button", nil, content)
	bar:RegisterForClicks("AnyUp")
	bar:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			TogglePicker()
		elseif button == "LeftButton" and MeterType() == MT.Deaths and not testMode then
			PrintDeathRecapLink(self.entry)
		end
	end)
	bar:SetScript("OnEnter", BarTooltip)
	bar:SetScript("OnLeave", GameTooltip_Hide)

	bar.icon = bar:CreateTexture(nil, "ARTWORK")
	bar.status = CreateFrame("StatusBar", nil, bar)
	bar.bg = bar.status:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar.name = bar.status:CreateFontString(nil, "OVERLAY")
	bar.name:SetWordWrap(false)
	bar.value = bar.status:CreateFontString(nil, "OVERLAY")
	bar.value:SetWordWrap(false)
	bars[index] = bar
	return bar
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

-- A 1px line in ElvUI's border color between the header / footer and the bars.
local function Divider(parent)
	local line = parent:CreateTexture(nil, "BORDER")
	local r, g, b = unpack(E.media.bordercolor)
	line:SetColorTexture(r, g, b, 1)
	return line
end

-- Blizzard's addon compartment (the minimap button listing addons) as our own menu, built from its
-- registeredAddons list the same way Blizzard's AddonCompartmentMixin does. Blizzard's button is never
-- moved or touched (ElvUI's minimap places it); the entries' callbacks are addon code either way.
local function StripLinks(text)
	return C_StringUtil and C_StringUtil.StripHyperlinks and C_StringUtil.StripHyperlinks(text)
		or text
end

CompartmentMenu = function(owner)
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
	end)
end

local function Build()
	frame = CreateFrame("Frame", "VT_DamageMeterFrame", E.UIParent)
	frame:SetTemplate("Transparent")
	frame:SetFrameStrata("LOW")
	frame:SetClampedToScreen(true)
	frame:SetSize(DB().width, 200)
	frame:SetPoint("BOTTOMRIGHT", E.UIParent, "BOTTOMRIGHT", -400, 200)
	frame:EnableMouse(true)
	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", function(_, delta)
		offset = math.max(0, offset - delta)
		Refresh()
	end)
	frame:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" then TogglePicker() end
	end)

	header = CreateFrame("Frame", nil, frame)
	header.bg = header:CreateTexture(nil, "BACKGROUND")
	header.bg:SetAllPoints()
	header.bg:SetColorTexture(0, 0, 0, 0.25)
	header.line = Divider(header)
	header.line:SetPoint("TOPLEFT", header, "BOTTOMLEFT")
	header.line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT")

	header.title = CreateFrame("Button", nil, header)
	header.title:RegisterForClicks("AnyUp")
	header.title:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			HeaderMenu(self)
		else
			TogglePicker()
		end
	end)
	header:EnableMouse(true)
	header:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then HeaderMenu(self) end
	end)
	header.text = header.title:CreateFontString(nil, "OVERLAY")
	header.text:SetPoint("LEFT")
	header.text:SetWordWrap(false)

	header.dt = DataPanel(header, HEADER_DT)

	content = CreateFrame("Frame", nil, frame)

	footer = CreateFrame("Frame", nil, frame)
	footer.bg = footer:CreateTexture(nil, "BACKGROUND")
	footer.bg:SetAllPoints()
	footer.bg:SetColorTexture(0, 0, 0, 0.25)
	footer.line = Divider(footer)
	footer.line:SetPoint("BOTTOMLEFT", footer, "TOPLEFT")
	footer.line:SetPoint("BOTTOMRIGHT", footer, "TOPRIGHT")
	footer.dt = DataPanel(footer, FOOTER_DT)
	footer.addons = CreateFrame("Button", nil, footer)
	footer.addons:RegisterForClicks("AnyUp")
	footer.addons.tex = footer.addons:CreateTexture(nil, "ARTWORK")
	footer.addons.tex:SetAllPoints()
	footer.addons.tex:SetTexture(ICONS .. "DMAddons.tga")
	footer.addons.tex:SetAlpha(0.75)
	footer.addons:SetScript("OnClick", function(self) CompartmentMenu(self) end)
	footer.addons:SetScript("OnEnter", function(self)
		self.tex:SetAlpha(1)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(_G.ADDONS or "AddOns", 1, 1, 1)
		GameTooltip:Show()
	end)
	footer.addons:SetScript("OnLeave", function(self)
		self.tex:SetAlpha(0.75)
		GameTooltip:Hide()
	end)

	E:CreateMover(frame, MOVER, "ValuTools: Damage Meter", nil, nil, nil, "ALL,GENERAL,VALUTOOLS")
end

---------------------------------------------------------------------------
-- Datatext panels
---------------------------------------------------------------------------
-- The datatext's own text color (its label). The value part is colored by ElvUI's global Value
-- Color (General > Media), which every datatext writes into its text itself.
local function ColorDataPanel(panel, color)
	if not (panel and panel.dataPanels and color) then return end
	for _, dt in ipairs(panel.dataPanels) do
		if dt.text then dt.text:SetTextColor(color.r, color.g, color.b) end
	end
end

local function UpdateDataPanel(panel, name, slots, justify, part)
	local edb = E.db.datatexts.panels[name]
	if not edb then return end
	edb.enable = slots > 0
	local cfg = DB()
	local pdb = panel.db
	pdb.numPoints = math.max(slots, 1)
	pdb.textJustify = justify or "CENTER"
	pdb.fonts.font = cfg.font ~= "" and cfg.font or E.db.general.font
	pdb.fonts.fontSize = part and cfg[part].dtFontSize or 11
	pdb.fonts.fontOutline = cfg.fontOutline
	panel.numPoints = pdb.numPoints
	if slots > 0 then
		panel:Show()
		-- DT.LoadedInfo.font is set by ElvUI's first LoadDataTexts; before that ElvUI will do it itself.
		if DT.LoadedInfo and DT.LoadedInfo.font then DT:UpdatePanelInfo(name, panel) end
	else
		panel:Hide()
		for _, dt in ipairs(panel.dataPanels or {}) do
			DT:CleanPanel(dt)
		end
	end
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
local function Layout()
	if not frame then return end
	local cfg = DB()
	local hcfg, fcfg = cfg.header, cfg.footer
	local pad = E:Scale(1)
	local rowH, gap = E:Scale(cfg.rowHeight), E:Scale(cfg.rowSpacing)
	local border = E:Scale(1)
	local headerH = hcfg.enable and E:Scale(hcfg.height) or 0
	local footerH = fcfg.enable and E:Scale(fcfg.height) or 0
	local headerBlock = headerH > 0 and headerH + border or 0 -- header + its 1px border line
	local footerBlock = footerH > 0 and footerH + border or 0
	local barsH = cfg.rows * rowH + (cfg.rows - 1) * gap
	local height = pad + headerBlock + barsH + footerBlock + pad
	header.line:SetHeight(border)
	footer.line:SetHeight(border)
	frame:SetSize(E:Scale(cfg.width), height)
	SyncMoverSize()

	header:SetShown(hcfg.enable)
	header:ClearAllPoints()
	header:SetPoint("TOPLEFT", pad, -pad)
	header:SetPoint("TOPRIGHT", -pad, -pad)
	header:SetHeight(math.max(headerH, 1))

	content:ClearAllPoints()
	content:SetPoint("TOPLEFT", pad, -(pad + headerBlock))
	content:SetPoint("TOPRIGHT", -pad, -(pad + headerBlock))
	content:SetHeight(barsH)

	footer:SetShown(fcfg.enable)
	footer:ClearAllPoints()
	footer:SetPoint("BOTTOMLEFT", pad, pad)
	footer:SetPoint("BOTTOMRIGHT", -pad, pad)
	footer:SetHeight(math.max(footerH, 1))

	-- Header: title on the left, datatexts after it (reset / segments are in the right-click menu).
	Font(header.text, hcfg.fontSize)
	header.text:SetTextColor(hcfg.titleColor.r, hcfg.titleColor.g, hcfg.titleColor.b)
	header.title:ClearAllPoints()
	header.title:SetPoint("LEFT", E:Scale(cfg.textOffset), 0)
	header.title:SetHeight(headerH)
	-- The title's text, visibility and the datatext anchors are set in UpdateTitle (the title
	-- collapses whenever it has nothing to show).
	header.titleAnchored = nil
	UpdateTitle()

	-- Footer: the addon compartment button on one side, datatexts fill the rest.
	local side = fcfg.compartment
	local addons = footer.addons
	addons:SetShown(side == "LEFT" or side == "RIGHT")
	footer.dt:ClearAllPoints()
	footer.dt:SetPoint("TOP")
	footer.dt:SetPoint("BOTTOM")
	if addons:IsShown() then
		local size = math.max(footerH - E:Scale(6), E:Scale(8))
		local inset = E:Scale(3)
		addons:SetSize(size, size)
		addons:ClearAllPoints()
		if side == "LEFT" then
			addons:SetPoint("LEFT", footer, "LEFT", inset, 0)
			footer.dt:SetPoint("LEFT", addons, "RIGHT", inset, 0)
			footer.dt:SetPoint("RIGHT")
		else
			addons:SetPoint("RIGHT", footer, "RIGHT", -inset, 0)
			footer.dt:SetPoint("LEFT")
			footer.dt:SetPoint("RIGHT", addons, "LEFT", -inset, 0)
		end
	else
		footer.dt:SetPoint("LEFT")
		footer.dt:SetPoint("RIGHT")
	end

	-- Bars
	local texture = LSM:Fetch("statusbar", cfg.texture) or E.media.normTex
	for i = 1, cfg.rows do
		local bar = bars[i] or CreateBar(i)
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * (rowH + gap))
		bar:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, -(i - 1) * (rowH + gap))
		bar:SetHeight(rowH)

		bar.icon:SetShown(cfg.showIcon)
		bar.icon:ClearAllPoints()
		bar.icon:SetPoint("TOPLEFT")
		bar.icon:SetSize(rowH, rowH)
		bar.status:ClearAllPoints()
		bar.status:SetPoint(
			"TOPLEFT",
			cfg.showIcon and bar.icon or bar,
			cfg.showIcon and "TOPRIGHT" or "TOPLEFT",
			cfg.showIcon and gap or 0,
			0
		)
		bar.status:SetPoint("BOTTOMRIGHT")
		bar.status:SetStatusBarTexture(texture)
		bar.bg:SetTexture(texture)
		bar.colorKey = nil

		Font(bar.name)
		Font(bar.value)
		local off = E:Scale(cfg.textOffset)
		bar.name:ClearAllPoints()
		bar.value:ClearAllPoints()
		if cfg.layout == "VALUE_LEFT" then
			bar.value:SetPoint("LEFT", off, 0)
			bar.value:SetJustifyH("LEFT")
			bar.name:SetPoint("RIGHT", -off, 0)
			bar.name:SetPoint("LEFT", bar.value, "RIGHT", off, 0)
			bar.name:SetJustifyH("RIGHT")
		else
			bar.name:SetPoint("LEFT", off, 0)
			bar.name:SetPoint("RIGHT", bar.value, "LEFT", -off, 0)
			bar.name:SetJustifyH("LEFT")
			bar.value:SetPoint("RIGHT", -off, 0)
			bar.value:SetJustifyH("RIGHT")
		end
	end
	for i = cfg.rows + 1, #bars do
		bars[i].entry = nil
		bars[i]:Hide()
	end

	UpdateDataPanel(
		header.dt,
		HEADER_DT,
		hcfg.enable and hcfg.dtSlots or 0,
		hcfg.dtJustify,
		"header"
	)
	UpdateDataPanel(
		footer.dt,
		FOOTER_DT,
		fcfg.enable and fcfg.dtSlots or 0,
		fcfg.dtJustify,
		"footer"
	)
	ColorDataPanel(header.dt, hcfg.dtColor)
	ColorDataPanel(footer.dt, fcfg.dtColor)
end

---------------------------------------------------------------------------
-- Render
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

local function BarValue(bar, cfg, entry, meterType, sessionTotal, fmts)
	local fs = bar.value
	if meterType == MT.Deaths then
		local t = entry.deathTimeSeconds
		if t ~= nil and not issecretvalue(t) and t > 0 then
			fs:SetText(SecondsToClock(t))
		else
			fs:SetText("")
		end
		return
	end

	local amount, rate = entry.totalAmount, entry.amountPerSecond
	local main, second = amount, rate
	if PER_SECOND_PRIMARY[meterType] then
		main, second = rate, amount
	end
	if NO_RATE[meterType] or (not issecretvalue(second) and (not second or second <= 0)) then
		second = nil
	end

	local pct
	if
		cfg.showPercent
		and not issecretvalue(amount)
		and not issecretvalue(sessionTotal)
		and sessionTotal
		and sessionTotal > 0
	then
		pct = amount / sessionTotal * 100
	end

	local a, b = Num(main), second ~= nil and Num(second) or nil
	local mode = cfg.valueFormat
	if mode == "SWAPPED" and b then
		a, b = b, a
	elseif mode == "AMOUNT" then
		b = nil
	elseif mode == "RATE" and b then
		a, b = b, nil
	end

	if b and pct then
		fs:SetFormattedText(fmts.both, a, b, pct)
	elseif b then
		fs:SetFormattedText(fmts.single, a, b)
	elseif pct then
		fs:SetFormattedText(fmts.percent, a, pct)
	else
		fs:SetText(a)
	end
end

local function FindSelf(entries, n)
	for i = 1, n do
		if entries[i].isLocalPlayer then return i end
	end
end

-- "[time] Title #id". The time is left out when there is none (no fight yet, or a secret value);
-- with the title hidden too, the title area collapses and the datatexts move to the left edge.
UpdateTitle = function()
	if not header then return end
	local hcfg = DB().header
	local dc = hcfg.detailColor
	local detail = E:RGBToHex(dc.r, dc.g, dc.b)
	local text
	if hcfg.showTitle then
		text = TYPE_NAMES[MeterType()] or ""
		local label = SessionLabel()
		if label then text = ("%s %s%s|r"):format(text, detail, label) end
	end
	if hcfg.showTime then
		local dur = SessionDuration()
		if dur then
			local clock = ("%s[%s]|r"):format(detail, SecondsToClock(dur))
			text = text and (clock .. " " .. text) or clock
		end
	end
	local shown = hcfg.enable and text ~= nil
	header.text:SetText(text or "")
	header.title:SetShown(shown)
	if shown then header.title:SetWidth(math.max(header.text:GetStringWidth(), 10)) end
	if header.titleAnchored ~= shown then
		header.titleAnchored = shown
		local cfg = DB()
		header.dt:ClearAllPoints()
		header.dt:SetPoint("TOP")
		header.dt:SetPoint("BOTTOM")
		if shown then
			header.dt:SetPoint("LEFT", header.title, "RIGHT", E:Scale(4), 0)
		else
			header.dt:SetPoint("LEFT", header, "LEFT", E:Scale(cfg.textOffset) - E:Scale(2), 0)
		end
		header.dt:SetPoint("RIGHT", header, "RIGHT", -E:Scale(4), 0)
	end
end

-- In combat the title's timer keeps moving between meter updates (quiet moments of a fight).
local timeTicker
-- inCombat is passed by the REGEN events: InCombatLockdown is not yet true when
-- PLAYER_REGEN_DISABLED fires.
local function UpdateTimeTicker(inCombat)
	if inCombat == nil then inCombat = UnitAffectingCombat("player") end
	local h = DB().header
	local want = DB().enable and h.enable and h.showTime and inCombat
	if want and not timeTicker then
		timeTicker = C_Timer.NewTicker(1, UpdateTitle)
	elseif not want and timeTicker then
		timeTicker:Cancel()
		timeTicker = nil
	end
end

local function Render()
	local cfg = DB()
	local meterType = MeterType()
	local session = FetchSession()
	UpdateTitle()

	local entries = session and session.combatSources
	local n = entries and #entries or 0
	local rows = cfg.rows
	if meterType == MT.Deaths and entries then
		-- Blizzard lists the first death last
		local reversed = {}
		for i = 1, n do
			reversed[i] = entries[n - i + 1]
		end
		entries = reversed
	end

	offset = math.max(0, math.min(offset, n - rows))
	local maxAmount = session and session.maxAmount or 0
	local sessionTotal = session and session.totalAmount or 0

	local br = BRACKETS[cfg.brackets] or BRACKETS.PARENTHESES
	local o, c = br[1], br[2]
	local fmts = {
		both = "%s " .. o .. "%s, %.0f%%" .. c,
		single = "%s " .. o .. "%s" .. c,
		percent = "%s " .. o .. "%.0f%%" .. c,
	}

	-- "Always show yourself": the last row shows you when you are scrolled or ranked out of view.
	local pinIndex, pinRow
	if
		cfg.pinSelf
		and entries
		and n > rows
		and meterType ~= MT.Deaths
		and meterType ~= MT.EnemyDamageTaken
	then
		local mine = FindSelf(entries, n)
		if mine and (mine <= offset or mine > offset + rows) then
			pinIndex, pinRow = mine, mine <= offset and 1 or rows
		end
	end

	for i = 1, rows do
		local bar = bars[i]
		local rank = i == pinRow and pinIndex or offset + i
		local entry = entries and entries[rank]
		bar.entry = entry
		if entry then
			local class = entry.classFilename or ""
			BarColor(bar, cfg, class)
			BarIcon(bar, cfg, entry)
			if meterType == MT.Deaths then
				bar.status:SetMinMaxValues(0, 1)
				bar.status:SetValue(1)
			else
				bar.status:SetMinMaxValues(0, maxAmount)
				bar.status:SetValue(entry.totalAmount)
			end
			local name = entry.name
			if name ~= nil then name = Ambiguate(name, "short") end -- Ambiguate accepts secret names
			if cfg.showRank then
				bar.name:SetFormattedText("%d. %s", rank, name or "")
			else
				bar.name:SetText(name or "")
			end
			BarValue(bar, cfg, entry, meterType, sessionTotal, fmts)
			bar:Show()
		else
			bar:Hide()
		end
	end

	if not testMode and Meter and n == 0 then
		local ok, available, reason = pcall(Meter.IsDamageMeterAvailable)
		frame.info = frame.info or Font(content:CreateFontString(nil, "OVERLAY"))
		frame.info:SetPoint("CENTER")
		frame.info:SetText(ok and not available and reason or "")
		frame.info:Show()
	elseif frame.info then
		frame.info:Hide()
	end
end

Refresh = function()
	if not frame then return end
	local shown = ShouldShow()
	frame:SetShown(shown)
	if shown then Render() end
	if picker and picker:IsShown() then LayoutPicker() end
end

local function QueueRefresh()
	if refreshQueued then return end
	refreshQueued = true
	C_Timer.After(DB().updateInterval, function()
		refreshQueued = false
		Refresh()
	end)
end

-- The mover stays usable while the window is hidden by its Show rule (combat only etc.), so it can
-- still be placed out of combat; it is only switched off with the module.
local function ToggleMover(enabled)
	if enabled then
		if E.DisabledMovers[MOVER] then E:EnableMover(MOVER) end
	elseif E.CreatedMovers[MOVER] then
		E:DisableMover(MOVER)
	end
end

local function FullUpdate()
	if not DB().enable then
		if frame then
			Refresh()
			ToggleMover(false)
			UpdateDataPanel(header.dt, HEADER_DT, 0)
			UpdateDataPanel(footer.dt, FOOTER_DT, 0)
		end
		ApplyBlizzardMeter()
		return
	end
	if not frame then Build() end
	ToggleMover(true)
	ApplyBlizzardMeter()
	Layout()
	Refresh()
	UpdateTimeTicker()
end

VT.DamageMeter = { Update = FullUpdate }

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local FIGHT_EVENTS = {
	ENCOUNTER_START = Segments.StartFight,
	ENCOUNTER_END = Segments.EndFight,
	DAMAGE_METER_RESET = Segments.Reset,
	DAMAGE_METER_COMBAT_SESSION_UPDATED = function(_, id) Segments.Note(id) end,
	PLAYER_ENTERING_WORLD = function(isLogin, isReload)
		if isLogin or isReload then Segments.Restore(isReload) end
	end,
}

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
	if FIGHT_EVENTS[event] then FIGHT_EVENTS[event](...) end
	if not DB().enable then return end
	if event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
		local meterType, id = ...
		if meterType == MeterType() and (not sessionID or Segments.SameFight(id, sessionID)) then
			QueueRefresh()
		end
	elseif event == "DAMAGE_METER_CURRENT_SESSION_UPDATED" then
		if not sessionID and DB().sessionType == ST.Current then
			offset = 0
			QueueRefresh()
		end
	elseif event == "DAMAGE_METER_RESET" then
		sessionID = nil
		offset = 0
		QueueRefresh()
	elseif event == "PLAYER_REGEN_ENABLED" then
		if pendingMoverSize then SyncMoverSize() end
		UpdateTimeTicker(false)
		QueueRefresh() -- amounts stop being secret: percentages and tooltips come back
	elseif event == "PLAYER_REGEN_DISABLED" then
		UpdateTimeTicker(true)
		QueueRefresh()
	elseif event == "PLAYER_ENTERING_WORLD" then
		local isLogin, isReload = ...
		ApplyBlizzardMeter()
		CheckAutoReset(isLogin, isReload)
		QueueRefresh()
	else
		QueueRefresh()
	end
end)

local function RegisterEvents()
	for _, ev in ipairs({
		"DAMAGE_METER_COMBAT_SESSION_UPDATED",
		"DAMAGE_METER_CURRENT_SESSION_UPDATED",
		"DAMAGE_METER_RESET",
		"PLAYER_REGEN_ENABLED",
		"PLAYER_REGEN_DISABLED",
		"PLAYER_ENTERING_WORLD",
		"ENCOUNTER_START",
		"ENCOUNTER_END",
		"GROUP_ROSTER_UPDATE",
	}) do
		pcall(events.RegisterEvent, events, ev)
	end
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function DataTextValues()
	local list = { [""] = _G.NONE }
	for name, label in pairs(DT.DataTextList or {}) do
		list[name] = label
	end
	return list
end

local function Options(args)
	local function get(key)
		return function() return DB()[key] end
	end
	local function set(key, layout)
		return function(_, value)
			DB()[key] = value
			if layout then
				FullUpdate()
			else
				Refresh()
			end
		end
	end
	local function hget(part, key)
		return function() return DB()[part][key] end
	end
	local function hset(part, key)
		return function(_, value)
			DB()[part][key] = value
			FullUpdate()
		end
	end
	local function cget(part, key)
		return function()
			local c = DB()[part][key]
			return c.r, c.g, c.b
		end
	end
	local function cset(part, key)
		return function(_, r, g, b)
			local c = DB()[part][key]
			c.r, c.g, c.b = r, g, b
			FullUpdate()
		end
	end
	local DT_COLOR_DESC =
		"The datatexts' own text (their labels). Their values use ElvUI's Value Color (General > Media)."
	local function disabled() return not DB().enable end
	local function slotArgs(part, panelName, order)
		local t = {}
		for i = 1, MAX_DT_SLOTS do
			t["slot" .. i] = VT:OptSelect(
				("Slot %d"):format(i),
				nil,
				order + i,
				DataTextValues,
				function()
					local p = E.db.datatexts.panels[panelName]
					return p and p[i] or ""
				end,
				function(_, value)
					E.db.datatexts.panels[panelName][i] = value
					FullUpdate()
				end,
				{
					hidden = function() return DB()[part].dtSlots < i end,
					disabled = disabled,
				}
			)
		end
		return t
	end
	local function merge(dst, src)
		for k, v in pairs(src) do
			dst[k] = v
		end
		return dst
	end
	local layout = (VT.LootCouncil and VT.LootCouncil.LayoutOptions) or function(a) return a end
	local typeValues = {}
	for t, name in pairs(TYPE_NAMES) do
		typeValues[t] = name
	end

	args.damageMeter = {
		order = 106,
		type = "group",
		childGroups = "tab",
		name = VT:TabIcon("Damage Meter", ICONS .. "DamageMeter.tga"),
		args = {
			general = {
				order = 1,
				type = "group",
				name = "General",
				args = layout({
					header = VT:OptHeader("Damage Meter", 0),
					desc = VT:OptDesc(
						"A damage meter window built on Blizzard's own meter data (no combat log parsing, nobody else needs "
							.. "an addon). Right-click the window or click its title to pick what it shows; right-click the "
							.. "title or use the segment button for Current / Overall / past fights. Mouse wheel scrolls. "
							.. "Move it with /moveui.\n\nIn combat Blizzard keeps every number secret: totals, per-second "
							.. "values and bars stay live, percentages and the spell breakdown on hover come back after combat.",
						1
					),
					enable = VT:OptToggle("Enable", nil, 2, get("enable"), set("enable", true)),
					preview = VT:OptExecute(
						"Toggle Preview",
						"Fill the window with sample data to set it up.",
						3,
						function()
							testMode = not testMode
							offset = 0
							FullUpdate()
						end,
						{ disabled = disabled }
					),
					hideBlizzard = VT:OptToggle(
						"Hide Blizzard's Meter",
						"Turn off Blizzard's own meter window (its damageMeterEnabled setting). The data keeps coming either way.",
						4,
						get("hideBlizzard"),
						set("hideBlizzard", true),
						{ disabled = disabled }
					),
					showHeader = VT:OptHeader("Behavior", 10),
					visibility = VT:OptSelect("Show", nil, 11, {
						ALWAYS = "Always",
						GROUP = "In a group",
						INSTANCE = "In dungeons, raids and delves",
						COMBAT = "In combat only",
					}, get("visibility"), set("visibility"), { disabled = disabled }),
					meterType = VT:OptSelect(
						"Shows",
						nil,
						12,
						typeValues,
						get("meterType"),
						set("meterType"),
						{ disabled = disabled }
					),
					autoReset = VT:OptSelect(
						"Reset On New Instance",
						"Entering a different dungeon, raid or delve.",
						13,
						{
							NONE = "Never",
							ASK = "Ask",
							AUTO = "Always",
						},
						get("autoReset"),
						set("autoReset"),
						{ disabled = disabled }
					),
					maxSegments = VT:OptSlider(
						"Segments Shown",
						"How many past fights the segments menu lists, newest first. Blizzard decides how many it keeps; this only limits the list.",
						13.5,
						1,
						30,
						1,
						get("maxSegments"),
						set("maxSegments"),
						{ disabled = disabled }
					),
					pinSelf = VT:OptToggle(
						"Always Show Yourself",
						"When you are ranked below the visible rows, the last row shows you.",
						14,
						get("pinSelf"),
						set("pinSelf"),
						{ disabled = disabled }
					),
					updateInterval = VT:OptSlider(
						"Update Interval",
						"Seconds between redraws.",
						15,
						0.1,
						1,
						0.1,
						get("updateInterval"),
						set("updateInterval"),
						{
							disabled = disabled,
						}
					),
					reset = VT:OptExecute(
						"Reset Data",
						nil,
						16,
						function() E:StaticPopup_Show("VT_DAMAGEMETER_RESET") end,
						{ disabled = disabled }
					),
				}),
			},
			bars = {
				order = 2,
				type = "group",
				name = "Bars",
				disabled = disabled,
				args = layout({
					sizeHeader = VT:OptHeader("Size", 0),
					width = VT:OptSlider(
						"Width",
						nil,
						1,
						120,
						600,
						0.1,
						get("width"),
						set("width", true)
					),
					rows = VT:OptSlider(
						"Rows",
						"Number of bars shown.",
						2,
						1,
						40,
						1,
						get("rows"),
						set("rows", true)
					),
					rowHeight = VT:OptSlider(
						"Row Height",
						nil,
						3,
						8,
						50,
						0.1,
						get("rowHeight"),
						set("rowHeight", true)
					),
					rowSpacing = VT:OptSlider(
						"Row Spacing",
						nil,
						4,
						0,
						10,
						0.1,
						get("rowSpacing"),
						set("rowSpacing", true)
					),
					lookHeader = VT:OptHeader("Look", 10),
					texture = VT:OptSelect(
						"Texture",
						nil,
						11,
						function() return LSM:HashTable("statusbar") end,
						get("texture"),
						set("texture", true),
						{
							dialogControl = "LSM30_Statusbar",
						}
					),
					barColor = VT:OptSelect(
						"Bar Color",
						nil,
						12,
						{ CLASS = "Class", CUSTOM = "Custom" },
						get("barColor"),
						set("barColor", true)
					),
					custom = VT:OptColor("Custom Color", nil, 13, function()
						local cfg = DB()
						return cfg.customR, cfg.customG, cfg.customB
					end, function(_, r, g, b)
						local cfg = DB()
						cfg.customR, cfg.customG, cfg.customB = r, g, b
						FullUpdate()
					end, { hidden = function() return DB().barColor ~= "CUSTOM" end }),
					barAlpha = VT:OptSlider(
						"Bar Opacity",
						nil,
						14,
						0,
						1,
						0.01,
						get("barAlpha"),
						set("barAlpha", true)
					),
					bgAlpha = VT:OptSlider(
						"Background Opacity",
						"The empty part of each bar, in the bar's color.",
						15,
						0,
						1,
						0.01,
						get("bgAlpha"),
						set("bgAlpha", true)
					),
					showIcon = VT:OptToggle(
						"Show Icons",
						nil,
						16,
						get("showIcon"),
						set("showIcon", true)
					),
					iconStyle = VT:OptSelect(
						"Icon",
						nil,
						17,
						{ SPEC = "Specialization", CLASS = "Class" },
						get("iconStyle"),
						set("iconStyle", true),
						{
							hidden = function() return not DB().showIcon end,
						}
					),
				}),
			},
			text = {
				order = 3,
				type = "group",
				name = "Text",
				disabled = disabled,
				args = layout({
					fontHeader = VT:OptHeader("Font", 0),
					font = VT:OptSelect(
						"Font",
						"Empty = ElvUI's general font.",
						1,
						function()
							local t = LSM:HashTable("font")
							return t
						end,
						function() return DB().font ~= "" and DB().font or E.db.general.font end,
						set("font", true),
						{ dialogControl = "LSM30_Font" }
					),
					fontSize = VT:OptSlider(
						"Font Size",
						nil,
						2,
						6,
						30,
						1,
						get("fontSize"),
						set("fontSize", true)
					),
					fontOutline = VT:OptSelect("Font Outline", nil, 3, {
						NONE = "None",
						OUTLINE = "Outline",
						THICKOUTLINE = "Thick Outline",
						SHADOW = "Shadow",
						SHADOWOUTLINE = "Shadow Outline",
					}, get("fontOutline"), set("fontOutline", true)),
					layoutHeader = VT:OptHeader("Layout", 10),
					layout = VT:OptSelect("Text Layout", nil, 11, {
						NAME_LEFT = "Name left, value right",
						VALUE_LEFT = "Value left, name right",
					}, get("layout"), set("layout", true)),
					textOffset = VT:OptSlider(
						"Text Inset",
						"Space between the texts and the bar edges.",
						12,
						0,
						20,
						0.1,
						get("textOffset"),
						set("textOffset", true)
					),
					nameColor = VT:OptSelect(
						"Name Color",
						nil,
						13,
						{ CLASS = "Class", WHITE = "White" },
						get("nameColor"),
						set("nameColor", true)
					),
					showRank = VT:OptToggle(
						"Show Rank",
						"1. Name",
						14,
						get("showRank"),
						set("showRank")
					),
					valueHeader = VT:OptHeader("Values", 20),
					valueFormat = VT:OptSelect(
						"Value Format",
						"DPS / HPS views swap amount and per second on their own.",
						21,
						{
							BOTH = "Amount (per second)",
							SWAPPED = "Per second (amount)",
							AMOUNT = "Amount only",
							RATE = "Per second only",
						},
						get("valueFormat"),
						set("valueFormat")
					),
					brackets = VT:OptSelect("Brackets", nil, 22, {
						PARENTHESES = "( )",
						SQUARE = "[ ]",
						NONE = "None",
					}, get("brackets"), set("brackets")),
					showPercent = VT:OptToggle(
						"Show Percent",
						"Share of the total, in the brackets. Out of combat only (secret in combat).",
						23,
						get("showPercent"),
						set("showPercent")
					),
				}),
			},
			header = {
				order = 4,
				type = "group",
				name = "Header",
				disabled = disabled,
				args = layout(merge({
					header = VT:OptHeader("Header", 0),
					enable = VT:OptToggle(
						"Show Header",
						nil,
						1,
						hget("header", "enable"),
						hset("header", "enable")
					),
					height = VT:OptSlider(
						"Height",
						nil,
						2,
						12,
						40,
						0.1,
						hget("header", "height"),
						hset("header", "height")
					),
					fontSize = VT:OptSlider(
						"Title Font Size",
						nil,
						3,
						6,
						30,
						1,
						hget("header", "fontSize"),
						hset("header", "fontSize"),
						{
							hidden = function()
								return not (DB().header.showTitle or DB().header.showTime)
							end,
						}
					),
					showTitle = VT:OptToggle(
						"Show Title",
						"The view name (Damage Done, ...). Without it, right-click the bars to change the view.",
						2.5,
						hget("header", "showTitle"),
						hset("header", "showTitle")
					),
					showTime = VT:OptToggle(
						"Show Fight Time",
						"The segment's combat time, as [MM:SS], before the title (or alone when the title is hidden).",
						2.6,
						hget("header", "showTime"),
						hset("header", "showTime")
					),
					titleColor = VT:OptColor(
						"Title Color",
						nil,
						3.1,
						cget("header", "titleColor"),
						cset("header", "titleColor"),
						{
							hidden = function() return not DB().header.showTitle end,
						}
					),
					detailColor = VT:OptColor(
						"Time / Segment Color",
						"The [time] and the segment name (#3, Overall).",
						3.2,
						cget("header", "detailColor"),
						cset("header", "detailColor"),
						{
							hidden = function()
								return not (DB().header.showTitle or DB().header.showTime)
							end,
						}
					),
					dtHeader = VT:OptHeader("Datatexts", 10),
					dtDesc = VT:OptDesc(
						"ElvUI datatexts between the title and the buttons. Also listed under ElvUI > DataTexts > Panels.",
						11
					),
					dtSlots = VT:OptSlider(
						"Datatext Slots",
						nil,
						12,
						0,
						MAX_DT_SLOTS,
						1,
						hget("header", "dtSlots"),
						hset("header", "dtSlots")
					),
					dtJustify = VT:OptSelect(
						"Datatext Alignment",
						nil,
						12.5,
						{ LEFT = "Left", CENTER = "Center", RIGHT = "Right" },
						hget("header", "dtJustify"),
						hset("header", "dtJustify")
					),
					dtFontSize = VT:OptSlider(
						"Datatext Font Size",
						nil,
						12.6,
						6,
						30,
						1,
						hget("header", "dtFontSize"),
						hset("header", "dtFontSize")
					),
					dtColor = VT:OptColor(
						"Datatext Text Color",
						DT_COLOR_DESC,
						12.7,
						cget("header", "dtColor"),
						cset("header", "dtColor")
					),
				}, slotArgs("header", HEADER_DT, 13))),
			},
			footer = {
				order = 5,
				type = "group",
				name = "Footer",
				disabled = disabled,
				args = layout(merge({
					header = VT:OptHeader("Footer", 0),
					enable = VT:OptToggle(
						"Show Footer",
						nil,
						1,
						hget("footer", "enable"),
						hset("footer", "enable")
					),
					height = VT:OptSlider(
						"Height",
						nil,
						2,
						12,
						40,
						0.1,
						hget("footer", "height"),
						hset("footer", "height")
					),
					compartment = VT:OptSelect(
						"Addon Compartment",
						"Blizzard's addon list (the minimap compartment) as a button in the footer.",
						3,
						{
							NONE = "Hidden",
							LEFT = "Left",
							RIGHT = "Right",
						},
						hget("footer", "compartment"),
						hset("footer", "compartment")
					),
					dtHeader = VT:OptHeader("Datatexts", 10),
					dtDesc = VT:OptDesc(
						"ElvUI datatexts across the bottom of the window. Also listed under ElvUI > DataTexts > Panels.",
						11
					),
					dtSlots = VT:OptSlider(
						"Datatext Slots",
						nil,
						12,
						0,
						MAX_DT_SLOTS,
						1,
						hget("footer", "dtSlots"),
						hset("footer", "dtSlots")
					),
					dtJustify = VT:OptSelect(
						"Datatext Alignment",
						nil,
						12.5,
						{ LEFT = "Left", CENTER = "Center", RIGHT = "Right" },
						hget("footer", "dtJustify"),
						hset("footer", "dtJustify")
					),
					dtFontSize = VT:OptSlider(
						"Datatext Font Size",
						nil,
						12.6,
						6,
						30,
						1,
						hget("footer", "dtFontSize"),
						hset("footer", "dtFontSize")
					),
					dtColor = VT:OptColor(
						"Datatext Text Color",
						DT_COLOR_DESC,
						12.7,
						cget("footer", "dtColor"),
						cset("footer", "dtColor")
					),
				}, slotArgs("footer", FOOTER_DT, 13))),
			},
		},
	}
end

-- Before the per-section datatext font sizes there was one shared dtFontSize: hand a changed
-- value to both panels once, then drop it.
local function MigrateSettings()
	local cfg = DB()
	local old = rawget(cfg, "dtFontSize")
	if old ~= nil then
		cfg.header.dtFontSize, cfg.footer.dtFontSize = old, old
		cfg.dtFontSize = nil
	end
end

VT:RegisterSubModule({
	init = function()
		if not (Meter and MT and ST) then return end
		MigrateSettings()
		-- ElvUI re-runs UpdatePanelInfo on its own (profile change, LoadDataTexts), which re-creates
		-- the text with the default color: put ours back after it.
		hooksecurefunc(DT, "UpdatePanelInfo", function(_, panelName)
			if not frame or not DB().enable then return end
			if panelName == HEADER_DT then
				ColorDataPanel(header.dt, DB().header.dtColor)
			elseif panelName == FOOTER_DT then
				ColorDataPanel(footer.dt, DB().footer.dtColor)
			end
		end)
		RegisterEvents()
		FullUpdate()
	end,
	update = function()
		if not (Meter and MT and ST) then return end
		FullUpdate()
	end,
	options = Options,
})
