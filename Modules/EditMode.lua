local E, _, _, P = unpack(ElvUI)
local VT = E:GetModule("ValuTools")

-- 1. ElvUI movers for Blizzard elements that only Edit Mode can move on Retail.
-- 2. Edit Mode layouts (select, create, rename, delete, import, export) from our options.

local C_EditMode = C_EditMode
local ipairs, pcall, tostring, unpack = ipairs, pcall, tostring, unpack
local hooksecurefunc, InCombatLockdown = hooksecurefunc, InCombatLockdown

P.ValuTools.editMode = {
	enable = false,
	trackerHeight = 500,
	elements = {
		tracker = true,
		durability = true,
		vehicleSeats = true,
		talkingHead = false,
		timerBars = false,
		archaeology = false,
		raidWarning = false,
	},
}

local function DB() return E.db.ValuTools.editMode end
local function Report(msg) E:Print("|cffff0000ValuTools:|r Edit Mode: " .. msg) end

----------------------------------------------------------------
-- Movers
----------------------------------------------------------------
-- point: how the element sits on its mover. default: used when Edit Mode has no custom position.
-- Sizes are only the mover boxes. They are never read from the frames.
local ELEMENTS = {
	{
		key = "tracker",
		name = "Quest Tracker",
		frame = "ObjectiveTrackerFrame",
		system = "ObjectiveTracker",
		point = "TOPRIGHT",
		width = 260,
		default = { "TOPRIGHT", "UIParent", "TOPRIGHT", -110, -275 },
	},
	{
		key = "durability",
		name = "Armor Durability",
		frame = "DurabilityFrame",
		system = "DurabilityFrame",
		point = "CENTER",
		width = 70,
		height = 80,
		default = { "RIGHT", "UIParent", "RIGHT", -20, 60 },
	},
	{
		key = "vehicleSeats",
		name = "Vehicle Seats",
		desc = "The seat picker of mounts and vehicles with several places.",
		frame = "VehicleSeatIndicator",
		system = "VehicleSeatIndicator",
		point = "CENTER",
		width = 130,
		height = 130,
		default = { "RIGHT", "UIParent", "RIGHT", -20, -60 },
	},
	{
		key = "talkingHead",
		name = "Talking Head",
		frame = "TalkingHeadFrame",
		system = "TalkingHeadFrame",
		point = "CENTER",
		width = 570,
		height = 155,
		default = { "BOTTOM", "UIParent", "BOTTOM", 0, 200 },
	},
	{
		key = "timerBars",
		name = "Breath / Fatigue Bars",
		frame = "MirrorTimerContainer",
		system = "TimerBars",
		point = "TOP",
		width = 220,
		height = 30,
		default = { "TOP", "UIParent", "TOP", 0, -100 },
	},
	{
		key = "archaeology",
		name = "Archaeology Bar",
		frame = "ArcheologyDigsiteProgressBar",
		system = "ArchaeologyBar",
		point = "CENTER",
		width = 240,
		height = 40,
		default = { "BOTTOM", "UIParent", "BOTTOM", 0, 250 },
	},
	{
		key = "raidWarning",
		name = "Raid Warnings",
		frame = "RaidWarningFrame",
		system = "RaidWarning",
		point = "TOP",
		width = 500,
		height = 60,
		default = { "TOP", "UIParent", "TOP", 0, -182 },
	},
}

local holders = {} -- [element key] = the frame its mover drives

local function IsMoved(def) return DB().enable and DB().elements[def.key] end

-- The systems of the active Edit Mode layout. Nothing for a preset: those move nothing.
local function ActiveSystems()
	local info = C_EditMode.GetLayouts()
	if not (info and info.layouts) then return {} end
	local layout = info.layouts[info.activeLayout - Enum.EditModePresetLayoutsMeta.NumValues]
	return layout and layout.systems or {}
end

-- The element's anchor in that layout, if it was moved there.
local function LayoutAnchor(def)
	local wanted = Enum.EditModeSystem[def.system]
	for _, system in ipairs(ActiveSystems()) do
		if system.system == wanted and not system.isInDefaultPosition then
			return system.anchorInfo
		end
	end
end

-- Until its mover is dragged, an element stays where Edit Mode had it.
local function PlaceHolder(holder, def)
	local anchor = LayoutAnchor(def)
	if anchor and _G[anchor.relativeTo] then
		holder:SetPoint(
			anchor.point,
			anchor.relativeTo,
			anchor.relativePoint,
			anchor.offsetX,
			anchor.offsetY
		)
	else
		holder:SetPoint(unpack(def.default))
	end
end

-- Edit Mode frames keep the engine's own methods as *Base and replace SetPoint with Lua that
-- writes to the frame. We only call the Base ones: nothing of ours lands in Blizzard's tables.
local function AttachElement(def, frame, holder)
	local clearPoints, setPoint = frame.ClearAllPointsBase, frame.SetPointBase
	local function Attach()
		if not IsMoved(def) then return end
		clearPoints(frame)
		setPoint(frame, def.point, holder, def.point, 0, 0)
	end
	hooksecurefunc(frame, "SetPointBase", Attach)
	Attach()
end

local function ApplyTrackerHeight()
	if IsMoved(ELEMENTS[1]) then _G.ObjectiveTrackerFrame:SetHeight(DB().trackerHeight) end
end

local function SetupElement(def)
	local frame = _G[def.frame]
	if not (frame and frame.SetPointBase and frame.ClearAllPointsBase) then
		Report(def.name .. " can't be moved: Blizzard's frame changed in this patch.")
		return
	end
	local holder = CreateFrame("Frame", "VT_EditMode_" .. def.key, E.UIParent)
	holder:SetSize(def.width, def.height or DB().trackerHeight)
	PlaceHolder(holder, def)
	E:CreateMover(
		holder,
		"VTEditMode_" .. def.key .. "Mover",
		"ValuTools: " .. def.name,
		nil,
		nil,
		nil,
		"ALL,GENERAL,VALUTOOLS"
	)
	AttachElement(def, frame, holder)
	if def.key == "tracker" then
		hooksecurefunc(frame, "UpdateHeight", ApplyTrackerHeight)
		ApplyTrackerHeight()
	end
	return holder
end

local function SetupMovers()
	for _, def in ipairs(ELEMENTS) do
		if holders[def.key] == nil and IsMoved(def) then
			holders[def.key] = SetupElement(def) or false
		end
	end
end

local function SetTrackerHeight(value)
	DB().trackerHeight = value
	if holders.tracker then
		holders.tracker:SetHeight(value)
		ApplyTrackerHeight()
	end
end

----------------------------------------------------------------
-- Layouts
----------------------------------------------------------------
-- Same calls as Blizzard's own window, followed by a reload: the game applies a layout as soon as
-- it changes, and that run started from addon code would leave its frames tainted.

-- Presets first, then the saved layouts: the order the active layout's index counts in.
local function ReadLayouts()
	local info = C_EditMode.GetLayouts()
	local layouts = EditModePresetLayoutManager:GetCopyOfPresetLayouts()
	for _, layout in ipairs(info.layouts) do
		layouts[#layouts + 1] = layout
	end
	info.layouts = layouts
	return info
end

local function ActiveLayout()
	local info = ReadLayouts()
	return info.layouts[info.activeLayout], info
end

local function IsPreset(layout)
	return not layout or layout.layoutType == Enum.EditModeLayoutType.Preset
end

-- fn(info) changes the layouts; it returns an error text, or nothing when it went through.
local function ChangeAndReload(fn)
	if InCombatLockdown() then return Report("leave combat first.") end
	if EditModeManagerFrame:IsShown() then return Report("close Edit Mode first.") end
	local ok, problem = pcall(function() return fn(ReadLayouts()) end)
	if ok and not problem then
		C_UI.Reload()
	else
		Report(tostring(problem))
	end
end

local function SelectLayout(_, index)
	ChangeAndReload(function() C_EditMode.SetActiveLayout(index) end)
end

local function NameProblem(name)
	if not name or name == "" then return "type a name for the layout first." end
	if not C_EditMode.IsValidLayoutName(name) then return "that layout name isn't allowed." end
end

-- Layouts are grouped by type: a new one goes after the last of its type.
local function InsertIndex(layouts, layoutType)
	local index, count = 0, 0
	for i, layout in ipairs(layouts) do
		if layout.layoutType <= layoutType then index = i end
		if layout.layoutType == layoutType then count = count + 1 end
	end
	return index + 1, count
end

local function AddLayout(info, layout, name, layoutType, imported)
	local index, count = InsertIndex(info.layouts, layoutType)
	if count >= Constants.EditModeConsts.EditModeMaxLayoutsPerType then
		return "you already have the maximum number of layouts of that kind."
	end
	layout.layoutName, layout.layoutType = name, layoutType
	tinsert(info.layouts, index, layout)
	C_EditMode.SaveLayouts(info)
	C_EditMode.OnLayoutAdded(index, true, imported)
end

local newName, newForCharacter = "", false

local function NewLayoutType()
	return newForCharacter and Enum.EditModeLayoutType.Character or Enum.EditModeLayoutType.Account
end

local function CopyLayout()
	ChangeAndReload(function(info)
		local layout = CopyTable(info.layouts[info.activeLayout])
		return NameProblem(newName) or AddLayout(info, layout, newName, NewLayoutType(), false)
	end)
end

local function ImportLayout(_, text)
	ChangeAndReload(function(info)
		local layout = C_EditMode.ConvertStringToLayoutInfo(strtrim(text))
		if not layout then return "that text isn't an Edit Mode layout." end
		return NameProblem(newName) or AddLayout(info, layout, newName, NewLayoutType(), true)
	end)
end

local function RenameLayout(_, name)
	ChangeAndReload(function(info)
		local problem = NameProblem(name)
		if problem then return problem end
		info.layouts[info.activeLayout].layoutName = name
		C_EditMode.SaveLayouts(info)
	end)
end

local function DeleteLayout()
	ChangeAndReload(function(info)
		local index = info.activeLayout
		tremove(info.layouts, index)
		C_EditMode.SaveLayouts(info)
		C_EditMode.OnLayoutDeleted(index)
	end)
end

----------------------------------------------------------------
-- Options
----------------------------------------------------------------
local function ToggleElement(def, value)
	DB().elements[def.key] = value
	-- giving a frame back to Edit Mode needs its own code to place it again
	if value or not holders[def.key] then
		SetupMovers()
	else
		E:StaticPopup_Show("CONFIG_RL")
	end
end

local function MoverArgs()
	local function off() return not DB().enable end
	local args = {
		desc = VT:OptDesc(
			"Adds the elements ElvUI leaves to Blizzard's Edit Mode to ElvUI's movers (/moveui). "
				.. "Positions are saved in your ElvUI profile. An element ticked here no longer follows "
				.. "Edit Mode's position, but keeps its other settings there (size, opacity...).\n",
			1
		),
		enable = VT:OptToggle(
			"Enable",
			nil,
			2,
			function() return DB().enable end,
			function(_, value)
				DB().enable = value
				if value or not next(holders) then
					SetupMovers()
				else
					E:StaticPopup_Show("CONFIG_RL")
				end
			end
		),
		elements = VT:OptHeader("Elements", 10),
		trackerHeight = VT:OptSlider(
			"Quest Tracker Height",
			"The tracker uses the new height the next time it updates: collapse and expand it to see it.",
			31,
			100,
			1200,
			10,
			function() return DB().trackerHeight end,
			function(_, value) SetTrackerHeight(value) end,
			{ disabled = function() return off() or not DB().elements.tracker end }
		),
		trackerHeader = VT:OptHeader("", 30),
	}
	for i, def in ipairs(ELEMENTS) do
		args[def.key] = VT:OptToggle(
			def.name,
			def.desc,
			10 + i,
			function() return DB().elements[def.key] end,
			function(_, value) ToggleElement(def, value) end,
			{ disabled = off }
		)
	end
	return args
end

local function LayoutValues()
	local values = {}
	for i, layout in ipairs(ReadLayouts().layouts) do
		local name = layout.layoutName
		if layout.layoutType == Enum.EditModeLayoutType.Character then
			name = name .. " |cff999999(this character)|r"
		elseif IsPreset(layout) then
			name = "|cff52dccd" .. name .. "|r"
		end
		values[i] = name
	end
	return values
end

local function ExportText()
	local ok, text = pcall(
		function() return C_EditMode.ConvertLayoutInfoToString((ActiveLayout())) end
	)
	return ok and text or ""
end

local function CurrentLayoutArgs()
	local function preset() return IsPreset((ActiveLayout())) end
	return {
		active = VT:OptSelect(
			"Layout",
			"The Edit Mode layout in use.",
			1,
			LayoutValues,
			function() return ReadLayouts().activeLayout end,
			SelectLayout,
			{
				width = "double",
				confirm = function() return "Switch layout? This reloads the interface." end,
			}
		),
		rename = VT:OptInput(
			"Rename",
			"Type the new name and press Enter. This reloads the interface.",
			2,
			function()
				local layout = ActiveLayout()
				return layout and layout.layoutName or ""
			end,
			RenameLayout,
			{ disabled = preset }
		),
		delete = VT:OptExecute("Delete", nil, 3, DeleteLayout, {
			disabled = preset,
			confirm = function()
				local name = ActiveLayout().layoutName
				return ("Delete the layout '%s'? This can't be undone, and reloads the interface."):format(
					name
				)
			end,
		}),
	}
end

local function LayoutArgs()
	local args = CurrentLayoutArgs()
	args.desc =
		VT:OptDesc("Blizzard's Edit Mode layouts. Every change here reloads the interface.\n", 0)
	args.newHeader = VT:OptHeader("New Layout", 10)
	args.newName = VT:OptInput(
		"Name",
		"Used by both Copy Current Layout and Import.",
		11,
		function() return newName end,
		function(_, value) newName = strtrim(value) end
	)
	args.newForCharacter = VT:OptToggle(
		"This Character Only",
		"Off: the layout is available to your whole account.",
		12,
		function() return newForCharacter end,
		function(_, value) newForCharacter = value end
	)
	args.copy =
		VT:OptExecute("Copy Current Layout", "Creates it and switches to it.", 13, CopyLayout, {
			disabled = function() return newName == "" end,
		})
	args.import = VT:OptInput(
		"Import",
		"Paste a layout exported from Edit Mode or from here, then accept.",
		14,
		function() return "" end,
		ImportLayout,
		{ multiline = 4, width = "full", disabled = function() return newName == "" end }
	)
	args.exportHeader = VT:OptHeader("Export", 20)
	args.export = VT:OptInput(
		"Current Layout",
		"Click in the box, then Ctrl+A and Ctrl+C.",
		21,
		ExportText,
		E.noop,
		{ multiline = 4, width = "full" }
	)
	return args
end

VT:RegisterSubModule({
	update = SetupMovers,
	options = function(args)
		args.editMode = {
			order = 85,
			type = "group",
			childGroups = "tab",
			name = VT:TabIcon(
				"Edit Mode",
				"Interface\\AddOns\\ElvUI_ValuTools\\Media\\Icons\\Move.tga"
			),
			args = {
				tabMovers = { order = 1, type = "group", name = "Movers", args = MoverArgs() },
				tabLayouts = { order = 2, type = "group", name = "Layouts", args = LayoutArgs() },
			},
		}
	end,
})
