local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local DT = E:GetModule("DataTexts")
local LSM = E.Libs.LSM
local DM = VT.DamageMeter

-- The Damage Meter options. Everything except the "All Windows" section is about one window, the one
-- picked above the tabs.

local MAX_DT_SLOTS, ICONS = DM.MAX_DT_SLOTS, DM.ICONS
local DT_COLOR_DESC =
	"The datatexts' own text (their labels). Their values use ElvUI's Value Color (General > Media)."

-- The settings of the window being edited.
local function DB() return DM.Editing():Config() end

local function disabled() return not DM.DB().enable end

local function get(key)
	return function() return DB()[key] end
end

local function set(key, layout)
	return function(_, value)
		DB()[key] = value
		local win = DM.Editing()
		if layout then
			DM.UpdateWindow(win)
		else
			win:Refresh()
		end
	end
end

-- Settings of the module, shared by all windows.
local function sharedGet(key)
	return function() return DM.DB()[key] end
end

local function sharedSet(key)
	return function(_, value)
		DM.DB()[key] = value
		DM.Update()
	end
end

local function hget(part, key)
	return function() return DB()[part][key] end
end

local function hset(part, key)
	return function(_, value)
		DB()[part][key] = value
		DM.UpdateWindow(DM.Editing())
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
		DM.UpdateWindow(DM.Editing())
	end
end

local function layout(args)
	local arrange = VT.LootCouncil and VT.LootCouncil.LayoutOptions
	return arrange and arrange(args) or args
end

local function DataTextValues()
	local list = { [""] = _G.NONE }
	for name, label in pairs(DT.DataTextList or {}) do
		list[name] = label
	end
	return list
end

-- Adds the datatext slots of the header or footer to its options.
local function WithSlots(part, order, args)
	for i = 1, MAX_DT_SLOTS do
		args["slot" .. i] = VT:OptSelect(
			("Slot %d"):format(i),
			nil,
			order + i,
			DataTextValues,
			function() return DM.Editing():DataText(part, i) end,
			function(_, value)
				local win = DM.Editing()
				win:SetDataText(part, i, value)
				DM.UpdateWindow(win)
			end,
			{ hidden = function() return DB()[part].dtSlots < i end, disabled = disabled }
		)
	end
	return args
end

---------------------------------------------------------------------------
-- Above the tabs: the window to edit
---------------------------------------------------------------------------
local function WindowNames()
	local names = {}
	for id, win in ipairs(DM.windows) do
		if win:Exists() then names[id] = win:Label() end
	end
	return names
end

local function WindowPicker()
	return VT:OptSelect(
		"Window",
		"The window these options are about.",
		0.1,
		WindowNames,
		function() return DM.Editing().id end,
		function(_, id) DM.editing = id end,
		{ disabled = disabled }
	)
end

local function AddWindowButton()
	return VT:OptExecute(
		"Add Window",
		("Add a copy of this window, next to it. Up to %d windows."):format(DM.MAX_WINDOWS),
		0.2,
		DM.AddWindow,
		{ disabled = function() return disabled() or not DM.FreeWindow() end }
	)
end

local function RemoveWindowButton()
	return VT:OptExecute(
		"Delete Window",
		"The first window can't be deleted.",
		0.3,
		function() DM.RemoveWindow(DM.Editing()) end,
		{
			disabled = function() return disabled() or DM.Editing().id == 1 end,
			confirm = function()
				return ("Delete %s and its settings?"):format(DM.Editing():Label())
			end,
		}
	)
end

local function WindowName()
	return VT:OptInput(
		"Name",
		"Shown in this list and in /moveui.",
		11,
		get("name"),
		function(_, value)
			DB().name = strtrim(value)
			DM.UpdateWindow(DM.Editing())
		end,
		{ disabled = disabled }
	)
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------
local function GeneralTab()
	return {
		order = 1,
		type = "group",
		name = "General",
		args = layout({
			header = VT:OptHeader("All Windows", 0),
			desc = VT:OptDesc(
				"Damage meter windows built on Blizzard's own meter data (no combat log parsing, nobody else needs "
					.. "an addon). Right-click the bars or click the title to pick what it shows; right-click the "
					.. "title, or Ctrl + right-click the bars, for Current / Overall / past fights. Mouse wheel scrolls. "
					.. "Move them with /moveui. Add a window with the button above; pick there which one the options are "
					.. "about.\n\nIn combat Blizzard keeps every number secret: totals, per-second "
					.. "values and bars stay live, percentages and the spell breakdown on hover come back after combat.",
				1
			),
			enable = VT:OptToggle("Enable", nil, 2, sharedGet("enable"), sharedSet("enable")),
			preview = VT:OptExecute(
				"Toggle Preview",
				"Fill the windows with sample data to set them up.",
				3,
				function()
					DM.testMode = not DM.testMode
					DM.Update()
				end,
				{ disabled = disabled }
			),
			hideBlizzard = VT:OptToggle(
				"Hide Blizzard's Meter",
				"Turn off Blizzard's own meter window (its damageMeterEnabled setting). The data keeps coming either way.",
				4,
				sharedGet("hideBlizzard"),
				sharedSet("hideBlizzard"),
				{ disabled = disabled }
			),
			showHeader = VT:OptHeader("This Window", 10),
			windowName = WindowName(),
			visibility = VT:OptSelect("Show", nil, 11.5, {
				ALWAYS = "Always",
				GROUP = "In a group",
				INSTANCE = "In dungeons, raids and delves",
				COMBAT = "In combat only",
			}, get("visibility"), set("visibility"), { disabled = disabled }),
			meterType = VT:OptSelect(
				"Shows",
				nil,
				12,
				DM.TYPE_NAMES,
				get("meterType"),
				set("meterType"),
				{ disabled = disabled }
			),
			autoReset = VT:OptSelect(
				"Reset On New Instance",
				"Entering a different dungeon, raid or delve.",
				5,
				{
					NONE = "Never",
					ASK = "Ask",
					AUTO = "Always",
				},
				sharedGet("autoReset"),
				sharedSet("autoReset"),
				{ disabled = disabled }
			),
			maxSegments = VT:OptSlider(
				"Segments Shown",
				"How many past fights the segments menu lists, newest first. Blizzard decides how many it keeps; this only limits the list.",
				6,
				1,
				30,
				1,
				sharedGet("maxSegments"),
				sharedSet("maxSegments"),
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
				7,
				0.1,
				1,
				0.1,
				sharedGet("updateInterval"),
				sharedSet("updateInterval"),
				{
					disabled = disabled,
				}
			),
			reset = VT:OptExecute("Reset Data", nil, 8, DM.AskReset, { disabled = disabled }),
		}),
	}
end

local function BarsTab()
	return {
		order = 2,
		type = "group",
		name = "Bars",
		disabled = disabled,
		args = layout({
			sizeHeader = VT:OptHeader("Size", 0),
			width = VT:OptSlider("Width", nil, 1, 120, 600, 0.1, get("width"), set("width", true)),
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
				DM.UpdateWindow(DM.Editing())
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
			showIcon = VT:OptToggle("Show Icons", nil, 16, get("showIcon"), set("showIcon", true)),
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
	}
end

local function TextTab()
	return {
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
			showRank = VT:OptToggle("Show Rank", "1. Name", 14, get("showRank"), set("showRank")),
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
	}
end

local function HeaderTab()
	return {
		order = 4,
		type = "group",
		name = "Header",
		disabled = disabled,
		args = layout(WithSlots("header", 13, {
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
					hidden = function() return not (DB().header.showTitle or DB().header.showTime) end,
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
					hidden = function() return not (DB().header.showTitle or DB().header.showTime) end,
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
		})),
	}
end

local function FooterTab()
	return {
		order = 5,
		type = "group",
		name = "Footer",
		disabled = disabled,
		args = layout(WithSlots("footer", 13, {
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
		})),
	}
end

function DM.Options(args)
	args.damageMeter = {
		order = 106,
		type = "group",
		childGroups = "tab",
		name = VT:TabIcon("Damage Meter", ICONS .. "DamageMeter.tga"),
		args = {
			window = WindowPicker(),
			add = AddWindowButton(),
			remove = RemoveWindowButton(),
			general = GeneralTab(),
			bars = BarsTab(),
			text = TextTab(),
			header = HeaderTab(),
			footer = FooterTab(),
		},
	}
end
