local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

-- Unit frame info panel at the top of the frame. ElvUI already counts the panel in the frame's
-- height and leaves its strip at the bottom, so the bars move down into that strip and the panel
-- takes the top. The frame and its mover are never touched: their size is right either way.
-- The settings are saved with BlizzardTweaks (infoPanelAbove, and infoPanelAboveUnits per frame).

-- Every frame ElvUI gives an info panel: { unitframeType and ElvUI settings key, label }.
local PANEL_UNITS = {
	{ "player", "Player" },
	{ "target", "Target" },
	{ "targettarget", "Target of Target" },
	{ "targettargettarget", "Target of Target of Target" },
	{ "focus", "Focus" },
	{ "focustarget", "Focus Target" },
	{ "pet", "Pet" },
	{ "pettarget", "Pet Target" },
	{ "boss", "Boss" },
	{ "arena", "Arena" },
	{ "party", "Party" },
	{ "raid1", "Raid 1" },
	{ "raid2", "Raid 2" },
	{ "raid3", "Raid 3" },
}

local function Settings() return E.db.ValuTools and E.db.ValuTools.blizzardTweaks end

local function IsUnitAbove(db, unit)
	local units = db.infoPanelAboveUnits
	return not units or units[unit] ~= false
end

local function IsAbove(frame)
	-- Pet and target frames of a party share the settings but have no panel.
	if not (frame and frame.InfoPanel and frame.USE_INFO_PANEL) then return false end
	local db = Settings()
	return (db and db.infoPanelAbove and IsUnitAbove(db, frame.unitframeType)) or false
end

-- Bottom of the health bar above the frame's bottom, without the panel under it.
local function HealthBottom(frame)
	local panel = frame.INFO_PANEL_HEIGHT - (UF.BORDER - UF.SPACING)
	return E:Scale(UF.BORDER + UF.SPACING + frame.BOTTOM_OFFSET - panel)
end

-- Height of the strip. Taken from the two bottom offsets once scaled, so the bars land exactly
-- where they would be without a panel.
local function StripHeight(frame)
	return E:Scale(UF.BORDER + UF.SPACING + frame.BOTTOM_OFFSET) - HealthBottom(frame)
end

local function PlacePanel(frame)
	local panel, bar = frame.InfoPanel, frame.Health.backdrop
	local edge = UF.BORDER + UF.SPACING
	local gap = UF.SPACING * 3 + (frame.CLASSBAR_YOFFSET or 0)
	panel:ClearAllPoints()
	if frame.ORIENTATION == "RIGHT" and frame.unitframeType ~= "arena" then
		panel:Point("TOPRIGHT", frame, "TOPRIGHT", -edge, -edge)
		panel:Point("BOTTOMLEFT", bar, "TOPLEFT", UF.BORDER, gap)
	else
		panel:Point("TOPLEFT", frame, "TOPLEFT", edge, -edge)
		panel:Point("BOTTOMRIGHT", bar, "TOPRIGHT", -UF.BORDER, gap)
	end
end

hooksecurefunc(UF, "Configure_InfoPanel", function(_, frame)
	if IsAbove(frame) then PlacePanel(frame) end
end)

-- ElvUI re-anchors the health bar from scratch in every call, so the shift never adds up. The
-- power bar, class bar and texts are anchored to it and follow. The panel is placed again
-- because a class bar showing or hiding only comes through here.
hooksecurefunc(UF, "Configure_HealthBar", function(_, frame)
	if not IsAbove(frame) then return end
	frame.Health:AdjustPointsOffset(0, -StripHeight(frame))
	PlacePanel(frame)
end)

local function PlacePortrait(frame)
	local onRight = frame.ORIENTATION == "RIGHT"
	local point = onRight and "TOPRIGHT" or "TOPLEFT"
	local x = E:Scale(onRight and -UF.SPACING or UF.SPACING)
	local classBar = frame.USE_MINI_CLASSBAR and frame.CLASSBAR_YOFFSET or 0
	local y = E:Scale(-(classBar + UF.SPACING)) - StripHeight(frame)
	frame.Portrait.backdrop:SetPoint(point, frame, point, x, y)
end

-- Every size is rounded down to a pixel on its own, so the power bar can end one pixel short of the
-- frame's edge. The panel hides that when it is at the bottom; here the bar has to fill it.
hooksecurefunc(UF, "Configure_Power", function(_, frame)
	if not (IsAbove(frame) and frame.USE_POWERBAR and frame.POWERBAR_SHOWN) then return end
	if frame.POWERBAR_DETACHED or frame.USE_INSET_POWERBAR then return end
	local gap = E:Scale(UF.BORDER) + E:Scale(UF.SPACING * 3)
	frame.Power:SetHeight(HealthBottom(frame) - gap - E:Scale(UF.BORDER + UF.SPACING))
end)

hooksecurefunc(UF, "Configure_Portrait", function(_, frame)
	if not IsAbove(frame) or not frame.USE_PORTRAIT or frame.USE_PORTRAIT_OVERLAY then return end
	PlacePortrait(frame)
end)

-- The glow starts at the top bar, which would leave the panel outside of it. Its lower corners
-- are already on the frame: same offsets for the upper ones.
local function GlowAroundPanel(frame, glow)
	if not (glow and IsAbove(frame)) then return end
	glow:SetPoint("TOPLEFT", frame, "TOPLEFT", -4, 4)
	glow:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 4, 4)
end

hooksecurefunc(
	UF,
	"FrameGlow_PositionGlow",
	function(_, frame, glow) GlowAroundPanel(frame, glow) end
)
hooksecurefunc(
	UF,
	"FrameGlow_ClassGlowPosition",
	function(_, frame, _, glow) GlowAroundPanel(frame, glow) end
)

local function UpdateFrames()
	C_Timer.After(0, function() pcall(UF.Update_AllFrames, UF) end)
end

local function HasPanel(unit)
	local units = E.db.unitframe.units
	return units[unit] and units[unit].infoPanel and units[unit].infoPanel.enable
end

local function UnitToggle(unit, label, order)
	return VT:OptToggle(
		label,
		nil,
		order,
		function() return IsUnitAbove(Settings(), unit) end,
		function(_, v)
			Settings().infoPanelAboveUnits[unit] = v
			UpdateFrames()
		end,
		{ disabled = function() return not HasPanel(unit) end }
	)
end

local function UnitToggles()
	local args = {
		desc = VT:OptDesc(
			"Ticked: panel on top. Unticked: panel at the bottom, as in ElvUI. Greyed out: that "
				.. "frame's Information Panel is off in ElvUI.\n",
			0
		),
	}
	for order, info in ipairs(PANEL_UNITS) do
		args[info[1]] = UnitToggle(info[1], info[2], order)
	end
	return args
end

VT:RegisterSubModule({
	options = function(args)
		local unitFrames = args.appearance and args.appearance.args.unitFrames
		if not unitFrames then return end
		unitFrames.args.infoPanelHeader = VT:OptHeader("Info Panel", 0)
		unitFrames.args.infoPanelAbove = VT:OptToggle(
			"Info Panel on Top",
			"Put the Info Panel above the bars instead of below them, on the frames picked below. "
				.. "The frame and its mover keep their size and place.",
			1,
			function() return Settings().infoPanelAbove end,
			function(_, v)
				Settings().infoPanelAbove = v
				UpdateFrames()
			end,
			{ width = "full" }
		)
		unitFrames.args.infoPanelUnits = {
			order = 2,
			type = "group",
			inline = true,
			name = "Frames with the Info Panel on Top",
			hidden = function() return not Settings().infoPanelAbove end,
			args = UnitToggles(),
		}
	end,
})
