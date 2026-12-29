local E, L, V, P, G = unpack(ElvUI) -- luacheck: ignore 211/L 211/V
local VT = E:GetModule("ValuTools")
local S = E:GetModule("Skins")

-- A report of what Cast Colors decided and why, taken with one click in the middle of a fight:
-- ElvUI's options can't be opened then. Casts are short, so the last changes are kept in memory and
-- a click a few seconds late still has them. Reports are saved account-wide, without any name.
P.ValuTools.castColorsReport = { button = false }
G.ValuTools = G.ValuTools or {}
G.ValuTools.castColorsReports = {}

local Report = {}
VT.CastColorsReport = Report

local BUTTON = "VT_CastColorsReport"
local MOVER = "VTCastColorsReportMover"
local MAX_NOTES = 40
local MAX_REPORTS = 10

local notes = {} -- ring buffer: the tables are reused once it is full
local nextNote = 1
local button

-- estimate = seconds left according to the old guess (base cooldown since the last kick).
function Report.Note(what, unit, source, estimate)
	local note = notes[nextNote]
	if not note then
		note = {}
		notes[nextNote] = note
	end
	note.time, note.what, note.unit = GetTime(), what, unit
	note.source, note.estimate = source, estimate
	nextNote = nextNote % MAX_NOTES + 1
end

local function NoteLine(note, now)
	return string.format(
		"%6.1fs  %-12s %-12s source=%s guess=%.1fs",
		note.time - now,
		note.unit,
		note.what,
		note.source,
		note.estimate
	)
end

local function AddNotes(lines)
	local now = GetTime()
	for offset = 0, MAX_NOTES - 1 do
		local note = notes[(nextNote + offset - 1) % MAX_NOTES + 1]
		if note then lines[#lines + 1] = NoteLine(note, now) end
	end
end

-- CastColors fills this in: a list of lines describing the current state.
function Report.State() return {} end

local function SaveReport(lines)
	E.global.ValuTools.castColorsReports = E.global.ValuTools.castColorsReports or {}
	local saved = E.global.ValuTools.castColorsReports
	saved[#saved + 1] = { date = date("%Y-%m-%d %H:%M:%S"), lines = lines }
	while #saved > MAX_REPORTS do
		table.remove(saved, 1)
	end
end

local function TakeReport()
	local lines = Report.State()
	AddNotes(lines)
	SaveReport(lines)
	E:Print("Cast Colors report saved. It is written to disk at the next /reload or logout.")
end

local function ShowButton()
	local shown = E.db.ValuTools.castColorsReport.button
	button:SetShown(shown)
	if not shown then
		E:DisableMover(MOVER)
	elseif E.DisabledMovers[MOVER] then
		E:EnableMover(MOVER)
	end
end

-- Not a secure button: it only runs our own code, so clicks and "/click" work in combat.
local function CreateButton()
	button = CreateFrame("Button", BUTTON, E.UIParent)
	button:SetSize(130, 22)
	button:SetPoint("TOP", E.UIParent, "TOP", 0, -220)
	S:HandleButton(button)
	button.label = button:CreateFontString(nil, "OVERLAY")
	VT:ApplyFontStyle(button.label, 12)
	button.label:SetPoint("CENTER")
	button.label:SetText("Kick color wrong")
	button:SetScript("OnClick", TakeReport)
	local groups = "ALL,GENERAL,VALUTOOLS"
	E:CreateMover(button, MOVER, "ValuTools: Cast Colors Report", nil, nil, nil, groups)
end

function Report.AddOptions(args)
	args.reportHeader = VT:OptHeader("Wrong Color Report", 90)
	args.reportDesc = VT:OptDesc(
		"If a cast bar shows the Kick Down color while your kick is ready, click the button, even a "
			.. "few seconds later. It works in combat and saves what the addon saw.\n\n"
			.. "To use a key instead, add this line to a macro or a Macro Bind:  /click "
			.. BUTTON
			.. "\n",
		91
	)
	args.reportButton = VT:OptToggle(
		"Show the Button",
		"Shows a small button on screen. Move it with /moveui.",
		92,
		function() return E.db.ValuTools.castColorsReport.button end,
		function(_, v)
			E.db.ValuTools.castColorsReport.button = v
			ShowButton()
		end
	)
end

VT:RegisterSubModule({ init = CreateButton, update = ShowButton })
