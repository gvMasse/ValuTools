local E, L, V, P, G = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local DT = E:GetModule("DataTexts")
local Segments = VT.DamageMeterSegments

-- Damage Meter: up to four meter windows over Blizzard's own C_DamageMeter data (the same data the
-- built-in meter shows). Nothing is parsed from the combat log; Blizzard aggregates it.
--
-- This file holds what the windows share: settings, view names, resets, events. A window is an object
-- (DamageMeterWindow.lua) with its own settings, frames, view and segment.
--
-- Secret values: in combat every amount (totalAmount, amountPerSecond, maxAmount) and often the name
-- are secret. They only ever go to C sinks: StatusBar:SetValue, AbbreviateNumbers, Ambiguate,
-- FontString:SetText/SetFormattedText. Lua compares or divides them only after issecretvalue says they
-- are plain (out of combat), so percentages and the hover breakdown are out-of-combat only.
-- classFilename / isLocalPlayer / deathRecapID are NeverSecret (Blizzard's API docs).

local MAX_WINDOWS = 4

local DM = {
	windows = {}, -- [id] = window object, all four from the start; frames are built on first use
	editing = 1, -- the window the options show
	testMode = false,
	MAX_WINDOWS = MAX_WINDOWS,
	MAX_DT_SLOTS = 3,
	ICONS = "Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\",
}
VT.DamageMeter = DM

-- What each window has of its own.
local function WindowDefaults()
	return {
		name = "", -- empty = "Window <id>"
		visibility = "ALWAYS", -- ALWAYS | GROUP | INSTANCE | COMBAT
		meterType = 0, -- Enum.DamageMeterType.DamageDone
		sessionType = 1, -- Enum.DamageMeterSessionType.Current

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
end

-- Window 1 lives directly in damageMeter, where its settings were when it was the only one.
local function ProfileDefaults()
	local defaults = WindowDefaults()
	defaults.enable = false
	defaults.hideBlizzard = true -- turn Blizzard's own meter window off (its data keeps flowing)
	defaults.autoReset = "ASK" -- NONE | ASK | AUTO, on entering a new dungeon / raid / delve
	defaults.updateInterval = 0.3
	defaults.maxSegments = 12 -- past fights in the segments menu (Blizzard decides how many it keeps)
	defaults.windows = {}
	for id = 2, MAX_WINDOWS do
		defaults.windows[id] = WindowDefaults()
		defaults.windows[id].active = false
	end
	return defaults
end
P.ValuTools.damageMeter = ProfileDefaults()

-- The datatext slots live in ElvUI's own profile, like every other panel's. The panels of the other
-- windows are only added once the window exists, so ElvUI's panel list stays short.
function DM.PanelDefaults() return { enable = false, "", "", "" } end
P.datatexts.panels.VT_DamageMeterHeader = DM.PanelDefaults()
P.datatexts.panels.VT_DamageMeterFooter = DM.PanelDefaults()

local MT = Enum.DamageMeterType
local ST = Enum.DamageMeterSessionType
local Meter = C_DamageMeter

local function DB() return E.db.ValuTools.damageMeter end
DM.DB = DB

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
DM.TYPE_NAMES, DM.CATEGORIES = TYPE_NAMES, CATEGORIES
DM.PER_SECOND_PRIMARY, DM.NO_RATE = PER_SECOND_PRIMARY, NO_RATE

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

function DM.Num(value) return AbbreviateNumbers(value, AbbrevOptions()) end

-- The value if Lua may read it, nil when it is secret or missing.
function DM.Plain(value)
	if value == nil or issecretvalue(value) then return nil end
	return value
end

---------------------------------------------------------------------------
-- Blizzard's meter, resets
---------------------------------------------------------------------------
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
function DM.AskReset() E:StaticPopup_Show("VT_DAMAGEMETER_RESET") end
DM.ResetData = ResetData

---------------------------------------------------------------------------
-- Refreshing
---------------------------------------------------------------------------
local refreshQueued = false

local function RefreshDirty()
	refreshQueued = false
	for _, win in ipairs(DM.windows) do
		if win.dirty then
			win.dirty = false
			win:Refresh()
		end
	end
end

local function QueueRefresh(win)
	win.dirty = true
	if refreshQueued then return end
	refreshQueued = true
	C_Timer.After(DB().updateInterval, RefreshDirty)
end

local function QueueAll()
	for _, win in ipairs(DM.windows) do
		if win:IsActive() then QueueRefresh(win) end
	end
end

-- In combat the titles' timers keep moving between meter updates (quiet moments of a fight).
local timeTicker

local function TickTitles()
	for _, win in ipairs(DM.windows) do
		if win:ShowsTime() then win:UpdateTitle() end
	end
end

local function AnyShowsTime()
	for _, win in ipairs(DM.windows) do
		if win:ShowsTime() then return true end
	end
	return false
end

-- inCombat is passed by the REGEN events: InCombatLockdown is not yet true when
-- PLAYER_REGEN_DISABLED fires.
local function UpdateTimeTicker(inCombat)
	if inCombat == nil then inCombat = UnitAffectingCombat("player") end
	local want = inCombat and AnyShowsTime()
	if want and not timeTicker then
		timeTicker = C_Timer.NewTicker(1, TickTitles)
	elseif not want and timeTicker then
		timeTicker:Cancel()
		timeTicker = nil
	end
end

function DM.Update()
	ApplyBlizzardMeter()
	for _, win in ipairs(DM.windows) do
		win:Update()
	end
	UpdateTimeTicker()
end

function DM.UpdateWindow(win)
	win:Update()
	UpdateTimeTicker()
end

---------------------------------------------------------------------------
-- Adding and removing windows
---------------------------------------------------------------------------
function DM.Editing()
	local win = DM.windows[DM.editing]
	if not win:Exists() then
		DM.editing = 1
		win = DM.windows[1]
	end
	return win
end

function DM.FreeWindow()
	for _, win in ipairs(DM.windows) do
		if not win:Exists() then return win end
	end
	return nil
end

-- The new window starts as a copy of the one being edited, next to it.
function DM.AddWindow()
	local win, source = DM.FreeWindow(), DM.Editing()
	if not win then return end
	local cfg, from = win:Config(), source:Config()
	for key in pairs(WindowDefaults()) do
		local value = from[key]
		cfg[key] = type(value) == "table" and E:CopyTable({}, value) or value
	end
	cfg.name = ""
	cfg.active = true
	win:CopyDataTexts(source)
	win:PlaceBeside(source)
	DM.editing = win.id
	DM.UpdateWindow(win)
	E:SetMoverPoints(win.moverName)
	win:ListDataTexts(true)
end

-- Window 1 can't be removed: its settings are the module's own.
function DM.RemoveWindow(win)
	if win.id == 1 then return end
	DB().windows[win.id] = E:CopyTable({}, P.ValuTools.damageMeter.windows[win.id])
	win:Reset()
	DM.UpdateWindow(win)
	win:Forget()
	DM.editing = 1
end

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

local HANDLERS = {
	DAMAGE_METER_COMBAT_SESSION_UPDATED = function(meterType, id)
		for _, win in ipairs(DM.windows) do
			if win:IsActive() and win:IsAbout(meterType, id) then QueueRefresh(win) end
		end
	end,
	DAMAGE_METER_CURRENT_SESSION_UPDATED = function()
		for _, win in ipairs(DM.windows) do
			if win:IsActive() and win:FollowsCurrent() then
				win.offset = 0
				QueueRefresh(win)
			end
		end
	end,
	DAMAGE_METER_RESET = function()
		for _, win in ipairs(DM.windows) do
			win:Reset()
		end
		QueueAll()
	end,
	PLAYER_REGEN_ENABLED = function()
		for _, win in ipairs(DM.windows) do
			if win.pendingMoverSize then win:SyncMoverSize() end
		end
		UpdateTimeTicker(false)
		QueueAll() -- amounts stop being secret: percentages and tooltips come back
	end,
	PLAYER_REGEN_DISABLED = function()
		UpdateTimeTicker(true)
		QueueAll()
	end,
	PLAYER_ENTERING_WORLD = function(isLogin, isReload)
		ApplyBlizzardMeter()
		CheckAutoReset(isLogin, isReload)
		QueueAll()
	end,
	ENCOUNTER_START = QueueAll,
	ENCOUNTER_END = QueueAll,
	GROUP_ROSTER_UPDATE = QueueAll,
}

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
	if FIGHT_EVENTS[event] then FIGHT_EVENTS[event](...) end
	if DB().enable then HANDLERS[event](...) end
end)

local function RegisterEvents()
	for event in pairs(HANDLERS) do
		pcall(events.RegisterEvent, events, event)
	end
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
			for _, win in ipairs(DM.windows) do
				if win:IsActive() then win:ColorDataTexts(panelName) end
			end
		end)
		RegisterEvents()
		DM.Update()
	end,
	update = function()
		if not (Meter and MT and ST) then return end
		DM.Update()
	end,
	options = function(args) DM.Options(args) end,
})
