local E = unpack(ElvUI)
local VT = E:GetModule("ValuTools")
local UF = E:GetModule("UnitFrames")

-- Unit frame info panel at the top of the frame. ElvUI already counts the panel in the frame's
-- height and leaves its strip at the bottom, so the bars move down into that strip and the panel
-- takes the top. The frame and its mover are never touched: their size is right either way.
-- The setting is still saved with BlizzardTweaks (blizzardTweaks.infoPanelAbove).

local function IsAbove(frame)
	-- Pet and target frames of a party share the settings but have no panel.
	if not (frame and frame.InfoPanel and frame.USE_INFO_PANEL) then return false end
	local db = E.db.ValuTools and E.db.ValuTools.blizzardTweaks
	return (db and db.infoPanelAbove) or false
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

VT:RegisterSubModule({
	options = function(args)
		local unitFrames = args.appearance and args.appearance.args.unitFrames
		if not unitFrames then return end
		unitFrames.args.infoPanelHeader = VT:OptHeader("Info Panel", 0)
		unitFrames.args.infoPanelAbove = VT:OptToggle(
			"Info Panel on Top",
			"Put the Info Panel above the bars instead of below them, on every unit frame that has it "
				.. "enabled in ElvUI. The frame and its mover keep their size and place.",
			1,
			function() return E.db.ValuTools.blizzardTweaks.infoPanelAbove end,
			function(_, v)
				E.db.ValuTools.blizzardTweaks.infoPanelAbove = v
				C_Timer.After(0, function() pcall(UF.Update_AllFrames, UF) end)
			end,
			{ width = "full" }
		)
	end,
})
